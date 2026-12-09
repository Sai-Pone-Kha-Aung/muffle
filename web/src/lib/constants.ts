export const REPO_URL = 'https://github.com/Sai-Pone-Kha-Aung/muffle'
export const RELEASES_URL = `${REPO_URL}/releases`
export const MACOS_DOWNLOAD_URL = `${REPO_URL}/releases/latest/download/Muffle-Installer.pkg`
export const WINDOWS_DOWNLOAD_URL = `${REPO_URL}/releases/latest/download/muffle-windows-x64.zip`

export type Platform = 'macos' | 'windows'

export function detectPlatform(): Platform {
  if (typeof navigator === 'undefined') return 'macos'
  const ua = navigator.userAgent.toLowerCase()
  if (ua.includes('win')) return 'windows'
  return 'macos'
}

export const COMPATIBLE_APPS = [
  'Zoom',
  'Google Meet',
  'Discord',
  'Slack',
  'Microsoft Teams',
  'OBS Studio',
  'AirPods & Bluetooth',
  'USB / XLR Interfaces',
]

export const VOICE_PRESETS = [
  {
    id: 'natural',
    name: 'Natural',
    appMatch: 'OBS Studio',
    summary: 'Transparent 80 Hz high-pass filter that preserves your mic’s natural timbre without coloration.',
    eq: '80 Hz HPF · Flat midrange · Gentle de-esser',
  },
  {
    id: 'balanced',
    name: 'Balanced',
    appMatch: 'Zoom · Slack · Teams',
    summary: 'Studio mud-cut with subtle vocal presence and dynamic 6.5 kHz split-band de-essing for all-day calls.',
    eq: 'Mud-cut EQ · Warm presence · 6.5 kHz de-esser',
  },
  {
    id: 'crisp',
    name: 'Crisp',
    appMatch: 'Discord · Voice Chat',
    summary: 'Broadcast-forward clarity that cuts through dense game audio or noisy environments effortlessly.',
    eq: 'Presence lift · Tight low end · Crisp transients',
  },
] as const
