import Accelerate
import AudioToolbox
import CDeepFilter
import CoreAudio
import Foundation
import os

enum AudioPipelineError: LocalizedError {
    case denoiserInitFailed
    case sharedMemoryUnavailable
    case audioUnitCreateFailed(String, OSStatus)
    case audioUnitConfigFailed(String, OSStatus)
    case audioUnitStartFailed(String, OSStatus)

    var errorDescription: String? {
        switch self {
        case .denoiserInitFailed:
            return "Failed to initialize DeepFilterNet model."
        case .sharedMemoryUnavailable:
            return "Could not open shared memory channel for Muffle.driver."
        case let .audioUnitCreateFailed(name, status):
            return "Failed to create \(name) AudioUnit (OSStatus \(status))."
        case let .audioUnitConfigFailed(step, status):
            return "Core Audio configuration failed at \(step) (OSStatus \(status))."
        case let .audioUnitStartFailed(name, status):
            return "Failed to start \(name) AudioUnit (OSStatus \(status))."
        }
    }
}

enum PipelineOutputTarget {
    /// Native mode: write denoised 48 kHz mono Float32 directly into Muffle.driver shared memory.
    case sharedMemory(OpaquePointer)
    /// Fallback mode: route denoised audio to a Core Audio output device.
    case audioDevice(deviceID: AudioDeviceID, channels: Int)
}

struct AudioMetrics {
    var inputRMS: Float = 0
    var outputRMS: Float = 0
    var estimatedSNR: Float = 0
    var noiseRemovedDB: Float = 0
    var latencyMs: Double = 0
}

private struct PipelineConfig {
    var noiseCancellationEnabled: Bool = true
    var attenuationLimitDB: Float = 100.0
    var vadGateEnabled: Bool = true
    var vadThresholdDB: Float = -8.0
    var agcEnabled: Bool = true
    var agcTargetDB: Float = -18.0
    var deReverbEnabled: Bool = false
    var focusVoiceEnabled: Bool = false
    var echoCancellationEnabled: Bool = false
    /// 0 = Natural (HPF only), 1 = Balanced (HPF + gentle EQ/De-Esser), 2 = Crisp (HPF + broadcast EQ/De-Esser)
    var voiceToneMode: Int = 1
    var isMuted: Bool = false
    /// -1 = Mix All channels; 0..<8 = specific 0-based hardware channel.
    var inputChannelIndex: Int = -1
    /// Pre-denoiser digital input gain in dB (-12...+24).
    var inputGainDB: Float = 0.0
}

final class AudioPipeline {
    private static let sampleRate: Double = 48_000.0
    private static let maxFramesPerSlice: UInt32 = 4096
    private static let maxInputChannels: Int = 8
    private static let ringCapacity: Int = 16_384 // ~340 ms headroom at 48 kHz
    private static let converterScratchCapacity: Int = 4096

    private var inputUnit: AudioUnit?
    private var outputUnit: AudioUnit?
    private var audioConverter: AudioConverterRef?
    private var denoiser: OpaquePointer?
    private var frameSize: Int = 480
    private var inputSampleRate: Double = 48_000.0
    private var inputChannels: Int = 1
    private var inputMinFramesForSignal: Int = 480
    private var outputChannels: Int = 2

    private var inputRing: OpaquePointer?
    private var outputRing: OpaquePointer?
    private var sharedMemory: OpaquePointer?

    // Active device health listeners (sample-rate change / device disconnect recovery)
    private var monitoredInputDeviceID: AudioDeviceID?
    private var deviceHealthListenerBlock: AudioObjectPropertyListenerBlock?
    var onDeviceInterrupted: (() -> Void)?

    // Pre-allocated scratch buffers (no RT allocations)
    private var inputRawScratch: UnsafeMutablePointer<Float>
    private let inputRawScratchCapacity: Int = Int(AudioPipeline.maxFramesPerSlice) * AudioPipeline.maxInputChannels
    private var inputScratch: UnsafeMutablePointer<Float>
    private let inputScratchCapacity: Int = Int(AudioPipeline.maxFramesPerSlice)
    private var converterScratch: UnsafeMutablePointer<Float>

    private var outputScratch: UnsafeMutablePointer<Float>
    private let outputScratchCapacity: Int = Int(AudioPipeline.maxFramesPerSlice)

    private let inputSemaphore = DispatchSemaphore(value: 0)
    private var workerThread: Thread?
    private let hpf80 = HighPassFilter80Hz()
    private let proximityGate = ProximityVoiceGate()
    private let roomDeReverb = RoomDeReverb()
    private let voiceConditioner = StudioVoiceConditioner()
    weak var abRecorder: ABRecorder?
    weak var voiceprintBVC: VoiceprintBVC?
    weak var referenceAEC: ReferenceAEC?
    private let isRunningLock = OSAllocatedUnfairLock(initialState: false)
    private let configLock = OSAllocatedUnfairLock(initialState: PipelineConfig())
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

