import { ArchitectureFlow } from './components/ArchitectureFlow'
import { FeatureBento } from './components/FeatureBento'
import { Footer } from './components/Footer'
import { Hero } from './components/Hero'
import { InteractiveDemo } from './components/InteractiveDemo'
import { InstallSection } from './components/InstallSection'
import { Navbar } from './components/Navbar'
import { VoiceStudio } from './components/VoiceStudio'

export default function App() {
  return (
    <div className="min-h-screen bg-[#F8F7F2] text-[#0A111D]">
      <Navbar />
      <main>
        <Hero />
        <InteractiveDemo />
        <FeatureBento />
        <VoiceStudio />
        <ArchitectureFlow />
        <InstallSection />
      </main>
      <Footer />
    </div>
  )
}
