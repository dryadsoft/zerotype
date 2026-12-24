import AppKit
import SwiftUI
import ZeroTypeCore

private final class HUDPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class FloatingHUDController {
    let state = FloatingHUDState()
    private var panel: HUDPanel?
    private var hideTask: Task<Void, Never>?
    var onCancelRequested: (() -> Void)?

    func showRecording() {
        hideTask?.cancel()
        state.resetLevels()
        state.phase = .recording
        presentPanel()
    }

    func setEditMode(_ enabled: Bool) {
        guard state.isEditMode != enabled else { return }
        state.isEditMode = enabled
        if let panel, panel.isVisible {
            repositionPanel(panel)
        }
    }

    func updateLevel(_ level: Float, elapsed: TimeInterval) {
        guard case .recording = state.phase else { return }
        state.pushLevel(level, elapsed: elapsed)
    }

    func showProcessing(_ phase: DictationPhase, labelOverride: String? = nil) {
        hideTask?.cancel()
        state.toast = nil
        state.isWarning = false
        state.processingLabelOverride = labelOverride
        state.successSubtitle = nil
        state.phase = phase
        presentPanel()
    }

    func showSuccess(_ message: String, subtitle: String? = nil, isWarning: Bool = false) {
        hideTask?.cancel()
        state.toast = nil
        state.isWarning = isWarning
        state.successSubtitle = subtitle
        state.phase = .success(message)
        presentPanel()
        scheduleHide(after: isWarning ? 2.8 : 1.9)
    }

    func showError(_ message: String) {
        hideTask?.cancel()
        state.toast = nil
        state.isWarning = false
        state.successSubtitle = nil
        state.phase = .error(message)
        presentPanel()
        scheduleHide(after: 3.2)
    }

    func showToast(
        icon: String,
        title: String,
        subtitle: String? = nil,
        tint: Color = .accentColor,
        duration: TimeInterval = 1.4
    ) {
        hideTask?.cancel()
        state.isWarning = false
        state.processingLabelOverride = nil
        state.successSubtitle = nil
        state.phase = .idle
        state.toast = HUDToast(icon: icon, title: title, subtitle: subtitle, tint: tint)
        presentPanel()
        scheduleHide(after: duration)
    }

    func hide() {
        hideTask?.cancel()
        state.toast = nil
        state.phase = .idle
        panel?.orderOut(nil)
    }

    private func scheduleHide(after seconds: TimeInterval) {
        hideTask?.cancel()
        hideTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.hide()
        }
    }

    private func presentPanel() {
        let panel = ensurePanel()
        repositionPanel(panel)
        if !panel.isVisible {
            panel.orderFrontRegardless()
        }
    }

    private func ensurePanel() -> HUDPanel {
        if let panel {
            return panel
        }

        let hudView = FloatingHUDView(state: state) { [weak self] in
            self?.onCancelRequested?()
        }
        let hostingView = NSHostingView(rootView: hudView)
        hostingView.setFrameSize(hostingView.fittingSize)

        let newPanel = HUDPanel(
            contentRect: NSRect(origin: .zero, size: hostingView.fittingSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        newPanel.isFloatingPanel = true
        newPanel.level = .statusBar
        newPanel.backgroundColor = .clear
        newPanel.isOpaque = false
        newPanel.hasShadow = false
        newPanel.ignoresMouseEvents = false
        newPanel.hidesOnDeactivate = false
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        newPanel.contentView = hostingView

        panel = newPanel
        return newPanel
    }

    private func repositionPanel(_ panel: HUDPanel) {
        if let hostingView = panel.contentView as? NSHostingView<FloatingHUDView> {
            hostingView.layoutSubtreeIfNeeded()
            let targetSize = hostingView.fittingSize
            if targetSize.width > 0 && targetSize.height > 0 {
                panel.setContentSize(targetSize)
            }
        }

        let screen = activeScreen()
        let visibleFrame = screen.visibleFrame
        let size = panel.frame.size
        let x = visibleFrame.midX - size.width / 2
        let y = visibleFrame.minY + 72
        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }

    private func activeScreen() -> NSScreen {
        let mouseLocation = NSEvent.mouseLocation
        if let matched = NSScreen.screens.first(where: { NSMouseInRect(mouseLocation, $0.frame, false) }) {
            return matched
        }
        return NSScreen.main ?? NSScreen.screens[0]
    }
}
