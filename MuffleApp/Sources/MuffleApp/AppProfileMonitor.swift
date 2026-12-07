import AppKit
import Foundation

struct AppAutoProfileRule: Identifiable, Equatable {
    let id: String
    let displayName: String
    let bundleIDPrefixes: [String]
    let recommendedPreset: VoiceQualityPreset
    let recommendedSmartGate: Bool
    let recommendedDeReverb: Bool

    static let builtInRules: [AppAutoProfileRule] = [
        AppAutoProfileRule(
            id: "obs",
            displayName: "OBS Studio",
            bundleIDPrefixes: ["com.obsproject.obs-studio"],
            recommendedPreset: .natural,
            recommendedSmartGate: false,
            recommendedDeReverb: false
        ),
        AppAutoProfileRule(
            id: "zoom",
            displayName: "Zoom",
            bundleIDPrefixes: ["us.zoom.xos"],
            recommendedPreset: .balanced,
            recommendedSmartGate: true,
            recommendedDeReverb: false
        ),
        AppAutoProfileRule(
            id: "discord",
            displayName: "Discord",
            bundleIDPrefixes: ["com.hnc.Discord"],
            recommendedPreset: .crisp,
            recommendedSmartGate: true,
            recommendedDeReverb: false
        ),
        AppAutoProfileRule(
            id: "slack",
            displayName: "Slack",
            bundleIDPrefixes: ["com.tinyspeck.slackmacgap"],
            recommendedPreset: .balanced,
            recommendedSmartGate: true,
            recommendedDeReverb: false
        ),
        AppAutoProfileRule(
            id: "teams",
            displayName: "Microsoft Teams",
            bundleIDPrefixes: ["com.microsoft.teams", "com.microsoft.teams2"],
            recommendedPreset: .balanced,
            recommendedSmartGate: true,
            recommendedDeReverb: false
        ),
        AppAutoProfileRule(
            id: "facetime",
            displayName: "FaceTime",
            bundleIDPrefixes: ["com.apple.FaceTime"],
            recommendedPreset: .balanced,
            recommendedSmartGate: true,
            recommendedDeReverb: true
        ),
        AppAutoProfileRule(
            id: "loom",
            displayName: "Loom",
            bundleIDPrefixes: ["com.loom.desktop"],
            recommendedPreset: .natural,
            recommendedSmartGate: true,
            recommendedDeReverb: false
        )
    ]
}

/// Watches the active foreground macOS application and emits a matching call/streaming
/// `AppAutoProfileRule` so Muffle can automatically switch presets (e.g. OBS -> Natural,
/// Zoom -> Balanced + Smart Gate, Discord -> Crisp + Smart Gate).
final class AppProfileMonitor {
    private var observer: NSObjectProtocol?
    private var onRuleMatched: ((AppAutoProfileRule) -> Void)?

    func start(onRuleMatched: @escaping (AppAutoProfileRule) -> Void) {
        stop()
        self.onRuleMatched = onRuleMatched
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  let bundleID = app.bundleIdentifier else { return }
            self?.match(bundleID: bundleID)
        }

        if let currentID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier {
            match(bundleID: currentID)
        }
    }

    func stop() {
        if let obs = observer {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
            observer = nil
        }
        onRuleMatched = nil
    }

    deinit {
        stop()
    }

    private func match(bundleID: String) {
        for rule in AppAutoProfileRule.builtInRules {
            if rule.bundleIDPrefixes.contains(where: { bundleID.hasPrefix($0) }) {
                onRuleMatched?(rule)
                return
            }
        }
    }
}
