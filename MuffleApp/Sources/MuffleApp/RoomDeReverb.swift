import Accelerate
import Foundation

/// Real-time 48 kHz STFT late-reverberation suppressor ("Room De-Reverb").
/// Uses a 960-sample sine analysis/synthesis window (exact COLA for 480-sample / 10 ms hops)
/// zero-padded to a 1024-point real FFT via Apple Accelerate `vDSP_fft_zrip`.
/// Estimates late room reflections from the spectrum 40 ms earlier and attenuates only the
/// reverberant tail while preserving direct speech.
final class RoomDeReverb {
    private static let hopSize = 480
    private static let winSize = 960 // 2 * hopSize (perfect overlap-add with sine window)
    private static let fftSize = 1024
    private static let halfSize = 512
    private static let log2n: vDSP_Length = 10
    private static let delayFrames = 4 // 40 ms early-reflection guard

    private let fftSetup: FFTSetup?
    private var window = [Float](repeating: 0, count: winSize)

    // Overlap-add state
    private var prevInput = [Float](repeating: 0, count: hopSize)
    private var overlapOut = [Float](repeating: 0, count: hopSize)

    // Pre-allocated FFT buffers (zero RT allocations)
    private var timeBuf = [Float](repeating: 0, count: fftSize)
    private var realBuf = [Float](repeating: 0, count: halfSize)
    private var imagBuf = [Float](repeating: 0, count: halfSize)

    // Late-reverb power estimator state
    private var powerHistory: [[Float]]
    private var historyIndex = 0
    private var lateReverb = [Float](repeating: 0, count: halfSize)
    private var smoothedGain = [Float](repeating: 1.0, count: halfSize)

    init() {
        fftSetup = vDSP_create_fftsetup(Self.log2n, FFTRadix(kFFTRadix2))
        powerHistory = Array(repeating: [Float](repeating: 0, count: Self.halfSize), count: Self.delayFrames)

        // Sine window: w[i]^2 + w[i + hopSize]^2 == 1.0 everywhere
        let n = Float(Self.winSize)
        for i in 0..<Self.winSize {
            window[i] = sinf(Float.pi * (Float(i) + 0.5) / n)
        }
    }

    deinit {
        if let setup = fftSetup {
            vDSP_destroy_fftsetup(setup)
        }
    }

    func reset() {
        prevInput.withUnsafeMutableBufferPointer { $0.initialize(repeating: 0) }
        overlapOut.withUnsafeMutableBufferPointer { $0.initialize(repeating: 0) }
        lateReverb.withUnsafeMutableBufferPointer { $0.initialize(repeating: 0) }
        smoothedGain.withUnsafeMutableBufferPointer { $0.initialize(repeating: 1.0) }
        for i in 0..<Self.delayFrames {
            powerHistory[i].withUnsafeMutableBufferPointer { $0.initialize(repeating: 0) }
        }
        historyIndex = 0
    }

    /// Processes a 480-sample mono 48 kHz frame in-place.
    func process(_ frame: inout [Float]) {
        guard let setup = fftSetup, frame.count == Self.hopSize else { return }

        // 1. Assemble 960-sample analysis block (prevInput + current frame) + zero pad to 1024
        for i in 0..<Self.hopSize {
            timeBuf[i] = prevInput[i] * window[i]
            timeBuf[Self.hopSize + i] = frame[i] * window[Self.hopSize + i]
        }
        for i in Self.winSize..<Self.fftSize {
            timeBuf[i] = 0
        }
        prevInput.replaceSubrange(0..<Self.hopSize, with: frame)

        // 2. Pack real input into split complex & run forward FFT
        realBuf.withUnsafeMutableBufferPointer { rPtr in
            imagBuf.withUnsafeMutableBufferPointer { iPtr in
                var split = DSPSplitComplex(realp: rPtr.baseAddress!, imagp: iPtr.baseAddress!)
                timeBuf.withUnsafeBufferPointer { tPtr in
                    tPtr.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: Self.halfSize) { cPtr in
                        vDSP_ctoz(cPtr, 2, &split, 1, vDSP_Length(Self.halfSize))
                    }
                }
                vDSP_fft_zrip(setup, &split, 1, Self.log2n, FFTDirection(FFT_FORWARD))

                // 3. 3-band frequency-dependent late-reverberation suppression
                //    (48 kHz / 1024-pt FFT => 46.875 Hz per bin):
                //    - Low-mid room boom (bins 3..<15, ~140-700 Hz): stronger decay & weight
                //    - Core speech (bins 15..<75, ~700-3500 Hz): balanced suppression
                //    - Air & consonants (bins 75..<512, >3500 Hz): lighter touch to stay natural
                let eps: Float = 1e-8
                let delayedIdx = historyIndex

                for k in 1..<Self.halfSize {
                    let decay: Float
                    let reverbWeight: Float
                    let minGain: Float
                    if k < 15 {
                        decay = 0.88
                        reverbWeight = 0.44
                        minGain = 0.18
                    } else if k < 75 {
                        decay = 0.84
                        reverbWeight = 0.36
                        minGain = 0.24
                    } else {
                        decay = 0.74
                        reverbWeight = 0.22
                        minGain = 0.40
                    }

                    let re = rPtr[k]
                    let im = iPtr[k]
                    let power = re * re + im * im
                    let delayedPower = powerHistory[delayedIdx][k]
                    powerHistory[delayedIdx][k] = power

                    let rev = max(decay * lateReverb[k], reverbWeight * delayedPower)
                    lateReverb[k] = rev

                    let targetG = max(minGain, 1.0 - rev / (power + eps))
                    let g = 0.55 * smoothedGain[k] + 0.45 * targetG
                    smoothedGain[k] = g

                    rPtr[k] = re * g
                    iPtr[k] = im * g
                }
                historyIndex = (historyIndex + 1) % Self.delayFrames

                // 4. Inverse FFT & unpack back to real timeBuf
                vDSP_fft_zrip(setup, &split, 1, Self.log2n, FFTDirection(FFT_INVERSE))
                timeBuf.withUnsafeMutableBufferPointer { tPtr in
                    tPtr.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: Self.halfSize) { cPtr in
                        vDSP_ztoc(&split, 1, cPtr, 2, vDSP_Length(Self.halfSize))
                    }
                }
            }
        }

        // 5. Scale (1 / (2 * fftSize)), synthesis window, and overlap-add
        let scale = 1.0 / Float(2 * Self.fftSize)
        for i in 0..<Self.hopSize {
            frame[i] = overlapOut[i] + timeBuf[i] * scale * window[i]
            overlapOut[i] = timeBuf[Self.hopSize + i] * scale * window[Self.hopSize + i]
        }
    }
}
