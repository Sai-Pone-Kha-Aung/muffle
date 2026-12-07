import Accelerate
import AudioToolbox
import CDeepFilter
import CoreAudio
import Foundation
import os

private struct SpeakerPipelineConfig {
    var noiseCancellationEnabled: Bool = true
    var attenuationLimitDB: Float = 100.0
    var agcEnabled: Bool = false
}

/// Real-time incoming speaker denoising pipeline:
/// Zoom/Meet -> Muffle Speaker (Muffle.driver) -> Shared Memory (spk ring)
///   -> DeepFilterNet3 (48 kHz) -> Lock-free outputRing -> Physical Headphones/Speakers (AUHAL)
final class SpeakerPipeline {
    private static let sampleRate: Double = 48_000.0
    private static let maxFramesPerSlice: UInt32 = 4096
    private static let ringCapacity: Int = 16_384

    private var outputUnit: AudioUnit?
    private var denoiser: OpaquePointer?
    private var frameSize: Int = 480
    private var outputChannels: Int = 2

    private var sharedMemory: OpaquePointer?
    private var outputRing: OpaquePointer?

    private var outputScratch: UnsafeMutablePointer<Float>
    private let outputScratchCapacity: Int = Int(SpeakerPipeline.maxFramesPerSlice)

    private var workerThread: Thread?
    weak var referenceAEC: ReferenceAEC?
    private let isRunningLock = OSAllocatedUnfairLock(initialState: false)
    private let configLock = OSAllocatedUnfairLock(initialState: SpeakerPipelineConfig())
    private let metricsLock = OSAllocatedUnfairLock(initialState: AudioMetrics())

    var isRunning: Bool {
        isRunningLock.withLock { $0 }
    }

    var noiseCancellationEnabled: Bool {
        get { configLock.withLock { $0.noiseCancellationEnabled } }
        set { configLock.withLock { $0.noiseCancellationEnabled = newValue } }
    }

    var attenuationLimitDB: Float {
        get { configLock.withLock { $0.attenuationLimitDB } }
        set { configLock.withLock { $0.attenuationLimitDB = max(0, min(100, newValue)) } }
    }

    var agcEnabled: Bool {
        get { configLock.withLock { $0.agcEnabled } }
        set { configLock.withLock { $0.agcEnabled = newValue } }
    }

    func currentMetrics() -> AudioMetrics {
        metricsLock.withLock { $0 }
    }

    init() {
        outputScratch = UnsafeMutablePointer<Float>.allocate(capacity: outputScratchCapacity)
        outputScratch.initialize(repeating: 0, count: outputScratchCapacity)
    }

    deinit {
        stop()
        outputScratch.deallocate()
    }

    func start(shm: OpaquePointer, outputDeviceID: AudioDeviceID, outputChannelCount: Int) throws {
        stop()

        let initialAtten = attenuationLimitDB
        guard let df = mf_df_create(initialAtten) else {
            throw AudioPipelineError.denoiserInitFailed
        }
        denoiser = df
        frameSize = Int(mf_df_frame_size(df))
        outputChannels = max(1, min(2, outputChannelCount))

        sharedMemory = shm
        outputRing = mf_ring_create(Self.ringCapacity)

        mf_shm_spk_reset_ring(shm)
        mf_shm_spk_set_app_active(shm, true)

        do {
            try setupOutputUnit(deviceID: outputDeviceID, channels: outputChannels)
        } catch {
            stop()
            throw error
        }

        isRunningLock.withLock { $0 = true }
        referenceAEC?.setReferenceActive(true)

        let thread = Thread { [weak self] in
            self?.processingLoop()
        }
        thread.name = "com.muffle.speaker.deepfilternet"
        thread.qualityOfService = .userInteractive
        workerThread = thread
        thread.start()

        if let outUnit = outputUnit {
            let status = AudioOutputUnitStart(outUnit)
            if status != noErr {
                stop()
                throw AudioPipelineError.audioUnitStartFailed("Speaker Output", status)
            }
        }
    }

    func stop() {
        isRunningLock.withLock { $0 = false }
        referenceAEC?.setReferenceActive(false)

        if let outUnit = outputUnit {
            AudioOutputUnitStop(outUnit)
            AudioUnitUninitialize(outUnit)
            AudioComponentInstanceDispose(outUnit)
            outputUnit = nil
        }

        if let thread = workerThread {
            let deadline = Date().addingTimeInterval(0.5)
            while !thread.isFinished && Date() < deadline {
                Thread.sleep(forTimeInterval: 0.005)
            }
            workerThread = nil
        }

        if let shm = sharedMemory {
            mf_shm_spk_set_app_active(shm, false)
            mf_shm_spk_reset_ring(shm)
            sharedMemory = nil
        }

        if let df = denoiser {
            mf_df_destroy(df)
            denoiser = nil
        }

        if let rb = outputRing {
            mf_ring_destroy(rb)
            outputRing = nil
        }

        metricsLock.withLock { $0 = AudioMetrics() }
    }