    var vadGateEnabled: Bool {
        get { configLock.withLock { $0.vadGateEnabled } }
        set { configLock.withLock { $0.vadGateEnabled = newValue } }
    }

    var agcEnabled: Bool {
        get { configLock.withLock { $0.agcEnabled } }
        set { configLock.withLock { $0.agcEnabled = newValue } }
    }

    var deReverbEnabled: Bool {
        get { configLock.withLock { $0.deReverbEnabled } }
        set { configLock.withLock { $0.deReverbEnabled = newValue } }
    }

    var focusVoiceEnabled: Bool {
        get { configLock.withLock { $0.focusVoiceEnabled } }
        set { configLock.withLock { $0.focusVoiceEnabled = newValue } }
    }

    var echoCancellationEnabled: Bool {
        get { configLock.withLock { $0.echoCancellationEnabled } }
        set { configLock.withLock { $0.echoCancellationEnabled = newValue } }
    }

    var voiceToneMode: Int {
        get { configLock.withLock { $0.voiceToneMode } }
        set { configLock.withLock { $0.voiceToneMode = max(0, min(2, newValue)) } }
    }

    var isMuted: Bool {
        get { configLock.withLock { $0.isMuted } }
        set { configLock.withLock { $0.isMuted = newValue } }
    }

    var inputChannelIndex: Int {
        get { configLock.withLock { $0.inputChannelIndex } }
        set { configLock.withLock { $0.inputChannelIndex = max(-1, min(Self.maxInputChannels - 1, newValue)) } }
    }

    var inputGainDB: Float {
        get { configLock.withLock { $0.inputGainDB } }
        set { configLock.withLock { $0.inputGainDB = max(-12.0, min(24.0, newValue)) } }
    }

    func currentMetrics() -> AudioMetrics {
        metricsLock.withLock { $0 }
    }

    init() {
        inputRawScratch = UnsafeMutablePointer<Float>.allocate(capacity: inputRawScratchCapacity)
        inputRawScratch.initialize(repeating: 0, count: inputRawScratchCapacity)
        inputScratch = UnsafeMutablePointer<Float>.allocate(capacity: inputScratchCapacity)
        inputScratch.initialize(repeating: 0, count: inputScratchCapacity)
        converterScratch = UnsafeMutablePointer<Float>.allocate(capacity: Self.converterScratchCapacity)
        converterScratch.initialize(repeating: 0, count: Self.converterScratchCapacity)
        outputScratch = UnsafeMutablePointer<Float>.allocate(capacity: outputScratchCapacity)
        outputScratch.initialize(repeating: 0, count: outputScratchCapacity)
    }

    deinit {
        stop()
        inputRawScratch.deallocate()
        inputScratch.deallocate()
        converterScratch.deallocate()
        outputScratch.deallocate()
    }

    /// Starts the mic denoising pipeline.
    /// - Parameters:
    ///   - inputDeviceID: Physical microphone device ID.
    ///   - outputTarget: Shared memory (Muffle.driver) or fallback Core Audio device.
    ///   - monitorOutput: Optional physical headphones/speakers for live "Test Mic" A/B monitoring.
    func start(
        inputDeviceID: AudioDeviceID,
        outputTarget: PipelineOutputTarget,
        monitorOutput: (deviceID: AudioDeviceID, channels: Int)? = nil,
        postFilterBeta: Float = 0.02,
        echoCancellationEnabled: Bool = false
    ) throws {
        stop()

        let cfg = configLock.withLock { $0 }
        guard let df = mf_df_create_with_pf(cfg.attenuationLimitDB, postFilterBeta) else {
            throw AudioPipelineError.denoiserInitFailed
        }
        mf_df_set_vad_gate(df, cfg.vadGateEnabled, cfg.vadThresholdDB)
        // Use Swift's distance-adaptive voice leveler post-denoiser instead of Rust's stricter AGC.
        mf_df_set_agc(df, false, cfg.agcTargetDB)
        denoiser = df
        frameSize = Int(mf_df_frame_size(df))

        inputRing = mf_ring_create(Self.ringCapacity)

        do {
            // If Muffle Speaker is running, use our full-band 48 kHz ReferenceAEC instead of
            // Apple's VoiceProcessingIO (avoids telephony coloration & preserves stereo mics).
            let useHardwareVPIO = echoCancellationEnabled && !(referenceAEC?.isReferenceActive ?? false)
            try setupInputUnit(deviceID: inputDeviceID, useVoiceProcessingAEC: useHardwareVPIO)
            try setupInputResamplerIfNeeded()
            inputMinFramesForSignal = max(1, Int(ceil(Double(frameSize) * inputSampleRate / Self.sampleRate)))
            installDeviceHealthListeners(deviceID: inputDeviceID)

            switch outputTarget {
            case let .sharedMemory(shm):
                sharedMemory = shm
                mf_shm_reset_ring(shm)
                // Pre-fill 20 ms (2 frames) jitter cushion so OBS/Zoom 1024-frame bursts never underrun
                let prefill = [Float](repeating: 0, count: frameSize * 2)
                _ = prefill.withUnsafeBufferPointer { buf in
                    mf_shm_write(shm, buf.baseAddress, prefill.count)
                }
                mf_shm_update_heartbeat(shm, mf_shm_now_ns())
                mf_shm_set_app_active(shm, true)

                if let mon = monitorOutput {
                    outputChannels = max(1, min(2, mon.channels))
                    outputRing = mf_ring_create(Self.ringCapacity)
                    try setupOutputUnit(deviceID: mon.deviceID, channels: outputChannels)
                }

            case let .audioDevice(deviceID, channels):
                outputChannels = max(1, min(2, channels))
                outputRing = mf_ring_create(Self.ringCapacity)
                try setupOutputUnit(deviceID: deviceID, channels: outputChannels)
            }
        } catch {
            stop()
            throw error
        }

        isRunningLock.withLock { $0 = true }

        let thread = Thread { [weak self] in
            self?.processingLoop()
        }
        thread.name = "com.muffle.mic.deepfilternet"
        thread.qualityOfService = .userInteractive
        workerThread = thread
        thread.start()

        if let inUnit = inputUnit {
            let status = AudioOutputUnitStart(inUnit)
            if status != noErr {
                stop()
                throw AudioPipelineError.audioUnitStartFailed("Input", status)
            }
        }
        if let outUnit = outputUnit {
            let status = AudioOutputUnitStart(outUnit)
            if status != noErr {
                stop()
                throw AudioPipelineError.audioUnitStartFailed("Output", status)
            }
        }
    }

