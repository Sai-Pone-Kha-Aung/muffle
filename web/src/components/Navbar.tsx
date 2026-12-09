import { Download, Github } from 'lucide-react'
import { REPO_URL } from '../lib/constants'

export function Navbar() {
  return (
    <header className="sticky top-0 z-50 border-b border-[#E6E3DA]/80 bg-[#F8F7F2]/85 backdrop-blur-md">
      <div className="mx-auto flex h-16 max-w-6xl items-center justify-between px-4 sm:px-6 lg:px-8">
        <a href="#" className="flex items-center gap-2 focus:outline-none" aria-label="Muffle home">
          <img src="/logo.svg" alt="Muffle" className="h-7 w-auto" />
        </a>

        <nav className="hidden items-center gap-7 text-sm font-medium text-[#5A6270] md:flex">
          <a href="#features" className="transition-colors hover:text-[#0A111D]">
            Features
          </a>
          <a href="#voice-studio" className="transition-colors hover:text-[#0A111D]">
            Voice Studio
          </a>
          <a href="#how-it-works" className="transition-colors hover:text-[#0A111D]">
            How It Works
          </a>
          <a href="#install" className="transition-colors hover:text-[#0A111D]">
            Install
          </a>
        </nav>

        <div className="flex items-center gap-2.5">
          <a
            href={REPO_URL}
            target="_blank"
            rel="noreferrer"
            className="inline-flex items-center gap-1.5 rounded-full border border-[#E6E3DA] bg-white px-3.5 py-1.5 text-sm font-medium text-[#0A111D] shadow-2xs transition hover:border-[#CFCBC0] hover:bg-[#FAF9F5]"
          >
            <Github className="h-4 w-4" />
            <span className="hidden sm:inline">GitHub</span>
          </a>
          <a
            href="#install"
            className="inline-flex items-center gap-1.5 rounded-full bg-[#027CFE] px-4 py-1.5 text-sm font-medium text-white shadow-sm shadow-[#027CFE]/20 transition hover:bg-[#0069DB]"
          >
            <Download className="h-4 w-4" />
            <span>Download</span>
          </a>
        </div>
      </div>
    </header>
  )
}
