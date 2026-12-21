import AppKit
import SwiftUI

@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private weak var controller: AppController?

    init(controller: AppController) {
        self.controller = controller
    }

    func show() {
        guard let controller else { return }

        if window == nil {
            let rootView = SettingsView(
                controller: controller,
                permissions: controller.permissionManager,
                audioDeviceManager: controller.audioDeviceManager
            )
            let hostingController = NSHostingController(rootView: rootView)
            let newWindow = NSWindow(contentViewController: hostingController)
            newWindow.title = "ZeroType 설정"
            newWindow.styleMask = [.titled, .closable, .miniaturizable]
            newWindow.setContentSize(NSSize(width: 560, height: 500))
            newWindow.center()
            newWindow.isReleasedWhenClosed = false
            newWindow.hidesOnDeactivate = false
            newWindow.collectionBehavior = [.moveToActiveSpace]
            newWindow.delegate = self
            window = newWindow
        }

        controller.permissionManager.refresh()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func bringToFrontIfVisible() {
        guard let window, window.isVisible else { return }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        controller?.stopMicTest()
    }
}