    func stop() {
        removeDeviceHealthListeners()
        isRunningLock.withLock { $0 = false }
        inputSemaphore.signal()

        if let inUnit = inputUnit {
            AudioOutputUnitStop(inUnit)
            AudioUnitUninitialize(inUnit)
            AudioComponentInstanceDispose(inUnit)
            inputUnit = nil
        }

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

        if let conv = audioConverter {
            AudioConverterDispose(conv)
            audioConverter = nil
        }

        if let shm = sharedMemory {
            mf_shm_set_app_active(shm, false)
            mf_shm_reset_ring(shm)
            sharedMemory = nil
        }

        if let df = denoiser {
            mf_df_destroy(df)
            denoiser = nil
        }

        if let rb = inputRing {
            mf_ring_destroy(rb)
            inputRing = nil
        }

        if let rb = outputRing {
            mf_ring_destroy(rb)
            outputRing = nil
        }

        metricsLock.withLock { $0 = AudioMetrics() }
    }

    // MARK: - AUHAL Setup

    private func createHALUnit(useVoiceProcessingAEC: Bool = false) throws -> AudioUnit {
        let subType = useVoiceProcessingAEC ? kAudioUnitSubType_VoiceProcessingIO : kAudioUnitSubType_HALOutput
        var desc = AudioComponentDescription(
            componentType: kAudioUnitType_Output,
            componentSubType: subType,
            componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0,
            componentFlagsMask: 0
        )
        guard let component = AudioComponentFindNext(nil, &desc) else {
            throw AudioPipelineError.audioUnitCreateFailed(useVoiceProcessingAEC ? "VoiceProcessingIO" : "AUHAL", -1)
        }
        var unit: AudioUnit?
        let status = AudioComponentInstanceNew(component, &unit)
        guard status == noErr, let created = unit else {
            throw AudioPipelineError.audioUnitCreateFailed(useVoiceProcessingAEC ? "VoiceProcessingIO" : "AUHAL", status)
        }
        return created
    }

    private func makeFloatFormat(
        sampleRate: Double = AudioPipeline.sampleRate,
        channels: UInt32,
        interleaved: Bool = false
    ) -> AudioStreamBasicDescription {
        let flags: AudioFormatFlags = interleaved
            ? (kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked)
            : (kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked | kAudioFormatFlagIsNonInterleaved)
        let bytesPerFrame: UInt32 = interleaved ? (4 * channels) : 4
        return AudioStreamBasicDescription(
            mSampleRate: sampleRate,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: flags,
            mBytesPerPacket: bytesPerFrame,
            mFramesPerPacket: 1,
            mBytesPerFrame: bytesPerFrame,
            mChannelsPerFrame: channels,
            mBitsPerChannel: 32,
            mReserved: 0
        )
    }

    private func setupInputResamplerIfNeeded() throws {
        if let old = audioConverter {
            AudioConverterDispose(old)
            audioConverter = nil
        }
        guard abs(inputSampleRate - Self.sampleRate) > 1.0 else { return }

        var inDesc = makeFloatFormat(sampleRate: inputSampleRate, channels: 1, interleaved: true)
        var outDesc = makeFloatFormat(sampleRate: Self.sampleRate, channels: 1, interleaved: true)
        var conv: AudioConverterRef?
        let status = AudioConverterNew(&inDesc, &outDesc, &conv)
        guard status == noErr, let created = conv else {
            throw AudioPipelineError.audioUnitConfigFailed(
                "Input Resampler (\(Int(inputSampleRate))Hz->48kHz)",
                status
            )
        }
        var quality = kAudioConverterQuality_High
        _ = AudioConverterSetProperty(
            created,
            kAudioConverterSampleRateConverterQuality,
            UInt32(MemoryLayout<UInt32>.size),
            &quality
        )
        audioConverter = created
    }

