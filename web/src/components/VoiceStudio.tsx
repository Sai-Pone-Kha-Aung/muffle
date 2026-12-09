import { useState } from 'react'
import { Activity, AudioLines, Radio, Sparkles, UserCheck } from 'lucide-react'
import { VOICE_PRESETS } from '../lib/constants'

const DSP_MODULES = [
  {
    icon: Activity,
    name: 'Smart Gate (VAD)',
    platform: 'macOS & Windows',
    description:
      'Silences low-level hiss, room tone, and breathing between sentences without clipping soft or far-field speech.',
  },
  {
    icon: Sparkles,
    name: 'Voice Boost (AGC + Limiter)',
    platform: 'Mic & Speaker',
    description:
      'Distance-adaptive leveling keeps your volume steady whether you lean in close or sit back from your mic — and levels quiet callers too.',
  },
  {
    icon: UserCheck,
    name: 'Focus Voice (Voiceprint BVC)',
    platform: 'macOS',
    description:
      'Enroll your voice in 5 seconds so Muffle locks onto you and suppresses other people talking in offices or cafés.',
  },
  {
    icon: AudioLines,
    name: '3-Band Room De-Reverb',
    platform: 'macOS',
    description:
      'Frequency-dependent STFT late-reverberation suppressor removes hollow room echo while keeping consonants crisp and airy.',
  },
  {
    icon: Radio,
    name: 'Full-Band Echo Cancel (AEC)',
    platform: 'macOS',
    description:
      '48 kHz NLMS reference echo cancellation whenever Muffle Speaker is active, with automatic fallback to Apple VoiceProcessingIO.',
  },
]

export function VoiceStudio() {
  const [selectedPreset, setSelectedPreset] = useState<(typeof VOICE_PRESETS)[number]['id']>('balanced')
  const preset = VOICE_PRESETS.find((p) => p.id === selectedPreset) ?? VOICE_PRESETS[1]

  return (
    <section id="voice-studio" className="scroll-mt-20 border-y border-[#E6E3DA] bg-white py-16 sm:py-24">
      <div className="mx-auto max-w-6xl px-4 sm:px-6 lg:px-8">
        <div className="grid gap-10 lg:grid-cols-12 lg:items-start">
          {/* Left column: Broadcast tone presets */}
          <div className="lg:col-span-5">
            <span className="text-xs font-semibold tracking-wider text-[#027CFE] uppercase">
              Voice Studio DSP
            </span>
            <h2 className="mt-2 text-3xl font-bold tracking-tight text-[#0A111D] sm:text-4xl">
              Beyond noise removal.
            </h2>
            <p className="mt-3 text-base leading-relaxed text-[#5A6270]">
              Stack broadcast-grade vocal shaping right on top of DeepFilterNet3. Pick a tone profile or let Muffle auto-switch per app.
            </p>

            {/* Preset selector mirroring app UI */}
            <div className="mt-7 rounded-3xl border border-[#E6E3DA] bg-[#FAF9F5] p-5">
              <div className="flex items-center justify-between">
                <span className="text-xs font-semibold text-[#5A6270]">Voice Profile</span>
                <span className="text-[11px] font-medium text-[#027CFE]">
                  Auto-Switch: {preset.appMatch}
                </span>
              </div>

              <div className="mt-3 flex gap-2">
                {VOICE_PRESETS.map((p) => (
                  <button
                    key={p.id}
                    type="button"
                    onClick={() => setSelectedPreset(p.id)}
                    className={`flex-1 cursor-pointer rounded-full py-2 text-xs font-semibold transition ${
                      selectedPreset === p.id
                        ? 'bg-[#027CFE] text-white shadow-xs'
                        : 'border border-[#E6E3DA] bg-white text-[#5A6270] hover:text-[#0A111D]'
                    }`}
                  >
                    {p.name}
                  </button>
                ))}
              </div>

              <p className="mt-4 text-sm leading-relaxed text-[#0A111D]">{preset.summary}</p>
              <div className="mt-3 rounded-xl bg-white px-3 py-2 font-mono text-[11px] text-[#5A6270] ring-1 ring-[#E6E3DA]">
                {preset.eq}
              </div>
            </div>
          </div>

          {/* Right column: 5 DSP modules */}
          <div className="grid gap-3.5 sm:grid-cols-2 lg:col-span-7">
            {DSP_MODULES.map((mod) => {
              const Icon = mod.icon
              return (
                <div
                  key={mod.name}
                  className="rounded-2xl border border-[#E6E3DA] bg-[#FAF9F5] p-5 transition hover:border-[#027CFE]/35 hover:bg-white"
                >
                  <div className="flex items-center justify-between gap-2">
                    <div className="flex h-8 w-8 items-center justify-center rounded-xl bg-[#E9F3FF] text-[#027CFE]">
                      <Icon className="h-4 w-4" />
                    </div>
                    <span className="rounded-full bg-white px-2.5 py-0.5 text-[11px] font-medium text-[#5A6270] ring-1 ring-[#E6E3DA]">
                      {mod.platform}
                    </span>
                  </div>
                  <h3 className="mt-3.5 text-sm font-semibold text-[#0A111D]">{mod.name}</h3>
                  <p className="mt-1.5 text-xs leading-relaxed text-[#5A6270]">{mod.description}</p>
                </div>
              )
            })}
          </div>
        </div>
      </div>
    </section>
  )
}
