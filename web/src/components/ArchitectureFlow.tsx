import { ArrowRight, Cpu, Headphones, Mic, Radio, Volume2 } from 'lucide-react'

const OUTGOING_STEPS = [
  { label: 'Physical Mic', sub: 'Built-in · USB-C · Bluetooth', icon: Mic },
  { label: 'Muffle.app', sub: 'DeepFilterNet3 + Voice Studio', icon: Cpu, highlight: true },
  { label: 'Muffle.driver', sub: 'Virtual Muffle Microphone', icon: Radio },
  { label: 'Your Call App', sub: 'Zoom · Meet · Discord · OBS', icon: Volume2 },
]

const INCOMING_STEPS = [
  { label: 'Incoming Call', sub: 'Zoom · Meet · Discord', icon: Volume2 },
  { label: 'Muffle.driver', sub: 'Virtual Muffle Speaker', icon: Radio },
  { label: 'Muffle.app', sub: '48 kHz AI Noise Removal', icon: Cpu, highlight: true },
  { label: 'Headphones', sub: 'Clean caller audio', icon: Headphones },
]

function SignalRow({
  title,
  badge,
  steps,
}: {
  title: string
  badge: string
  steps: typeof OUTGOING_STEPS
}) {
  return (
    <div className="rounded-3xl border border-[#E6E3DA] bg-white p-6 shadow-2xs">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <h3 className="text-base font-semibold text-[#0A111D]">{title}</h3>
        <span className="rounded-full bg-[#E9F3FF] px-3 py-0.5 font-mono text-[11px] font-medium text-[#027CFE]">
          {badge}
        </span>
      </div>

      <div className="mt-5 grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
        {steps.map((step, index) => {
          const Icon = step.icon
          return (
            <div key={step.label} className="relative flex items-center gap-3">
              <div
                className={`flex w-full items-center gap-3 rounded-2xl border p-3.5 ${
                  step.highlight
                    ? 'border-[#027CFE]/40 bg-[#E9F3FF]/65'
                    : 'border-[#E6E3DA] bg-[#FAF9F5]'
                }`}
              >
                <div
                  className={`flex h-9 w-9 shrink-0 items-center justify-center rounded-xl ${
                    step.highlight
                      ? 'bg-[#027CFE] text-white'
                      : 'bg-white text-[#0A111D] ring-1 ring-[#E6E3DA]'
                  }`}
                >
                  <Icon className="h-4 w-4" />
                </div>
                <div className="min-w-0">
                  <div className="truncate text-xs font-semibold text-[#0A111D]">{step.label}</div>
                  <div className="truncate text-[11px] text-[#5A6270]">{step.sub}</div>
                </div>
              </div>
              {index < steps.length - 1 && (
                <ArrowRight className="hidden h-4 w-4 shrink-0 text-[#9D9B93] lg:block" />
              )}
            </div>
          )
        })}
      </div>
    </div>
  )
}

export function ArchitectureFlow() {
  return (
    <section id="how-it-works" className="scroll-mt-20 py-16 sm:py-24">
      <div className="mx-auto max-w-6xl px-4 sm:px-6 lg:px-8">
        <div className="max-w-2xl">
          <span className="text-xs font-semibold tracking-wider text-[#027CFE] uppercase">
            Architecture
          </span>
          <h2 className="mt-2 text-3xl font-bold tracking-tight text-[#0A111D] sm:text-4xl">
            Low-latency shared memory. Zero cloud hops.
          </h2>
          <p className="mt-3 text-base text-[#5A6270]">
            Audio flows between your hardware, Muffle’s Rust DSP engine, and our native virtual audio driver over a lock-free shared memory ring buffer.
          </p>
        </div>

        <div className="mt-10 space-y-4">
          <SignalRow
            title="Outgoing Voice (Microphone)"
            badge="SHM Mic Ring · 48 kHz"
            steps={OUTGOING_STEPS}
          />
          <SignalRow
            title="Incoming Call Audio (Speaker)"
            badge="SHM Speaker Ring · 48 kHz"
            steps={INCOMING_STEPS}
          />
        </div>
      </div>
    </section>
  )
}
