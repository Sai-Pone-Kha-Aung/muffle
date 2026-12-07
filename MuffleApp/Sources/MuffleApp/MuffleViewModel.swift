import AppKit
import AVFoundation
import CDeepFilter
import Combine
import CoreAudio
import Foundation
import ServiceManagement

enum MuffleTab: String, CaseIterable {
    case microphone = "Microphone"
    case speaker = "Speaker"
}

enum VoiceQualityPreset: String, CaseIterable {
    case natural = "Natural"
    case balanced = "Balanced"
    case crisp = "Crisp"

    var postFilterBeta: Float {
        switch self {
        case .natural:  return 0.0
        case .balanced: return 0.02
        case .crisp:    return 0.05
        }
    }

    var toneMode: Int {
        switch self {
        case .natural:  return 0
        case .balanced: return 1
        case .crisp:    return 2
        }
    }
}

enum PipelineRunMode: Equatable {
    case idle
    case sleeping
    case autoActive
    case manualActive

    var isRunning: Bool {
        self == .autoActive || self == .manualActive
    }
}

enum DriverHealthStatus: Equatable {
    case ready
    case outdated(installedVersion: UInt32)
    case notInstalled
}

struct MicDeviceProfile: Codable, Equatable {
    var voicePresetRaw: String = VoiceQualityPreset.balanced.rawValue
    var suppressionStrengthDB: Double = 100.0
    var vadGateEnabled: Bool = true
    var agcEnabled: Bool = true
    var deReverbEnabled: Bool = false
    var focusVoiceEnabled: Bool = false
    var echoCancelEnabled: Bool = false
    var inputChannelIndex: Int = -1
    var inputGainDB: Double = 0.0

    init(
        voicePresetRaw: String = VoiceQualityPreset.balanced.rawValue,
        suppressionStrengthDB: Double = 100.0,
        vadGateEnabled: Bool = true,
        agcEnabled: Bool = true,
        deReverbEnabled: Bool = false,
        focusVoiceEnabled: Bool = false,
        echoCancelEnabled: Bool = false,
        inputChannelIndex: Int = -1,
        inputGainDB: Double = 0.0
    ) {
        self.voicePresetRaw = voicePresetRaw
        self.suppressionStrengthDB = suppressionStrengthDB
        self.vadGateEnabled = vadGateEnabled
        self.agcEnabled = agcEnabled
        self.deReverbEnabled = deReverbEnabled
        self.focusVoiceEnabled = focusVoiceEnabled
        self.echoCancelEnabled = echoCancelEnabled
        self.inputChannelIndex = inputChannelIndex
        self.inputGainDB = inputGainDB
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        voicePresetRaw = try c.decodeIfPresent(String.self, forKey: .voicePresetRaw) ?? VoiceQualityPreset.balanced.rawValue
        suppressionStrengthDB = try c.decodeIfPresent(Double.self, forKey: .suppressionStrengthDB) ?? 100.0
        vadGateEnabled = try c.decodeIfPresent(Bool.self, forKey: .vadGateEnabled) ?? true
        agcEnabled = try c.decodeIfPresent(Bool.self, forKey: .agcEnabled) ?? true
        deReverbEnabled = try c.decodeIfPresent(Bool.self, forKey: .deReverbEnabled) ?? false
        focusVoiceEnabled = try c.decodeIfPresent(Bool.self, forKey: .focusVoiceEnabled) ?? false
        echoCancelEnabled = try c.decodeIfPresent(Bool.self, forKey: .echoCancelEnabled) ?? false
        inputChannelIndex = try c.decodeIfPresent(Int.self, forKey: .inputChannelIndex) ?? -1
        inputGainDB = try c.decodeIfPresent(Double.self, forKey: .inputGainDB) ?? 0.0
    }
}

@MainActor
final class MuffleViewModel: ObservableObject {
    private enum PrefKey {
        static let autoWake = "muffle.autoWakeEnabled"
        static let micNC = "muffle.micNoiseCancellationEnabled"
        static let micStrength = "muffle.micSuppressionStrengthDB"
        static let spkNC = "muffle.spkNoiseCancellationEnabled"
        static let spkStrength = "muffle.spkSuppressionStrengthDB"
        static let spkAgc = "muffle.spkAgcEnabled"
        static let inputUID = "muffle.selectedInputUID"
        static let outputUID = "muffle.selectedOutputUID"
        static let followSystemInput = "muffle.followSystemInput"
        static let followSystemOutput = "muffle.followSystemOutput"
        static let voicePreset = "muffle.voicePreset"
        static let vadGate = "muffle.vadGateEnabled"
        static let agc = "muffle.agcEnabled"
        static let deReverb = "muffle.deReverbEnabled"
        static let focusVoice = "muffle.focusVoiceEnabled"
        static let echoCancel = "muffle.echoCancellationEnabled"
        static let inputChannelByDeviceUID = "muffle.inputChannelByDeviceUID"
        static let inputGainByDeviceUID = "muffle.inputGainByDeviceUID"
        static let micProfilesByUID = "muffle.micProfilesByUID"
        static let protectBluetoothAudio = "muffle.protectBluetoothAudio"
        static let voiceprint = "muffle.speakerVoiceprint"
        static let hotkeyConfig = "muffle.hotkeyConfig"
        static let autoAppProfiles = "muffle.autoAppProfilesEnabled"
        static let onboardingCompleted = "muffle.onboardingCompleted"
    }

    static let automaticDeviceTag: AudioDeviceID = 0

    // MARK: - UI Tab
    @Published var selectedTab: MuffleTab = .microphone

    // MARK: - Driver Health
    @Published var driverHealth: DriverHealthStatus = .notInstalled
    @Published var isInstallingDriver: Bool = false

