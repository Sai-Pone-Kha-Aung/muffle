import Accelerate
import Foundation
import os

/// Enrolled speaker voiceprint profile (persisted in UserDefaults as JSON).
/// Captures the user's vocal tract spectral-cepstral signature (16 MFCCs) and
/// typical speaking energy so background voices with different vocal timbres
/// can be rejected in real time.
struct SpeakerVoiceprint: Codable, Equatable {
    static let numCoeffs = 16
    var meanMFCC: [Float]
    var stdMFCC: [Float]
    var referenceRMS: Float
    var enrolledFrames: Int
    var enrolledAt: Date
}

/// Real-time 48 kHz Voiceprint Background Voice Cancellation (BVC).
/// - Enrollment: collects ~5 seconds of active speech frames, computes 24-band Mel
///   filterbank log energies -> 16-dim MFCC mean & std, and persists a `SpeakerVoiceprint`.
/// - Live matching: scores each active speech frame against the enrolled voiceprint
///   using normalized cosine + z-distance similarity combined with proximity energy,
///   smoothly attenuating non-target speakers (-30 dB) without clipping the user.
final class VoiceprintBVC {
    private static let fftSize = 512
    private static let halfSize = 256
    private static let log2n: vDSP_Length = 9
    private static let numMelBands = 24
    private static let numMFCC = SpeakerVoiceprint.numCoeffs
    private static let maxEnrollFrames = 300 // ~3s of active speech (~5s wall clock)

    private let fftSetup: FFTSetup?
    private var hannWindow = [Float](repeating: 0, count: fftSize)
    private var melFilters: [[(bin: Int, weight: Float)]] = []
    private var dctMatrix: [[Float]] = []

    // Pre-allocated RT scratch buffers
    private var timeBuf = [Float](repeating: 0, count: fftSize)
    private var realBuf = [Float](repeating: 0, count: halfSize)
    private var imagBuf = [Float](repeating: 0, count: halfSize)
    private var powerBuf = [Float](repeating: 0, count: halfSize)
    private var melLogBuf = [Float](repeating: 0, count: numMelBands)
    private var mfccBuf = [Float](repeating: 0, count: numMFCC)

    // Matching state (worker thread)
    private var gateGain: Float = 1.0
    private var holdFrames: Int = 0
    private var smoothedSim: Float = 1.0

    // Thread-safe enrollment & active voiceprint state
    private struct SharedState {
        var voiceprint: SpeakerVoiceprint?
        var isEnrolling: Bool = false
        var enrollVectors: [[Float]] = []
        var enrollRMSAccum: Float = 0
        var enrollTotalFrames: Int = 0
    }

    private let stateLock = OSAllocatedUnfairLock(initialState: SharedState())

    var onEnrollmentProgress: ((Double) -> Void)?
    var onEnrollmentFinished: ((SpeakerVoiceprint?) -> Void)?

    var currentVoiceprint: SpeakerVoiceprint? {
        get { stateLock.withLock { $0.voiceprint } }
        set { stateLock.withLock { $0.voiceprint = newValue } }
    }

    var isEnrolling: Bool {
        stateLock.withLock { $0.isEnrolling }
    }

    init(sampleRate: Double = 48_000.0) {
        fftSetup = vDSP_create_fftsetup(Self.log2n, FFTRadix(kFFTRadix2))
        for i in 0..<Self.fftSize {
            hannWindow[i] = 0.5 * (1.0 - cosf(2.0 * Float.pi * Float(i) / Float(Self.fftSize - 1)))
        }
        melFilters = Self.buildMelFilterbank(
            sampleRate: sampleRate,
            fftSize: Self.fftSize,
            numBands: Self.numMelBands,
            minFreq: 120.0,
            maxFreq: 7600.0
        )
        dctMatrix = Self.buildDCTMatrix(numBands: Self.numMelBands, numCoeffs: Self.numMFCC)
    }

