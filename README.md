# Recording Compressor

<img src="src/icon.png" width="96" align="right">

A small Windows app that shrinks OBS gameplay recordings with your GPU's video encoder while keeping **every audio track** and never touching the originals.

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

1. Download `RecordingCompressor.zip` from the [latest release](../../releases/latest) and run `RecordingCompressor.exe` from it. If Windows shows "Windows protected your PC", choose **More info → Run anyway** (the app isn't code-signed).
2. On first run it installs itself to `%LOCALAPPDATA%\Programs\RecordingCompressor` and adds Start menu and desktop shortcuts. Use those from then on.
3. If FFmpeg isn't installed, click **Install FFmpeg** in the app (uses `winget install Gyan.FFmpeg`).

## Hardware

On first launch the app runs a tiny test encode for each option and only offers what works (results are cached until the graphics card or FFmpeg changes):

| Encoder | HEVC | AV1 |
|---|---|---|
| NVIDIA RTX 20 / GTX 16 and newer | 10-bit, all features | RTX 40 / 50 |
| NVIDIA GTX 10 | 10-bit, no B-frames | no |
| Older NVIDIA | 8-bit HEVC or H.264 | no |
| AMD Radeon (AMF) | where supported | RX 7000 and newer |
| Intel Arc / Intel graphics (Quick Sync) | where supported | Arc and newer |
| CPU (x265 / SVT-AV1) | always | always (slow) |

## Releasing a new version

1. Make the changes, write what changed in `RELEASE_NOTES.md`, and bump `VERSION`.
2. Push to `main`. The **Release** workflow builds `RecordingCompressor.zip` and publishes release `v<VERSION>`.
3. Installed copies pick it up on their next update check (at launch, every 30 minutes, or via **Check for updates**).

To build locally instead, run `./build.sh` (needs `mono-mcs` and `mono-devel`).

## How it's built

`src/RecordingCompressor.ps1` is the whole app (PowerShell + WPF). `src/Launcher.cs` compiles to a tiny `.exe` that embeds the script and icon, unpacks them to `%LOCALAPPDATA%\RecordingCompressor\app`, and starts the app with no console window.
