<p align="center">
  <img src="public/logo.svg" alt="Muffle Logo" width="220" />
</p>

<h1 align="center">Muffle</h1>

<p align="center">
  <strong>Real-time, 100% local AI noise cancellation for macOS &amp; Windows.</strong><br/>
  Clean both your <strong>microphone</strong> and <strong>incoming call audio</strong> with <strong>DeepFilterNet3 (48 kHz)</strong> — zero cloud processing.
</p>

---

## Screenshots

<p align="center">
  <table>
    <tr>
      <td align="center">
        <img src="public/screenshots/muffle-microphone.png" alt="Muffle Microphone Tab" width="320" /><br/>
        <sub><strong>Microphone Tab</strong> — Real-time AI noise removal &amp; Voice Studio DSP</sub>
      </td>
      <td align="center">
        <img src="public/screenshots/muffle-speaker.png" alt="Muffle Speaker Tab" width="320" /><br/>
        <sub><strong>Speaker Tab</strong> — Clean incoming call audio from other callers</sub>
      </td>
    </tr>
  </table>
</p>

## Highlights

- **Real-Time DeepFilterNet3 (48 kHz)**: Local, on-device Rust DSP engine (`tract`) running at ~0.6 ms per 10 ms frame on Apple Silicon with zero cloud processing.
- **Native Virtual Audio Driver (`Muffle.driver`, macOS)**: Zero third-party virtual cables — exposes **Muffle Microphone** and **Muffle Speaker** system-wide in Zoom, Google Meet, Discord, Slack, and OBS.
- **Voice Studio DSP**:
  - **Voice Profiles & Broadcast Tone**: `Natural` (transparent 80 Hz HPF), `Balanced`, and `Crisp` presets with studio mud-cut/presence EQ and a dynamic 6.5 kHz split-band de-esser.
  - **Smart Gate (VAD)**: Silences low-level hiss and breathing between sentences without clipping far-field speech.
  - **Distance-Adaptive Voice Boost (AGC + Soft Limiter)**: Keeps your speaking volume steady whether you talk close or lean back from your mic (available on both Microphone & Speaker tabs).
  - **Focus Voice (Voiceprint BVC & Proximity Gate)** _(macOS)_: Enroll your voice in 5 seconds to suppress other people talking in offices or cafés.
  - **3-Band Room De-Reverb** _(macOS)_: Frequency-dependent STFT late-reverberation suppressor that removes hollow room echo while keeping consonants airy.
  - **Full-Band Reference Echo Cancel (AEC)** _(macOS)_: 48 kHz NLMS reference echo cancellation when Muffle Speaker is active (with automatic fallback to Apple VoiceProcessingIO).
- **Pro Mic, Bluetooth & USB Support**:
  - **Native-Rate Bluetooth & USB Capture**: Captures 16/24 kHz Bluetooth HFP (DJI Mic 2, AirPods) with high-quality resampling to 48 kHz and multi-channel USB/XLR interfaces.
  - **Per-Device Input Channel Picker & Input Gain (`-12` to `+24 dB`)**: Select `Mix All`, `Ch 1 (L)`, `Ch 2 (R)`, or `Ch N` on stereo/XLR mics, with full per-mic saved profiles.
  - **Protect Bluetooth Audio**: Keeps AirPods and Bluetooth headphones in crisp stereo A2DP by preferring USB or built-in mics in Automatic mode.
- **Smart Everyday UX (macOS)**:
  - **3-Step Setup Guide (Onboarding)**: Interactive first-launch checklist for Mic Permission, Virtual Driver, and call app routing.
  - **Auto-Wake & Auto-Sleep**: Sleeps at ~0% CPU when idle, wakes automatically when an app uses Muffle, and sleeps 2.5 s after the call ends.
  - **Auto-Switch by App**: Automatically switches presets for OBS Studio (`Natural`), Zoom / Slack / Teams (`Balanced`), and Discord (`Crisp`).
  - **Auto-Follow System Devices**: Seamlessly follows AirPods, Bluetooth mics, and USB mics as you connect/disconnect them.
  - **Test Mic & 5-Second A/B Recorder**: Live headphone monitor plus an instant **Original ↔ Muffled** A/B playback tester.
  - **Custom Global Shortcuts & Push-to-Talk (PTT)**: Customizable `Denoise`, `Quick Mute`, `Start/Stop`, and press-and-hold **Push-to-Talk** hotkeys with a muted menu bar icon indicator.
  - **Launch at Login** (`SMAppService`) & one-click in-app driver updates.
- **Windows App (`windows/`)**: Standalone pure-Rust WASAPI app sharing the same DeepFilterNet3 + Voice Studio DSP engine with automatic **VB-Cable** detection.

## Architecture (macOS Bidirectional Mic + Speaker)

```mermaid
flowchart LR
    subgraph Outgoing["Outgoing Voice (Microphone)"]
        direction LR
        PM["Physical Mic\n(Built-in / USB-C / Bluetooth)"]
        MA["Muffle.app\n(AudioConverter + DeepFilterNet3 + Voice Studio DSP)"]
        SM1["SHM Mic Ring\n(/muffle_audio_v2)"]
        MD1["Muffle.driver\n(Muffle Microphone)"]
        APP1["Zoom / Meet / Discord / OBS"]

        PM --> MA --> SM1 --> MD1 --> APP1
    end

    subgraph Incoming["Incoming Call Audio (Speaker)"]
        direction LR
        APP2["Zoom / Meet / Discord"]
        MD2["Muffle.driver\n(Muffle Speaker)"]
        SM2["SHM Speaker Ring\n(/muffle_audio_v2)"]
        MA2["Muffle.app\n(DeepFilterNet3 48 kHz)"]
        SPK["Headphones / Speakers"]

        APP2 --> MD2 --> SM2 --> MA2 --> SPK
    end
```

## Installation

### macOS (Apple Silicon, macOS 14.0+)

1. Download **`Muffle-Installer.pkg`** from [GitHub Releases](https://github.com/Sai-Pone-Kha-Aung/muffle/releases).
2. **Right-click → Open** on `Muffle-Installer.pkg` _(if macOS shows an unverified developer warning, go to **System Settings → Privacy & Security → Open Anyway**)_.
3. Follow the installer prompts — it installs `/Applications/Muffle.app` and `/Library/Audio/Plug-Ins/HAL/Muffle.driver` automatically.
4. Open **Muffle** from **Applications**, allow Microphone access, and select **Muffle Microphone** (and optionally **Muffle Speaker**) in Zoom, Google Meet, Discord, Slack, or OBS.

### Windows (Windows 10 / 11 x64)

See [`windows/README.md`](windows/README.md) for Windows setup and VB-Cable routing instructions.

## Build from Source (macOS)

### Option A: One-Click `.pkg` Installer

```bash
make pkg
open build/Muffle-Installer.pkg
```

Installs `/Applications/Muffle.app` and `/Library/Audio/Plug-Ins/HAL/Muffle.driver`, and restarts `coreaudiod` automatically.

### Option B: Developer Install

```bash
make install-driver
make run
```

### Uninstall (macOS)

```bash
sudo rm -rf /Library/Audio/Plug-Ins/HAL/Muffle.driver /Applications/Muffle.app
sudo launchctl kickstart -kp system/com.apple.audio.coreaudiod
```

_(Or `make uninstall-driver` to remove only the driver.)_