    deinit {
        if let setup = fftSetup {
            vDSP_destroy_fftsetup(setup)
        }
    }

    func reset() {
        gateGain = 1.0
        holdFrames = 0
        smoothedSim = 1.0
    }

    func startEnrollment() {
        stateLock.withLock { s in
            s.isEnrolling = true
            s.enrollVectors.removeAll(keepingCapacity: true)
            s.enrollVectors.reserveCapacity(Self.maxEnrollFrames)
            s.enrollRMSAccum = 0
            s.enrollTotalFrames = 0
        }
    }

    func cancelEnrollment() {
        stateLock.withLock { s in
            s.isEnrolling = false
            s.enrollVectors.removeAll(keepingCapacity: false)
            s.enrollTotalFrames = 0
        }
    }

    func clearVoiceprint() {
        stateLock.withLock { s in
            s.voiceprint = nil
            s.isEnrolling = false
            s.enrollVectors.removeAll(keepingCapacity: false)
        }
    }

    /// Processes a 480-sample 48 kHz mono frame.
    /// - During enrollment: collects MFCC frames for 5 seconds and emits the finalized voiceprint.
    /// - During live BVC (when `enabled` and a voiceprint exists): suppresses non-target speakers.
    /// - Returns `true` if voiceprint matching was applied (so fallback proximity gate can be skipped).
    @discardableResult
    func process(_ frame: inout [Float], snrDB: Float, enabled: Bool) -> Bool {
        let n = frame.count
        guard n > 0 else { return false }

        let (enrolling, vp) = stateLock.withLock { ($0.isEnrolling, $0.voiceprint) }
        guard enrolling || (enabled && vp != nil) else {
            gateGain = 1.0
            holdFrames = 0
            return false
        }

        var sumSq: Float = 0
        vDSP_svesq(frame, 1, &sumSq, vDSP_Length(n))
        let rms = sqrtf(sumSq / Float(n))

        if enrolling {
            let progressAndResult = handleEnrollmentFrame(frame: frame, rms: rms, snrDB: snrDB)
            if let prog = progressAndResult.progress {
                DispatchQueue.main.async { [weak self] in
                    self?.onEnrollmentProgress?(prog)
                }
            }
            if progressAndResult.finished {
                let finalVP = progressAndResult.voiceprint
                DispatchQueue.main.async { [weak self] in
                    self?.onEnrollmentFinished?(finalVP)
                }
            }
            return false
        }

        guard enabled, let voiceprint = vp else {
            gateGain = 1.0
            return false
        }

        // Compute frame MFCC and compare against enrolled speaker voiceprint
        let isSpeechCandidate = (rms >= 0.004 && snrDB >= -6.0)
        var isTargetSpeaker = false

        if isSpeechCandidate {
            extractMFCC(from: frame)
            let sim = voiceprintSimilarity(mfcc: mfccBuf, voiceprint: voiceprint)
            smoothedSim = 0.65 * smoothedSim + 0.35 * sim

            // Combine timbre similarity with proximity energy check (rejects distant echoes/voices too)
            let proximityOK = rms >= max(0.005, voiceprint.referenceRMS * 0.16)
            isTargetSpeaker = (smoothedSim >= 0.56) && proximityOK
        }

        if isTargetSpeaker {
            holdFrames = 18 // 180 ms smooth hold so natural pauses between syllables never chop
        } else if holdFrames > 0 {
            holdFrames -= 1
        }

        let targetGain: Float = (isTargetSpeaker || holdFrames > 0) ? 1.0 : 0.03 // -30 dB non-target floor
        let coeff: Float = targetGain > gateGain ? 0.72 : 0.15 // ~12 ms attack, ~100 ms release
        let nextGain = gateGain + coeff * (targetGain - gateGain)

        if abs(gateGain - 1.0) > 1e-4 || abs(nextGain - 1.0) > 1e-4 {
            let invN = 1.0 / Float(n)
            let delta = nextGain - gateGain
            for i in 0..<n {
                frame[i] *= gateGain + (Float(i) * invN) * delta
            }
        }
        gateGain = nextGain
        return true
    }

