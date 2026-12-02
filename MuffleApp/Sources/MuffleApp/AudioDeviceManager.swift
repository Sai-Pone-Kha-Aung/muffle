import CoreAudio
import Foundation

struct AudioDeviceInfo: Identifiable, Hashable {
    static let muffleMicUID = "com.muffle.driver.microphone"
    static let muffleSpeakerUID = "com.muffle.driver.speaker"

    let id: AudioDeviceID
    let uid: String
    let name: String
    let inputChannels: Int
    let outputChannels: Int
    let nominalSampleRate: Double

    var isMuffleMic: Bool {
        uid == Self.muffleMicUID || name == "Muffle Microphone"
    }

    var isMuffleSpeaker: Bool {
        uid == Self.muffleSpeakerUID || name == "Muffle Speaker"
    }

    var isMuffleDriver: Bool {
        isMuffleMic || isMuffleSpeaker
    }

    var isBlackHole: Bool {
        name.localizedCaseInsensitiveContains("blackhole")
    }

    var isLikelyVirtual: Bool {
        let lower = name.lowercased()
        return isMuffleDriver
            || lower.contains("blackhole")
            || lower.contains("krisp")
            || lower.contains("muffle")
            || lower.contains("loopback")
            || lower.contains("virtual")
            || lower.contains("teams")
            || lower.contains("nonoise")
    }
}

final class AudioDeviceManager: ObservableObject {
    @Published private(set) var inputDevices: [AudioDeviceInfo] = []
    @Published private(set) var outputDevices: [AudioDeviceInfo] = []
    @Published private(set) var hasMuffleMicDriver: Bool = false
    @Published private(set) var hasMuffleSpeakerDriver: Bool = false
    @Published private(set) var systemDefaultPhysicalInputID: AudioDeviceID?
    @Published private(set) var systemDefaultPhysicalOutputID: AudioDeviceID?

    var hasMuffleDriver: Bool {
        hasMuffleMicDriver
    }

    private var devicesListenerBlock: AudioObjectPropertyListenerBlock?
    private var defaultInputListenerBlock: AudioObjectPropertyListenerBlock?
    private var defaultOutputListenerBlock: AudioObjectPropertyListenerBlock?

    init() {
        refreshDevices()
        installListeners()
    }

    deinit {
        removeListeners()
    }

    func refreshDevices() {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &dataSize
        ) == noErr else {
            return
        }