    // MARK: - Mic State
    @Published var micRunMode: PipelineRunMode = .idle
    @Published var micActiveClients: UInt32 = 0
    @Published var isMicNoiseCancellationEnabled: Bool {
        didSet {
            micPipeline.noiseCancellationEnabled = isMicNoiseCancellationEnabled
            defaults.set(isMicNoiseCancellationEnabled, forKey: PrefKey.micNC)
        }
    }
    @Published var micSuppressionStrengthDB: Double {
        didSet {
            micPipeline.attenuationLimitDB = Float(micSuppressionStrengthDB)
            defaults.set(micSuppressionStrengthDB, forKey: PrefKey.micStrength)
            saveActiveMicProfile()
        }
    }
    @Published var voicePreset: VoiceQualityPreset {
        didSet {
            micPipeline.voiceToneMode = voicePreset.toneMode
            defaults.set(voicePreset.rawValue, forKey: PrefKey.voicePreset)
            saveActiveMicProfile()
            if !isRestoringDevicePrefs {
                restartMicIfRunning()
            }
        }
    }
    @Published var isVadGateEnabled: Bool {
        didSet {
            micPipeline.vadGateEnabled = isVadGateEnabled
            defaults.set(isVadGateEnabled, forKey: PrefKey.vadGate)
            saveActiveMicProfile()
        }
    }
    @Published var isAgcEnabled: Bool {
        didSet {
            micPipeline.agcEnabled = isAgcEnabled
            defaults.set(isAgcEnabled, forKey: PrefKey.agc)
            saveActiveMicProfile()
        }
    }
    @Published var isDeReverbEnabled: Bool {
        didSet {
            micPipeline.deReverbEnabled = isDeReverbEnabled
            defaults.set(isDeReverbEnabled, forKey: PrefKey.deReverb)
            saveActiveMicProfile()
        }
    }
    @Published var isFocusVoiceEnabled: Bool {
        didSet {
            micPipeline.focusVoiceEnabled = isFocusVoiceEnabled
            defaults.set(isFocusVoiceEnabled, forKey: PrefKey.focusVoice)
            saveActiveMicProfile()
        }
    }
    @Published var isEchoCancellationEnabled: Bool {
        didSet {
            micPipeline.echoCancellationEnabled = isEchoCancellationEnabled
            defaults.set(isEchoCancellationEnabled, forKey: PrefKey.echoCancel)
            saveActiveMicProfile()
            if !isRestoringDevicePrefs && !referenceAEC.isReferenceActive {
                restartMicIfRunning()
            }
        }
    }
    @Published var isMicMuted: Bool = false {
        didSet {
            micPipeline.isMuted = isMicMuted
        }
    }
    /// -1 = Mix All channels; 0..<8 = specific 0-based hardware channel for the active mic.
    @Published var selectedInputChannel: Int = -1 {
        didSet {
            micPipeline.inputChannelIndex = selectedInputChannel
            saveActiveMicProfile()
        }
    }
    /// Pre-denoiser digital input gain in dB (-12...+24), saved per active mic UID.
    @Published var micInputGainDB: Double = 0.0 {
        didSet {
            let clamped = max(-12.0, min(24.0, micInputGainDB))
            if clamped != micInputGainDB {
                micInputGainDB = clamped
                return
            }
            micPipeline.inputGainDB = Float(clamped)
            saveActiveMicProfile()
        }
    }
    @Published var isMonitoringMic: Bool = false
    @Published var abState: ABRecorderState = .idle
    @Published var abRecordingProgress: Double = 0.0
    @Published var abPlayCleaned: Bool = true {
        didSet {
            abRecorder.setPlayCleaned(abPlayCleaned)
        }
    }

    // MARK: - Voiceprint BVC, Hotkeys/PTT, App Profiles & Onboarding
    @Published var hasEnrolledVoiceprint: Bool = false
    @Published var isEnrollingVoiceprint: Bool = false
    @Published var voiceprintEnrollProgress: Double = 0.0
    @Published var hotkeyConfig: HotkeyConfig {
        didSet {
            saveHotkeyConfig()
            setupGlobalHotkeys()
            if hotkeyConfig.pushToTalkEnabled {
                isMicMuted = true
            }
        }
    }
    @Published var isPushToTalkActive: Bool = false
    @Published var autoAppProfilesEnabled: Bool {
        didSet {
            defaults.set(autoAppProfilesEnabled, forKey: PrefKey.autoAppProfiles)
            updateAppProfileMonitor()
        }
    }
    @Published var activeAppProfileName: String? = nil
    @Published var showOnboarding: Bool = false
    @Published var showShortcutEditor: Bool = false
    @Published var micInputLevel: Float = 0
    @Published var micOutputLevel: Float = 0
    @Published var micEstimatedSNR: Float = 0
    @Published var micNoiseRemovedDB: Float = 0
    @Published var micLatencyMs: Double = 0

    // MARK: - Speaker State
    @Published var spkRunMode: PipelineRunMode = .idle
    @Published var spkActiveClients: UInt32 = 0
    @Published var isSpkNoiseCancellationEnabled: Bool {
        didSet {
            spkPipeline.noiseCancellationEnabled = isSpkNoiseCancellationEnabled
            defaults.set(isSpkNoiseCancellationEnabled, forKey: PrefKey.spkNC)
        }
    }
    @Published var spkSuppressionStrengthDB: Double {
        didSet {
            spkPipeline.attenuationLimitDB = Float(spkSuppressionStrengthDB)
            defaults.set(spkSuppressionStrengthDB, forKey: PrefKey.spkStrength)
        }
    }
    @Published var isSpkAgcEnabled: Bool {
        didSet {
            spkPipeline.agcEnabled = isSpkAgcEnabled
            defaults.set(isSpkAgcEnabled, forKey: PrefKey.spkAgc)
        }
    }
    @Published var spkInputLevel: Float = 0
    @Published var spkOutputLevel: Float = 0
    @Published var spkEstimatedSNR: Float = 0
    @Published var spkNoiseRemovedDB: Float = 0
    @Published var spkLatencyMs: Double = 0