    // MARK: - Enrollment Helper

    private func handleEnrollmentFrame(
        frame: [Float],
        rms: Float,
        snrDB: Float
    ) -> (progress: Double?, finished: Bool, voiceprint: SpeakerVoiceprint?) {
        let activeSpeech = (rms >= 0.008 && snrDB >= -2.0)
        if activeSpeech {
            extractMFCC(from: frame)
        }
        let currentVec = activeSpeech ? mfccBuf : nil

        return stateLock.withLock { s in
            guard s.isEnrolling else { return (nil, false, nil) }
            s.enrollTotalFrames += 1
            if let vec = currentVec {
                s.enrollVectors.append(vec)
                s.enrollRMSAccum += rms
            }

            let maxWallFrames = 500 // 5.0 seconds @ 10 ms/frame
            let progress = min(1.0, max(
                Double(s.enrollTotalFrames) / Double(maxWallFrames),
                Double(s.enrollVectors.count) / Double(Self.maxEnrollFrames)
            ))

            let done = s.enrollTotalFrames >= maxWallFrames || s.enrollVectors.count >= Self.maxEnrollFrames
            if !done {
                return (progress, false, nil)
            }

            s.isEnrolling = false
            let vectors = s.enrollVectors
            let avgRMS = vectors.isEmpty ? 0.06 : (s.enrollRMSAccum / Float(vectors.count))
            s.enrollVectors.removeAll(keepingCapacity: false)

            guard vectors.count >= 25 else {
                // Not enough speech detected during enrollment
                return (1.0, true, nil)
            }

            let d = Self.numMFCC
            var mean = [Float](repeating: 0, count: d)
            for v in vectors {
                for i in 0..<d { mean[i] += v[i] }
            }
            let invCount = 1.0 / Float(vectors.count)
            for i in 0..<d { mean[i] *= invCount }

            var variance = [Float](repeating: 0, count: d)
            for v in vectors {
                for i in 0..<d {
                    let diff = v[i] - mean[i]
                    variance[i] += diff * diff
                }
            }
            var std = [Float](repeating: 1.0, count: d)
            for i in 0..<d {
                std[i] = max(0.35, sqrtf(variance[i] * invCount))
            }

            let vp = SpeakerVoiceprint(
                meanMFCC: mean,
                stdMFCC: std,
                referenceRMS: max(0.02, avgRMS),
                enrolledFrames: vectors.count,
                enrolledAt: Date()
            )
            s.voiceprint = vp
            return (1.0, true, vp)
        }
    }

    // MARK: - MFCC Extraction & Matching

    private func extractMFCC(from frame: [Float]) {
        guard let setup = fftSetup else { return }
        let count = min(frame.count, Self.fftSize)
        for i in 0..<count {
            timeBuf[i] = frame[i] * hannWindow[i]
        }
        for i in count..<Self.fftSize {
            timeBuf[i] = 0
        }

        realBuf.withUnsafeMutableBufferPointer { rPtr in
            imagBuf.withUnsafeMutableBufferPointer { iPtr in
                var split = DSPSplitComplex(realp: rPtr.baseAddress!, imagp: iPtr.baseAddress!)
                timeBuf.withUnsafeBufferPointer { tPtr in
                    tPtr.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: Self.halfSize) { cPtr in
                        vDSP_ctoz(cPtr, 2, &split, 1, vDSP_Length(Self.halfSize))
                    }
                }
                vDSP_fft_zrip(setup, &split, 1, Self.log2n, FFTDirection(FFT_FORWARD))

                powerBuf[0] = rPtr[0] * rPtr[0]
                for k in 1..<Self.halfSize {
                    powerBuf[k] = rPtr[k] * rPtr[k] + iPtr[k] * iPtr[k]
                }
            }
        }

