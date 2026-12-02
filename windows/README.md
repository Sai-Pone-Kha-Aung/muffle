# Muffle for Windows (Phase 1)

Pure-Rust Windows app sharing the exact same **DeepFilterNet3 + Voice Studio DSP** engine (`../rust-denoiser`) as Muffle for macOS, using **WASAPI** (`cpal`) and a native `#F9F6EE` / `#027CFE` branded UI (`eframe`/`egui`).

## Features
- Real-time 48 kHz **DeepFilterNet3** noise cancellation (reuses `rust-denoiser` directly).
- **Voice Studio DSP**: Natural / Balanced / Crisp profiles, Smart Gate (VAD), Voice Boost (Speech-Only AGC + Soft Limiter).
- Automatic **VB-Cable** detection for routing cleaned mic audio into Zoom, Google Meet, Discord, Slack, and OBS.

## Build on Windows

### Prerequisites
- Rust toolchain (`rustup`, MSVC target `x86_64-pc-windows-msvc`)
- Visual Studio Build Tools (C++ build tools)
- *(Recommended for virtual mic routing)* [VB-Cable](https://vb-audio.com/Cable/)

### Build & Run
```powershell
cd windows
cargo build --release
.\target\release\muffle.exe
```

## Use in Zoom / Discord / OBS
1. Install **VB-Cable** (free virtual audio device for Windows).
2. Open `muffle.exe`, choose your physical microphone as **Input**, choose **`CABLE Input (VB-Audio Virtual Cable)`** as **Output**, and click **Start**.
3. In Zoom, Discord, Google Meet, or OBS, select **`CABLE Output (VB-Audio Virtual Cable)`** as your microphone.