    // MARK: - Shared Settings & Devices
    @Published var autoWakeEnabled: Bool {
        didSet {
            defaults.set(autoWakeEnabled, forKey: PrefKey.autoWake)
            handleAutoWakeSettingChanged()
        }
    }
    @Published var launchAtLogin: Bool = false
    @Published var protectBluetoothAudio: Bool {
        didSet {
            defaults.set(protectBluetoothAudio, forKey: PrefKey.protectBluetoothAudio)
            deviceManager.protectBluetoothHeadphoneQuality = protectBluetoothAudio
        }
    }

    /// 0 (`automaticDeviceTag`) means "Automatic (Follow System Default)".
    @Published var inputPickerSelection: AudioDeviceID = 0 {
        didSet { handleInputSelectionChanged() }
    }
    @Published var outputPickerSelection: AudioDeviceID = 0 {
        didSet { handleOutputSelectionChanged() }
    }

    @Published var micPermissionGranted: Bool = false
    @Published var errorMessage: String?

    let deviceManager = AudioDeviceManager()
    private let defaults = UserDefaults.standard
    private let micPipeline = AudioPipeline()
    private let spkPipeline = SpeakerPipeline()
    private let abRecorder = ABRecorder()
    private let voiceprintBVC = VoiceprintBVC()
    private let referenceAEC = ReferenceAEC()
    private let appProfileMonitor = AppProfileMonitor()
    private let hotkeyManager = HotkeyManager()
    private var abStartedMicTemporarily = false
    private var voiceprintStartedMicTemporarily = false
    private var shmHandle: OpaquePointer?

    private var meterTimer: Timer?
    private var clientWatchTimer: Timer?
    private var micSleepGraceWorkItem: DispatchWorkItem?
    private var spkSleepGraceWorkItem: DispatchWorkItem?
    private var deviceRecoveryWorkItem: DispatchWorkItem?
    private var cancellables = Set<AnyCancellable>()

    // Sleep/Wake resume memory
    private var resumeMicManualAfterWake = false
    private var resumeSpkManualAfterWake = false
    private var isRestoringDevicePrefs = false

    var isMicRunning: Bool { micRunMode.isRunning }
    var isSpkRunning: Bool { spkRunMode.isRunning }
    var isAnyRunning: Bool { isMicRunning || isSpkRunning }

    var hasMuffleMicDriver: Bool { deviceManager.hasMuffleMicDriver }
    var hasMuffleSpeakerDriver: Bool { deviceManager.hasMuffleSpeakerDriver }

    var resolvedInputDeviceID: AudioDeviceID? {
        if inputPickerSelection == Self.automaticDeviceTag {
            return deviceManager.systemDefaultPhysicalInputID ?? deviceManager.inputDevices.first?.id
        }
        return inputPickerSelection
    }

    var resolvedOutputDeviceID: AudioDeviceID? {
        if outputPickerSelection == Self.automaticDeviceTag {
            return deviceManager.systemDefaultPhysicalOutputID ?? deviceManager.outputDevices.first?.id
        }
        return outputPickerSelection
    }

    var activeInputDevice: AudioDeviceInfo? {
        guard let id = resolvedInputDeviceID else { return nil }
        return deviceManager.inputDevices.first(where: { $0.id == id })
    }

    var activeInputChannelCount: Int {
        min(8, max(1, activeInputDevice?.inputChannels ?? 1))
    }

    var activeInputDeviceName: String {
        activeInputDevice?.name ?? "None"
    }

    var activeOutputDeviceName: String {
        guard let id = resolvedOutputDeviceID,
              let dev = deviceManager.outputDevices.first(where: { $0.id == id }) else {
            return "None"
        }
        return dev.name
    }

    init() {
        let d = UserDefaults.standard
        self.autoWakeEnabled = d.object(forKey: PrefKey.autoWake) as? Bool ?? true
        self.isMicNoiseCancellationEnabled = d.object(forKey: PrefKey.micNC) as? Bool ?? true
        self.micSuppressionStrengthDB = d.object(forKey: PrefKey.micStrength) as? Double ?? 100.0
        self.voicePreset = VoiceQualityPreset(rawValue: d.string(forKey: PrefKey.voicePreset) ?? "") ?? .balanced
        self.isVadGateEnabled = d.object(forKey: PrefKey.vadGate) as? Bool ?? true
        self.isAgcEnabled = d.object(forKey: PrefKey.agc) as? Bool ?? true
        self.isDeReverbEnabled = d.object(forKey: PrefKey.deReverb) as? Bool ?? false
        self.isFocusVoiceEnabled = d.object(forKey: PrefKey.focusVoice) as? Bool ?? false
        self.isEchoCancellationEnabled = d.object(forKey: PrefKey.echoCancel) as? Bool ?? false
        self.isSpkNoiseCancellationEnabled = d.object(forKey: PrefKey.spkNC) as? Bool ?? true
        self.spkSuppressionStrengthDB = d.object(forKey: PrefKey.spkStrength) as? Double ?? 100.0
        self.isSpkAgcEnabled = d.object(forKey: PrefKey.spkAgc) as? Bool ?? false
        self.protectBluetoothAudio = d.object(forKey: PrefKey.protectBluetoothAudio) as? Bool ?? true
        self.autoAppProfilesEnabled = d.object(forKey: PrefKey.autoAppProfiles) as? Bool ?? false
        if let hkData = d.data(forKey: PrefKey.hotkeyConfig),
           let decodedHK = try? JSONDecoder().decode(HotkeyConfig.self, from: hkData) {
            self.hotkeyConfig = decodedHK
        } else {
            self.hotkeyConfig = HotkeyConfig()
        }
        self.launchAtLogin = (SMAppService.mainApp.status == .enabled)
        self.showOnboarding = !(d.object(forKey: PrefKey.onboardingCompleted) as? Bool ?? false)

        deviceManager.protectBluetoothHeadphoneQuality = protectBluetoothAudio
        micPipeline.abRecorder = abRecorder
        micPipeline.voiceprintBVC = voiceprintBVC
        micPipeline.referenceAEC = referenceAEC
        spkPipeline.referenceAEC = referenceAEC

        if let vpData = d.data(forKey: PrefKey.voiceprint),
           let savedVP = try? JSONDecoder().decode(SpeakerVoiceprint.self, from: vpData) {
            voiceprintBVC.currentVoiceprint = savedVP
            hasEnrolledVoiceprint = true
        }
        if hotkeyConfig.pushToTalkEnabled {
            isMicMuted = true
        }
        setupABRecorderCallbacks()
        setupVoiceprintCallbacks()

        shmHandle = mf_shm_open(false)
        checkMicPermission()

        micPipeline.onDeviceInterrupted = { [weak self] in
            Task { @MainActor [weak self] in
                self?.scheduleDeviceRecovery()
            }
        }

        setupDeviceSubscriptions()
        restoreActiveInputDevicePrefs()
        setupSleepWakeObservers()
        setupGlobalHotkeys()
        updateAppProfileMonitor()
        startClientWatchTimer()
        refreshDriverHealth()
        updateIdleOrSleepingStates()
    }

