import { useEffect, useRef, useState } from 'react'
import { Coffee, Fan, Keyboard, Play, Square, Volume2 } from 'lucide-react'

type ScenarioId = 'keyboard' | 'cafe' | 'fan'

interface Scenario {
  id: ScenarioId
  label: string
  description: string
  icon: typeof Keyboard
  noiseLevelDb: string
  snrGain: string
  cleanedBarPct: number
  rawBarPct: number
  noiseType: 'clicks' | 'chatter' | 'hum'
}

const SCENARIOS: Scenario[] = [
  {
    id: 'keyboard',
    label: 'Mechanical Keyboard',
    description: 'Sharp tactile keystrokes right next to your laptop or desk mic.',
    icon: Keyboard,
    noiseLevelDb: '-24.8 dB',
    snrGain: '+23 dB',
    rawBarPct: 84,
    cleanedBarPct: 36,
    noiseType: 'clicks',
  },
  {
    id: 'cafe',
    label: 'Café & Office Chatter',
    description: 'Ambient espresso machines and nearby voices suppressed with Focus Voice.',
    icon: Coffee,
    noiseLevelDb: '-21.4 dB',
    snrGain: '+20 dB',
    rawBarPct: 78,
    cleanedBarPct: 32,
    noiseType: 'chatter',
  },
  {
    id: 'fan',
    label: 'AC & Laptop Fan Hum',
    description: 'Continuous low-frequency broadband drone removed cleanly at 48 kHz.',
    icon: Fan,
    noiseLevelDb: '-28.1 dB',
    snrGain: '+26 dB',
    rawBarPct: 70,
    cleanedBarPct: 28,
    noiseType: 'hum',
  },
]