    // MARK: - AUHAL Output Setup

    private func setupOutputUnit(deviceID: AudioDeviceID, channels: Int) throws {
        var desc = AudioComponentDescription(
            componentType: kAudioUnitType_Output,
            componentSubType: kAudioUnitSubType_HALOutput,
            componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0,
            componentFlagsMask: 0
        )
        guard let component = AudioComponentFindNext(nil, &desc) else {
            throw AudioPipelineError.audioUnitCreateFailed("Speaker AUHAL", -1)
        }
        var unit: AudioUnit?
        let createStatus = AudioComponentInstanceNew(component, &unit)
        guard createStatus == noErr, let created = unit else {
            throw AudioPipelineError.audioUnitCreateFailed("Speaker AUHAL", createStatus)
        }
        outputUnit = created

        var enableIO: UInt32 = 1
        var disableIO: UInt32 = 0

        try check(
            AudioUnitSetProperty(created, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output, 0, &enableIO, 4),
            step: "Speaker EnableIO(bus 0)"
        )
        try check(
            AudioUnitSetProperty(created, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, 1, &disableIO, 4),
            step: "Speaker DisableIO(bus 1)"
        )

        var devID = deviceID
        try check(
            AudioUnitSetProperty(created, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &devID, UInt32(MemoryLayout<AudioDeviceID>.size)),
            step: "Speaker CurrentDevice"
        )

        var maxFrames = Self.maxFramesPerSlice
        try check(
            AudioUnitSetProperty(created, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &maxFrames, 4),
            step: "Speaker MaxFramesPerSlice"
        )

        var format = AudioStreamBasicDescription(
            mSampleRate: Self.sampleRate,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked | kAudioFormatFlagIsNonInterleaved,
            mBytesPerPacket: 4,
            mFramesPerPacket: 1,
            mBytesPerFrame: 4,
            mChannelsPerFrame: UInt32(channels),
            mBitsPerChannel: 32,
            mReserved: 0
        )
        try check(
            AudioUnitSetProperty(created, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &format, UInt32(MemoryLayout<AudioStreamBasicDescription>.size)),
            step: "Speaker StreamFormat"
        )

        var callback = AURenderCallbackStruct(
            inputProc: speakerOutputRenderCallback,
            inputProcRefCon: Unmanaged.passUnretained(self).toOpaque()
        )
        try check(
            AudioUnitSetProperty(created, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &callback, UInt32(MemoryLayout<AURenderCallbackStruct>.size)),
            step: "Speaker RenderCallback"
        )

        try check(AudioUnitInitialize(created), step: "Speaker Initialize")
    }

    private func check(_ status: OSStatus, step: String) throws {
        if status != noErr {
            throw AudioPipelineError.audioUnitConfigFailed(step, status)
        }
    }

    fileprivate func handleOutput(
        inNumberFrames: UInt32,
        ioData: UnsafeMutablePointer<AudioBufferList>?
    ) -> OSStatus {
        guard let ioData = ioData else { return noErr }
        let frames = Int(inNumberFrames)
        let buffers = UnsafeMutableAudioBufferListPointer(ioData)

        guard frames > 0, frames <= outputScratchCapacity, let outRing = outputRing else {
            for buf in buffers {
                if let ptr = buf.mData {
                    memset(ptr, 0, Int(buf.mDataByteSize))
                }
            }
            return noErr
        }

        let readCount = mf_ring_read(outRing, outputScratch, frames)
        if readCount < frames {
            memset(outputScratch.advanced(by: readCount), 0, (frames - readCount) * MemoryLayout<Float>.size)
        }

        for buf in buffers {
            guard let ptr = buf.mData else { continue }
            memcpy(ptr, outputScratch, frames * MemoryLayout<Float>.size)
        }

        return noErr
    }

    // MARK: - DeepFilterNet Worker Thread