    deinit {
        hotkeyManager.unregister()
        clientWatchTimer?.invalidate()
        meterTimer?.invalidate()
        micSleepGraceWorkItem?.cancel()
        spkSleepGraceWorkItem?.cancel()
        deviceRecoveryWorkItem?.cancel()
        if let shm = shmHandle {
            mf_shm_set_app_active(shm, false)
            mf_shm_spk_set_app_active(shm, false)
            mf_shm_close(shm)
        }
    }

    // MARK: - Driver Health & One-Click Install/Update

    func refreshDriverHealth() {
        guard hasMuffleMicDriver && hasMuffleSpeakerDriver else {
            driverHealth = hasMuffleMicDriver ? .outdated(installedVersion: 200) : .notInstalled
            return
        }
        if shmHandle == nil { shmHandle = mf_shm_open(false) }
        guard let shm = shmHandle else {
            driverHealth = .ready
            return
        }
        let ver = mf_shm_get_driver_version(shm)
        if ver >= DriverInstaller.expectedDriverVersion {
            driverHealth = .ready
        } else {
            driverHealth = .outdated(installedVersion: ver)
        }
    }

    func installOrUpdateDriver() {
        guard !isInstallingDriver else { return }
        isInstallingDriver = true
        errorMessage = nil

        let wasMicManual = (micRunMode == .manualActive)
        let wasSpkManual = (spkRunMode == .manualActive)
        stopAll()

        Task {
            do {
                try await DriverInstaller.installEmbeddedDriver()
                // Wait briefly for coreaudiod to finish restarting and re-registering devices
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                if let old = shmHandle {
                    mf_shm_close(old)
                    shmHandle = nil
                }
                shmHandle = mf_shm_open(false)
                deviceManager.refreshDevices()
                try? await Task.sleep(nanoseconds: 300_000_000)
                refreshDriverHealth()
                updateIdleOrSleepingStates()
                if wasMicManual { startMic(manual: true) }
                if wasSpkManual { startSpeaker(manual: true) }
            } catch {
                errorMessage = error.localizedDescription
            }
            isInstallingDriver = false
        }
    }

    // MARK: - Permissions & Launch at Login

