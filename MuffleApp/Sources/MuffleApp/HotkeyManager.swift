import Carbon
import Foundation

/// Registers lightweight global macOS hotkeys via Carbon `RegisterEventHotKey`
/// (does not require Accessibility permission).
final class HotkeyManager {
    enum Action: UInt32 {
        case toggleMicNoiseCancellation = 1 // Cmd + Shift + N
        case toggleMicStartStop         = 2 // Cmd + Shift + M
        case toggleMicMute              = 3 // Cmd + Shift + U
    }

    private static let signature: OSType = 0x4D554646 // 'MUFF'
    private var eventHandlerRef: EventHandlerRef?
    private var hotKeyRefs: [EventHotKeyRef] = []
    private var onAction: ((Action) -> Void)?

    func register(onAction: @escaping (Action) -> Void) {
        unregister()
        self.onAction = onAction

        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData -> OSStatus in
                guard let event, let userData else { return OSStatus(eventNotHandledErr) }
                let mgr = Unmanaged<HotkeyManager>.fromOpaque(userData).takeUnretainedValue()
                return mgr.handleHotKeyEvent(event)
            },
            1,
            &eventSpec,
            selfPtr,
            &eventHandlerRef
        )
        guard status == noErr else { return }

        // Cmd + Shift + N (kVK_ANSI_N = 0x2D)
        registerKey(keyCode: UInt32(kVK_ANSI_N), modifiers: UInt32(cmdKey | shiftKey), id: Action.toggleMicNoiseCancellation.rawValue)
        // Cmd + Shift + M (kVK_ANSI_M = 0x2E)
        registerKey(keyCode: UInt32(kVK_ANSI_M), modifiers: UInt32(cmdKey | shiftKey), id: Action.toggleMicStartStop.rawValue)
        // Cmd + Shift + U (kVK_ANSI_U = 0x20)
        registerKey(keyCode: UInt32(kVK_ANSI_U), modifiers: UInt32(cmdKey | shiftKey), id: Action.toggleMicMute.rawValue)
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
        onAction = nil
    }

    deinit {
        unregister()
    }

    private func registerKey(keyCode: UInt32, modifiers: UInt32, id: UInt32) {
        let hotKeyID = EventHotKeyID(signature: Self.signature, id: id)
        var ref: EventHotKeyRef?
        let st = RegisterEventHotKey(keyCode, modifiers, hotKeyID, GetApplicationEventTarget(), 0, &ref)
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
        DispatchQueue.main.async { [weak self] in
            self?.onAction?(action)
        }
        return noErr
    }
}
