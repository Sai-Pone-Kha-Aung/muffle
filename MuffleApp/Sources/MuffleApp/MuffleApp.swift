import AppKit
import Combine
import SwiftUI

@main
enum MuffleMain {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        let delegate = MuffleAppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

private final class MuffleFloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class MuffleAppDelegate: NSObject, NSApplicationDelegate {
    private let viewModel = MuffleViewModel()
    private var statusItem: NSStatusItem?
    private var panel: MuffleFloatingPanel?
    private var globalClickMonitor: Any?
    private var localKeyMonitor: Any?
    private var cancellables = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        setupStatusItem()
        setupFloatingPanel()
        observeIconState()
    }

    func applicationWillTerminate(_ notification: Notification) {
        viewModel.stopAll()
        removeEventMonitors()
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.target = self
            button.action = #selector(togglePanel(_:))
            button.sendAction(on: [.leftMouseDown, .rightMouseDown])
            button.imagePosition = .imageOnly
        }
        statusItem = item
        updateMenuBarIcon()
    }

    private func setupFloatingPanel() {
        let rootView = MenuBarView(vm: viewModel)
        let hosting = NSHostingView(rootView: rootView)
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor

        let size = hosting.fittingSize
        let p = MuffleFloatingPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .statusBar
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        p.isMovableByWindowBackground = false
        p.contentView = hosting
        panel = p
    }

    private func observeIconState() {
        Publishers.CombineLatest4(
            viewModel.$micRunMode,
            viewModel.$spkRunMode,
            viewModel.$isMicNoiseCancellationEnabled,
            viewModel.$isSpkNoiseCancellationEnabled
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _, _, _, _ in
            self?.updateMenuBarIcon()
            self?.resizePanelKeepingTopPinned()
        }
        .store(in: &cancellables)

        viewModel.$isMicMuted
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.updateMenuBarIcon()
            }
            .store(in: &cancellables)

        Publishers.CombineLatest4(
            viewModel.$selectedTab,
            viewModel.$errorMessage,
            viewModel.$abState,
            viewModel.$showOnboarding
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _, _, _, _ in
            DispatchQueue.main.async {
                self?.resizePanelKeepingTopPinned()
            }
        }
        .store(in: &cancellables)

        Publishers.CombineLatest3(
            viewModel.$isFocusVoiceEnabled,
            viewModel.$isEnrollingVoiceprint,
            viewModel.$showShortcutEditor
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _, _, _ in
            DispatchQueue.main.async {
                self?.resizePanelKeepingTopPinned()
            }
        }
        .store(in: &cancellables)
    }

    private func resizePanelKeepingTopPinned() {
        guard let panel = panel, panel.isVisible,
              let hosting = panel.contentView as? NSHostingView<MenuBarView> else { return }
        hosting.layoutSubtreeIfNeeded()
        let newSize = hosting.fittingSize
        var frame = panel.frame
        let topY = frame.maxY
        frame.size = newSize
        frame.origin.y = topY - newSize.height
        panel.setFrame(frame, display: true)
    }

    private func updateMenuBarIcon() {
        guard let button = statusItem?.button else { return }
        let isActive = viewModel.isMicRunning || viewModel.isSpkRunning
        let isDenoising = (viewModel.isMicRunning && viewModel.isMicNoiseCancellationEnabled)
            || (viewModel.isSpkRunning && viewModel.isSpkNoiseCancellationEnabled)
        button.image = MuffleMenuBarIcon.makeImage(
            isActive: isActive,
            isDenoising: isDenoising,
            isMuted: viewModel.isMicMuted
        )
    }

    @objc private func togglePanel(_ sender: AnyObject?) {
        guard let panel = panel else { return }
        if panel.isVisible {
            closePanel()
        } else {
            openPanel()
        }
    }

    private func openPanel() {
        guard let panel = panel, let button = statusItem?.button, let btnWindow = button.window else { return }

        if let hosting = panel.contentView as? NSHostingView<MenuBarView> {
            hosting.layoutSubtreeIfNeeded()
            let fit = hosting.fittingSize
            panel.setContentSize(fit)
        }

        let buttonRectInWindow = button.convert(button.bounds, to: nil)
        let buttonRectOnScreen = btnWindow.convertToScreen(buttonRectInWindow)
        let panelSize = panel.frame.size

        var x = buttonRectOnScreen.midX - panelSize.width / 2.0
        let y = buttonRectOnScreen.minY - panelSize.height - 8.0

        if let screen = btnWindow.screen ?? NSScreen.main {
            let visible = screen.visibleFrame
            x = max(visible.minX + 8.0, min(x, visible.maxX - panelSize.width - 8.0))
        }

        panel.setFrameOrigin(NSPoint(x: x, y: y))
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        installEventMonitors()
    }

    private func closePanel() {
        panel?.orderOut(nil)
        removeEventMonitors()
    }

    private func installEventMonitors() {
        removeEventMonitors()
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                // Do not close here if the user clicked the status bar icon itself;
                // togglePanel() handles that click cleanly without reopening.
                if let btnWindow = self.statusItem?.button?.window,
                   btnWindow.frame.contains(NSEvent.mouseLocation) {
                    return
                }
                self.closePanel()
            }
        }
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { // Escape key
                self?.closePanel()
                return nil
            }
            return event
        }
    }

    private func removeEventMonitors() {
        if let m = globalClickMonitor {
            NSEvent.removeMonitor(m)
            globalClickMonitor = nil
        }
        if let m = localKeyMonitor {
            NSEvent.removeMonitor(m)
            localKeyMonitor = nil
        }
    }
}
