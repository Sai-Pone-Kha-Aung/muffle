import { Github } from 'lucide-react'
import { RELEASES_URL, REPO_URL } from '../lib/constants'

export function Footer() {
  return (
    <footer className="border-t border-[#E6E3DA] bg-[#F8F7F2] py-12">
      <div className="mx-auto flex max-w-6xl flex-col items-start justify-between gap-6 px-4 sm:flex-row sm:items-center sm:px-6 lg:px-8">
        <div>
          <img src="/logo.svg" alt="Muffle" className="h-6 w-auto" />
          <p className="mt-2 text-xs text-[#5A6270]">
            Real-time, 100% local AI noise cancellation powered by DeepFilterNet3 (48 kHz) in Rust.
          </p>
        </div>

        <div className="flex flex-wrap items-center gap-5 text-xs font-medium text-[#5A6270]">
          <a href="#features" className="transition hover:text-[#0A111D]">
            Features
          </a>
          <a href="#voice-studio" className="transition hover:text-[#0A111D]">
            Voice Studio
          </a>
          <a href="#install" className="transition hover:text-[#0A111D]">
            Download
          </a>
          <a
            href={RELEASES_URL}
            target="_blank"
            rel="noreferrer"
            className="transition hover:text-[#0A111D]"
          >
            Releases
          </a>
          <a
            href={REPO_URL}
            target="_blank"
            rel="noreferrer"
            className="inline-flex items-center gap-1.5 text-[#0A111D] transition hover:text-[#027CFE]"
          >
            <Github className="h-4 w-4" />
            GitHub
          </a>
        </div>
      </div>
    </footer>
  )
}
