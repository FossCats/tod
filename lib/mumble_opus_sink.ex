defmodule MumbleOpusSink do
  @moduledoc """
  A Membrane sink that takes Opus frames and sends them to a Mumble server
  using the outgoing Mumble Opus format over UDP.

  ## Usage Example

  ```elixir
  # Get connection details
  {:ok, socket, server_ip, server_port} = MumbleChat.Client.get_udp_connection()

  # Create a pipeline
  pipeline_spec = %{
    # Source of Opus frames
    file_src: %Membrane.File.Source{
      location: opus_file_path
    },

    # Optional: decoder and encoder if input is not already Opus
    # decoder: ...,
    # encoder: MembraneAudioEncoder.create_opus_encoder(),

    # Sink to send data to Mumble
    mumble_sink: %MumbleOpusSink{
      udp_socket: socket,
      server_ip: server_ip,
      server_port: server_port,
      target: 0,  # 0 = normal talking
      initial_sequence: 0
    }
  }

  # Define links
  links = [
    link(:file_src) |> to(:mumble_sink)
    # Or with encoder: link(:file_src) |> to(:decoder) |> to(:encoder) |> to(:mumble_sink)
  ]

  # Start and play the pipeline
  {:ok, pipeline} = Membrane.Pipeline.start_link(spec: pipeline_spec, links: links)
  Membrane.Pipeline.play(pipeline)
  ```
  """

  use Membrane.Sink

  alias Membrane.Buffer

  def_options(
    udp_socket: [
      spec: :gen_udp.socket(),
      description: "An already opened :gen_udp socket to send packets over"
    ],
    server_ip: [
      spec: :inet.socket_address(),
      description: "IP/host (in :inet form) of the Mumble server's UDP endpoint"
    ],
    server_port: [
      spec: :inet.port_number(),
      description: "Port of the Mumble server's UDP endpoint"
    ],
    initial_sequence: [
      spec: non_neg_integer(),
      default: 0,
      description: "Initial sequence number for outgoing packets"
    ],
    target: [
      spec: 0..31,
      default: 0,
      description: "Mumble target ID (0 = normal talking, 1–30 = whisper, 31 = loopback)"
    ]
  )

  @impl true
  def handle_init(_ctx, opts) do
    state = %{
      socket: opts.udp_socket,
      server_ip: opts.server_ip,
      server_port: opts.server_port,
      seq: opts.initial_sequence,
      target: opts.target
    }

    {:ok, state}
  end

  @impl true
  def handle_write(:input, %Buffer{payload: opus_frame}, _ctx, state) do
    # Build an outgoing Mumble packet with:
    #  - type=4 (Opus), target=state.target
    #  - varint sequence number = state.seq
    #  - varint16 frame length (terminator bit = 0)
    #  - the Opus frame data
    packet = build_opus_packet(state.target, state.seq, opus_frame, terminator: false)

    :ok = :gen_udp.send(state.socket, state.server_ip, state.server_port, packet)

    # Increment sequence for next frame
    new_state = %{state | seq: state.seq + 1}
    {:ok, new_state}
  end

  @impl true
  def handle_end_of_stream(:input, _ctx, state) do
    # Send one last "terminator" packet to end the stream.
    # Typically you'd send an empty Opus frame with the terminator bit = 1
    # (some clients prefer a final actual frame with terminator=1).
    final_packet = build_opus_packet(state.target, state.seq, <<>>, terminator: true)

    :ok = :gen_udp.send(state.socket, state.server_ip, state.server_port, final_packet)

    {:ok, state}
  end

  # ------------------------------------------------------------------------
  #  Build a single outgoing Opus packet for Mumble
  # ------------------------------------------------------------------------
  defp build_opus_packet(target, sequence_number, opus_frame, opts) do
    # 1) Build the 1-byte header
    #    - type=4 for Opus => bits `100xxxxx`
    #    - combine with `target` in low 5 bits
    #    So if target=0, header is 0b10000000 (0x80)
    <<header::8>> = <<(4 <<< 5) + (target &&& 0x1F)>>

    # 2) Encode the sequence number as a standard Mumble varint (up to 64 bits).
    seq_varint = encode_varint_64(sequence_number)

    # 3) Encode the "length+terminator bit" for the Opus frame as a 16-bit varint:
    #    - length is the size in bytes
    #    - terminator bit is bit 13 (0x2000). If set, we indicate end of transmission
    opus_len = byte_size(opus_frame)
    length_terminator_varint = encode_opus_length(opus_len, opts[:terminator] == true)

    # 4) Combine them all.
    #    Outgoing format = [header, seq_varint, length_terminator_varint, opus_frame]
    IO.iodata_to_binary([
      <<header>>,
      seq_varint,
      length_terminator_varint,
      opus_frame
    ])
  end

  # ------------------------------------------------------------------------
  #  Varint encoding helpers
  # ------------------------------------------------------------------------

  @doc """
  Encodes a (non-negative) 64-bit integer into Mumble's varint format.
  For typical sequence numbers, they'll be fairly small, so we usually
  end up with 1 or 2 bytes.

  This is a simplified version that only handles non-negative values
  (which is sufficient for sequence numbers).
  """
  defp encode_varint_64(value) when is_integer(value) and value >= 0 do
    do_encode_varint_64(value, [])
  end

  defp do_encode_varint_64(value, acc) when value < 128 do
    # Fits in 7 bits -> single byte
    [<<value::8>> | acc] |> :lists.reverse() |> IO.iodata_to_binary()
  end

  defp do_encode_varint_64(value, acc) do
    # Take the lower 7 bits, set high bit to indicate "more"
    lower_7 = value &&& 0x7F
    next_value = value >>> 7
    do_encode_varint_64(next_value, [<<lower_7 ||| 0x80::8>> | acc])
  end

  @doc """
  Encodes an Opus frame length (max 8191) plus a terminator bit (bit 13)
  as a 16-bit varint.  The doc says:

    - The 14th bit (0x2000) is the terminator bit.
    - Up to 13 bits for the frame length.

  Once we form that 14-bit value, we still encode it with the same
  "7 bits at a time" scheme as any Mumble varint.
  """
  defp encode_opus_length(frame_size, true = _terminator) do
    # set bit 13 (0x2000) if we want terminator
    # but also bounds-check that frame_size < 8192
    if frame_size > 8191 do
      raise ArgumentError, "Opus frame too large (max 8191 bytes), got: #{frame_size}"
    end

    # 0x2000 = bit 13. So combined value is in range [0x2000..0x3FFF].
    # E.g. if frame_size=0 => 0x2000 is the varint to encode
    value = 0x2000 + frame_size
    encode_varint_64(value)
  end

  defp encode_opus_length(frame_size, false = _terminator) do
    # If not terminating, bit 13 is 0.  So range is [0..0x1FFF].
    if frame_size > 8191 do
      raise ArgumentError, "Opus frame too large (max 8191 bytes), got: #{frame_size}"
    end

    encode_varint_64(frame_size)
  end
end
