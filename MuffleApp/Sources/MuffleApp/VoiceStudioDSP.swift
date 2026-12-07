import Accelerate
import Foundation

/// Lightweight 2nd-order Direct Form II Transposed biquad filter (zero allocations).
struct BiquadFilter {
    private var b0: Float = 1
    private var b1: Float = 0
    private var b2: Float = 0
    private var a1: Float = 0
    private var a2: Float = 0
    private var z1: Float = 0
    private var z2: Float = 0

    mutating func reset() {
        z1 = 0
        z2 = 0
    }

    mutating func configureHighPass(sampleRate: Double, freq: Double, q: Double = 0.70710678) {
        let w0 = 2.0 * Double.pi * freq / sampleRate
        let cosW = cos(w0)
        let alpha = sin(w0) / (2.0 * q)
        let a0 = 1.0 + alpha
        b0 = Float(((1.0 + cosW) / 2.0) / a0)
        b1 = Float((-(1.0 + cosW)) / a0)
        b2 = Float(((1.0 + cosW) / 2.0) / a0)
        a1 = Float((-2.0 * cosW) / a0)
        a2 = Float((1.0 - alpha) / a0)
    }

    mutating func configurePeakingEQ(sampleRate: Double, freq: Double, q: Double, gainDB: Double) {
        let a = pow(10.0, gainDB / 40.0)
        let w0 = 2.0 * Double.pi * freq / sampleRate
        let cosW = cos(w0)
        let alpha = sin(w0) / (2.0 * q)
        let a0 = 1.0 + alpha / a
        b0 = Float((1.0 + alpha * a) / a0)
        b1 = Float((-2.0 * cosW) / a0)
        b2 = Float((1.0 - alpha * a) / a0)
        a1 = Float((-2.0 * cosW) / a0)
        a2 = Float((1.0 - alpha / a) / a0)
    }

    mutating func configureBandPass(sampleRate: Double, freq: Double, q: Double) {
        let w0 = 2.0 * Double.pi * freq / sampleRate
        let cosW = cos(w0)
        let alpha = sin(w0) / (2.0 * q)
        let a0 = 1.0 + alpha
        b0 = Float(alpha / a0)
        b1 = 0
        b2 = Float(-alpha / a0)
        a1 = Float((-2.0 * cosW) / a0)
        a2 = Float((1.0 - alpha) / a0)
    }

    @inline(__always)
    mutating func processSample(_ x: Float) -> Float {
        let y = b0 * x + z1
        z1 = b1 * x - a1 * y + z2
        z2 = b2 * x - a2 * y
        return y
    }

    mutating func processInPlace(_ frame: inout [Float]) {
        for i in 0..<frame.count {
            frame[i] = processSample(frame[i])
        }
    }
}

/// Pre-AI 80 Hz Butterworth high-pass filter: strips desk bumps, plosives, and AC rumble
/// before DeepFilterNet3 processes the frame.
final class HighPassFilter80Hz {
    private var filter = BiquadFilter()

    init(sampleRate: Double = 48_000.0) {
        filter.configureHighPass(sampleRate: sampleRate, freq: 80.0, q: 0.70710678)
    }

    func reset() {
        filter.reset()
    }

    func process(_ frame: inout [Float]) {
        filter.processInPlace(&frame)
    }
}

/// Broadcast voice conditioning (subtle room-mud cut, vocal presence polish, and split-band
/// dynamic 6.5 kHz de-esser) tuned to the active Voice Profile:
/// - 0 (Natural): transparent bypass (only the pre-AI 80 Hz HPF runs)
/// - 1 (Balanced): gentle -1.5 dB mud cut @ 280 Hz, +1.0 dB presence @ 3.5 kHz, up to -5 dB de-esser
/// - 2 (Crisp): -2.5 dB mud cut @ 280 Hz, +2.0 dB presence @ 3.5 kHz, up to -7 dB de-esser
final class StudioVoiceConditioner {
    private let sampleRate: Double
    private var currentMode: Int = -1

    private var mudCut = BiquadFilter()
    private var presence = BiquadFilter()
    private var sibilanceBand = BiquadFilter()
    private var sibScratch = [Float](repeating: 0, count: 480)
    private var deEssGain: Float = 1.0

    init(sampleRate: Double = 48_000.0) {
        self.sampleRate = sampleRate
        sibilanceBand.configureBandPass(sampleRate: sampleRate, freq: 6500.0, q: 1.4)
        configure(mode: 1)
    }

    func reset() {
        mudCut.reset()
        presence.reset()
        sibilanceBand.reset()
        deEssGain = 1.0
    }

    private func configure(mode: Int) {
        guard mode != currentMode else { return }
        currentMode = mode
        switch mode {
        case 2: // Crisp
            mudCut.configurePeakingEQ(sampleRate: sampleRate, freq: 280.0, q: 1.2, gainDB: -2.5)
            presence.configurePeakingEQ(sampleRate: sampleRate, freq: 3500.0, q: 1.0, gainDB: 2.0)
        default: // Balanced (mode 1)
            mudCut.configurePeakingEQ(sampleRate: sampleRate, freq: 280.0, q: 1.2, gainDB: -1.5)
            presence.configurePeakingEQ(sampleRate: sampleRate, freq: 3500.0, q: 1.0, gainDB: 1.0)
        }
    }

