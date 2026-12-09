import { useState } from 'react'
import { Apple, Check, Download, Mic, Monitor, ShieldCheck, Volume2, Zap } from 'lucide-react'
import {
  COMPATIBLE_APPS,
  MACOS_DOWNLOAD_URL,
  WINDOWS_DOWNLOAD_URL,
  detectPlatform,
  type Platform,
} from '../lib/constants'

export function Hero() {
  const [platform] = useState<Platform>(() => detectPlatform())
  const [activeTab, setActiveTab] = useState<'mic' | 'speaker'>('mic')

  const isMac = platform === 'macos'
  const primaryUrl = isMac ? MACOS_DOWNLOAD_URL : WINDOWS_DOWNLOAD_URL
  const secondaryUrl = isMac ? WINDOWS_DOWNLOAD_URL : MACOS_DOWNLOAD_URL

  return (
    <section className="relative overflow-hidden pt-14 pb-20 sm:pt-20 sm:pb-28">
      {/* Subtle radial glow */}
      <div
        aria-hidden="true"
        className="pointer-events-none absolute -top-24 left-1/2 h-[420px] w-[780px] -translate-x-1/2 rounded-full bg-[#027CFE]/[0.07] blur-3xl"
      />

      <div className="relative mx-auto max-w-6xl px-4 sm:px-6 lg:px-8">
        <div className="grid items-center gap-12 lg:grid-cols-12 lg:gap-10">
          {/* Left copy column */}
          <div className="lg:col-span-7">
            <div className="inline-flex items-center gap-2 rounded-full border border-[#027CFE]/20 bg-[#E9F3FF]/80 px-3.5 py-1 text-xs font-medium text-[#027CFE]">
              <span className="h-1.5 w-1.5 rounded-full bg-[#027CFE]" />
              100% Local AI · DeepFilterNet3 (48 kHz) · Zero Cloud
            </div>

            <h1 className="mt-6 text-4xl font-bold tracking-tight text-[#0A111D] sm:text-5xl lg:text-[3.5rem] lg:leading-[1.08]">
              Crystal-clear calls.
              <br />
              <span className="text-[#027CFE]">Zero cloud.</span>
            </h1>

            <p className="mt-5 max-w-xl text-base leading-relaxed text-[#5A6270] sm:text-lg">
              Muffle removes background noise from both your <strong className="font-semibold text-[#0A111D]">microphone</strong> and{' '}
              <strong className="font-semibold text-[#0A111D]">incoming call audio</strong> in real time. Built in Rust with a native macOS virtual driver and Windows app — your voice never leaves your machine.
            </p>

            {/* Primary & Secondary CTAs */}
            <div className="mt-8 flex flex-wrap items-center gap-3">
              <a
                href={primaryUrl}
                className="inline-flex items-center gap-2.5 rounded-2xl bg-[#027CFE] px-6 py-3.5 text-sm font-semibold text-white shadow-md shadow-[#027CFE]/20 transition hover:bg-[#0069DB] active:scale-[0.99]"
              >
                {isMac ? <Apple className="h-4.5 w-4.5" /> : <Monitor className="h-4.5 w-4.5" />}
                <span>{isMac ? 'Download for macOS' : 'Download for Windows'}</span>
                <Download className="h-4 w-4 opacity-80" />
              </a>

              <a
                href={secondaryUrl}
                className="inline-flex items-center gap-2 rounded-2xl border border-[#E6E3DA] bg-white px-5 py-3.5 text-sm font-semibold text-[#0A111D] shadow-2xs transition hover:border-[#CFCBC0] hover:bg-[#FAF9F5]"
              >
                {isMac ? <Monitor className="h-4 w-4 text-[#5A6270]" /> : <Apple className="h-4 w-4 text-[#5A6270]" />}
                <span>{isMac ? 'Also for Windows (x64)' : 'Also for macOS (Apple Silicon)'}</span>
              </a>
            </div>

            <p className="mt-3 text-xs text-[#5A6270]">
              Free &amp; open source · macOS 14.0+ (Apple Silicon) &amp; Windows 10/11 (x64)
            </p>

            {/* Quick performance stats */}
            <div className="mt-9 grid max-w-lg grid-cols-3 gap-3">
              <div className="rounded-2xl border border-[#E6E3DA] bg-white/90 p-3.5 shadow-2xs">
                <div className="flex items-center gap-1.5 text-xs font-medium text-[#5A6270]">
                  <Zap className="h-3.5 w-3.5 text-[#027CFE]" />
                  Latency
                </div>
                <div className="mt-1 font-mono text-lg font-semibold text-[#0A111D]">~0.6 ms</div>
                <div className="text-[11px] text-[#5A6270]">per 10 ms frame</div>
              </div>

              <div className="rounded-2xl border border-[#E6E3DA] bg-white/90 p-3.5 shadow-2xs">
                <div className="flex items-center gap-1.5 text-xs font-medium text-[#5A6270]">
                  <ShieldCheck className="h-3.5 w-3.5 text-[#027CFE]" />
                  Privacy
                </div>
                <div className="mt-1 font-mono text-lg font-semibold text-[#0A111D]">100%</div>
                <div className="text-[11px] text-[#5A6270]">on-device Rust DSP</div>
              </div>

              <div className="rounded-2xl border border-[#E6E3DA] bg-white/90 p-3.5 shadow-2xs">
                <div className="flex items-center gap-1.5 text-xs font-medium text-[#5A6270]">
                  <Check className="h-3.5 w-3.5 text-[#027CFE]" />
                  Idle CPU
                </div>
                <div className="mt-1 font-mono text-lg font-semibold text-[#0A111D]">~0%</div>
                <div className="text-[11px] text-[#5A6270]">Auto-Wake &amp; Sleep</div>
              </div>
            </div>
          </div>

          {/* Right interactive screenshot showcase */}
          <div className="flex flex-col items-center lg:col-span-5">
            {/* Segmented control matching the real Muffle app */}
            <div className="mb-4 inline-flex rounded-xl border border-[#E6E3DA] bg-[#EFECE3] p-1 shadow-inner">
              <button
                type="button"
                onClick={() => setActiveTab('mic')}
                className={`inline-flex cursor-pointer items-center gap-1.5 rounded-lg px-4 py-1.5 text-xs font-semibold transition ${
                  activeTab === 'mic'
                    ? 'bg-[#027CFE] text-white shadow-xs'
                    : 'text-[#5A6270] hover:text-[#0A111D]'
                }`}
              >
                <Mic className="h-3.5 w-3.5" />
                Microphone Tab
              </button>
              <button
                type="button"
                onClick={() => setActiveTab('speaker')}
                className={`inline-flex cursor-pointer items-center gap-1.5 rounded-lg px-4 py-1.5 text-xs font-semibold transition ${
                  activeTab === 'speaker'
                    ? 'bg-[#027CFE] text-white shadow-xs'
                    : 'text-[#5A6270] hover:text-[#0A111D]'
                }`}
              >
                <Volume2 className="h-3.5 w-3.5" />
                Speaker Tab
              </button>
            </div>

            <div className="relative w-full max-w-[340px]">
              <div className="overflow-hidden rounded-[28px] border border-[#E6E3DA] bg-[#FAF9F5] p-1.5 shadow-2xl shadow-[#0A111D]/10">
                <img
                  src={
                    activeTab === 'mic'
                      ? '/screenshots/muffle-microphone.png'
                      : '/screenshots/muffle-speaker.png'
                  }
                  alt={
                    activeTab === 'mic'
                      ? 'Muffle Microphone Tab — Real-time AI noise removal and Voice Studio DSP'
                      : 'Muffle Speaker Tab — Clean incoming call audio from other callers'
                  }
                  className="w-full rounded-[22px] object-contain"
                />
              </div>

              <p className="mt-3 text-center text-xs text-[#5A6270]">
                {activeTab === 'mic'
                  ? 'Real-time AI noise removal, Voice Studio DSP, and 5s A/B tester'
                  : 'Clean noisy callers in real time — works with any call app'}
              </p>
            </div>
          </div>
        </div>

        {/* Works With Strip */}
        <div className="mt-16 border-t border-[#E6E3DA] pt-8">
          <p className="text-center text-xs font-medium tracking-wider text-[#5A6270] uppercase">
            Works system-wide with every app and mic you already use
          </p>
          <div className="mt-4 flex flex-wrap items-center justify-center gap-2.5">
            {COMPATIBLE_APPS.map((app) => (
              <span
                key={app}
                className="rounded-full border border-[#E6E3DA] bg-white px-3.5 py-1.5 text-xs font-medium text-[#0A111D] shadow-2xs"
              >
                {app}
              </span>
            ))}
          </div>
        </div>
      </div>
    </section>
  )
}
