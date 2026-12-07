import AVFoundation
import Foundation
import os

enum ABRecorderState: Equatable {
    case idle
    case recording
    case ready
    case playing
}

/// Captures up to 5 seconds of paired raw (Before) and denoised (After) 48 kHz mono audio
/// in memory and plays them back in sample-accurate lockstep for instant A/B toggling.
final class ABRecorder {
    static let sampleRate: Double = 48_000.0
    static let maxDurationSeconds: Double = 5.0
    static let maxSamples: Int = Int(sampleRate * maxDurationSeconds)

    private struct CaptureState {
        var isRecording: Bool = false
        var raw: [Float] = []
        var cleaned: [Float] = []
    }

    private let captureLock = OSAllocatedUnfairLock(initialState: CaptureState())
    private var engine: AVAudioEngine?
    private var rawNode: AVAudioPlayerNode?
    private var cleanedNode: AVAudioPlayerNode?
    private var playbackGeneration: Int = 0

    var onRecordingProgress: ((Double) -> Void)?
    var onRecordingFinished: ((Bool) -> Void)?
    var onPlaybackFinished: (() -> Void)?

    var hasRecording: Bool {
        captureLock.withLock { !$0.raw.isEmpty && $0.raw.count == $0.cleaned.count }
    }

    var recordedDurationSeconds: Double {
        captureLock.withLock { Double($0.raw.count) / Self.sampleRate }
    }

    func startRecording() {
        stopPlayback()
        captureLock.withLock { s in
            s.raw.removeAll(keepingCapacity: true)
            s.cleaned.removeAll(keepingCapacity: true)
            s.raw.reserveCapacity(Self.maxSamples)
            s.cleaned.reserveCapacity(Self.maxSamples)
            s.isRecording = true
        }
    }

    func stopRecording() {
        let hasData = captureLock.withLock { s -> Bool in
            s.isRecording = false
            return !s.raw.isEmpty
        }
        DispatchQueue.main.async { [weak self] in
            self?.onRecordingFinished?(hasData)
        }
    }

    /// Called from the DSP worker thread with each 480-sample 48 kHz frame.
    func appendFrame(raw: [Float], cleaned: [Float]) {
        let result = captureLock.withLock { s -> (recorded: Bool, progress: Double, finished: Bool) in
            guard s.isRecording else { return (false, 0, false) }
            let remaining = Self.maxSamples - s.raw.count
            guard remaining > 0 else {
                s.isRecording = false
                return (true, 1.0, true)
            }
            let count = min(remaining, min(raw.count, cleaned.count))
            s.raw.append(contentsOf: raw[0..<count])
            s.cleaned.append(contentsOf: cleaned[0..<count])
            let progress = Double(s.raw.count) / Double(Self.maxSamples)
            let done = s.raw.count >= Self.maxSamples
            if done {
                s.isRecording = false
            }
            return (true, progress, done)
        }

        guard result.recorded else { return }
        DispatchQueue.main.async { [weak self] in
            self?.onRecordingProgress?(result.progress)
            if result.finished {
                self?.onRecordingFinished?(true)
            }
        }
    }

    func play(cleaned: Bool) throws {
        stopPlayback()

        let (rawCopy, cleanedCopy) = captureLock.withLock { ($0.raw, $0.cleaned) }
        let count = min(rawCopy.count, cleanedCopy.count)
        guard count > 0 else { return }

        guard let format = AVAudioFormat(standardFormatWithSampleRate: Self.sampleRate, channels: 1),
              let rawBuf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)),
              let cleanedBuf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)) else {
            return
        }

        rawBuf.frameLength = AVAudioFrameCount(count)
        cleanedBuf.frameLength = AVAudioFrameCount(count)

        if let dst = rawBuf.floatChannelData?[0] {
            rawCopy.withUnsafeBufferPointer { src in
                dst.update(from: src.baseAddress!, count: count)
            }
        }
        if let dst = cleanedBuf.floatChannelData?[0] {
            cleanedCopy.withUnsafeBufferPointer { src in
                dst.update(from: src.baseAddress!, count: count)
            }
        }

        let eng = AVAudioEngine()
        let rNode = AVAudioPlayerNode()
        let cNode = AVAudioPlayerNode()
        eng.attach(rNode)
        eng.attach(cNode)
        eng.connect(rNode, to: eng.mainMixerNode, format: format)
        eng.connect(cNode, to: eng.mainMixerNode, format: format)

        rNode.volume = cleaned ? 0.0 : 1.0
        cNode.volume = cleaned ? 1.0 : 0.0

        try eng.start()

        playbackGeneration += 1
        let gen = playbackGeneration

        rNode.scheduleBuffer(rawBuf, at: nil, options: [])
        cNode.scheduleBuffer(cleanedBuf, at: nil, options: []) { [weak self] in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.playbackGeneration == gen else { return }
                self.stopPlayback()
                self.onPlaybackFinished?()
            }
        }

        rNode.play()
        cNode.play()

        engine = eng
        rawNode = rNode
        cleanedNode = cNode
    }

    func setPlayCleaned(_ cleaned: Bool) {
        rawNode?.volume = cleaned ? 0.0 : 1.0
        cleanedNode?.volume = cleaned ? 1.0 : 0.0
    }

    func stopPlayback() {
        playbackGeneration += 1
        rawNode?.stop()
        cleanedNode?.stop()
        engine?.stop()
        rawNode = nil
        cleanedNode = nil
        engine = nil
    }

    func clear() {
        stopPlayback()
        captureLock.withLock { s in
            s.isRecording = false
            s.raw.removeAll(keepingCapacity: false)
            s.cleaned.removeAll(keepingCapacity: false)
        }
    }
}
