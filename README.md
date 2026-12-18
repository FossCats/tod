# TOD - Telegraphed Opus Delivery

Tod takes your mad sus mumble server and make it bussin' on god frfr by delivering straigh bops to the ears 🔥

Design doc can be seen [here](https://github.com/FossCats/tod/blob/main/DESIGN.md)

# Getting Started

Start a mumble server on your local machine.

```bash
make mumble
```

Then, run the following command to start the bot:

```bash
make run
```

This will start the bot and connect it to the mumble server.

# Audio Streaming

TOD supports streaming OPUS audio files to the Mumble server. You can use the following function to stream an OPUS file:

```elixir
# Stream an OPUS file to the Mumble server
MumbleChat.Client.stream_opus_file("/path/to/your/audio.opus")

# You can also specify a target (0-31) for the audio packet
MumbleChat.Client.stream_opus_file("/path/to/your/audio.opus", 5)
```

The audio data is streamed through the TCP connection using the UDP tunnel, which is useful when direct UDP communication is not available or blocked.

## Example Script

An example script is provided to demonstrate how to stream an OPUS file to a Mumble server:

```bash
# Run the example script with an OPUS file
./examples/stream_opus.exs /path/to/your/audio.opus

# You can also specify a target (0-31) for the audio packet
./examples/stream_opus.exs /path/to/your/audio.opus 5
```

The script will:

1. Connect to the Mumble server
2. Stream the specified OPUS file
3. Keep running until you press Ctrl+C to exit

## How It Works

1. The function reads the OPUS file in chunks
2. Each chunk is formatted as a Mumble audio packet with the proper header
3. The packets are sent through the TCP connection using the UDP tunnel
4. The audio is played on the Mumble server

This implementation follows the Mumble protocol specification for audio data transmission, using message type 4 (OPUS) for the audio packets and message type 1 (UDPTunnel) for the TCP tunnel.

# MumbleChat

A robust Elixir application for interacting with Mumble servers, featuring audio playback, streaming, and encoding capabilities using the Membrane Multimedia Framework.

## Features

- Connect to Mumble servers and interact with channels
- Stream OPUS audio files to Mumble servers
- Convert various audio formats to OPUS using Membrane
- Play, pause, and control audio playback

## Audio Processing

This project uses a hybrid approach for audio processing:

1. The [Membrane Multimedia Framework](https://membrane.stream) for Opus format handling, which includes:

   - [Membrane Opus Plugin](https://github.com/membraneframework/membrane_opus_plugin) for Opus encoding and decoding
   - [Membrane FFmpeg SWResample Plugin](https://github.com/membraneframework/membrane_ffmpeg_swresample_plugin) for audio resampling

2. FFmpeg-based encoding for audio file format conversion

### About Membrane FFmpeg SWResample Plugin

The SWResample plugin provides audio conversion, resampling, and channel mixing capabilities through the SWResample module of the FFmpeg library. It's particularly useful for:

- Converting between different audio sample formats (e.g., S16LE to F32LE)
- Changing the sample rate of raw audio
- Adjusting the number of audio channels

In the current implementation, we primarily use the FFmpeg command-line for full-file conversion, while maintaining the Membrane framework for future enhancements.

## Installation

### Dependencies

- Elixir 1.12 or newer
- Opus library (installed automatically via precompiled builds)
- FFmpeg (for audio conversion)

### Manual Installation of Opus (if needed)

#### Ubuntu

```
sudo apt-get install libopus-dev
```

#### Arch/Manjaro

```
pacman -S opus
```

#### MacOS

```
brew install opus
```

#### MacOS M1/M2 (Apple silicon)

On Apple M1/M2 chips, you need to export variables:

```
export C_INCLUDE_PATH=$C_INCLUDE_PATH:$(brew --cellar)/opus/1.3.1/include
export LIBRARY_PATH=$LIBRARY_PATH:$(brew --cellar)/opus/1.3.1/lib
```

## Usage

### Streaming Audio to Mumble

```elixir
# Connect to a Mumble server
MumbleChat.Client.connect("your.mumble.server", 64738, "YourUsername")

# Stream an audio file
MumbleChat.Client.stream_opus_file("/path/to/audio.opus")
```

### Converting Audio to OPUS

```elixir
# Convert an audio file to OPUS format
{:ok, opus_path} = MembraneAudioEncoder.encode_to_opus(
  "/path/to/audio.mp3",
  nil,
  [bitrate: 64, channels: 1, application: :audio]
)
```

The framework handles the encoding process using:

1. FFmpeg for initial format conversion
2. Membrane for Opus operations

## Configuration

Configuration options are available in `config/config.exs`:

```elixir
config :mumble_chat,
  # Maximum audio packet size (1020 bytes as per Mumble spec)
  max_audio_packet_size: 1020,
  # Chunk size for reading audio files
  audio_chunk_size: 1000,
  # Audio timing constants
  sequence_duration: 10,
  sequence_reset_interval: 5000,
  audio_per_packet: 20,
  sample_rate: 48000
```