    private func setupInputUnit(deviceID: AudioDeviceID, useVoiceProcessingAEC: Bool) throws {
        if useVoiceProcessingAEC {
            do {
                try configureInputUnit(deviceID: deviceID, useVoiceProcessingAEC: true)
                return
            } catch {
                // Gracefully fall back to standard HALOutput if VoiceProcessingIO is unsupported on this device
                if let failed = inputUnit {
                    AudioUnitUninitialize(failed)
                    AudioComponentInstanceDispose(failed)
                    inputUnit = nil
                }
            }
        }
        try configureInputUnit(deviceID: deviceID, useVoiceProcessingAEC: false)
    }

    private func configureInputUnit(deviceID: AudioDeviceID, useVoiceProcessingAEC: Bool) throws {
        let unit = try createHALUnit(useVoiceProcessingAEC: useVoiceProcessingAEC)
        inputUnit = unit

        var enableIO: UInt32 = 1
        var disableIO: UInt32 = 0

        try check(
            AudioUnitSetProperty(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, 1, &enableIO, 4),
            step: "Input EnableIO(bus 1)"
        )
        try check(
            AudioUnitSetProperty(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output, 0, &disableIO, 4),
            step: "Input DisableIO(bus 0)"
        )

        var devID = deviceID
        try check(
            AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &devID, UInt32(MemoryLayout<AudioDeviceID>.size)),
            step: "Input CurrentDevice"
        )

        var maxFrames = Self.maxFramesPerSlice
        try check(
            AudioUnitSetProperty(unit, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &maxFrames, 4),
            step: "Input MaxFramesPerSlice"
        )

        // Query the device's native hardware format (e.g. 16/24 kHz mono on Bluetooth HFP
        // like DJI Mic 2 / AirPods, or 48 kHz 2-ch stereo on USB-C DJI Mic).
        // Input-only AUHAL does not resample mismatched hardware sample rates reliably,
        // so we capture at the native hardware rate/channels and convert to 48 kHz mono in software.
        var hwFormat = AudioStreamBasicDescription()
        var hwSize = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        let hwStatus = AudioUnitGetProperty(
            unit,
            kAudioUnitProperty_StreamFormat,
            kAudioUnitScope_Input,
            1,
            &hwFormat,
            &hwSize
        )
        let nativeRate = (hwStatus == noErr && hwFormat.mSampleRate > 0) ? hwFormat.mSampleRate : Self.sampleRate
        let nativeChannels = (hwStatus == noErr && hwFormat.mChannelsPerFrame > 0)
            ? max(1, min(Self.maxInputChannels, Int(hwFormat.mChannelsPerFrame)))
            : 1

        let clientRate = useVoiceProcessingAEC ? Self.sampleRate : nativeRate
        let clientChannels = useVoiceProcessingAEC ? 1 : nativeChannels
        inputSampleRate = clientRate
        inputChannels = clientChannels

