# Muffle — Real-Time macOS Noise Cancellation

A Krisp-style macOS menu bar app + native Core Audio virtual audio driver (`Muffle.driver`) that removes background noise in real time for **both your microphone and incoming speaker audio** using **DeepFilterNet3** (low-latency 48 kHz model compiled into a native Rust static library via `tract`).

## Architecture (Bidirectional Mic + Speaker)

```
OUTGOING VOICE (Microphone):
Physical Mic ─▶ Muffle.app (DeepFilterNet3) ─▶ SHM Mic Ring (/muffle_audio_v2) ─▶ Muffle.driver ("Muffle Microphone") ─▶ Zoom / Meet

INCOMING CALL AUDIO (Speaker):
Zoom / Meet ─▶ Muffle.driver ("Muffle Speaker") ─▶ SHM Speaker Ring (/muffle_audio_v2) ─▶ Muffle.app (DeepFilterNet3) ─▶ Headphones / Speakers
```

## Features
- **Muffle Microphone**: Virtual 48 kHz Float32 input device for outgoing voice noise cancellation.
- **Muffle Speaker**: Virtual 48 kHz Float32 stereo output device to remove background noise from other people on your call.
- **Auto-Wake & Auto-Sleep**: Both mic and speaker pipelines sleep at ~0% CPU when idle, wake automatically when an app uses Muffle Microphone or Muffle Speaker, and sleep 2.5 s after the call ends.
- **Test Mic (Hear Yourself)**: Live A/B headphone monitor so you can hear DeepFilterNet3 in real time.
- **Product Polish**: Launch at Login (`SMAppService`), persistent settings (`UserDefaults`), and a double-clickable macOS `.pkg` installer.

## Quick Start

### Option A: One-Click `.pkg` Installer
```bash
cd /Users/y2k/development/muffle
make pkg
open build/Muffle-Installer.pkg
```
Installs `/Applications/Muffle.app` and `/Library/Audio/Plug-Ins/HAL/Muffle.driver`, and restarts `coreaudiod` automatically.

### Option B: Developer Install (Local Build)
```bash
cd /Users/y2k/development/muffle
make install-driver
make run
```

*(To remove the driver: `make uninstall-driver`.)*

### Signing for Public Distribution (Optional)
```bash
SIGN_APP_IDENTITY="Developer ID Application: Your Name (TEAMID)" \
SIGN_INSTALLER_IDENTITY="Developer ID Installer: Your Name (TEAMID)" \
make pkg
```