        // Mel band log energies
        for m in 0..<Self.numMelBands {
            var energy: Float = 1e-8
            for tap in melFilters[m] {
                energy += powerBuf[tap.bin] * tap.weight
            }
            melLogBuf[m] = logf(energy)
        }

        // DCT-II -> MFCCs (skip c0 loudness coeff by starting at index 1..numMFCC)
        for c in 0..<Self.numMFCC {
            var sum: Float = 0
            let row = dctMatrix[c]
            for m in 0..<Self.numMelBands {
                sum += melLogBuf[m] * row[m]
            }
            mfccBuf[c] = sum
        }
    }

    private func voiceprintSimilarity(mfcc: [Float], voiceprint: SpeakerVoiceprint) -> Float {
        let d = min(mfcc.count, min(voiceprint.meanMFCC.count, voiceprint.stdMFCC.count))
        guard d > 0 else { return 1.0 }

        var dot: Float = 0
        var normA: Float = 0
        var normB: Float = 0
        var zDistSq: Float = 0

        for i in 0..<d {
            let a = mfcc[i]
            let b = voiceprint.meanMFCC[i]
            let s = max(0.35, voiceprint.stdMFCC[i])
            dot += a * b
            normA += a * a
            normB += b * b
            let z = (a - b) / s
            zDistSq += z * z
        }

        let cosSim = dot / (sqrtf(normA * normB) + 1e-6) // -1..1
        let cosScore = max(0.0, min(1.0, (cosSim + 1.0) * 0.5))
        let avgZ = sqrtf(zDistSq / Float(d))
        let zScore = expf(-0.22 * avgZ * avgZ) // 1.0 when exact match, drops smoothly for other voices

        return 0.55 * cosScore + 0.45 * zScore
    }

    private static func hzToMel(_ hz: Double) -> Double {
        2595.0 * log10(1.0 + hz / 700.0)
    }

    private static func melToHz(_ mel: Double) -> Double {
        700.0 * (pow(10.0, mel / 2595.0) - 1.0)
    }

    private static func buildMelFilterbank(
        sampleRate: Double,
        fftSize: Int,
        numBands: Int,
        minFreq: Double,
        maxFreq: Double
    ) -> [[(bin: Int, weight: Float)]] {
        let melMin = hzToMel(minFreq)
        let melMax = hzToMel(maxFreq)
        var binPoints = [Int](repeating: 0, count: numBands + 2)
        for i in 0..<(numBands + 2) {
            let mel = melMin + (melMax - melMin) * Double(i) / Double(numBands + 1)
            let hz = melToHz(mel)
            binPoints[i] = max(1, min(fftSize / 2 - 1, Int(floor((Double(fftSize) + 1.0) * hz / sampleRate))))
        }

        var bank = [[(bin: Int, weight: Float)]](repeating: [], count: numBands)
        for m in 0..<numBands {
            let left = binPoints[m]
            let center = max(left + 1, binPoints[m + 1])
            let right = max(center + 1, binPoints[m + 2])
            var taps: [(Int, Float)] = []
            for k in left..<center {
                let w = Float(k - left) / Float(center - left)
                if w > 0 { taps.append((k, w)) }
            }
            for k in center...min(right, fftSize / 2 - 1) {
                let w = Float(right - k) / Float(max(1, right - center))
                if w > 0 { taps.append((k, w)) }
            }
            bank[m] = taps
        }
        return bank
    }

    private static func buildDCTMatrix(numBands: Int, numCoeffs: Int) -> [[Float]] {
        var mat = [[Float]](repeating: [Float](repeating: 0, count: numBands), count: numCoeffs)
        let scale = sqrtf(2.0 / Float(numBands))
        for c in 0..<numCoeffs {
            let k = Float(c + 1) // skip c0 energy term for loudness invariance
            for m in 0..<numBands {
                mat[c][m] = scale * cosf(Float.pi * k * (Float(m) + 0.5) / Float(numBands))
            }
        }
        return mat
    }
}