    func checkMicPermission() {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            micPermissionGranted = true
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
                Task { @MainActor in
                    self?.micPermissionGranted = granted
                }
            }
        default:
            micPermissionGranted = false
        }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        errorMessage = nil
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLogin = (SMAppService.mainApp.status == .enabled)
        } catch {
            launchAtLogin = (SMAppService.mainApp.status == .enabled)
            errorMessage = "Launch at Login requires Muffle.app in /Applications (\(error.localizedDescription))."
        }
    }

    // MARK: - Mic Controls

    func toggleManualMic() {
        if isMicRunning {
            stopMic()
        } else {
            startMic(manual: true)
        }
    }

    func toggleMicMonitor() {
        isMonitoringMic.toggle()
        if isMonitoringMic {
            startMic(manual: true)
        } else if isMicRunning {
            restartMicIfRunning()
        }
    }

    func startMic(manual: Bool) {
        micSleepGraceWorkItem?.cancel()
        micSleepGraceWorkItem = nil
        errorMessage = nil

        guard micPermissionGranted else {
            checkMicPermission()
            errorMessage = "Microphone permission is required. Enable Muffle in System Settings > Privacy & Security > Microphone."
            isMonitoringMic = false
            return
        }
        guard let inID = resolvedInputDeviceID else {
            errorMessage = "No physical input microphone detected."
            isMonitoringMic = false
            return
        }

        let target: PipelineOutputTarget
        var monitorOut: (deviceID: AudioDeviceID, channels: Int)? = nil

        if hasMuffleMicDriver {
            if shmHandle == nil { shmHandle = mf_shm_open(false) }
            guard let shm = shmHandle else {
                errorMessage = AudioPipelineError.sharedMemoryUnavailable.localizedDescription
                return
            }
            target = .sharedMemory(shm)
            if isMonitoringMic, let outID = resolvedOutputDeviceID {
                let ch = deviceManager.outputDevices.first(where: { $0.id == outID })?.outputChannels ?? 2
                monitorOut = (outID, ch)
            }
        } else {
            guard let outID = resolvedOutputDeviceID else {
                errorMessage = "Install Muffle.driver or select a fallback output device."
                return
            }
            let ch = deviceManager.outputDevices.first(where: { $0.id == outID })?.outputChannels ?? 2
            target = .audioDevice(deviceID: outID, channels: ch)
        }

        micPipeline.noiseCancellationEnabled = isMicNoiseCancellationEnabled
        micPipeline.attenuationLimitDB = Float(micSuppressionStrengthDB)
        micPipeline.vadGateEnabled = isVadGateEnabled
        micPipeline.agcEnabled = isAgcEnabled
        micPipeline.deReverbEnabled = isDeReverbEnabled
        micPipeline.focusVoiceEnabled = isFocusVoiceEnabled
        micPipeline.echoCancellationEnabled = isEchoCancellationEnabled
        micPipeline.voiceToneMode = voicePreset.toneMode
        micPipeline.isMuted = isMicMuted
        micPipeline.inputChannelIndex = selectedInputChannel
        micPipeline.inputGainDB = Float(micInputGainDB)

        do {
            try micPipeline.start(
                inputDeviceID: inID,
                outputTarget: target,
                monitorOutput: monitorOut,
                postFilterBeta: voicePreset.postFilterBeta,
                echoCancellationEnabled: isEchoCancellationEnabled
            )
            micRunMode = manual ? .manualActive : .autoActive
            ensureMeterTimerRunning()
        } catch {
            errorMessage = error.localizedDescription
            isMonitoringMic = false
            updateIdleOrSleepingStates()
        }
    }

    func stopMic() {
        micSleepGraceWorkItem?.cancel()
        micSleepGraceWorkItem = nil
        isMonitoringMic = false
        if abState == .recording {
            abRecorder.stopRecording()
        }
        if isEnrollingVoiceprint {
            cancelVoiceprintEnrollment()
        }
        micPipeline.stop()
        micInputLevel = 0
        micOutputLevel = 0
        micEstimatedSNR = 0
        micNoiseRemovedDB = 0
        micLatencyMs = 0
        updateIdleOrSleepingStates()
        stopMeterTimerIfUnused()
    }

    func restartMicIfRunning() {
        guard isMicRunning else { return }
        startMic(manual: micRunMode == .manualActive)
    }

    // MARK: - Speaker Controls

    func openMicrophonePrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
            NSWorkspace.shared.open(url)
        }
    }

    func toggleManualSpeaker() {
        if isSpkRunning {
            stopSpeaker()
        } else {
            startSpeaker(manual: true)
        }
    }

    func startSpeaker(manual: Bool) {
        spkSleepGraceWorkItem?.cancel()
        spkSleepGraceWorkItem = nil
        errorMessage = nil

        guard hasMuffleSpeakerDriver else {
            errorMessage = "Click 'Install / Update Driver' to enable Muffle Speaker denoising."
            return
        }
        guard let outID = resolvedOutputDeviceID else {
            errorMessage = "No physical headphones or speakers detected."
            return
        }
        if shmHandle == nil { shmHandle = mf_shm_open(false) }
        guard let shm = shmHandle else {
            errorMessage = AudioPipelineError.sharedMemoryUnavailable.localizedDescription
            return
        }

        let ch = deviceManager.outputDevices.first(where: { $0.id == outID })?.outputChannels ?? 2
        spkPipeline.noiseCancellationEnabled = isSpkNoiseCancellationEnabled
        spkPipeline.attenuationLimitDB = Float(spkSuppressionStrengthDB)
        spkPipeline.agcEnabled = isSpkAgcEnabled

        do {
            try spkPipeline.start(shm: shm, outputDeviceID: outID, outputChannelCount: ch)
            spkRunMode = manual ? .manualActive : .autoActive
            ensureMeterTimerRunning()
        } catch {
            errorMessage = error.localizedDescription
            updateIdleOrSleepingStates()
        }
    }

    func stopSpeaker() {
        spkSleepGraceWorkItem?.cancel()
        spkSleepGraceWorkItem = nil
        spkPipeline.stop()
        spkInputLevel = 0
        spkOutputLevel = 0
        spkEstimatedSNR = 0
        spkNoiseRemovedDB = 0
        spkLatencyMs = 0
        updateIdleOrSleepingStates()
        stopMeterTimerIfUnused()
    }

    func restartSpeakerIfRunning() {
        guard isSpkRunning else { return }
        startSpeaker(manual: spkRunMode == .manualActive)
    }

    func stopAll() {
        stopMic()
        stopSpeaker()
    }

    // MARK: - 5-Second Before / After A/B Recorder

    private func setupABRecorderCallbacks() {
        abRecorder.onRecordingProgress = { [weak self] progress in
            Task { @MainActor [weak self] in
                self?.abRecordingProgress = progress
            }
        }
        abRecorder.onRecordingFinished = { [weak self] hasData in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.abRecordingProgress = hasData ? 1.0 : 0.0
                self.abState = hasData ? .ready : .idle
                if self.abStartedMicTemporarily {
                    self.abStartedMicTemporarily = false
                    if self.micRunMode == .manualActive && !self.isMonitoringMic {
                        self.stopMic()
                    }
                }
            }
        }
        abRecorder.onPlaybackFinished = { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.abState == .playing {
                    self.abState = self.abRecorder.hasRecording ? .ready : .idle
                }
            }
        }
    }

    func toggleABRecording() {
        if abState == .recording {
            abRecorder.stopRecording()
            return
        }

        abRecorder.stopPlayback()
        abRecordingProgress = 0.0
        abState = .recording

        if !isMicRunning {
            abStartedMicTemporarily = true
            startMic(manual: true)
            guard isMicRunning else {
                abStartedMicTemporarily = false
                abState = .idle
                return
            }
        } else {
            abStartedMicTemporarily = false
        }

        abRecorder.startRecording()
    }

    func toggleABPlayback() {
        if abState == .playing {
            abRecorder.stopPlayback()
            abState = abRecorder.hasRecording ? .ready : .idle
            return
        }
        guard abRecorder.hasRecording else { return }
        do {
            try abRecorder.play(cleaned: abPlayCleaned)
            abState = .playing
        } catch {
            errorMessage = "Could not play A/B sample: \(error.localizedDescription)"
            abState = .ready
        }
    }

    func clearABRecording() {
        abRecorder.clear()
        abRecordingProgress = 0.0
        abState = .idle
    }

    // MARK: - Voiceprint BVC Enrollment

    private func setupVoiceprintCallbacks() {
        voiceprintBVC.onEnrollmentProgress = { [weak self] progress in
            Task { @MainActor [weak self] in
                self?.voiceprintEnrollProgress = progress
            }
        }
        voiceprintBVC.onEnrollmentFinished = { [weak self] voiceprint in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isEnrollingVoiceprint = false
                self.voiceprintEnrollProgress = 0.0
                if let vp = voiceprint {
                    self.hasEnrolledVoiceprint = true
                    if let encoded = try? JSONEncoder().encode(vp) {
                        self.defaults.set(encoded, forKey: PrefKey.voiceprint)
                    }
                    self.isFocusVoiceEnabled = true
                } else {
                    self.errorMessage = "Could not detect enough speech during voice enrollment. Please speak normally for 5 seconds."
                }
                if self.voiceprintStartedMicTemporarily {
                    self.voiceprintStartedMicTemporarily = false
                    if self.micRunMode == .manualActive && !self.isMonitoringMic {
                        self.stopMic()
                    }
                }
            }
        }
    }

    func toggleVoiceprintEnrollment() {
        if isEnrollingVoiceprint {
            cancelVoiceprintEnrollment()
            return
        }
        errorMessage = nil
        voiceprintEnrollProgress = 0.0
        isEnrollingVoiceprint = true

        if !isMicRunning {
            voiceprintStartedMicTemporarily = true
            startMic(manual: true)
            guard isMicRunning else {
                voiceprintStartedMicTemporarily = false
                isEnrollingVoiceprint = false
                return
            }
        } else {
            voiceprintStartedMicTemporarily = false
        }
        voiceprintBVC.startEnrollment()
    }

    func cancelVoiceprintEnrollment() {
        voiceprintBVC.cancelEnrollment()
        isEnrollingVoiceprint = false
        voiceprintEnrollProgress = 0.0
        if voiceprintStartedMicTemporarily {
            voiceprintStartedMicTemporarily = false
            if micRunMode == .manualActive && !isMonitoringMic {
                stopMic()
            }
        }
    }

    func clearVoiceprint() {
        voiceprintBVC.clearVoiceprint()
        hasEnrolledVoiceprint = false
        defaults.removeObject(forKey: PrefKey.voiceprint)
    }

    // MARK: - Onboarding & App-Specific Auto Profiles

    func dismissOnboarding() {
        showOnboarding = false
        defaults.set(true, forKey: PrefKey.onboardingCompleted)
    }

    private func updateAppProfileMonitor() {
        if autoAppProfilesEnabled {
            appProfileMonitor.start { [weak self] rule in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.activeAppProfileName = rule.displayName
                    if self.voicePreset != rule.recommendedPreset {
                        self.voicePreset = rule.recommendedPreset
                    }
                    if self.isVadGateEnabled != rule.recommendedSmartGate {
                        self.isVadGateEnabled = rule.recommendedSmartGate
                    }
                    if self.isDeReverbEnabled != rule.recommendedDeReverb {
                        self.isDeReverbEnabled = rule.recommendedDeReverb
                    }
                }
            }
        } else {
            appProfileMonitor.stop()
            activeAppProfileName = nil
        }
    }

    private func saveHotkeyConfig() {
        if let encoded = try? JSONEncoder().encode(hotkeyConfig) {
            defaults.set(encoded, forKey: PrefKey.hotkeyConfig)
        }
    }

    // MARK: - Global Hotkeys & Sleep/Wake Resilience

    private func setupGlobalHotkeys() {
        hotkeyManager.register(
            config: hotkeyConfig,
            onPress: { [weak self] action in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    switch action {
                    case .toggleMicNoiseCancellation:
                        self.isMicNoiseCancellationEnabled.toggle()
                    case .toggleMicStartStop:
                        self.toggleManualMic()
                    case .toggleMicMute:
                        self.isMicMuted.toggle()
                    case .pushToTalk:
                        if self.hotkeyConfig.pushToTalkEnabled {
                            self.isPushToTalkActive = true
                            self.isMicMuted = false
                        }
                    }
                }
            },
            onRelease: { [weak self] action in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if action == .pushToTalk && self.hotkeyConfig.pushToTalkEnabled {
                        self.isPushToTalkActive = false
                        self.isMicMuted = true
                    }
                }
            }
        )
    }

    private func setupSleepWakeObservers() {
        let nc = NSWorkspace.shared.notificationCenter
        nc.publisher(for: NSWorkspace.willSleepNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.handleSystemWillSleep()
            }
            .store(in: &cancellables)

        nc.publisher(for: NSWorkspace.didWakeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.handleSystemDidWake()
            }
            .store(in: &cancellables)
    }

    private func handleSystemWillSleep() {
        resumeMicManualAfterWake = (micRunMode == .manualActive)
        resumeSpkManualAfterWake = (spkRunMode == .manualActive)
        stopAll()
    }

    private func handleSystemDidWake() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            guard let self else { return }
            self.deviceManager.refreshDevices()
            self.refreshDriverHealth()
            if self.resumeMicManualAfterWake {
                self.resumeMicManualAfterWake = false
                self.startMic(manual: true)
            }
            if self.resumeSpkManualAfterWake {
                self.resumeSpkManualAfterWake = false
                self.startSpeaker(manual: true)
            }
        }
    }

    private func scheduleDeviceRecovery() {
        deviceRecoveryWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.deviceManager.refreshDevices()
                if self.isMicRunning { self.restartMicIfRunning() }
                if self.isSpkRunning { self.restartSpeakerIfRunning() }
            }
        }
        deviceRecoveryWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    // MARK: - Device Subscriptions & Auto-Follow

    private func setupDeviceSubscriptions() {
        let followIn = defaults.object(forKey: PrefKey.followSystemInput) as? Bool ?? true
        let followOut = defaults.object(forKey: PrefKey.followSystemOutput) as? Bool ?? true

        if followIn {
            inputPickerSelection = Self.automaticDeviceTag
        }
        if followOut {
            outputPickerSelection = Self.automaticDeviceTag
        }

        deviceManager.$inputDevices
            .combineLatest(deviceManager.$systemDefaultPhysicalInputID)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] inputs, _ in
                self?.syncInputSelection(inputs: inputs)
            }
            .store(in: &cancellables)

        deviceManager.$outputDevices
            .combineLatest(deviceManager.$systemDefaultPhysicalOutputID)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] outputs, _ in
                self?.syncOutputSelection(outputs: outputs)
            }
            .store(in: &cancellables)

        deviceManager.$hasMuffleMicDriver
            .combineLatest(deviceManager.$hasMuffleSpeakerDriver)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] hasMic, hasSpk in
                guard let self else { return }
                if (hasMic || hasSpk) && self.shmHandle == nil {
                    self.shmHandle = mf_shm_open(false)
                }
                self.refreshDriverHealth()
                self.updateIdleOrSleepingStates()
            }
            .store(in: &cancellables)
    }

    private func handleInputSelectionChanged() {
        if inputPickerSelection == Self.automaticDeviceTag {
            defaults.set(true, forKey: PrefKey.followSystemInput)
        } else {
            defaults.set(false, forKey: PrefKey.followSystemInput)
            if let dev = deviceManager.inputDevices.first(where: { $0.id == inputPickerSelection }) {
                defaults.set(dev.uid, forKey: PrefKey.inputUID)
            }
        }
        restoreActiveInputDevicePrefs()
        restartMicIfRunning()
    }

    private func loadMicProfiles() -> [String: MicDeviceProfile] {
        guard let data = defaults.data(forKey: PrefKey.micProfilesByUID),
              let decoded = try? JSONDecoder().decode([String: MicDeviceProfile].self, from: data) else {
            return [:]
        }
        return decoded
    }

    private func saveActiveMicProfile() {
        guard !isRestoringDevicePrefs, let uid = activeInputDevice?.uid else { return }
        var profiles = loadMicProfiles()
        profiles[uid] = MicDeviceProfile(
            voicePresetRaw: voicePreset.rawValue,
            suppressionStrengthDB: micSuppressionStrengthDB,
            vadGateEnabled: isVadGateEnabled,
            agcEnabled: isAgcEnabled,
            deReverbEnabled: isDeReverbEnabled,
            focusVoiceEnabled: isFocusVoiceEnabled,
            echoCancelEnabled: isEchoCancellationEnabled,
            inputChannelIndex: selectedInputChannel,
            inputGainDB: micInputGainDB
        )
        if let encoded = try? JSONEncoder().encode(profiles) {
            defaults.set(encoded, forKey: PrefKey.micProfilesByUID)
        }
    }

    private func restoreActiveInputDevicePrefs() {
        isRestoringDevicePrefs = true
        defer { isRestoringDevicePrefs = false }

        guard let dev = activeInputDevice else {
            selectedInputChannel = -1
            micInputGainDB = 0.0
            return
        }

        let maxCh = min(8, max(1, dev.inputChannels))
        let profiles = loadMicProfiles()
        if let profile = profiles[dev.uid] {
            voicePreset = VoiceQualityPreset(rawValue: profile.voicePresetRaw) ?? .balanced
            micSuppressionStrengthDB = profile.suppressionStrengthDB
            isVadGateEnabled = profile.vadGateEnabled
            isAgcEnabled = profile.agcEnabled
            isDeReverbEnabled = profile.deReverbEnabled
            isFocusVoiceEnabled = profile.focusVoiceEnabled
            isEchoCancellationEnabled = profile.echoCancelEnabled
            selectedInputChannel = (profile.inputChannelIndex >= 0 && profile.inputChannelIndex < maxCh)
                ? profile.inputChannelIndex
                : -1
            micInputGainDB = max(-12.0, min(24.0, profile.inputGainDB))
            return
        }

        // Migrate legacy per-device channel/gain maps if no full profile exists yet
        let chMap = defaults.dictionary(forKey: PrefKey.inputChannelByDeviceUID) as? [String: Int] ?? [:]
        let savedCh = chMap[dev.uid] ?? -1
        selectedInputChannel = (savedCh >= 0 && savedCh < maxCh) ? savedCh : -1

        let gainMap = defaults.dictionary(forKey: PrefKey.inputGainByDeviceUID) as? [String: Double] ?? [:]
        let savedGain = gainMap[dev.uid] ?? 0.0
        micInputGainDB = max(-12.0, min(24.0, savedGain))
    }

    private func handleOutputSelectionChanged() {
        if outputPickerSelection == Self.automaticDeviceTag {
            defaults.set(true, forKey: PrefKey.followSystemOutput)
        } else {
            defaults.set(false, forKey: PrefKey.followSystemOutput)
            if let dev = deviceManager.outputDevices.first(where: { $0.id == outputPickerSelection }) {
                defaults.set(dev.uid, forKey: PrefKey.outputUID)
            }
        }
        restartSpeakerIfRunning()
        if isMonitoringMic { restartMicIfRunning() }
    }

    private func syncInputSelection(inputs: [AudioDeviceInfo]) {
        let follow = defaults.object(forKey: PrefKey.followSystemInput) as? Bool ?? true
        if follow {
            if inputPickerSelection != Self.automaticDeviceTag {
                inputPickerSelection = Self.automaticDeviceTag
            } else {
                restoreActiveInputDevicePrefs()
                if isMicRunning {
                    // Default system input changed (e.g., AirPods connected) — switch seamlessly!
                    restartMicIfRunning()
                }
            }
            return
        }

        if inputPickerSelection == Self.automaticDeviceTag || !inputs.contains(where: { $0.id == inputPickerSelection }) {
            if let savedUID = defaults.string(forKey: PrefKey.inputUID),
               let saved = inputs.first(where: { $0.uid == savedUID }) {
                inputPickerSelection = saved.id
            } else {
                inputPickerSelection = Self.automaticDeviceTag
            }
        } else {
            restoreActiveInputDevicePrefs()
        }
    }

    private func syncOutputSelection(outputs: [AudioDeviceInfo]) {
        let follow = defaults.object(forKey: PrefKey.followSystemOutput) as? Bool ?? true
        if follow {
            if outputPickerSelection != Self.automaticDeviceTag {
                outputPickerSelection = Self.automaticDeviceTag
            } else {
                if isSpkRunning { restartSpeakerIfRunning() }
                if isMonitoringMic { restartMicIfRunning() }
            }
            return
        }

        if outputPickerSelection == Self.automaticDeviceTag || !outputs.contains(where: { $0.id == outputPickerSelection }) {
            if let savedUID = defaults.string(forKey: PrefKey.outputUID),
               let saved = outputs.first(where: { $0.uid == savedUID }) {
                outputPickerSelection = saved.id
            } else {
                outputPickerSelection = Self.automaticDeviceTag
            }
        }
    }

    // MARK: - Auto-Wake / Auto-Sleep

    private func handleAutoWakeSettingChanged() {
        if !autoWakeEnabled {
            if micRunMode == .autoActive { stopMic() }
            if spkRunMode == .autoActive { stopSpeaker() }
        }
        updateIdleOrSleepingStates()
    }

    private func updateIdleOrSleepingStates() {
        if !micPipeline.isRunning {
            micRunMode = (hasMuffleMicDriver && autoWakeEnabled) ? .sleeping : .idle
        }
        if !spkPipeline.isRunning {
            spkRunMode = (hasMuffleSpeakerDriver && autoWakeEnabled) ? .sleeping : .idle
        }
    }

    private func startClientWatchTimer() {
        clientWatchTimer?.invalidate()
        clientWatchTimer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.pollDriverClientActivity()
            }
        }
    }

    private func pollDriverClientActivity() {
        guard hasMuffleMicDriver || hasMuffleSpeakerDriver else {
            micActiveClients = 0
            spkActiveClients = 0
            return
        }
        if shmHandle == nil { shmHandle = mf_shm_open(false) }
        guard let shm = shmHandle else { return }

        let micClients = hasMuffleMicDriver ? mf_shm_get_client_active(shm) : 0
        if micActiveClients != micClients { micActiveClients = micClients }

        let spkClients = hasMuffleSpeakerDriver ? mf_shm_spk_get_client_active(shm) : 0
        if spkActiveClients != spkClients { spkActiveClients = spkClients }

        guard autoWakeEnabled else { return }

        if micClients > 0 {
            micSleepGraceWorkItem?.cancel()
            micSleepGraceWorkItem = nil
            if !isMicRunning && micPermissionGranted && resolvedInputDeviceID != nil {
                startMic(manual: false)
            }
        } else if micRunMode == .autoActive && micSleepGraceWorkItem == nil {
            let work = DispatchWorkItem { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.micSleepGraceWorkItem = nil
                    if self.micRunMode == .autoActive && self.micActiveClients == 0 {
                        self.stopMic()
                    }
                }
            }
            micSleepGraceWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: work)
        }

        if spkClients > 0 {
            spkSleepGraceWorkItem?.cancel()
            spkSleepGraceWorkItem = nil
            if !isSpkRunning && resolvedOutputDeviceID != nil {
                startSpeaker(manual: false)
            }
        } else if spkRunMode == .autoActive && spkSleepGraceWorkItem == nil {
            let work = DispatchWorkItem { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.spkSleepGraceWorkItem = nil
                    if self.spkRunMode == .autoActive && self.spkActiveClients == 0 {
                        self.stopSpeaker()
                    }
                }
            }
            spkSleepGraceWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: work)
        }
    }

    // MARK: - Live Meters

    private func ensureMeterTimerRunning() {
        guard meterTimer == nil else { return }
        meterTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.isMicRunning {
                    let m = self.micPipeline.currentMetrics()
                    self.micInputLevel = Self.rmsToNormalized(m.inputRMS)
                    self.micOutputLevel = Self.rmsToNormalized(m.outputRMS)
                    self.micEstimatedSNR = m.estimatedSNR
                    self.micNoiseRemovedDB = m.noiseRemovedDB
                    self.micLatencyMs = m.latencyMs
                }
                if self.isSpkRunning {
                    let s = self.spkPipeline.currentMetrics()
                    self.spkInputLevel = Self.rmsToNormalized(s.inputRMS)
                    self.spkOutputLevel = Self.rmsToNormalized(s.outputRMS)
                    self.spkEstimatedSNR = s.estimatedSNR
                    self.spkNoiseRemovedDB = s.noiseRemovedDB
                    self.spkLatencyMs = s.latencyMs
                }
            }
        }
    }

    private func stopMeterTimerIfUnused() {
        guard !isAnyRunning else { return }
        meterTimer?.invalidate()
        meterTimer = nil
    }

    private static func rmsToNormalized(_ rms: Float) -> Float {
        guard rms > 1e-6 else { return 0 }
        let db = 20.0 * log10(rms)
        return max(0, min(1, (db + 60.0) / 60.0))
    }
}