        var format = makeFloatFormat(
            sampleRate: clientRate,
            channels: UInt32(clientChannels),
            interleaved: true
        )
        try check(
            AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 1, &format, UInt32(MemoryLayout<AudioStreamBasicDescription>.size)),
            step: "Input StreamFormat"
        )

        var callback = AURenderCallbackStruct(
            inputProc: inputRenderCallback,
            inputProcRefCon: Unmanaged.passUnretained(self).toOpaque()
        )
        try check(
            AudioUnitSetProperty(unit, kAudioOutputUnitProperty_SetInputCallback, kAudioUnitScope_Global, 0, &callback, UInt32(MemoryLayout<AURenderCallbackStruct>.size)),
            step: "Input Callback"
        )

        try check(AudioUnitInitialize(unit), step: "Input Initialize")
    }

    private func setupOutputUnit(deviceID: AudioDeviceID, channels: Int) throws {
        let unit = try createHALUnit()
        outputUnit = unit

        var enableIO: UInt32 = 1
        var disableIO: UInt32 = 0

        try check(
            AudioUnitSetProperty(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output, 0, &enableIO, 4),
            step: "Output EnableIO(bus 0)"
        )
        try check(
            AudioUnitSetProperty(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, 1, &disableIO, 4),
            step: "Output DisableIO(bus 1)"
        )

        var devID = deviceID
        try check(
            AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &devID, UInt32(MemoryLayout<AudioDeviceID>.size)),
            step: "Output CurrentDevice"
        )

        var maxFrames = Self.maxFramesPerSlice
        try check(
            AudioUnitSetProperty(unit, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &maxFrames, 4),
            step: "Output MaxFramesPerSlice"
        )

        var format = makeFloatFormat(channels: UInt32(channels))
        try check(
            AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &format, UInt32(MemoryLayout<AudioStreamBasicDescription>.size)),
            step: "Output StreamFormat"
        )

        var callback = AURenderCallbackStruct(
            inputProc: outputRenderCallback,
            inputProcRefCon: Unmanaged.passUnretained(self).toOpaque()
        )
        try check(
            AudioUnitSetProperty(unit, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &callback, UInt32(MemoryLayout<AURenderCallbackStruct>.size)),
            step: "Output RenderCallback"
        )

        try check(AudioUnitInitialize(unit), step: "Output Initialize")
    }

    private func check(_ status: OSStatus, step: String) throws {
        if status != noErr {
            throw AudioPipelineError.audioUnitConfigFailed(step, status)
        }
    }

    // MARK: - Real-Time Callbacks

    fileprivate func handleInput(
        ioActionFlags: UnsafeMutablePointer<AudioUnitRenderActionFlags>,
        inTimeStamp: UnsafePointer<AudioTimeStamp>,
        inBusNumber: UInt32,
        inNumberFrames: UInt32
    ) -> OSStatus {
        guard let unit = inputUnit, let inRing = inputRing else { return noErr }
        let frames = Int(inNumberFrames)
        let ch = max(1, min(Self.maxInputChannels, inputChannels))
        guard frames > 0, frames <= inputScratchCapacity, frames * ch <= inputRawScratchCapacity else {
            return noErr
        }

        var bufferList = AudioBufferList(
            mNumberBuffers: 1,
            mBuffers: AudioBuffer(
                mNumberChannels: UInt32(ch),
                mDataByteSize: UInt32(frames * ch * MemoryLayout<Float>.size),
                mData: inputRawScratch
            )
        )

        let status = AudioUnitRender(unit, ioActionFlags, inTimeStamp, inBusNumber, inNumberFrames, &bufferList)
        guard status == noErr else { return status }

        if ch == 1 {
            _ = mf_ring_write(inRing, inputRawScratch, frames)
        } else {
            let selectedChannel = configLock.withLock { $0.inputChannelIndex }
            if selectedChannel >= 0 && selectedChannel < ch {
                for f in 0..<frames {
                    inputScratch[f] = inputRawScratch[f * ch + selectedChannel]
                }
            } else {
                // Downmix all hardware channels to mono so both TX1 (L) and TX2 (R) are preserved.
                let invCh = 1.0 / Float(ch)
                for f in 0..<frames {
                    var sum: Float = 0
                    let base = f * ch
                    for c in 0..<ch {
                        sum += inputRawScratch[base + c]
                    }
                    inputScratch[f] = sum * invCh
                }
            }
            _ = mf_ring_write(inRing, inputScratch, frames)
        }

        if mf_ring_available_read(inRing) >= inputMinFramesForSignal {
            inputSemaphore.signal()
        }
        return noErr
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
        guard let inRing = inputRing, let df = denoiser else { return }
        let shm = sharedMemory
        let outRing = outputRing
        let conv = audioConverter
        let inRate = inputSampleRate
        let n = frameSize
        let minInputNeeded = conv != nil
            ? max(1, Int(ceil(Double(n) * inRate / Self.sampleRate))) + 32
            : n
        let maxInputBacklog = max(minInputNeeded * 8, n * 6)
        let targetInputBacklog = minInputNeeded * 2
        var inFrame = [Float](repeating: 0, count: n)
        var outFrame = [Float](repeating: 0, count: n)
        var driftFrame = [Float](repeating: 0, count: n + 1)
        let initCfg = configLock.withLock { $0 }
        var lastAtten: Float = initCfg.attenuationLimitDB
        var lastVad: Bool = initCfg.vadGateEnabled
        var lastDeReverb: Bool = initCfg.deReverbEnabled
        var currentInputGainLinear: Float = powf(10.0, initCfg.inputGainDB / 20.0)
        var speechLoudnessRMS: Float = 0.1259 // Smoothed ~350 ms speech loudness tracker (-18 dBFS)
        var levelerGain: Float = 1.0
        var muteGain: Float = initCfg.isMuted ? 0.0 : 1.0
        hpf80.reset()
        proximityGate.reset()
        voiceprintBVC?.reset()
        referenceAEC?.reset()
        roomDeReverb.reset()
        voiceConditioner.reset()

        var convCtx = InputConverterContext(
            ring: inRing,
            scratch: converterScratch,
            scratchCapacity: Self.converterScratchCapacity
        )

        while isRunning {
            _ = inputSemaphore.wait(timeout: .now() + .milliseconds(50))
            if !isRunning { break }

            while mf_ring_available_read(inRing) >= minInputNeeded && isRunning {
                let avail = mf_ring_available_read(inRing)
                if avail > maxInputBacklog {
                    _ = mf_ring_discard(inRing, avail - targetInputBacklog)
                }

                if let conv = conv {
                    var ioPackets = UInt32(n)
                    let convStatus = inFrame.withUnsafeMutableBufferPointer { buf -> OSStatus in
                        var outBufList = AudioBufferList(
                            mNumberBuffers: 1,
                            mBuffers: AudioBuffer(
                                mNumberChannels: 1,
                                mDataByteSize: UInt32(n * MemoryLayout<Float>.size),
                                mData: buf.baseAddress
                            )
                        )
                        return withUnsafeMutablePointer(to: &convCtx) { ctxPtr in
                            AudioConverterFillComplexBuffer(
                                conv,
                                inputConverterDataProc,
                                ctxPtr,
                                &ioPackets,
                                &outBufList,
                                nil
                            )
                        }
                    }
                    if (convStatus != noErr && convStatus != kConverterNoMoreDataErr) || Int(ioPackets) < n {
                        break
                    }
                } else {
                    let got = inFrame.withUnsafeMutableBufferPointer { buf in
                        mf_ring_read(inRing, buf.baseAddress, n)
                    }
                    if got < n { break }
                }

                let cfg = configLock.withLock { $0 }
                if abs(cfg.attenuationLimitDB - lastAtten) > 0.25 {
                    mf_df_set_atten_lim(df, cfg.attenuationLimitDB)
                    lastAtten = cfg.attenuationLimitDB
                }
                if cfg.vadGateEnabled != lastVad {
                    mf_df_set_vad_gate(df, cfg.vadGateEnabled, cfg.vadThresholdDB)
                    lastVad = cfg.vadGateEnabled
                }

                // 1. Pre-denoiser per-device Input Gain (-12..+24 dB) with smooth ramp & soft-clip safety
                let targetInputGainLinear = powf(10.0, cfg.inputGainDB / 20.0)
                if abs(currentInputGainLinear - 1.0) > 1e-4 || abs(targetInputGainLinear - 1.0) > 1e-4 {
                    let invN = 1.0 / Float(n)
                    let delta = targetInputGainLinear - currentInputGainLinear
                    for i in 0..<n {
                        let g = currentInputGainLinear + (Float(i) * invN) * delta
                        inFrame[i] = Self.softLimit(inFrame[i] * g)
                    }
                    currentInputGainLinear = targetInputGainLinear
                }

                let inRMS = computeRMS(inFrame)
                let snr: Float

                if cfg.noiseCancellationEnabled {
                    // 1b. Pre-AI 80 Hz High-Pass Filter (strips desk thumps, plosives & AC rumble)
                    hpf80.process(&inFrame)

                    // 1b2. Full-band 48 kHz Reference AEC (when Muffle Speaker is active)
                    if cfg.echoCancellationEnabled {
                        referenceAEC?.processMicFrame(&inFrame)
                    }

                    snr = inFrame.withUnsafeBufferPointer { inBuf in
                        outFrame.withUnsafeMutableBufferPointer { outBuf in
                            mf_df_process(df, inBuf.baseAddress, outBuf.baseAddress)
                        }
                    }

                    // 1c. Voiceprint BVC (if enrolled) or fallback Adaptive Proximity Gate
                    let handledByVoiceprint = voiceprintBVC?.process(
                        &outFrame,
                        snrDB: snr,
                        enabled: cfg.focusVoiceEnabled
                    ) ?? false
                    if !handledByVoiceprint {
                        proximityGate.process(&outFrame, snrDB: snr, enabled: cfg.focusVoiceEnabled)
                    }

                    // 1d. 3-Band Frequency-Dependent Room De-Reverb
                    if cfg.deReverbEnabled {
                        if !lastDeReverb {
                            roomDeReverb.reset()
                        }
                        roomDeReverb.process(&outFrame)
                    }
                    lastDeReverb = cfg.deReverbEnabled

                    // 1e. Broadcast Studio Voice Conditioning (subtle EQ + split-band De-Esser)
                    voiceConditioner.process(&outFrame, mode: cfg.voiceToneMode)
                } else {
                    outFrame = inFrame
                    snr = 0
                    lastDeReverb = false
                }

                // 2. Post-denoiser Broadcast Voice Leveler (smoothed ~350 ms loudness + deadband,
                //    zero syllable-to-syllable volume pumping while still compensating near vs. far mic distance)
                let postRMS = computeRMS(outFrame)
                let nextLevelerGain: Float
                if cfg.agcEnabled {
                    let speechActive = cfg.noiseCancellationEnabled
                        ? (snr >= -4.0 && postRMS >= 0.004)
                        : (postRMS >= 0.006)
                    if speechActive {
                        // Track long-term speech loudness over ~350 ms (not single 10 ms syllables)
                        let envCoeff: Float = postRMS > speechLoudnessRMS ? 0.06 : 0.025
                        speechLoudnessRMS += envCoeff * (postRMS - speechLoudnessRMS)

                        let targetRMS: Float = 0.1259 // -18 dBFS
                        let deadbandLow: Float = targetRMS * 0.75  // -2.5 dB
                        let deadbandHigh: Float = targetRMS * 1.33 // +2.5 dB

                        if speechLoudnessRMS < deadbandLow || speechLoudnessRMS > deadbandHigh {
                            let desired = min(5.62, max(0.355, targetRMS / max(0.004, speechLoudnessRMS))) // -9 dB .. +15 dB
                            let coeff: Float = desired < levelerGain ? 0.04 : 0.015 // ~250 ms down, ~650 ms up
                            nextLevelerGain = levelerGain + coeff * (desired - levelerGain)
                        } else {
                            // Inside ±2.5 dB sweet spot: keep gain rock-steady
                            nextLevelerGain = levelerGain
                        }
                    } else {
                        nextLevelerGain = levelerGain
                    }
                } else {
                    speechLoudnessRMS = 0.1259
                    nextLevelerGain = levelerGain + 0.12 * (1.0 - levelerGain)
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

                // 3. Optional 5-second Before / After A/B recorder tap (pre-mute)
                abRecorder?.appendFrame(raw: inFrame, cleaned: outFrame)

                // 4. Smooth 10 ms click-free Quick Mute fade
                let targetMuteGain: Float = cfg.isMuted ? 0.0 : 1.0
                if muteGain != targetMuteGain || targetMuteGain == 0.0 {
                    if muteGain == 0.0 && targetMuteGain == 0.0 {
                        for i in 0..<n { outFrame[i] = 0.0 }
                    } else {
                        let invN = 1.0 / Float(n)
                        let delta = targetMuteGain - muteGain
                        for i in 0..<n {
                            outFrame[i] *= muteGain + (Float(i) * invN) * delta
                        }
                        muteGain = targetMuteGain
                    }
                }

                let outRMS = computeRMS(outFrame)
                let inBufferedMs = (Double(mf_ring_available_read(inRing)) / inRate) * 1000.0
                var outBufferedSamples = 0

                if let shm = shm {
                    // 100% race-free SPSC producer with micro clock-drift compensation (479/480/481 samples):
                    // Never mutates consumer's read_idx (no mf_shm_discard race with Muffle.driver),
                    // and smoothly absorbs USB/Bluetooth crystal clock drift without clicks or OBS underruns.
                    let queued = mf_shm_available_read(shm)
                    let clientActive = mf_shm_get_client_active(shm) > 0
                    if queued <= n * 12 { // <= 120 ms (skip writing only if no client is draining)
                        let writeLen = Self.driftAdjustedFrame(
                            src: outFrame,
                            dst: &driftFrame,
                            queued: queued,
                            lowWater: clientActive ? (n * 3) : 0,   // < 30 ms -> +1 sample (0.02 ms)
                            highWater: n * 6                         // > 60 ms -> -1 sample (0.02 ms)
                        )
                        _ = driftFrame.withUnsafeBufferPointer { buf in
                            mf_shm_write(shm, buf.baseAddress, writeLen)
                        }
                    }
                    mf_shm_update_heartbeat(shm, mf_shm_now_ns())
                    outBufferedSamples += mf_shm_available_read(shm)
                }

                if let outRing = outRing {
                    // Race-free SPSC write with micro clock-drift compensation for Test Mic / fallback output
                    let queued = mf_ring_available_read(outRing)
                    if queued <= n * 10 {
                        let writeLen = Self.driftAdjustedFrame(
                            src: outFrame,
                            dst: &driftFrame,
                            queued: queued,
                            lowWater: n * 2,  // < 20 ms -> +1 sample
                            highWater: n * 5  // > 50 ms -> -1 sample
                        )
                        _ = driftFrame.withUnsafeBufferPointer { buf in
                            mf_ring_write(outRing, buf.baseAddress, writeLen)
                        }
                    }
                    if shm == nil {
                        outBufferedSamples += mf_ring_available_read(outRing)
                    }
                }

                let latencyMs = inBufferedMs + (Double(outBufferedSamples) / Self.sampleRate) * 1000.0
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

    /// Produces a 479-, 480-, or 481-sample frame to smoothly absorb clock drift between
    /// any physical mic (USB/Bluetooth/XLR) and the macOS virtual driver host clock (~0.02 ms/frame).
    private static func driftAdjustedFrame(
        src: [Float],
        dst: inout [Float],
        queued: Int,
        lowWater: Int,
        highWater: Int
    ) -> Int {
        let n = src.count
        if lowWater > 0 && queued < lowWater && n >= 2 {
            // Insert 1 linearly interpolated sample at the midpoint (+1 sample = +0.02 ms)
            let mid = n / 2
            for i in 0..<mid { dst[i] = src[i] }
            dst[mid] = 0.5 * (src[mid - 1] + src[mid])
            for i in mid..<n { dst[i + 1] = src[i] }
            return n + 1
        } else if queued > highWater && n >= 3 {
            // Blend 2 midpoint samples into 1 (-1 sample = -0.02 ms)
            let mid = n / 2
            for i in 0..<mid { dst[i] = src[i] }
            dst[mid] = 0.5 * (src[mid] + src[mid + 1])
            for i in (mid + 2)..<n { dst[i - 1] = src[i] }
            return n - 1
        } else {
            for i in 0..<n { dst[i] = src[i] }
            return n
        }
    }

    private func computeRMS(_ samples: [Float]) -> Float {
        var rms: Float = 0
        vDSP_rmsqv(samples, 1, &rms, vDSP_Length(samples.count))
        return rms
    }

    /// Transparent soft-knee peak limiter: linear below -1 dBFS (0.89125), smooth tanh ceiling at -0.3 dBFS.
    @inline(__always)
    private static func softLimit(_ sample: Float) -> Float {
        let threshold: Float = 0.89125
        let ceiling: Float = 0.96605
        let headroom: Float = ceiling - threshold
        let absS = abs(sample)
        if absS <= threshold {
            return sample
        }
        let excess = (absS - threshold) / headroom
        let limited = threshold + headroom * tanhf(excess)
        return sample < 0 ? -limited : limited
    }

    // MARK: - Active Device Health Listeners (Bluetooth / Sample-Rate Recovery)

    private func installDeviceHealthListeners(deviceID: AudioDeviceID) {
        removeDeviceHealthListeners()
        monitoredInputDeviceID = deviceID

        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let self, self.isRunning else { return }
            self.onDeviceInterrupted?()
        }
        deviceHealthListenerBlock = block

        var srAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var aliveAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsAlive,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectAddPropertyListenerBlock(deviceID, &srAddr, DispatchQueue.main, block)
        AudioObjectAddPropertyListenerBlock(deviceID, &aliveAddr, DispatchQueue.main, block)
    }

    private func removeDeviceHealthListeners() {
        guard let devID = monitoredInputDeviceID, let block = deviceHealthListenerBlock else { return }
        var srAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var aliveAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsAlive,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectRemovePropertyListenerBlock(devID, &srAddr, DispatchQueue.main, block)
        AudioObjectRemovePropertyListenerBlock(devID, &aliveAddr, DispatchQueue.main, block)
        monitoredInputDeviceID = nil
        deviceHealthListenerBlock = nil
    }
}

private let kConverterNoMoreDataErr: OSStatus = 0x6E6F_6461 // 'noda'

private struct InputConverterContext {
    let ring: OpaquePointer
    let scratch: UnsafeMutablePointer<Float>
    let scratchCapacity: Int
}

private func inputConverterDataProc(
    _: AudioConverterRef,
    ioNumberDataPackets: UnsafeMutablePointer<UInt32>,
    ioData: UnsafeMutablePointer<AudioBufferList>,
    _: UnsafeMutablePointer<UnsafeMutablePointer<AudioStreamPacketDescription>?>?,
    inUserData: UnsafeMutableRawPointer?
) -> OSStatus {
    guard let userData = inUserData else {
        ioNumberDataPackets.pointee = 0
        return kConverterNoMoreDataErr
    }
    let ctx = userData.assumingMemoryBound(to: InputConverterContext.self).pointee
    let requested = max(1, min(Int(ioNumberDataPackets.pointee), ctx.scratchCapacity))
    let got = mf_ring_read(ctx.ring, ctx.scratch, requested)
    if got <= 0 {
        ioNumberDataPackets.pointee = 0
        ioData.pointee.mBuffers.mDataByteSize = 0
        return kConverterNoMoreDataErr
    }
    ioNumberDataPackets.pointee = UInt32(got)
    ioData.pointee.mBuffers.mNumberChannels = 1
    ioData.pointee.mBuffers.mDataByteSize = UInt32(got * MemoryLayout<Float>.size)
    ioData.pointee.mBuffers.mData = UnsafeMutableRawPointer(ctx.scratch)
    return noErr
}

private func inputRenderCallback(
    inRefCon: UnsafeMutableRawPointer,
    ioActionFlags: UnsafeMutablePointer<AudioUnitRenderActionFlags>,
    inTimeStamp: UnsafePointer<AudioTimeStamp>,
    inBusNumber: UInt32,
    inNumberFrames: UInt32,
    ioData: UnsafeMutablePointer<AudioBufferList>?
) -> OSStatus {
    let pipeline = Unmanaged<AudioPipeline>.fromOpaque(inRefCon).takeUnretainedValue()
    return pipeline.handleInput(
        ioActionFlags: ioActionFlags,
        inTimeStamp: inTimeStamp,
        inBusNumber: inBusNumber,
        inNumberFrames: inNumberFrames
    )
}

private func outputRenderCallback(
    inRefCon: UnsafeMutableRawPointer,
    ioActionFlags: UnsafeMutablePointer<AudioUnitRenderActionFlags>,
    inTimeStamp: UnsafePointer<AudioTimeStamp>,
    inBusNumber: UInt32,
    inNumberFrames: UInt32,
    ioData: UnsafeMutablePointer<AudioBufferList>?
) -> OSStatus {
    let pipeline = Unmanaged<AudioPipeline>.fromOpaque(inRefCon).takeUnretainedValue()
    return pipeline.handleOutput(inNumberFrames: inNumberFrames, ioData: ioData)
}