    func process(_ frame: inout [Float], mode: Int) {
        guard mode > 0 else {
            deEssGain = 1.0
            return
        }
        configure(mode: mode)

        // 1. Subtle broadcast EQ (mud cut + presence)
        mudCut.processInPlace(&frame)
        presence.processInPlace(&frame)

        // 2. Dynamic split-band de-esser (attenuates only 5-9 kHz when sibilance spikes)
        let n = frame.count
        guard n > 0 else { return }

        let maxCutLinear: Float = (mode == 2) ? 0.4467 : 0.5623 // -7 dB Crisp / -5 dB Balanced
        let ratioThreshold: Float = (mode == 2) ? 0.24 : 0.28

        if sibScratch.count < n {
            sibScratch = [Float](repeating: 0, count: n)
        }

        // Measure broadband RMS vs. sibilance-band RMS
        var totalSq: Float = 0
        var sibSq: Float = 0
        for i in 0..<n {
            let s = frame[i]
            totalSq += s * s
            let sb = sibilanceBand.processSample(s)
            sibScratch[i] = sb
            sibSq += sb * sb
        }

        let totalRMS = sqrtf(totalSq / Float(n))
        let sibRMS = sqrtf(sibSq / Float(n))

        let targetDeEss: Float
        if totalRMS > 0.008 && sibRMS / (totalRMS + 1e-6) > ratioThreshold {
            let excess = (sibRMS / (totalRMS + 1e-6) - ratioThreshold) / 0.35
            let reduction = min(1.0, max(0.0, excess))
            targetDeEss = 1.0 - reduction * (1.0 - maxCutLinear)
        } else {
            targetDeEss = 1.0
        }

        let coeff: Float = targetDeEss < deEssGain ? 0.65 : 0.22 // fast ~10 ms attack, smooth ~45 ms release
        let nextGain = deEssGain + coeff * (targetDeEss - deEssGain)

        if abs(deEssGain - 1.0) > 1e-3 || abs(nextGain - 1.0) > 1e-3 {
            let invN = 1.0 / Float(n)
            let delta = nextGain - deEssGain
            for i in 0..<n {
                let g = deEssGain + (Float(i) * invN) * delta
                // Subtract only the attenuated portion of the sibilance band
                frame[i] -= sibScratch[i] * (1.0 - g)
            }
        }
        deEssGain = nextGain
    }
}

/// Adaptive Proximity Voice Gate ("Focus Voice"):
/// Tracks the primary close-mic speaker's RMS level and suppresses quieter far-field
/// background voices (coworkers, café chatter, TV) that fall >14 dB below primary speech.
final class ProximityVoiceGate {
    private var primaryRMS: Float = 0.06 // ~ -24 dBFS initial anchor
    private var gateGain: Float = 1.0
    private var holdFrames: Int = 0

    func reset() {
        primaryRMS = 0.06
        gateGain = 1.0
        holdFrames = 0
    }

    func process(_ frame: inout [Float], snrDB: Float, enabled: Bool) {
        let n = frame.count
        guard n > 0 else { return }

        if !enabled {
            gateGain = 1.0
            holdFrames = 0
            return
        }

        var sumSq: Float = 0
        vDSP_svesq(frame, 1, &sumSq, vDSP_Length(n))
        let rms = sqrtf(sumSq / Float(n))

        // Update primary close-mic speaker level estimate on clear speech
        if snrDB >= 0.0 && rms >= 0.008 {
            if rms > primaryRMS {
                // Track louder close speech quickly (~80 ms)
                primaryRMS = primaryRMS + 0.12 * (rms - primaryRMS)
            } else if rms >= primaryRMS * 0.28 {
                // Slowly adapt downward (~4 s) if the user speaks softer overall
                primaryRMS = primaryRMS + 0.0025 * (rms - primaryRMS)
            }
        }
        primaryRMS = min(0.50, max(0.025, primaryRMS))

        // Far-field threshold: 14 dB below primary speaker (~0.20x linear RMS)
        let proximityThreshold = primaryRMS * 0.20
        let isPrimaryVoice = (rms >= proximityThreshold) && (snrDB >= -4.0)

        if isPrimaryVoice {
            holdFrames = 14 // 140 ms natural tail hold so word endings never clip
        } else if holdFrames > 0 {
            holdFrames -= 1
        }

        let targetGain: Float = (isPrimaryVoice || holdFrames > 0) ? 1.0 : 0.04 // -28 dB floor
        let coeff: Float = targetGain > gateGain ? 0.72 : 0.16 // ~12 ms attack, ~90 ms release
        let nextGain = gateGain + coeff * (targetGain - gateGain)

        if abs(gateGain - 1.0) > 1e-4 || abs(nextGain - 1.0) > 1e-4 {
            let invN = 1.0 / Float(n)
            let delta = nextGain - gateGain
            for i in 0..<n {
                frame[i] *= gateGain + (Float(i) * invN) * delta
            }
        }
        gateGain = nextGain
    }
}
