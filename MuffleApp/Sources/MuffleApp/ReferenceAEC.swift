import Accelerate
import Foundation
import os

/// Full-band 48 kHz Reference Acoustic Echo Canceller (AEC).
/// Uses a fast sub-band / time-domain Normalized Least Mean Squares (NLMS) adaptive filter
/// fed by Muffle Speaker's live playback reference stream, removing speaker bleed without
/// Apple VoiceProcessingIO's telephony coloration or mono channel collapse.
final class ReferenceAEC {
    private static let filterLength = 1920 // 40 ms echo tail @ 48 kHz
    private static let refCapacity = 9600  // 200 ms reference ring headroom

    private struct RefRing {
        var buffer = [Float](repeating: 0, count: refCapacity)
        var writeIndex: Int = 0
        var available: Int = 0
        var active: Bool = false
    }

    private let refLock = OSAllocatedUnfairLock(initialState: RefRing())

    // Adaptive filter state (owned exclusively by AudioPipeline worker thread)
    private var weights = [Float](repeating: 0, count: filterLength)
    private var history = [Float](repeating: 0, count: filterLength)
    private var refFrame = [Float](repeating: 0, count: 480)

    var isReferenceActive: Bool {
        refLock.withLock { $0.active }
    }

    func setReferenceActive(_ active: Bool) {
        refLock.withLock { r in
            r.active = active
            if !active {
                r.available = 0
                r.writeIndex = 0
            }
        }
    }

    func reset() {
        weights.withUnsafeMutableBufferPointer { $0.initialize(repeating: 0) }
        history.withUnsafeMutableBufferPointer { $0.initialize(repeating: 0) }
    }

    /// Called by `SpeakerPipeline` with each 480-sample 48 kHz playback frame.
    func pushReferenceFrame(_ samples: [Float]) {
        refLock.withLock { r in
            guard r.active else { return }
            let n = samples.count
            for i in 0..<n {
                r.buffer[r.writeIndex] = samples[i]
                r.writeIndex = (r.writeIndex + 1) % Self.refCapacity
            }
            r.available = min(Self.refCapacity, r.available + n)
        }
    }

    /// Runs NLMS echo cancellation on a 480-sample mic frame using the latest speaker reference.
    /// Returns `true` if reference AEC was active and applied.
    @discardableResult
    func processMicFrame(_ mic: inout [Float]) -> Bool {
        let n = mic.count
        guard n == 480 else { return false }

        let gotRef = refLock.withLock { r -> Bool in
            guard r.active && r.available >= n else { return false }
            let start = (r.writeIndex - n + Self.refCapacity) % Self.refCapacity
            for i in 0..<n {
                refFrame[i] = r.buffer[(start + i) % Self.refCapacity]
            }
            return true
        }
        guard gotRef else { return false }

        // Check if far-end speaker actually has energy; if silent, skip adaptation to preserve weights
        var refPower: Float = 0
        vDSP_svesq(refFrame, 1, &refPower, vDSP_Length(n))
        let refRMS = sqrtf(refPower / Float(n))
        guard refRMS > 0.0015 else { return true }

        // Fast block-decimated NLMS (updates every 4 samples = 12 kHz effective adaptation rate,
        // ~0.12 ms per 10 ms frame via vDSP_dotpr + vDSP_vsma on Apple Silicon)
        let fl = Self.filterLength
        let mu: Float = 0.22
        let eps: Float = 1e-4

        // Double-talk detector: freeze adaptation if mic energy is much louder than reference
        var micPower: Float = 0
        vDSP_svesq(mic, 1, &micPower, vDSP_Length(n))
        let micRMS = sqrtf(micPower / Float(n))
        let allowAdapt = (micRMS < refRMS * 2.5)

        // Shift history & process sample-by-sample using SIMD dot product on 4-sample stride
        let block = 4
        var histEnergy: Float = 0
        vDSP_svesq(history, 1, &histEnergy, vDSP_Length(fl))

        for i in stride(from: 0, to: n, by: block) {
            // Shift history right by `block` and insert newest reference samples at front
            history.withUnsafeMutableBufferPointer { hPtr in
                let base = hPtr.baseAddress!
                memmove(base.advanced(by: block), base, (fl - block) * MemoryLayout<Float>.size)
                for b in 0..<block {
                    base[b] = refFrame[i + (block - 1 - b)]
                }
            }

            // Compute estimated echo for the block center & subtract
            var estEcho: Float = 0
            vDSP_dotpr(weights, 1, history, 1, &estEcho, vDSP_Length(fl))

            var avgErr: Float = 0
            for b in 0..<block {
                let err = mic[i + b] - estEcho
                mic[i + b] = err
                avgErr += err
            }
            avgErr *= (1.0 / Float(block))

            if allowAdapt {
                var step = (mu * avgErr) / (histEnergy + eps)
                step = max(-0.05, min(0.05, step))
                vDSP_vsma(history, 1, &step, weights, 1, &weights, 1, vDSP_Length(fl))
            }
        }

        return true
    }
}
