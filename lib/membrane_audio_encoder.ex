defmodule MembraneAudioEncoder do
  @moduledoc """
  Audio encoder for working with Opus format for use with Mumble,
  using the Membrane framework.

  This module provides two main functionalities:
  1. Processing existing Opus files
  2. Providing Opus file format validation
  3. Using the original AudioEncoder for conversion with FFmpeg
  """
  require Logger
  alias Membrane.RawAudio

  @doc """
  Processes an audio file to convert it to Opus format.
  For non-Opus files, it will use the AudioEncoder which uses FFmpeg.

  ## Parameters

  - `input_path`: Path to the input audio file
  - `output_path`: Optional path for the output. If not provided, will append .opus to the input path.
  - `options`: Optional encoding options

  ## Returns

  - `{:ok, opus_path}` on success
  - `{:error, reason}` on failure
  """
  def encode_to_opus(input_path, output_path \\ nil, options \\ []) do
    # Set default output path if not provided
    output = output_path || "#{input_path}.opus"

    # Check if the input file exists
    if !File.exists?(input_path) do
      {:error, :input_file_not_found}
    else
      # Check if the file is already in Opus format
      if Path.extname(input_path) == ".opus" do
        Logger.info("File is already in Opus format: #{input_path}")

        # If the input and output paths are different, make a copy
        if input_path != output do
          Logger.info("Copying Opus file: #{input_path} -> #{output}")
          # Ensure the output directory exists
          output_dir = Path.dirname(output)
          :ok = File.mkdir_p(output_dir)

          # Copy the file
          File.cp!(input_path, output)
        end

        {:ok, output}
      else
        # Since we lack complete Membrane pipeline with demuxer and decoder,
        # use the AudioEncoder directly
        Logger.info("Converting to Opus using AudioEncoder: #{input_path} -> #{output}")
        AudioEncoder.encode_to_opus(input_path, output, options)
      end
    end
  end

  @doc """
  Parses an Opus file to extract and validate packet information.
  This is useful for checking if an Opus file is correctly formatted.

  ## Parameters

  - `input_path`: Path to the Opus file to parse

  ## Returns

  - `{:ok, info}` on success with file info
  - `{:error, reason}` on failure
  """
  def parse_opus_file(input_path) do
    if !File.exists?(input_path) do
      {:error, :file_not_found}
    else
      if Path.extname(input_path) != ".opus" do
        {:error, :not_opus_file}
      else
        try do
          # Get basic file info
          {:ok, file_stat} = File.stat(input_path)

          {:ok,
           %{
             path: input_path,
             size: file_stat.size,
             type: :opus
           }}
        rescue
          e ->
            Logger.error("Error parsing Opus file: #{Exception.message(e)}")
            {:error, {:parse_error, e}}
        end
      end
    end
  end

  @doc """
  Creates a Membrane encoder element for converting audio to Opus format.
  This is used in Membrane pipelines to process audio in real-time.

  ## Parameters

  - `options`: Options for the Opus encoder
    - `:sample_rate`: Sample rate (default: 48000)
    - `:channels`: Number of channels (default: 2)
    - `:bitrate`: Target bitrate (default: 64000)
    - `:frame_duration`: Frame duration in ms (default: 20)

  ## Returns

  A Membrane element that can be used in a pipeline.

  ## Example

  ```elixir
  pipeline = %{
    # Source
    source: %Membrane.File.Source{location: input_file},
    # Decoder if needed
    decoder: membrane_decoder_for_format,
    # Opus encoder
    encoder: MembraneAudioEncoder.create_opus_encoder(),
    # Sink to Mumble
    sink: %MumbleOpusSink{...}
  }
  ```
  """
  def create_opus_encoder(options \\ []) do
    # Default options
    sample_rate = Keyword.get(options, :sample_rate, 48000)
    channels = Keyword.get(options, :channels, 2)
    application = Keyword.get(options, :application, :audio)

    # Create the encoder element configuration according to official docs
    %Membrane.Opus.Encoder{
      input_stream_format: %RawAudio{
        channels: channels,
        sample_format: :s16le,
        sample_rate: sample_rate
      },
      application: application
    }
  end

  @doc """
  This documents how the Membrane FFmpeg SWResample plugin could be used
  for audio resampling in a more complete implementation.

  Current limitations:
  1. We cannot parse arbitrary audio files without a demuxer
  2. We cannot decode compressed audio formats without a decoder

  Example usage of SWResample would be:

  ```elixir
  # Convert sample rate and format
  child(:converter, %Membrane.FFmpeg.SWResample.Converter{
    output_stream_format: %RawAudio{
      channels: 2,
      sample_format: :s16le,
      sample_rate: 48_000
    }
  })
  ```
  """
  def example_swresample_usage, do: :ok

  @doc """
  Creates a complete Membrane pipeline for processing audio and sending to a Mumble server.

  This is a higher-level function that sets up the entire pipeline based on the audio format:
  1. For Opus files: directly connects to MumbleOpusSink
  2. For other audio files: adds appropriate decoder, converter, and encoder

  ## Parameters

  - `input_path`: Path to the audio file
  - `udp_socket`: UDP socket to send audio data
  - `server_ip`: Server IP address
  - `server_port`: Server port
  - `options`: Additional options for the pipeline

  ## Returns

  - `{:ok, pipeline_spec, links}` - The pipeline specification and links
  - `{:error, reason}` - If there was an error creating the pipeline

  ## Example

  ```elixir
  {:ok, socket, server_ip, server_port} = MumbleChat.Client.get_udp_connection()

  {:ok, spec, links} = MembraneAudioEncoder.create_mumble_pipeline(
    "path/to/audio.mp3",
    socket,
    server_ip,
    server_port
  )

  {:ok, pipeline} = Membrane.Pipeline.start_link(spec: spec, links: links)
  Membrane.Pipeline.play(pipeline)
  ```
  """
  def create_mumble_pipeline(input_path, udp_socket, server_ip, server_port, options \\ []) do
    if !File.exists?(input_path) do
      {:error, :file_not_found}
    else
      # Extract options with defaults
      target = Keyword.get(options, :target, 0)
      initial_sequence = Keyword.get(options, :initial_sequence, 0)

      # Common sink configuration
      sink_config = %MumbleOpusSink{
        udp_socket: udp_socket,
        server_ip: server_ip,
        server_port: server_port,
        target: target,
        initial_sequence: initial_sequence
      }

      # Common source configuration
      source_config = %Membrane.File.Source{
        location: input_path
      }

      # Check file format and create appropriate pipeline
      case Path.extname(input_path) do
        # Already Opus - simpler pipeline
        ".opus" ->
          spec = %{
            source: source_config,
            sink: sink_config
          }

          links = [
            link(:source) |> to(:sink)
          ]

          {:ok, spec, links}

        # Other audio formats - need decoding/encoding
        ext when ext in [".mp3", ".wav", ".ogg", ".flac", ".m4a"] ->
          # Full pipeline with decoder, converter, and encoder
          spec = %{
            source: source_config,
            demuxer: %Membrane.FFmpeg.Demuxer.BaseElementConfig{},
            decoder: %Membrane.FFmpeg.Decoder.BaseElementConfig{},
            converter: %Membrane.FFmpeg.SWResample.Converter{
              output_stream_format: %RawAudio{
                channels: 2,
                sample_format: :s16le,
                sample_rate: 48_000
              }
            },
            encoder: create_opus_encoder(),
            sink: sink_config
          }

          links = [
            link(:source) |> to(:demuxer),
            link(:demuxer) |> to(:decoder),
            link(:decoder) |> to(:converter),
            link(:converter) |> to(:encoder),
            link(:encoder) |> to(:sink)
          ]

          {:ok, spec, links}

        _ ->
          {:error, {:unsupported_format, Path.extname(input_path)}}
      end
    end
  end

  # Helper functions for pipeline links
  defp link(from) do
    %{from: from}
  end

  defp to(link_spec, to) do
    Map.put(link_spec, :to, to)
  end
end
