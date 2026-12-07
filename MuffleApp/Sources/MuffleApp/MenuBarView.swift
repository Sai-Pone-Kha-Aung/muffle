import AppKit
import CoreAudio
import SwiftUI

struct MenuBarView: View {
    @ObservedObject var vm: MuffleViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerSection
            if vm.showOnboarding {
                onboardingCard
            }
            tabSwitcher

            if vm.selectedTab == .microphone {
                microphoneTabView
            } else {
                speakerTabView
            }

            if let err = vm.errorMessage {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "exclamationmark.circle.fill")
                            .foregroundStyle(MuffleTheme.brandRed)
                            .font(.caption)
                        Text(err)
                            .font(.caption)
                            .foregroundStyle(MuffleTheme.brandRed)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !vm.micPermissionGranted {
                        Button(action: { vm.openMicrophonePrivacySettings() }) {
                            Label("Open Microphone Settings", systemImage: "gearshape.fill")
                                .font(.caption2.weight(.semibold))
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .tint(MuffleTheme.brandRed)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    MuffleTheme.brandRed.opacity(0.09),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
            }

            settingsCard
            footerSection
        }
        .padding(16)
        .frame(width: 356)
        .background(
            MuffleTheme.canvasBone,
            in: RoundedRectangle(cornerRadius: 20, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(MuffleTheme.brandInk.opacity(0.10), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .foregroundStyle(MuffleTheme.brandInk)
        .tint(MuffleTheme.brandBlue)
        .preferredColorScheme(.light)
    }

    // MARK: - Branded Header

    private var headerSection: some View {
        HStack(spacing: 10) {
            MuffleLogoMark(height: 18, dotColor: headerDotColor, monogramColor: MuffleTheme.brandInk)

            VStack(alignment: .leading, spacing: 1) {
                Text("Muffle")
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .foregroundStyle(MuffleTheme.brandInk)

                HStack(spacing: 5) {
                    Circle()
                        .fill(overallStatusColor)
                        .frame(width: 6, height: 6)
                    Text(overallStatusText)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(MuffleTheme.mutedInk)
                }
            }

            Spacer()

            if vm.selectedTab == .microphone {
                HStack(spacing: 6) {
                    Button(action: { vm.isMicMuted.toggle() }) {
                        Image(systemName: vm.isMicMuted ? "mic.slash.fill" : "mic.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .frame(width: 24, height: 18)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                    .tint(vm.isMicMuted ? MuffleTheme.brandRed : MuffleTheme.brandInk)
                    .help(vm.isMicMuted ? "Unmute Mic (⌘⇧U)" : "Mute Mic (⌘⇧U)")

                    Button(action: { vm.toggleManualMic() }) {
                        Text(vm.isMicRunning ? "Stop" : "Start")
                            .font(.system(size: 12, weight: .semibold))
                            .frame(minWidth: 52)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.regular)
                    .tint(vm.isMicRunning ? MuffleTheme.brandRed : MuffleTheme.brandBlue)
                }
            } else {
                Button(action: { vm.toggleManualSpeaker() }) {
                    Text(vm.isSpkRunning ? "Stop" : "Start")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(minWidth: 56)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
                .tint(vm.isSpkRunning ? MuffleTheme.brandRed : MuffleTheme.brandBlue)
                .disabled(!vm.hasMuffleSpeakerDriver)
            }
        }
    }

    // MARK: - Branded Tab Switcher

    private var tabSwitcher: some View {
        HStack(spacing: 4) {
            tabPill(tab: .microphone, icon: "mic.fill", isLive: vm.isMicRunning)
            tabPill(tab: .speaker, icon: "speaker.wave.2.fill", isLive: vm.isSpkRunning)
        }
        .padding(4)
        .background(
            MuffleTheme.brandInk.opacity(0.06),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
    }

    private func tabPill(tab: MuffleTab, icon: String, isLive: Bool) -> some View {
        let selected = (vm.selectedTab == tab)
        return Button(action: { vm.selectedTab = tab }) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                Text(tab.rawValue)
                    .font(.system(size: 12, weight: .semibold))
                if isLive {
                    Circle()
                        .fill(selected ? Color.white : MuffleTheme.brandBlue)
                        .frame(width: 5, height: 5)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .foregroundStyle(selected ? Color.white : MuffleTheme.mutedInk)
            .background(
                selected ? MuffleTheme.brandBlue : Color.clear,
                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Microphone Tab

    private var microphoneTabView: some View {
        VStack(alignment: .leading, spacing: 11) {
            driverBanner(
                channelInstalled: vm.hasMuffleMicDriver,
                title: "Muffle Microphone Ready",
                activeClients: vm.micActiveClients,
                idleHint: "Select \"Muffle Microphone\" in Zoom, OBS, Meet, or Discord"
            )

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Remove Mic Noise")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(MuffleTheme.brandInk)
                        Text("DeepFilterNet3 · 48 kHz real-time AI")
                            .font(.caption2)
                            .foregroundStyle(MuffleTheme.mutedInk)
                    }
                    Spacer()
                    Toggle("", isOn: $vm.isMicNoiseCancellationEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Suppression Strength")
                            .font(.caption)
                            .foregroundStyle(MuffleTheme.mutedInk)
                        Spacer()
                        Text(vm.micSuppressionStrengthDB >= 99 ? "Max" : "\(Int(vm.micSuppressionStrengthDB.rounded())) dB")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(vm.isMicNoiseCancellationEnabled ? MuffleTheme.brandBlue : MuffleTheme.mutedInk)
                    }
                    Slider(value: $vm.micSuppressionStrengthDB, in: 6...100)
                        .disabled(!vm.isMicNoiseCancellationEnabled)
                }

                Divider()
                    .opacity(0.4)

                // Voice Studio DSP Controls (Phase 5)
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 4) {
                        Text("Profile")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(MuffleTheme.mutedInk)
                        Spacer()
                        HStack(spacing: 3) {
                            ForEach(VoiceQualityPreset.allCases, id: \.self) { preset in
                                let active = (vm.voicePreset == preset)
                                Button(action: { vm.voicePreset = preset }) {
                                    Text(preset.rawValue)
                                        .font(.system(size: 10, weight: .semibold))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .foregroundStyle(active ? Color.white : MuffleTheme.mutedInk)
                                        .background(
                                            active ? MuffleTheme.brandBlue : MuffleTheme.brandInk.opacity(0.06),
                                            in: Capsule()
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    VStack(spacing: 6) {
                        HStack(spacing: 6) {
                            dspChip(title: "Smart Gate", icon: "waveform.path.ecg", isOn: $vm.isVadGateEnabled)
                            dspChip(title: "Voice Boost", icon: "dial.high", isOn: $vm.isAgcEnabled)
                            dspChip(title: "Focus Voice", icon: "person.wave.2.fill", isOn: $vm.isFocusVoiceEnabled)
                                .help("Suppresses distant background voices in offices & cafés")
                        }
                        HStack(spacing: 6) {
                            dspChip(title: "De-Reverb", icon: "building.2", isOn: $vm.isDeReverbEnabled)
                            dspChip(title: "Echo Cancel", icon: "ear.and.waveform", isOn: $vm.isEchoCancellationEnabled)
                        }

                        if vm.isFocusVoiceEnabled || vm.isEnrollingVoiceprint {
                            voiceprintEnrollmentBar
                        }
                    }
                }
                .disabled(!vm.isMicNoiseCancellationEnabled)
                .opacity(vm.isMicNoiseCancellationEnabled ? 1.0 : 0.5)
            }
            .padding(12)
            .background(
                MuffleTheme.surfaceCard,
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(
                        vm.isMicRunning && vm.isMicNoiseCancellationEnabled
                            ? MuffleTheme.brandBlue.opacity(0.45)
                            : MuffleTheme.brandInk.opacity(0.08),
                        lineWidth: 1
                    )
            )

            VStack(alignment: .leading, spacing: 7) {
                LevelMeterRow(
                    label: "Mic In",
                    level: vm.micInputLevel,
                    gradient: MuffleTheme.inputMeterGradient
                )
                LevelMeterRow(
                    label: vm.isMicNoiseCancellationEnabled ? "Cleaned" : "Bypass",
                    level: vm.micOutputLevel,
                    gradient: vm.isMicNoiseCancellationEnabled
                        ? MuffleTheme.cleanedMeterGradient
                        : MuffleTheme.bypassMeterGradient
                )
                if vm.isMicRunning {
                    HStack {
                        if vm.isMicNoiseCancellationEnabled {
                            Text(String(format: "Noise: -%.1f dB · SNR: %.0f dB", vm.micNoiseRemovedDB, vm.micEstimatedSNR))
                        } else {
                            Text("Bypass active")
                        }
                        Spacer()
                        Text(String(format: "%.0f ms", vm.micLatencyMs))
                    }
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(MuffleTheme.mutedInk)
                }
            }
            .padding(.horizontal, 2)

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Physical Microphone")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(MuffleTheme.mutedInk)
                    Spacer()
                    if vm.inputPickerSelection == MuffleViewModel.automaticDeviceTag {
                        HStack(spacing: 4) {
                            if vm.deviceManager.isProtectingBluetoothOutput {
                                Text("BT Protected")
                                    .font(.system(size: 9, weight: .semibold))
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .foregroundStyle(MuffleTheme.brandBlue)
                                    .background(MuffleTheme.brandBlue.opacity(0.12), in: Capsule())
                            }
                            Text(vm.activeInputDeviceName)
                                .font(.caption2)
                                .foregroundStyle(MuffleTheme.brandBlue)
                                .lineLimit(1)
                        }
                    }
                }
                Picker("Microphone", selection: $vm.inputPickerSelection) {
                    Text("Automatic (Follow System)").tag(MuffleViewModel.automaticDeviceTag)
                    Divider()
                    ForEach(vm.deviceManager.inputDevices) { device in
                        Text(device.name).tag(device.id)
                    }
                }
                .labelsHidden()

                if vm.activeInputChannelCount > 1 {
                    HStack(spacing: 6) {
                        Text("Channel")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(MuffleTheme.mutedInk)
                        Spacer()
                        if vm.isEchoCancellationEnabled {
                            Text("Mono via Echo Cancel")
                                .font(.caption2)
                                .foregroundStyle(MuffleTheme.mutedInk)
                        } else if vm.activeInputChannelCount == 2 {
                            HStack(spacing: 3) {
                                channelPill(label: "Mix All", index: -1)
                                channelPill(label: "Ch 1 (L)", index: 0)
                                channelPill(label: "Ch 2 (R)", index: 1)
                            }
                        } else {
                            Picker("Channel", selection: $vm.selectedInputChannel) {
                                Text("Mix All").tag(-1)
                                ForEach(0..<vm.activeInputChannelCount, id: \.self) { idx in
                                    Text("Ch \(idx + 1)").tag(idx)
                                }
                            }
                            .labelsHidden()
                            .controlSize(.small)
                            .frame(maxWidth: 110)
                        }
                    }
                    .padding(.top, 2)
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text("Input Gain")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(MuffleTheme.mutedInk)
                        Spacer()
                        Button(action: { vm.micInputGainDB = 0.0 }) {
                            let rounded = Int(vm.micInputGainDB.rounded())
                            Text(rounded > 0 ? "+\(rounded) dB" : "\(rounded) dB")
                                .font(.caption2.weight(.semibold).monospacedDigit())
                                .foregroundStyle(rounded == 0 ? MuffleTheme.mutedInk : MuffleTheme.brandBlue)
                        }
                        .buttonStyle(.plain)
                        .help("Click to reset gain to 0 dB")
                    }
                    Slider(value: $vm.micInputGainDB, in: -12...24, step: 1)
                        .controlSize(.small)
                }
                .padding(.top, 2)
            }

            if vm.hasMuffleMicDriver {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Button(action: { vm.toggleMicMonitor() }) {
                            Label(
                                vm.isMonitoringMic ? "Stop Test" : "Test Mic",
                                systemImage: vm.isMonitoringMic ? "headphones.circle.fill" : "headphones"
                            )
                            .font(.caption.weight(.medium))
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .tint(vm.isMonitoringMic ? MuffleTheme.brandBlue : MuffleTheme.brandInk)

                        Button(action: { vm.toggleABRecording() }) {
                            Label(
                                vm.abState == .recording
                                    ? String(format: "Stop (%.1fs)", max(0, 5.0 * (1.0 - vm.abRecordingProgress)))
                                    : "A/B Test (5s)",
                                systemImage: vm.abState == .recording ? "stop.circle.fill" : "record.circle"
                            )
                            .font(.caption.weight(.medium).monospacedDigit())
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .tint(vm.abState == .recording ? MuffleTheme.brandRed : MuffleTheme.brandInk)
                    }

                    if vm.abState == .recording {
                        ProgressView(value: vm.abRecordingProgress)
                            .tint(MuffleTheme.brandRed)
                    } else if vm.abState == .ready || vm.abState == .playing {
                        HStack(spacing: 6) {
                            Button(action: { vm.toggleABPlayback() }) {
                                Image(systemName: vm.abState == .playing ? "stop.fill" : "play.fill")
                                    .font(.system(size: 10, weight: .semibold))
                                    .frame(width: 22, height: 18)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .tint(MuffleTheme.brandBlue)

                            HStack(spacing: 3) {
                                abModePill(title: "Original", isCleaned: false)
                                abModePill(title: "Muffled", isCleaned: true)
                            }
                            .padding(2)
                            .background(MuffleTheme.brandInk.opacity(0.06), in: Capsule())

                            Spacer()

                            Button(action: { vm.clearABRecording() }) {
                                Image(systemName: "xmark")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(MuffleTheme.mutedInk)
                            }
                            .buttonStyle(.plain)
                            .help("Clear A/B clip")
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(
                            MuffleTheme.surfaceCard,
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(MuffleTheme.brandInk.opacity(0.08), lineWidth: 1)
                        )
                    }
                }
            }
        }
    }

    private var onboardingCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Quick Setup (3 Steps)", systemImage: "sparkles")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(MuffleTheme.brandBlue)
                Spacer()
                Button("Done") {
                    vm.dismissOnboarding()
                }
                .buttonStyle(.plain)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(MuffleTheme.mutedInk)
            }

            onboardingStepRow(
                done: vm.micPermissionGranted,
                title: "1. Allow Microphone Access",
                actionTitle: vm.micPermissionGranted ? nil : "Settings",
                action: { vm.openMicrophonePrivacySettings() }
            )
            onboardingStepRow(
                done: vm.driverHealth == .ready,
                title: "2. Install Virtual Audio Driver",
                actionTitle: vm.driverHealth == .ready ? nil : "Install",
                action: { vm.installOrUpdateDriver() }
            )
            onboardingStepRow(
                done: vm.micActiveClients > 0,
                title: "3. Pick \"Muffle Microphone\" in Zoom / Meet / OBS",
                actionTitle: nil,
                action: {}
            )
        }
        .padding(11)
        .background(
            MuffleTheme.brandBlue.opacity(0.08),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(MuffleTheme.brandBlue.opacity(0.25), lineWidth: 1)
        )
    }

    private func onboardingStepRow(done: Bool, title: String, actionTitle: String?, action: @escaping () -> Void) -> some View {
        HStack(spacing: 6) {
            Image(systemName: done ? "checkmark.circle.fill" : "circle")
                .font(.caption2)
                .foregroundStyle(done ? MuffleTheme.brandBlue : MuffleTheme.mutedInk)
            Text(title)
                .font(.caption2.weight(done ? .regular : .medium))
                .foregroundStyle(done ? MuffleTheme.mutedInk : MuffleTheme.brandInk)
                .lineLimit(1)
            Spacer()
            if let actionTitle {
                Button(actionTitle, action: action)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)
                    .tint(MuffleTheme.brandBlue)
            }
        }
    }

    private var voiceprintEnrollmentBar: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Image(systemName: vm.hasEnrolledVoiceprint ? "person.crop.circle.badge.checkmark" : "waveform.badge.mic")
                    .font(.caption2)
                    .foregroundStyle(vm.hasEnrolledVoiceprint ? MuffleTheme.brandBlue : MuffleTheme.mutedInk)

                if vm.isEnrollingVoiceprint {
                    Text("Speak normally… \(Int(vm.voiceprintEnrollProgress * 100))%")
                        .font(.caption2.weight(.medium).monospacedDigit())
                        .foregroundStyle(MuffleTheme.brandBlue)
                } else if vm.hasEnrolledVoiceprint {
                    Text("Voiceprint BVC Active")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(MuffleTheme.brandBlue)
                } else {
                    Text("Proximity mode (enroll for BVC)")
                        .font(.caption2)
                        .foregroundStyle(MuffleTheme.mutedInk)
                }

                Spacer()

                if vm.isEnrollingVoiceprint {
                    Button("Cancel") { vm.cancelVoiceprintEnrollment() }
                        .buttonStyle(.plain)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(MuffleTheme.brandRed)
                } else {
                    Button(vm.hasEnrolledVoiceprint ? "Re-enroll" : "Enroll (5s)") {
                        vm.toggleVoiceprintEnrollment()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)

                    if vm.hasEnrolledVoiceprint {
                        Button(action: { vm.clearVoiceprint() }) {
                            Image(systemName: "xmark")
                                .font(.system(size: 8, weight: .bold))
                                .foregroundStyle(MuffleTheme.mutedInk)
                        }
                        .buttonStyle(.plain)
                        .help("Clear enrolled voiceprint")
                    }
                }
            }

            if vm.isEnrollingVoiceprint {
                ProgressView(value: vm.voiceprintEnrollProgress)
                    .tint(MuffleTheme.brandBlue)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            MuffleTheme.brandBlue.opacity(0.06),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
    }

    private func abModePill(title: String, isCleaned: Bool) -> some View {
        let active = (vm.abPlayCleaned == isCleaned)
        return Button(action: { vm.abPlayCleaned = isCleaned }) {
            Text(title)
                .font(.system(size: 10, weight: .semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .foregroundStyle(active ? Color.white : MuffleTheme.mutedInk)
                .background(
                    active ? (isCleaned ? MuffleTheme.brandBlue : MuffleTheme.brandAmber) : Color.clear,
                    in: Capsule()
                )
        }
        .buttonStyle(.plain)
    }

    private func channelPill(label: String, index: Int) -> some View {
        let active = (vm.selectedInputChannel == index)
        return Button(action: { vm.selectedInputChannel = index }) {
            Text(label)
                .font(.system(size: 10, weight: .semibold))
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .foregroundStyle(active ? Color.white : MuffleTheme.mutedInk)
                .background(
                    active ? MuffleTheme.brandBlue : MuffleTheme.brandInk.opacity(0.06),
                    in: Capsule()
                )
        }
        .buttonStyle(.plain)
    }

    private func dspChip(title: String, icon: String, isOn: Binding<Bool>) -> some View {
        Button(action: { isOn.wrappedValue.toggle() }) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 9, weight: .semibold))
                Text(title)
                    .font(.system(size: 10, weight: .semibold))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 5)
            .padding(.horizontal, 4)
            .foregroundStyle(isOn.wrappedValue ? MuffleTheme.brandBlue : MuffleTheme.mutedInk)
            .background(
                isOn.wrappedValue ? MuffleTheme.brandBlue.opacity(0.12) : MuffleTheme.brandInk.opacity(0.05),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(
                        isOn.wrappedValue ? MuffleTheme.brandBlue.opacity(0.35) : Color.clear,
                        lineWidth: 1
                    )
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Speaker Tab

    private var speakerTabView: some View {
        VStack(alignment: .leading, spacing: 11) {
            driverBanner(
                channelInstalled: vm.hasMuffleSpeakerDriver,
                title: "Muffle Speaker Ready",
                activeClients: vm.spkActiveClients,
                idleHint: "Select \"Muffle Speaker\" as Speaker in Zoom, Meet, or Discord"
            )

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Remove Incoming Noise")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(MuffleTheme.brandInk)
                        Text("Cleans background noise from other callers")
                            .font(.caption2)
                            .foregroundStyle(MuffleTheme.mutedInk)
                    }
                    Spacer()
                    Toggle("", isOn: $vm.isSpkNoiseCancellationEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Suppression Strength")
                            .font(.caption)
                            .foregroundStyle(MuffleTheme.mutedInk)
                        Spacer()
                        Text(vm.spkSuppressionStrengthDB >= 99 ? "Max" : "\(Int(vm.spkSuppressionStrengthDB.rounded())) dB")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(vm.isSpkNoiseCancellationEnabled ? MuffleTheme.brandBlue : MuffleTheme.mutedInk)
                    }
                    Slider(value: $vm.spkSuppressionStrengthDB, in: 6...100)
                        .disabled(!vm.isSpkNoiseCancellationEnabled)
                }

                Divider()
                    .opacity(0.4)

                HStack {
                    dspChip(title: "Voice Boost (Level Callers)", icon: "dial.high", isOn: $vm.isSpkAgcEnabled)
                }
            }
            .padding(12)
            .background(
                MuffleTheme.surfaceCard,
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(
                        vm.isSpkRunning && vm.isSpkNoiseCancellationEnabled
                            ? MuffleTheme.brandBlue.opacity(0.45)
                            : MuffleTheme.brandInk.opacity(0.08),
                        lineWidth: 1
                    )
            )

            VStack(alignment: .leading, spacing: 7) {
                LevelMeterRow(
                    label: "Call In",
                    level: vm.spkInputLevel,
                    gradient: MuffleTheme.inputMeterGradient
                )
                LevelMeterRow(
                    label: vm.isSpkNoiseCancellationEnabled ? "Cleaned" : "Bypass",
                    level: vm.spkOutputLevel,
                    gradient: vm.isSpkNoiseCancellationEnabled
                        ? MuffleTheme.cleanedMeterGradient
                        : MuffleTheme.bypassMeterGradient
                )
                if vm.isSpkRunning {
                    HStack {
                        if vm.isSpkNoiseCancellationEnabled {
                            Text(String(format: "Noise: -%.1f dB · SNR: %.0f dB", vm.spkNoiseRemovedDB, vm.spkEstimatedSNR))
                        } else {
                            Text("Bypass active")
                        }
                        Spacer()
                        Text(String(format: "%.0f ms", vm.spkLatencyMs))
                    }
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(MuffleTheme.mutedInk)
                }
            }
            .padding(.horizontal, 2)

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Physical Headphones / Speakers")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(MuffleTheme.mutedInk)
                    Spacer()
                    if vm.outputPickerSelection == MuffleViewModel.automaticDeviceTag {
                        Text(vm.activeOutputDeviceName)
                            .font(.caption2)
                            .foregroundStyle(MuffleTheme.brandBlue)
                            .lineLimit(1)
                    }
                }
                Picker("Speaker", selection: $vm.outputPickerSelection) {
                    Text("Automatic (Follow System)").tag(MuffleViewModel.automaticDeviceTag)
                    Divider()
                    ForEach(vm.deviceManager.outputDevices) { device in
                        Text(device.name).tag(device.id)
                    }
                }
                .labelsHidden()
            }
        }
    }

    // MARK: - Driver Banner (Ready vs One-Click Install/Update)

    @ViewBuilder
    private func driverBanner(channelInstalled: Bool, title: String, activeClients: UInt32, idleHint: String) -> some View {
        if channelInstalled && vm.driverHealth == .ready {
            HStack(spacing: 8) {
                Image(systemName: activeClients > 0 ? "dot.radiowaves.left.and.right" : "checkmark.circle.fill")
                    .foregroundStyle(MuffleTheme.brandBlue)
                    .font(.caption)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(MuffleTheme.brandInk)
                    Text(activeClients > 0
                         ? "\(activeClients) app\(activeClients == 1 ? "" : "s") connected"
                         : idleHint)
                        .font(.caption2)
                        .foregroundStyle(MuffleTheme.mutedInk)
                }
                Spacer()
            }
            .padding(10)
            .background(
                MuffleTheme.brandBlue.opacity(0.08),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(MuffleTheme.brandBlue.opacity(0.20), lineWidth: 1)
            )
        } else {
            let isUpdate = (vm.driverHealth != .notInstalled)
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(MuffleTheme.brandAmber)
                    .font(.caption)
                VStack(alignment: .leading, spacing: 2) {
                    Text(isUpdate ? "Driver Update Available" : "Muffle Driver Required")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(MuffleTheme.brandInk)
                    Text(isUpdate ? "Update Muffle.driver to v0.4.0 for full compatibility." : "Install Muffle Microphone & Speaker virtual devices.")
                        .font(.caption2)
                        .foregroundStyle(MuffleTheme.mutedInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button(action: { vm.installOrUpdateDriver() }) {
                    Text(vm.isInstallingDriver ? "Installing…" : (isUpdate ? "Update" : "Install"))
                        .font(.caption2.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .tint(MuffleTheme.brandBlue)
                .disabled(vm.isInstallingDriver)
            }
            .padding(10)
            .background(
                MuffleTheme.brandAmber.opacity(0.12),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
        }
    }

    private var settingsCard: some View {
        VStack(spacing: 8) {
            if vm.hasMuffleMicDriver || vm.hasMuffleSpeakerDriver {
                HStack {
                    Text("Auto-Wake on Calls")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(MuffleTheme.brandInk)
                    Spacer()
                    Toggle("", isOn: $vm.autoWakeEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
            }

            HStack {
                Text("Protect Bluetooth Audio")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(MuffleTheme.brandInk)
                Spacer()
                Toggle("", isOn: $vm.protectBluetoothAudio)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }
            .help("Keeps AirPods and Bluetooth headphones in crisp stereo A2DP by preferring USB or built-in mic in Automatic mode.")

            HStack {
                Text("Auto-Switch by App")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(MuffleTheme.brandInk)
                if let appName = vm.activeAppProfileName {
                    Text(appName)
                        .font(.system(size: 9, weight: .semibold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .foregroundStyle(MuffleTheme.brandBlue)
                        .background(MuffleTheme.brandBlue.opacity(0.12), in: Capsule())
                }
                Spacer()
                Toggle("", isOn: $vm.autoAppProfilesEnabled)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }
            .help("Automatically switches presets for OBS (Natural), Zoom/Meet/Slack (Balanced), and Discord (Crisp).")

            HStack {
                Text("Launch at Login")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(MuffleTheme.brandInk)
                Spacer()
                Toggle(
                    "",
                    isOn: Binding(
                        get: { vm.launchAtLogin },
                        set: { vm.setLaunchAtLogin($0) }
                    )
                )
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
            }

            Divider()
                .opacity(0.4)

            VStack(alignment: .leading, spacing: 6) {
                Button(action: { vm.showShortcutEditor.toggle() }) {
                    HStack {
                        Text(vm.hotkeyConfig.pushToTalkEnabled ? "Shortcuts · PTT On" : "Shortcuts")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(MuffleTheme.mutedInk)
                        Spacer()
                        Text("\(vm.hotkeyConfig.denoise.displayString) · \(vm.hotkeyConfig.mute.displayString) · \(vm.hotkeyConfig.startStop.displayString)")
                            .font(.caption2.monospaced())
                            .foregroundStyle(MuffleTheme.mutedInk)
                        Image(systemName: vm.showShortcutEditor ? "chevron.up" : "chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(MuffleTheme.mutedInk)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if vm.showShortcutEditor {
                    VStack(spacing: 6) {
                        HStack {
                            Text("Push-to-Talk (Hold)")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(MuffleTheme.brandInk)
                            Spacer()
                            Toggle("", isOn: $vm.hotkeyConfig.pushToTalkEnabled)
                                .labelsHidden()
                                .toggleStyle(.switch)
                                .controlSize(.mini)
                        }

                        shortcutPickerRow(
                            title: "Denoise",
                            selection: $vm.hotkeyConfig.denoise,
                            options: Self.denoiseShortcutOptions
                        )
                        shortcutPickerRow(
                            title: "Quick Mute",
                            selection: $vm.hotkeyConfig.mute,
                            options: Self.muteShortcutOptions
                        )
                        shortcutPickerRow(
                            title: "Start / Stop",
                            selection: $vm.hotkeyConfig.startStop,
                            options: Self.startStopShortcutOptions
                        )
                        if vm.hotkeyConfig.pushToTalkEnabled {
                            shortcutPickerRow(
                                title: "Push-to-Talk Key",
                                selection: $vm.hotkeyConfig.pushToTalk,
                                options: Self.pttShortcutOptions
                            )
                        }
                    }
                    .padding(.top, 4)
                }
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity)
        .background(
            MuffleTheme.surfaceCard,
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(MuffleTheme.brandInk.opacity(0.08), lineWidth: 1)
        )
    }

    private var footerSection: some View {
        HStack {
            Button("Refresh Devices") {
                vm.deviceManager.refreshDevices()
                vm.refreshDriverHealth()
            }
            .buttonStyle(.link)
            .font(.caption)

            Button("Setup Guide") {
                vm.showOnboarding.toggle()
            }
            .buttonStyle(.link)
            .font(.caption)

            Spacer()

            Button("Quit Muffle") {
                vm.stopAll()
                NSApplication.shared.terminate(nil)
            }
            .buttonStyle(.plain)
            .font(.caption.weight(.medium))
            .foregroundStyle(MuffleTheme.mutedInk)
        }
        .padding(.horizontal, 2)
    }

    private var headerDotColor: Color {
        if vm.selectedTab == .microphone && vm.isMicMuted {
            return MuffleTheme.brandRed
        }
        let mode = vm.selectedTab == .microphone ? vm.micRunMode : vm.spkRunMode
        let ncEnabled = vm.selectedTab == .microphone ? vm.isMicNoiseCancellationEnabled : vm.isSpkNoiseCancellationEnabled
        switch mode {
        case .autoActive, .manualActive:
            return ncEnabled ? MuffleTheme.brandBlue : MuffleTheme.brandAmber
        default:
            return MuffleTheme.brandBlue
        }
    }

    private var overallStatusColor: Color {
        if vm.selectedTab == .microphone && vm.isMicMuted {
            return MuffleTheme.brandRed
        }
        let mode = vm.selectedTab == .microphone ? vm.micRunMode : vm.spkRunMode
        let ncEnabled = vm.selectedTab == .microphone ? vm.isMicNoiseCancellationEnabled : vm.isSpkNoiseCancellationEnabled
        switch mode {
        case .idle: return MuffleTheme.mutedInk
        case .sleeping: return MuffleTheme.brandBlue.opacity(0.6)
        case .autoActive, .manualActive: return ncEnabled ? MuffleTheme.brandBlue : MuffleTheme.brandAmber
        }
    }

    private func shortcutPickerRow(
        title: String,
        selection: Binding<HotkeyBinding>,
        options: [HotkeyBinding]
    ) -> some View {
        HStack {
            Text(title)
                .font(.caption2)
                .foregroundStyle(MuffleTheme.mutedInk)
            Spacer()
            Picker(title, selection: selection) {
                ForEach(options, id: \.self) { opt in
                    Text(opt.displayString).tag(opt)
                }
            }
            .labelsHidden()
            .controlSize(.mini)
            .frame(maxWidth: 96)
        }
    }

    private static let denoiseShortcutOptions: [HotkeyBinding] = [
        .defaultDenoise,
        HotkeyBinding(keyCode: 0x2D, modifiers: 0x0A00), // ⌥⇧N
        HotkeyBinding(keyCode: 0x02, modifiers: 0x0300), // ⌘⇧D
        HotkeyBinding(keyCode: 0x7A, modifiers: 0x0000)  // F1
    ]

    private static let muteShortcutOptions: [HotkeyBinding] = [
        .defaultMute,
        HotkeyBinding(keyCode: 0x20, modifiers: 0x0A00), // ⌥⇧U
        HotkeyBinding(keyCode: 0x2E, modifiers: 0x0A00), // ⌥⇧M
        HotkeyBinding(keyCode: 0x78, modifiers: 0x0000)  // F2
    ]

    private static let startStopShortcutOptions: [HotkeyBinding] = [
        .defaultStartStop,
        HotkeyBinding(keyCode: 0x01, modifiers: 0x0300), // ⌘⇧S
        HotkeyBinding(keyCode: 0x63, modifiers: 0x0000)  // F3
    ]

    private static let pttShortcutOptions: [HotkeyBinding] = [
        .defaultPTT,                                     // ⌥Space
        HotkeyBinding(keyCode: 0x31, modifiers: 0x1000), // ⌃Space
        HotkeyBinding(keyCode: 0x32, modifiers: 0x0800), // ⌥`
        HotkeyBinding(keyCode: 0x60, modifiers: 0x0000)  // F5
    ]

    private var overallStatusText: String {
        if vm.selectedTab == .microphone && vm.hotkeyConfig.pushToTalkEnabled {
            return vm.isPushToTalkActive
                ? "Talking (PTT)"
                : "PTT Ready (Hold \(vm.hotkeyConfig.pushToTalk.displayString))"
        }
        if vm.selectedTab == .microphone && vm.isMicMuted {
            return "Muted (\(vm.hotkeyConfig.mute.displayString))"
        }
        let mode = vm.selectedTab == .microphone ? vm.micRunMode : vm.spkRunMode
        let ncEnabled = vm.selectedTab == .microphone ? vm.isMicNoiseCancellationEnabled : vm.isSpkNoiseCancellationEnabled
        switch mode {
        case .idle: return "Idle"
        case .sleeping: return "Sleeping · Waiting for call"
        case .autoActive: return ncEnabled ? "Active · In Call" : "Bypassed · In Call"
        case .manualActive: return ncEnabled ? "Denoising Active" : "Bypassed (Manual)"
        }
    }
}

private struct LevelMeterRow: View {
    let label: String
    let level: Float
    let gradient: LinearGradient

    var body: some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.caption2.weight(.medium))
                .foregroundStyle(MuffleTheme.mutedInk)
                .frame(width: 48, alignment: .leading)

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(MuffleTheme.brandInk.opacity(0.08))
                    Capsule()
                        .fill(gradient)
                        .frame(width: max(0, geo.size.width * CGFloat(level)))
                        .animation(.linear(duration: 0.05), value: level)
                }
            }
            .frame(height: 6)
        }
    }
}
