# Recording Compressor

<img src="src/icon.png" width="96" align="right">

A small Windows app that shrinks OBS gameplay recordings with an NVIDIA RTX GPU (NVENC) while keeping **every audio track** and never touching the originals.

## Features

- Drag and drop files or folders (subfolders included), or pick an **auto-compress folder** that's watched for new recordings
- HEVC (best for Premiere Pro) or AV1 output, always MP4; MKV input works too
- All audio tracks copied bit-for-bit; falls back to 320k AAC only if MP4 can't hold the original audio
- Every result is checked (audio track count and length) before it's kept
- Smart or constant bit allocation, Max quality / Balanced / Fast presets, 1–3 videos at once
- **Test 20s** button: compresses a sample and plays a split-screen comparison
- Updates itself from this repo's releases
- Styled to match the Ricochet panel for Premiere Pro (Inter / JetBrains Mono, bundled under the SIL Open Font License; see `src/fonts`)

## Install

1. Download `RecordingCompressor.zip` from the [latest release](../../releases/latest) and extract it.
2. Run `RecordingCompressor.exe`. If Windows shows "Windows protected your PC", choose **More info → Run anyway** (the app isn't code-signed).
3. If FFmpeg isn't installed, click **Install FFmpeg** in the app (uses `winget install Gyan.FFmpeg`).

Requires Windows 10/11 and an NVIDIA GPU with NVENC (AV1 needs RTX 40-series or newer).

## Releasing a new version

1. Make the changes, write what changed in `RELEASE_NOTES.md`, and bump `VERSION`.
2. Push to `main`. The **Release** workflow builds `RecordingCompressor.zip` and publishes release `v<VERSION>`.
3. Installed copies pick it up on their next update check (at launch, every 30 minutes, or via **Check for updates**).

To build locally instead, run `./build.sh` (needs `mono-mcs` and `mono-devel`).

## How it's built

`src/RecordingCompressor.ps1` is the whole app (PowerShell + WPF). `src/Launcher.cs` compiles to a tiny `.exe` that embeds the script and icon, unpacks them to `%LOCALAPPDATA%\RecordingCompressor\app`, and starts the app with no console window.
