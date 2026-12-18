defmodule MumbleChat.PlaybackController do
  @moduledoc """
  Controls the playback of audio in the Mumble client.
  Manages play, pause, resume, and stop functionality.
  """
  use GenServer
  require Logger

  # Membrane pipeline for audio processing
  alias Membrane.Pipeline

  # Client API

  def start_link(_opts) do
    GenServer.start_link(__MODULE__, [], name: __MODULE__)
  end

  @doc """
  Plays audio from the given file path
  """
  def play(file_path, target \\ 0) do
    GenServer.call(__MODULE__, {:play, file_path, target})
  end

  @doc """
  Pauses the current playback
  """
  def pause do
    GenServer.call(__MODULE__, :pause)
  end

  @doc """
  Resumes the current playback if paused
  """
  def resume do
    GenServer.call(__MODULE__, :resume)
  end

  @doc """
  Stops the current playback
  """
  def stop do
    GenServer.call(__MODULE__, :stop)
  end

  @doc """
  Gets the current playback status
  """
  def status do
    GenServer.call(__MODULE__, :status)
  end

  # Server Callbacks

  @impl true
  def init(_) do
    {:ok,
     %{
       status: :stopped,
       current_file: nil,
       playback_task: nil,
       target: 0,
       position: 0,
       pipeline: nil
     }}
  end

  @impl true
  def handle_call({:play, file_path, target}, _from, state) do
    # If already playing, stop the current playback first
    new_state =
      if state.status in [:playing, :paused] do
        do_stop(state)
      else
        state
      end

    # Start new playback
    case File.exists?(file_path) do
      true ->
        # Check if the file is an Opus file or convert it
        case ensure_opus_format(file_path) do
          {:ok, opus_path} ->
            Logger.info("Starting playback of Opus file: #{opus_path} using Membrane pipeline")

            # Get UDP socket from MumbleChat.Client
            {:ok, socket, server_ip, server_port} = get_mumble_udp_connection()

            # Start Membrane pipeline using the new helper function
            case MembraneAudioEncoder.create_mumble_pipeline(
                   opus_path,
                   socket,
                   server_ip,
                   server_port,
                   target: target
                 ) do
              {:ok, pipeline_spec, links} ->
                # Start the pipeline with the generated spec and links
                {:ok, pipeline} = Pipeline.start_link(spec: pipeline_spec, links: links)
                Pipeline.play(pipeline)

                {:reply, :ok,
                 %{
                   new_state
                   | status: :playing,
                     current_file: opus_path,
                     target: target,
                     position: 0,
                     pipeline: pipeline
                 }}

              {:error, reason} ->
                Logger.error("Error creating pipeline: #{inspect(reason)}")
                {:reply, {:error, reason}, new_state}
            end

          {:error, reason} ->
            Logger.error("Error preparing file for playback: #{inspect(reason)}")
            {:reply, {:error, reason}, new_state}
        end

      false ->
        Logger.error("File not found: #{file_path}")
        {:reply, {:error, :file_not_found}, new_state}
    end
  end

  @impl true
  def handle_call(:pause, _from, %{status: :playing, pipeline: pipeline} = state)
      when not is_nil(pipeline) do
    Logger.info("Pausing playback")
    Pipeline.suspend(pipeline)
    {:reply, :ok, %{state | status: :paused}}
  end

  @impl true
  def handle_call(:pause, _from, state) do
    # Can't pause if not playing
    {:reply, {:error, :not_playing}, state}
  end

  @impl true
  def handle_call(:resume, _from, %{status: :paused, pipeline: pipeline} = state)
      when not is_nil(pipeline) do
    Logger.info("Resuming playback")
    Pipeline.resume(pipeline)
    {:reply, :ok, %{state | status: :playing}}
  end

  @impl true
  def handle_call(:resume, _from, state) do
    # Can't resume if not paused
    {:reply, {:error, :not_paused}, state}
  end

  @impl true
  def handle_call(:stop, _from, state) do
    new_state = do_stop(state)
    {:reply, :ok, new_state}
  end

  @impl true
  def handle_call(:status, _from, state) do
    status_info = %{
      status: state.status,
      current_file: state.current_file,
      position: state.position
    }

    {:reply, status_info, state}
  end

  @impl true
  def handle_info({:position_update, position}, state) do
    # Update the current position
    {:noreply, %{state | position: position}}
  end

  @impl true
  def handle_info({:pipeline_terminated, _pipeline, _reason}, state) do
    Logger.info("Pipeline terminated")
    new_state = %{state | status: :stopped, pipeline: nil, position: 0}
    {:noreply, new_state}
  end

  # Helper functions

  defp do_stop(%{pipeline: pipeline} = state) when not is_nil(pipeline) do
    # Stop the Membrane pipeline
    Pipeline.terminate(pipeline)
    %{state | status: :stopped, pipeline: nil, position: 0}
  end

  defp do_stop(state) do
    # No pipeline to stop
    %{state | status: :stopped, position: 0}
  end

  # Ensure the file is in Opus format, converting if necessary
  defp ensure_opus_format(file_path) do
    if Path.extname(file_path) == ".opus" do
      # Already an opus file
      {:ok, file_path}
    else
      # Need to convert to opus using MembraneAudioEncoder
      Logger.info("Converting file to Opus format using MembraneAudioEncoder: #{file_path}")
      MembraneAudioEncoder.encode_to_opus(file_path)
    end
  end

  # Get UDP socket information from MumbleChat.Client
  defp get_mumble_udp_connection do
    # This should be implemented to retrieve the UDP socket from MumbleChat.Client
    # For now, we'll call a new function we'll add to the Client module
    MumbleChat.Client.get_udp_connection()
  end

  # Link elements in Membrane pipeline
  defp link(from) do
    # Create a link builder that's compatible with Membrane API
    %{from: from}
  end

  # End link building
  defp to(link_builder, to) do
    # Add the 'to' element to the link specification
    Map.put(link_builder, :to, to)
  end
end
