import AppKit
import SwiftUI

@main
struct ZeroTypeApp: App {
    @StateObject private var controller: AppController
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    init() {
        let controller = AppController()
        _controller = StateObject(wrappedValue: controller)
        DispatchQueue.main.async {
            controller.bootstrap()
        }
    }

    var body: some Scene {
        MenuBarExtra {
            MenuBarPopoverView(controller: controller)
                .onAppear {
                    controller.bootstrap()
                }
        } label: {
            Image(systemName: controller.menuBarIconName)
                .accessibilityLabel("ZeroType")
        }
        .menuBarExtraStyle(.window)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }
}
