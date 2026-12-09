import { useState } from 'react'
import { Apple, Check, Copy, Download, ExternalLink, Info, Monitor, Terminal } from 'lucide-react'
import {
  MACOS_DOWNLOAD_URL,
  RELEASES_URL,
  REPO_URL,
  WINDOWS_DOWNLOAD_URL,
  detectPlatform,
  type Platform,
} from '../lib/constants'

const BUILD_SNIPPET = 'make pkg && open build/Muffle-Installer.pkg'

export function InstallSection() {
  const [tab, setTab] = useState<Platform>(() => detectPlatform())
  const [copied, setCopied] = useState(false)

  const handleCopy = async () => {
    try {
      await navigator.clipboard.writeText(BUILD_SNIPPET)
      setCopied(true)
      window.setTimeout(() => setCopied(false), 1800)
    } catch {
      // Clipboard API unavailable
    }
  }

  return (
    <section id="install" className="scroll-mt-20 border-t border-[#E6E3DA] bg-white py-16 sm:py-24">
      <div className="mx-auto max-w-4xl px-4 sm:px-6 lg:px-8">
        <div className="text-center">
          <span className="text-xs font-semibold tracking-wider text-[#027CFE] uppercase">
            Get Started in 60 Seconds
          </span>
          <h2 className="mt-2 text-3xl font-bold tracking-tight text-[#0A111D] sm:text-4xl">
            Download Muffle
          </h2>
          <p className="mx-auto mt-3 max-w-xl text-base text-[#5A6270]">
            Always linked to the latest GitHub Release. Free, open source, and 100% local.
          </p>

          {/* OS Tab Switcher */}
          <div className="mt-7 inline-flex rounded-2xl border border-[#E6E3DA] bg-[#F3F1EA] p-1">
            <button
              type="button"
              onClick={() => setTab('macos')}
              className={`inline-flex cursor-pointer items-center gap-2 rounded-xl px-5 py-2 text-sm font-semibold transition ${
                tab === 'macos'
                  ? 'bg-white text-[#0A111D] shadow-xs'
                  : 'text-[#5A6270] hover:text-[#0A111D]'
              }`}
            >
              <Apple className="h-4 w-4" />
              macOS (Apple Silicon)
            </button>
            <button
              type="button"
              onClick={() => setTab('windows')}
              className={`inline-flex cursor-pointer items-center gap-2 rounded-xl px-5 py-2 text-sm font-semibold transition ${
                tab === 'windows'
                  ? 'bg-white text-[#0A111D] shadow-xs'
                  : 'text-[#5A6270] hover:text-[#0A111D]'
              }`}
            >
              <Monitor className="h-4 w-4" />
              Windows 10 / 11 (x64)
            </button>
          </div>
        </div>

        <div className="mt-8 rounded-3xl border border-[#E6E3DA] bg-[#FAF9F5] p-6 sm:p-8">
          {tab === 'macos' ? (
            <div>
              <div className="flex flex-col items-start justify-between gap-4 border-b border-[#E6E3DA] pb-6 sm:flex-row sm:items-center">
                <div>
                  <h3 className="text-lg font-semibold text-[#0A111D]">
                    Muffle for macOS (Apple Silicon)
                  </h3>
                  <p className="mt-1 text-xs text-[#5A6270]">
                    Requires macOS 14.0+ · Includes <code className="font-mono text-[#0A111D]">Muffle.app</code> &amp; <code className="font-mono text-[#0A111D]">Muffle.driver</code>
                  </p>
                </div>
                <a
                  href={MACOS_DOWNLOAD_URL}
                  className="inline-flex items-center gap-2 rounded-2xl bg-[#027CFE] px-5 py-3 text-sm font-semibold text-white shadow-sm shadow-[#027CFE]/20 transition hover:bg-[#0069DB]"
                >
                  <Download className="h-4 w-4" />
                  Download Muffle-Installer.pkg
                </a>
              </div>

              <ol className="mt-6 space-y-3 text-sm text-[#0A111D]">
                <li className="flex gap-3">
                  <span className="flex h-6 w-6 shrink-0 items-center justify-center rounded-full bg-[#E9F3FF] text-xs font-bold text-[#027CFE]">
                    1
                  </span>
                  <span>
                    Download <strong>Muffle-Installer.pkg</strong> and <strong>Right-click → Open</strong> to launch the installer.
                  </span>
                </li>
                <li className="flex gap-3">
                  <span className="flex h-6 w-6 shrink-0 items-center justify-center rounded-full bg-[#E9F3FF] text-xs font-bold text-[#027CFE]">
                    2
                  </span>
                  <span>
                    Follow the prompts — it automatically installs <code className="rounded bg-white px-1.5 py-0.5 font-mono text-xs ring-1 ring-[#E6E3DA]">/Applications/Muffle.app</code> and <code className="rounded bg-white px-1.5 py-0.5 font-mono text-xs ring-1 ring-[#E6E3DA]">Muffle.driver</code>.
                  </span>
                </li>
                <li className="flex gap-3">
                  <span className="flex h-6 w-6 shrink-0 items-center justify-center rounded-full bg-[#E9F3FF] text-xs font-bold text-[#027CFE]">
                    3
                  </span>
                  <span>
                    Open <strong>Muffle</strong>, allow Microphone access, and pick <strong>Muffle Microphone</strong> (and optionally <strong>Muffle Speaker</strong>) in Zoom, Meet, Discord, Slack, or OBS.
                  </span>
                </li>
              </ol>

              {/* Gatekeeper tip */}
              <div className="mt-6 flex items-start gap-3 rounded-2xl border border-[#027CFE]/20 bg-[#E9F3FF]/60 p-4 text-xs leading-relaxed text-[#0A111D]">
                <Info className="mt-0.5 h-4 w-4 shrink-0 text-[#027CFE]" />
                <p>
                  <strong>macOS Gatekeeper note:</strong> If macOS shows an unverified developer warning, go to{' '}
                  <strong>System Settings → Privacy &amp; Security → Open Anyway</strong>.
                </p>
              </div>

              {/* Build from source snippet */}
              <div className="mt-6 flex flex-col justify-between gap-3 rounded-2xl border border-[#E6E3DA] bg-white p-4 sm:flex-row sm:items-center">
                <div className="flex items-center gap-2.5 overflow-x-auto">
                  <Terminal className="h-4 w-4 shrink-0 text-[#5A6270]" />
                  <span className="text-xs font-medium text-[#5A6270]">Build from source:</span>
                  <code className="font-mono text-xs text-[#0A111D]">{BUILD_SNIPPET}</code>
                </div>
                <button
                  type="button"
                  onClick={handleCopy}
                  className="inline-flex shrink-0 cursor-pointer items-center gap-1.5 self-end rounded-lg border border-[#E6E3DA] bg-[#FAF9F5] px-3 py-1.5 text-xs font-medium text-[#0A111D] transition hover:bg-[#EFECE3] sm:self-auto"
                >
                  {copied ? <Check className="h-3.5 w-3.5 text-[#027CFE]" /> : <Copy className="h-3.5 w-3.5" />}
                  {copied ? 'Copied' : 'Copy'}
                </button>
              </div>
            </div>
          ) : (
            <div>
              <div className="flex flex-col items-start justify-between gap-4 border-b border-[#E6E3DA] pb-6 sm:flex-row sm:items-center">
                <div>
                  <h3 className="text-lg font-semibold text-[#0A111D]">
                    Muffle for Windows (x64)
                  </h3>
                  <p className="mt-1 text-xs text-[#5A6270]">
                    Windows 10 / 11 · Pure-Rust WASAPI app with automatic VB-Cable detection
                  </p>
                </div>
                <a
                  href={WINDOWS_DOWNLOAD_URL}
                  className="inline-flex items-center gap-2 rounded-2xl bg-[#027CFE] px-5 py-3 text-sm font-semibold text-white shadow-sm shadow-[#027CFE]/20 transition hover:bg-[#0069DB]"
                >
                  <Download className="h-4 w-4" />
                  Download muffle-windows-x64.zip
                </a>
              </div>

              <ol className="mt-6 space-y-3 text-sm text-[#0A111D]">
                <li className="flex gap-3">
                  <span className="flex h-6 w-6 shrink-0 items-center justify-center rounded-full bg-[#E9F3FF] text-xs font-bold text-[#027CFE]">
                    1
                  </span>
                  <span>
                    Extract <strong>muffle-windows-x64.zip</strong> and install <strong>VB-Cable</strong> if you haven’t already.
                  </span>
                </li>
                <li className="flex gap-3">
                  <span className="flex h-6 w-6 shrink-0 items-center justify-center rounded-full bg-[#E9F3FF] text-xs font-bold text-[#027CFE]">
                    2
                  </span>
                  <span>
                    Run <code className="rounded bg-white px-1.5 py-0.5 font-mono text-xs ring-1 ring-[#E6E3DA]">muffle.exe</code> — it automatically detects VB-Cable and starts the shared DeepFilterNet3 + Voice Studio DSP engine.
                  </span>
                </li>
                <li className="flex gap-3">
                  <span className="flex h-6 w-6 shrink-0 items-center justify-center rounded-full bg-[#E9F3FF] text-xs font-bold text-[#027CFE]">
                    3
                  </span>
                  <span>
                    Select <strong>CABLE Output</strong> as your microphone in Zoom, Discord, Teams, or OBS.
                  </span>
                </li>
              </ol>

              <div className="mt-6">
                <a
                  href={`${REPO_URL}/blob/main/windows/README.md`}
                  target="_blank"
                  rel="noreferrer"
                  className="inline-flex items-center gap-1.5 text-xs font-semibold text-[#027CFE] hover:underline"
                >
                  Read full Windows &amp; VB-Cable setup guide
                  <ExternalLink className="h-3.5 w-3.5" />
                </a>
              </div>
            </div>
          )}
        </div>

        <div className="mt-5 text-center">
          <a
            href={RELEASES_URL}
            target="_blank"
            rel="noreferrer"
            className="inline-flex items-center gap-1.5 text-xs font-medium text-[#5A6270] transition hover:text-[#0A111D]"
          >
            View all releases &amp; changelogs on GitHub
            <ExternalLink className="h-3.5 w-3.5" />
          </a>
        </div>
      </div>
    </section>
  )
}