        let deviceCount = Int(dataSize) / MemoryLayout<AudioDeviceID>.size
        var deviceIDs = [AudioDeviceID](repeating: 0, count: deviceCount)
        guard AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &dataSize,
            &deviceIDs
        ) == noErr else {
            return
        }

        var inputs: [AudioDeviceInfo] = []
        var outputs: [AudioDeviceInfo] = []
        var foundMic = false
        var foundSpeaker = false

        for id in deviceIDs {
            guard let name = getStringProperty(deviceID: id, selector: kAudioObjectPropertyName),
                  let uid = getStringProperty(deviceID: id, selector: kAudioDevicePropertyDeviceUID) else {
                continue
            }
            let inCh = getChannelCount(deviceID: id, scope: kAudioDevicePropertyScopeInput)
            let outCh = getChannelCount(deviceID: id, scope: kAudioDevicePropertyScopeOutput)
            let sr = getNominalSampleRate(deviceID: id)

            let info = AudioDeviceInfo(
                id: id,
                uid: uid,
                name: name,
                inputChannels: inCh,
                outputChannels: outCh,
                nominalSampleRate: sr
            )

            if info.isMuffleMic {
                foundMic = true
                continue // Never allow feeding Muffle Microphone into itself
            }
            if info.isMuffleSpeaker {
                foundSpeaker = true
                continue // Never allow feeding Muffle Speaker into itself
            }

            if inCh > 0 { inputs.append(info) }
            if outCh > 0 { outputs.append(info) }
        }

        inputs.sort { lhs, rhs in
            if lhs.isLikelyVirtual != rhs.isLikelyVirtual {
                return !lhs.isLikelyVirtual
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
        outputs.sort { lhs, rhs in
            if lhs.isLikelyVirtual != rhs.isLikelyVirtual {
                return !lhs.isLikelyVirtual
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }

        let resolvedDefaultIn = resolvePhysicalDefault(rawDefaultID: defaultInputDeviceID(), candidates: inputs)
        let resolvedDefaultOut = resolvePhysicalDefault(rawDefaultID: defaultOutputDeviceID(), candidates: outputs)

        DispatchQueue.main.async {
            self.inputDevices = inputs
            self.outputDevices = outputs
            self.hasMuffleMicDriver = foundMic
            self.hasMuffleSpeakerDriver = foundSpeaker
            self.systemDefaultPhysicalInputID = resolvedDefaultIn
            self.systemDefaultPhysicalOutputID = resolvedDefaultOut
        }
    }

    private func resolvePhysicalDefault(rawDefaultID: AudioDeviceID?, candidates: [AudioDeviceInfo]) -> AudioDeviceID? {
        if let raw = rawDefaultID,
           let match = candidates.first(where: { $0.id == raw && !$0.isLikelyVirtual }) {
            return match.id
        }
        return candidates.first(where: { !$0.isLikelyVirtual })?.id ?? candidates.first?.id
    }

    func defaultInputDeviceID() -> AudioDeviceID? {
        getSystemDeviceID(selector: kAudioHardwarePropertyDefaultInputDevice)
    }

    func defaultOutputDeviceID() -> AudioDeviceID? {
        getSystemDeviceID(selector: kAudioHardwarePropertyDefaultOutputDevice)
    }

    private func getSystemDeviceID(selector: AudioObjectPropertySelector) -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var deviceID = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size,
            &deviceID
        )
        return status == noErr && deviceID != 0 ? deviceID : nil
    }

    // MARK: - Core Audio Property Helpers

    private func getStringProperty(deviceID: AudioDeviceID, selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var cfStr: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &cfStr)
        guard status == noErr, let str = cfStr?.takeRetainedValue() else {
            return nil
        }
        return str as String
    }

    private func getChannelCount(deviceID: AudioDeviceID, scope: AudioObjectPropertyScope) -> Int {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(deviceID, &address, 0, nil, &size) == noErr,
              size > 0 else {
            return 0
        }

        let rawPtr = UnsafeMutableRawPointer.allocate(
            byteCount: Int(size),
            alignment: MemoryLayout<AudioBufferList>.alignment
        )
        defer { rawPtr.deallocate() }

        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, rawPtr) == noErr else {
            return 0
        }

        let bufferList = UnsafeMutableAudioBufferListPointer(
            rawPtr.assumingMemoryBound(to: AudioBufferList.self)
        )
        return bufferList.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    private func getNominalSampleRate(deviceID: AudioDeviceID) -> Double {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var rate: Float64 = 48_000
        var size = UInt32(MemoryLayout<Float64>.size)
        _ = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &rate)
        return rate
    }

    // MARK: - System Device & Default Listeners

    private func installListeners() {
        devicesListenerBlock = addSystemListener(selector: kAudioHardwarePropertyDevices) { [weak self] in
            self?.refreshDevices()
        }
        defaultInputListenerBlock = addSystemListener(selector: kAudioHardwarePropertyDefaultInputDevice) { [weak self] in
            self?.refreshDevices()
        }
        defaultOutputListenerBlock = addSystemListener(selector: kAudioHardwarePropertyDefaultOutputDevice) { [weak self] in
            self?.refreshDevices()
        }
    }

    private func addSystemListener(selector: AudioObjectPropertySelector, handler: @escaping () -> Void) -> AudioObjectPropertyListenerBlock {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let block: AudioObjectPropertyListenerBlock = { _, _ in handler() }
        AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            DispatchQueue.main,
            block
        )
        return block
    }

    private func removeListeners() {
        removeSystemListener(selector: kAudioHardwarePropertyDevices, block: &devicesListenerBlock)
        removeSystemListener(selector: kAudioHardwarePropertyDefaultInputDevice, block: &defaultInputListenerBlock)
        removeSystemListener(selector: kAudioHardwarePropertyDefaultOutputDevice, block: &defaultOutputListenerBlock)
    }

    private func removeSystemListener(selector: AudioObjectPropertySelector, block: inout AudioObjectPropertyListenerBlock?) {
        guard let b = block else { return }
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectRemovePropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            DispatchQueue.main,
            b
        )
        block = nil
    }
}
