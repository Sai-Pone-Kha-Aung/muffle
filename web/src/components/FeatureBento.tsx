import {
  Bluetooth,
  Cpu,
  Headphones,
  Keyboard,
  Laptop,
  Layers,
  Mic,
  Sliders,
} from 'lucide-react'

const FEATURES = [
  {
    icon: Mic,
    title: 'Bidirectional Mic & Speaker AI',
    description:
      'Clean your own outgoing microphone AND strip background noise from noisy coworkers on incoming calls — both powered by 48 kHz DeepFilterNet3.',
    badge: 'macOS & Windows',
    span: 'md:col-span-2',
  },
  {
    icon: Layers,
    title: 'Native macOS Virtual Driver',
    description:
      'Ships with Muffle.driver (CoreAudio HAL). Zero BlackHole or third-party virtual cables — Muffle Microphone and Muffle Speaker appear natively in every app.',
    badge: 'Zero 3rd-Party Cables',
    span: 'md:col-span-1',
  },
  {
    icon: Cpu,
    title: '~0.6 ms Rust Engine + Auto-Sleep',
    description:
      'Runs locally via Rust tract at ~0.6 ms per 10 ms frame on Apple Silicon. Automatically sleeps at ~0% CPU when idle and wakes the moment a call starts.',
    badge: '100% On-Device',
    span: 'md:col-span-1',
  },
  {
    icon: Bluetooth,
    title: 'Protect Bluetooth Audio & Pro Mics',
    description:
      'Keeps AirPods and Bluetooth headphones in crisp stereo A2DP by preferring USB or built-in mics in Automatic mode. Supports 16/24 kHz HFP (DJI Mic 2, AirPods) and per-channel XLR/USB routing with -12 to +24 dB gain.',
    badge: 'AirPods · DJI Mic 2 · XLR',
    span: 'md:col-span-2',
  },
  {
    icon: Keyboard,
    title: 'Global Shortcuts & Push-to-Talk',
    description:
      'Bind customizable hotkeys for Denoise, Quick Mute, Start/Stop, and press-and-hold Push-to-Talk with a clear muted menu bar indicator.',
    badge: 'Workflow',
    span: 'md:col-span-1',
  },
  {
    icon: Sliders,
    title: 'Auto-Switch by App',
    description:
      'Automatically switches voice presets per app: Natural for OBS Studio, Balanced for Zoom/Slack/Teams, and Crisp for Discord.',
    badge: 'Smart UX',
    span: 'md:col-span-1',
  },
  {
    icon: Laptop,
    title: 'Windows WASAPI App Included',
    description:
      'Standalone pure-Rust Windows 10/11 app sharing the exact same DeepFilterNet3 + Voice Studio DSP engine with automatic VB-Cable detection.',
    badge: 'Windows x64',
    span: 'md:col-span-1',
  },
]

export function FeatureBento() {
  return (
    <section id="features" className="scroll-mt-20 py-16 sm:py-24">
      <div className="mx-auto max-w-6xl px-4 sm:px-6 lg:px-8">
        <div className="max-w-2xl">
          <span className="text-xs font-semibold tracking-wider text-[#027CFE] uppercase">
            Built for Real Calls
          </span>
          <h2 className="mt-2 text-3xl font-bold tracking-tight text-[#0A111D] sm:text-4xl">
            Everything you need to sound studio-clean, without subscriptions.
          </h2>
          <p className="mt-3 text-base text-[#5A6270]">
            Designed to feel native on macOS and fast on Windows — no account, no telemetry, no monthly fee.
          </p>
        </div>

        <div className="mt-10 grid gap-4 md:grid-cols-3">
          {FEATURES.map((feature) => {
            const Icon = feature.icon
            return (
              <div
                key={feature.title}
                className={`group flex flex-col justify-between rounded-3xl border border-[#E6E3DA] bg-white p-6 shadow-2xs transition hover:border-[#027CFE]/35 hover:shadow-md ${feature.span}`}
              >
                <div>
                  <div className="flex items-center justify-between gap-2">
                    <div className="flex h-10 w-10 items-center justify-center rounded-2xl bg-[#E9F3FF] text-[#027CFE]">
                      <Icon className="h-5 w-5" />
                    </div>
                    <span className="rounded-full bg-[#F3F1EA] px-2.5 py-1 text-[11px] font-medium text-[#5A6270]">
                      {feature.badge}
                    </span>
                  </div>
                  <h3 className="mt-5 text-lg font-semibold text-[#0A111D]">{feature.title}</h3>
                  <p className="mt-2 text-sm leading-relaxed text-[#5A6270]">
                    {feature.description}
                  </p>
                </div>
              </div>
            )
          })}
        </div>

        {/* Built-in Testing Callout */}
        <div className="mt-4 flex flex-col items-start justify-between gap-4 rounded-3xl border border-[#027CFE]/20 bg-[#E9F3FF]/65 p-6 sm:flex-row sm:items-center">
          <div className="flex items-start gap-3.5">
            <div className="flex h-10 w-10 shrink-0 items-center justify-center rounded-2xl bg-[#027CFE] text-white">
              <Headphones className="h-5 w-5" />
            </div>
            <div>
              <h3 className="text-base font-semibold text-[#0A111D]">
                Test Mic &amp; 5-Second A/B Recorder Built Right In
              </h3>
              <p className="mt-0.5 text-sm text-[#5A6270]">
                Monitor your cleaned mic live in headphones or record a 5-second clip and toggle Original ↔ Muffled before joining a call.
              </p>
            </div>
          </div>
          <a
            href="#install"
            className="shrink-0 rounded-full bg-white px-4 py-2 text-xs font-semibold text-[#027CFE] shadow-2xs ring-1 ring-[#027CFE]/20 transition hover:bg-[#FAF9F5]"
          >
            Try it locally →
          </a>
        </div>
      </div>
    </section>
  )
}