export function InteractiveDemo() {
  const [scenarioId, setScenarioId] = useState<ScenarioId>('keyboard')
  const [mode, setMode] = useState<'original' | 'muffled'>('muffled')
  const [playing, setPlaying] = useState(false)

  const audioCtxRef = useRef<AudioContext | null>(null)
  const noiseGainRef = useRef<GainNode | null>(null)
  const clickTimerRef = useRef<number | null>(null)

  const scenario = SCENARIOS.find((s) => s.id === scenarioId) ?? SCENARIOS[0]

  const stopAudio = () => {
    if (clickTimerRef.current !== null) {
      window.clearInterval(clickTimerRef.current)
      clickTimerRef.current = null
    }
    if (audioCtxRef.current) {
      audioCtxRef.current.close().catch(() => {})
      audioCtxRef.current = null
      noiseGainRef.current = null
    }
    setPlaying(false)
  }

  useEffect(() => {
    return () => stopAudio()
  }, [])

  // Smoothly ramp noise floor when toggling Original <-> Muffled while playing
  useEffect(() => {
    if (!playing || !audioCtxRef.current || !noiseGainRef.current) return
    const now = audioCtxRef.current.currentTime
    const target = mode === 'original' ? 0.16 : 0.004
    noiseGainRef.current.gain.cancelScheduledValues(now)
    noiseGainRef.current.gain.linearRampToValueAtTime(target, now + 0.15)
  }, [mode, playing])

  // Restart audio cleanly if scenario changes while playing
  useEffect(() => {
    if (playing) {
      stopAudio()
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [scenarioId])

  const togglePlay = () => {
    if (playing) {
      stopAudio()
      return
    }

    const AudioContextCtor = window.AudioContext || (window as unknown as { webkitAudioContext: typeof AudioContext }).webkitAudioContext
    if (!AudioContextCtor) return

    const ctx = new AudioContextCtor()
    audioCtxRef.current = ctx

    // Gentle warm vocal-range reference tone (soft chord pad so user hears voice preserved)
    const voiceOsc = ctx.createOscillator()
    const voiceGain = ctx.createGain()
    voiceOsc.type = 'sine'
    voiceOsc.frequency.value = 196
    voiceGain.gain.value = 0.03
    voiceOsc.connect(voiceGain)
    voiceGain.connect(ctx.destination)
    voiceOsc.start()

    // Synthesized noise buffer tailored to the selected scenario
    const bufferSize = ctx.sampleRate * 2
    const noiseBuffer = ctx.createBuffer(1, bufferSize, ctx.sampleRate)
    const data = noiseBuffer.getChannelData(0)
    let lastOut = 0
    for (let i = 0; i < bufferSize; i++) {
      const white = Math.random() * 2 - 1
      if (scenario.noiseType === 'hum') {
        lastOut = (lastOut + 0.04 * white) / 1.04
        data[i] = lastOut * 2.4
      } else {
        lastOut = (lastOut + 0.12 * white) / 1.12
        data[i] = lastOut * 1.4
      }
    }

    const noiseSrc = ctx.createBufferSource()
    noiseSrc.buffer = noiseBuffer
    noiseSrc.loop = true

    const filter = ctx.createBiquadFilter()
    if (scenario.noiseType === 'hum') {
      filter.type = 'lowpass'
      filter.frequency.value = 380
    } else if (scenario.noiseType === 'chatter') {
      filter.type = 'bandpass'
      filter.frequency.value = 950
      filter.Q.value = 0.8
    } else {
      filter.type = 'highpass'
      filter.frequency.value = 1400
    }

    const noiseGain = ctx.createGain()
    noiseGain.gain.value = mode === 'original' ? 0.16 : 0.004
    noiseGainRef.current = noiseGain

    noiseSrc.connect(filter)
    filter.connect(noiseGain)
    noiseGain.connect(ctx.destination)
    noiseSrc.start()

    if (scenario.noiseType === 'clicks') {
      clickTimerRef.current = window.setInterval(() => {
        if (!audioCtxRef.current || !noiseGainRef.current) return
        const clickOsc = audioCtxRef.current.createOscillator()
        const clickEnv = audioCtxRef.current.createGain()
        clickOsc.type = 'triangle'
        clickOsc.frequency.value = 2200 + Math.random() * 1400
        const now = audioCtxRef.current.currentTime
        clickEnv.gain.setValueAtTime(0.4, now)
        clickEnv.gain.exponentialRampToValueAtTime(0.001, now + 0.025)
        clickOsc.connect(clickEnv)
        clickEnv.connect(noiseGainRef.current)
        clickOsc.start(now)
        clickOsc.stop(now + 0.03)
      }, 220)
    }

    setPlaying(true)
  }

  return (
    <section className="py-14 sm:py-20">
      <div className="mx-auto max-w-5xl px-4 sm:px-6 lg:px-8">
        <div className="rounded-3xl border border-[#E6E3DA] bg-white p-6 shadow-sm sm:p-10">
          <div className="flex flex-col justify-between gap-4 sm:flex-row sm:items-end">
            <div>
              <span className="text-xs font-semibold tracking-wider text-[#027CFE] uppercase">
                Interactive A/B Preview
              </span>
              <h2 className="mt-1.5 text-2xl font-bold tracking-tight text-[#0A111D] sm:text-3xl">
                Toggle Original vs. Muffled
              </h2>
              <p className="mt-1.5 text-sm text-[#5A6270]">
                Pick a noise environment and flip the switch — just like Muffle’s built-in 5-second A/B recorder.
              </p>
            </div>

            {/* Original / Muffled Pill mirroring app UI */}
            <div className="inline-flex self-start rounded-xl border border-[#E6E3DA] bg-[#F3F1EA] p-1 sm:self-auto">
              <button
                type="button"
                onClick={() => setMode('original')}
                className={`cursor-pointer rounded-lg px-4 py-1.5 text-xs font-semibold transition ${
                  mode === 'original'
                    ? 'bg-[#0A111D] text-white shadow-xs'
                    : 'text-[#5A6270] hover:text-[#0A111D]'
                }`}
              >
                Original
              </button>
              <button
                type="button"
                onClick={() => setMode('muffled')}
                className={`cursor-pointer rounded-lg px-4 py-1.5 text-xs font-semibold transition ${
                  mode === 'muffled'
                    ? 'bg-[#027CFE] text-white shadow-xs'
                    : 'text-[#5A6270] hover:text-[#0A111D]'
                }`}
              >
                Muffled
              </button>
            </div>
          </div>

          {/* Scenario selector */}
          <div className="mt-6 grid gap-3 sm:grid-cols-3">
            {SCENARIOS.map((item) => {
              const Icon = item.icon
              const selected = item.id === scenarioId
              return (
                <button
                  key={item.id}
                  type="button"
                  onClick={() => setScenarioId(item.id)}
                  className={`cursor-pointer rounded-2xl border p-4 text-left transition ${
                    selected
                      ? 'border-[#027CFE] bg-[#E9F3FF]/60 ring-1 ring-[#027CFE]/30'
                      : 'border-[#E6E3DA] bg-[#FAF9F5] hover:border-[#CFCBC0]'
                  }`}
                >
                  <div className="flex items-center gap-2">
                    <Icon className={`h-4 w-4 ${selected ? 'text-[#027CFE]' : 'text-[#5A6270]'}`} />
                    <span className="text-sm font-semibold text-[#0A111D]">{item.label}</span>
                  </div>
                  <p className="mt-1.5 text-xs leading-relaxed text-[#5A6270]">{item.description}</p>
                </button>
              )
            })}
          </div>

          {/* Simulated Muffle Live Meters */}
          <div className="mt-6 rounded-2xl border border-[#E6E3DA] bg-[#FAF9F5] p-5">
            <div className="flex flex-wrap items-center justify-between gap-4">
              <button
                type="button"
                onClick={togglePlay}
                className="inline-flex cursor-pointer items-center gap-2 rounded-xl border border-[#E6E3DA] bg-white px-4 py-2 text-xs font-semibold text-[#0A111D] shadow-2xs transition hover:border-[#027CFE]/40"
              >
                {playing ? (
                  <>
                    <Square className="h-3.5 w-3.5 fill-current text-[#027CFE]" />
                    Stop Audio Simulation
                  </>
                ) : (
                  <>
                    <Play className="h-3.5 w-3.5 fill-current text-[#027CFE]" />
                    Play Noise Floor Demo
                  </>
                )}
              </button>

              <div className="flex items-center gap-4 font-mono text-xs text-[#5A6270]">
                <span className="inline-flex items-center gap-1.5">
                  <Volume2 className="h-3.5 w-3.5 text-[#027CFE]" />
                  Noise: <strong className="text-[#0A111D]">{mode === 'muffled' ? scenario.noiseLevelDb : '0.0 dB'}</strong>
                </span>
                <span>
                  SNR: <strong className="text-[#0A111D]">{mode === 'muffled' ? scenario.snrGain : '+0 dB'}</strong>
                </span>
                <span>
                  DSP: <strong className="text-[#0A111D]">0.6 ms</strong>
                </span>
              </div>
            </div>

            <div className="mt-5 space-y-3">
              <div className="flex items-center gap-3">
                <span className="w-16 text-xs font-medium text-[#5A6270]">Mic In</span>
                <div className="h-2.5 flex-1 overflow-hidden rounded-full bg-[#E6E3DA]">
                  <div
                    className="h-full rounded-full bg-[#9D9B93] transition-all duration-300"
                    style={{ width: `${scenario.rawBarPct}%` }}
                  />
                </div>
              </div>
              <div className="flex items-center gap-3">
                <span className="w-16 text-xs font-medium text-[#0A111D]">Cleaned</span>
                <div className="h-2.5 flex-1 overflow-hidden rounded-full bg-[#E6E3DA]">
                  <div
                    className="h-full rounded-full bg-[#027CFE] transition-all duration-300"
                    style={{
                      width: `${mode === 'muffled' ? scenario.cleanedBarPct : scenario.rawBarPct}%`,
                    }}
                  />
                </div>
              </div>
            </div>
          </div>
        </div>
      </div>
    </section>
  )
}