    private func processingLoop() {
        guard let shm = sharedMemory, let outRing = outputRing, let df = denoiser else { return }
        let n = frameSize
        var inFrame = [Float](repeating: 0, count: n)
        var outFrame = [Float](repeating: 0, count: n)
        var lastAtten: Float = attenuationLimitDB
        var levelerGain: Float = 1.0

        while isRunning {
            if mf_shm_spk_available_read(shm) < n {
                // Sleep 2 ms (~1/5 of a 10 ms frame) while waiting for driver audio
                Thread.sleep(forTimeInterval: 0.002)
                continue
            }

            while mf_shm_spk_available_read(shm) >= n && isRunning {
                // Prevent stale buildup on the shared-memory input side
                let inQueued = mf_shm_spk_available_read(shm)
                if inQueued > n * 6 {
                    _ = mf_shm_spk_discard(shm, inQueued - n * 2)
                }

                let got = inFrame.withUnsafeMutableBufferPointer { buf in
                    mf_shm_spk_read(shm, buf.baseAddress, n)
                }
                if got < n { break }

                let cfg = configLock.withLock { $0 }
                if abs(cfg.attenuationLimitDB - lastAtten) > 0.25 {
                    mf_df_set_atten_lim(df, cfg.attenuationLimitDB)
                    lastAtten = cfg.attenuationLimitDB
                }

                let inRMS = computeRMS(inFrame)
                let snr: Float

                if cfg.noiseCancellationEnabled {
                    snr = inFrame.withUnsafeBufferPointer { inBuf in
                        outFrame.withUnsafeMutableBufferPointer { outBuf in
                            mf_df_process(df, inBuf.baseAddress, outBuf.baseAddress)
                        }
                    }
                } else {
                    outFrame = inFrame
                    snr = 0
                }

                // Optional Speaker Voice Boost: evens out quiet vs. loud callers without clipping
                let postRMS = computeRMS(outFrame)
                let nextLevelerGain: Float
                if cfg.agcEnabled {
                    let speechActive = cfg.noiseCancellationEnabled
                        ? (snr >= -6.0 && postRMS >= 0.0012)
                        : (postRMS >= 0.003)
                    if speechActive {
                        let targetRMS: Float = 0.1259 // -18 dBFS
                        let desired = min(5.62, max(0.25, targetRMS / postRMS)) // -12 dB .. +15 dB
                        let coeff: Float = desired < levelerGain ? 0.25 : 0.10
                        nextLevelerGain = levelerGain + coeff * (desired - levelerGain)
                    } else {
                        nextLevelerGain = levelerGain
                    }
                } else {
                    nextLevelerGain = levelerGain + 0.2 * (1.0 - levelerGain)
                }

                if abs(levelerGain - 1.0) > 1e-4 || abs(nextLevelerGain - 1.0) > 1e-4 {
                    let invN = 1.0 / Float(n)
                    let delta = nextLevelerGain - levelerGain
                    for i in 0..<n {
                        let g = levelerGain + (Float(i) * invN) * delta
                        outFrame[i] = Self.softLimit(outFrame[i] * g)
                    }
                } else if cfg.agcEnabled {
                    for i in 0..<n {
                        outFrame[i] = Self.softLimit(outFrame[i])
                    }
                }
                levelerGain = nextLevelerGain

                let outRMS = computeRMS(outFrame)
                referenceAEC?.pushReferenceFrame(outFrame)

                let maxQueued = n * 6
                let targetQueued = n * 2
                let outQueued = mf_ring_available_read(outRing)
                if outQueued > maxQueued {
                    _ = mf_ring_discard(outRing, outQueued - targetQueued)
                }

                _ = outFrame.withUnsafeBufferPointer { buf in
                    mf_ring_write(outRing, buf.baseAddress, n)
                }

                let totalBuffered = mf_shm_spk_available_read(shm) + mf_ring_available_read(outRing)
                let latencyMs = (Double(totalBuffered) / Self.sampleRate) * 1000.0
                let removedDB: Float
                if cfg.noiseCancellationEnabled && inRMS > 1e-5 {
                    let inDB = 20.0 * log10(max(inRMS, 1e-6))
                    let outDB = 20.0 * log10(max(outRMS, 1e-6))
                    removedDB = max(0, min(60, inDB - outDB))
                } else {
                    removedDB = 0
                }

                metricsLock.withLock { m in
                    m.inputRMS = inRMS
                    m.outputRMS = outRMS
                    m.estimatedSNR = snr
                    m.noiseRemovedDB = m.noiseRemovedDB * 0.8 + removedDB * 0.2
                    m.latencyMs = latencyMs
                }
            }
        }
    }

    private func computeRMS(_ samples: [Float]) -> Float {
        var rms: Float = 0
        vDSP_rmsqv(samples, 1, &rms, vDSP_Length(samples.count))
        return rms
    }

    @inline(__always)
    private static func softLimit(_ sample: Float) -> Float {
        let threshold: Float = 0.89125
        let ceiling: Float = 0.96605
        let headroom: Float = ceiling - threshold
        let absS = abs(sample)
        if absS <= threshold { return sample }
        let excess = (absS - threshold) / headroom
        let limited = threshold + headroom * tanhf(excess)
        return sample < 0 ? -limited : limited
    }
}

private func speakerOutputRenderCallback(
    inRefCon: UnsafeMutableRawPointer,
    ioActionFlags: UnsafeMutablePointer<AudioUnitRenderActionFlags>,
    inTimeStamp: UnsafePointer<AudioTimeStamp>,
    inBusNumber: UInt32,
    inNumberFrames: UInt32,
    ioData: UnsafeMutablePointer<AudioBufferList>?
) -> OSStatus {
    let pipeline = Unmanaged<SpeakerPipeline>.fromOpaque(inRefCon).takeUnretainedValue()
    return pipeline.handleOutput(inNumberFrames: inNumberFrames, ioData: ioData)
}
