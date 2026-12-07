import Carbon
import Foundation

struct HotkeyBinding: Codable, Equatable, Hashable {
    var keyCode: UInt32
    var modifiers: UInt32

    static let defaultDenoise   = HotkeyBinding(keyCode: UInt32(kVK_ANSI_N), modifiers: UInt32(cmdKey | shiftKey))
    static let defaultStartStop = HotkeyBinding(keyCode: UInt32(kVK_ANSI_M), modifiers: UInt32(cmdKey | shiftKey))
    static let defaultMute      = HotkeyBinding(keyCode: UInt32(kVK_ANSI_U), modifiers: UInt32(cmdKey | shiftKey))
    static let defaultPTT       = HotkeyBinding(keyCode: UInt32(kVK_Space),  modifiers: UInt32(optionKey))

    var displayString: String {
        var s = ""
        if (modifiers & UInt32(controlKey)) != 0 { s += "⌃" }
        if (modifiers & UInt32(optionKey))  != 0 { s += "⌥" }
        if (modifiers & UInt32(shiftKey))   != 0 { s += "⇧" }
        if (modifiers & UInt32(cmdKey))     != 0 { s += "⌘" }
        s += Self.keyName(for: keyCode)
        return s
    }

    static func keyName(for code: UInt32) -> String {
        switch Int(code) {
        case kVK_ANSI_A: return "A"
        case kVK_ANSI_B: return "B"
        case kVK_ANSI_C: return "C"
        case kVK_ANSI_D: return "D"
        case kVK_ANSI_E: return "E"
        case kVK_ANSI_F: return "F"
        case kVK_ANSI_G: return "G"
        case kVK_ANSI_H: return "H"
        case kVK_ANSI_I: return "I"
        case kVK_ANSI_J: return "J"
        case kVK_ANSI_K: return "K"
        case kVK_ANSI_L: return "L"
        case kVK_ANSI_M: return "M"
        case kVK_ANSI_N: return "N"
        case kVK_ANSI_O: return "O"
        case kVK_ANSI_P: return "P"
        case kVK_ANSI_Q: return "Q"
        case kVK_ANSI_R: return "R"
        case kVK_ANSI_S: return "S"
        case kVK_ANSI_T: return "T"
        case kVK_ANSI_U: return "U"
        case kVK_ANSI_V: return "V"
        case kVK_ANSI_W: return "W"
        case kVK_ANSI_X: return "X"
        case kVK_ANSI_Y: return "Y"
        case kVK_ANSI_Z: return "Z"
        case kVK_Space:  return "Space"
        case kVK_F1:     return "F1"
        case kVK_F2:     return "F2"
        case kVK_F3:     return "F3"
        case kVK_F4:     return "F4"
        case kVK_F5:     return "F5"
        case kVK_F6:     return "F6"
        case kVK_F7:     return "F7"
        case kVK_F8:     return "F8"
        case kVK_F9:     return "F9"
        case kVK_F10:    return "F10"
        case kVK_F11:    return "F11"
        case kVK_F12:    return "F12"
        case kVK_ANSI_Grave: return "`"
        default: return "#\(code)"
        }
    }
}

struct HotkeyConfig: Codable, Equatable {
    var denoise: HotkeyBinding = .defaultDenoise
    var startStop: HotkeyBinding = .defaultStartStop
    var mute: HotkeyBinding = .defaultMute
    var pushToTalk: HotkeyBinding = .defaultPTT
    var pushToTalkEnabled: Bool = false
}

/// Registers customizable global macOS hotkeys + Push-to-Talk (press & release)
/// via Carbon `RegisterEventHotKey` (requires zero Accessibility permissions).
final class HotkeyManager {
    enum Action: UInt32 {
        case toggleMicNoiseCancellation = 1
        case toggleMicStartStop         = 2
        case toggleMicMute              = 3
        case pushToTalk                 = 4
    }

    private static let signature: OSType = 0x4D554646 // 'MUFF'
    private var eventHandlerRef: EventHandlerRef?
    private var hotKeyRefs: [EventHotKeyRef] = []
    private var onPress: ((Action) -> Void)?
    private var onRelease: ((Action) -> Void)?

    func register(
        config: HotkeyConfig,
        onPress: @escaping (Action) -> Void,
        onRelease: @escaping (Action) -> Void
    ) {
        unregister()
        self.onPress = onPress
        self.onRelease = onRelease

        var eventSpecs = [
            EventTypeSpec(
                eventClass: OSType(kEventClassKeyboard),
                eventKind: UInt32(kEventHotKeyPressed)
            ),
            EventTypeSpec(
                eventClass: OSType(kEventClassKeyboard),
                eventKind: UInt32(kEventHotKeyReleased)
            )
        ]

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData -> OSStatus in
                guard let event, let userData else { return OSStatus(eventNotHandledErr) }
                let mgr = Unmanaged<HotkeyManager>.fromOpaque(userData).takeUnretainedValue()
                return mgr.handleHotKeyEvent(event)
            },
            eventSpecs.count,
            &eventSpecs,
            selfPtr,
            &eventHandlerRef
        )
        guard status == noErr else { return }

        registerKey(config.denoise, id: Action.toggleMicNoiseCancellation.rawValue)
        registerKey(config.startStop, id: Action.toggleMicStartStop.rawValue)
        registerKey(config.mute, id: Action.toggleMicMute.rawValue)
        if config.pushToTalkEnabled {
            registerKey(config.pushToTalk, id: Action.pushToTalk.rawValue)
        }
    }

    func unregister() {
        for ref in hotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        hotKeyRefs.removeAll()
        if let handler = eventHandlerRef {
            RemoveEventHandler(handler)
            eventHandlerRef = nil
        }
        onPress = nil
        onRelease = nil
    }

    deinit {
        unregister()
    }

    private func registerKey(_ binding: HotkeyBinding, id: UInt32) {
        let hotKeyID = EventHotKeyID(signature: Self.signature, id: id)
        var ref: EventHotKeyRef?
        let st = RegisterEventHotKey(
            binding.keyCode,
            binding.modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &ref
        )
        if st == noErr, let ref {
            hotKeyRefs.append(ref)
        }
    }

    private func handleHotKeyEvent(_ event: EventRef) -> OSStatus {
        var hotKeyID = EventHotKeyID()
        let st = GetEventParameter(
            event,
            EventParamName(kEventParamDirectObject),
            EventParamType(typeEventHotKeyID),
            nil,
            MemoryLayout<EventHotKeyID>.size,
            nil,
            &hotKeyID
        )
        guard st == noErr, hotKeyID.signature == Self.signature,
              let action = Action(rawValue: hotKeyID.id) else {
            return OSStatus(eventNotHandledErr)
        }
        let kind = GetEventKind(event)
        DispatchQueue.main.async { [weak self] in
            if kind == UInt32(kEventHotKeyReleased) {
                self?.onRelease?(action)
            } else {
                self?.onPress?(action)
            }
        }
        return noErr
    }
}
