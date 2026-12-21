import AVFoundation
import AppKit
import ApplicationServices
import Foundation

@MainActor
final class PermissionManager: ObservableObject {
    @Published private(set) var microphoneStatus: AVAuthorizationStatus = .notDetermined
    @Published private(set) var accessibilityGranted: Bool = false

    init() {
        refresh()
    }

    var microphoneGranted: Bool {
        microphoneStatus == .authorized
    }

    func refresh() {
        let newMic = AVCaptureDevice.authorizationStatus(for: .audio)
        if microphoneStatus != newMic {
            microphoneStatus = newMic
        }
        let newAX = AXIsProcessTrusted()
        if accessibilityGranted != newAX {
            accessibilityGranted = newAX
        }
    }

    func requestMicrophoneAccess() async -> Bool {
        let status = AVCaptureDevice.authorizationStatus(for: .audio)
        switch status {
        case .authorized:
            microphoneStatus = .authorized
            return true
        case .notDetermined:
            let granted = await AVCaptureDevice.requestAccess(for: .audio)
            microphoneStatus = AVCaptureDevice.authorizationStatus(for: .audio)
            return granted
        case .denied, .restricted:
            microphoneStatus = status
            return false
        @unknown default:
            microphoneStatus = status
            return false
        }
    }

    func requestAccessibilityAccess() {
        let promptKey = "AXTrustedCheckOptionPrompt" as CFString
        let options = [promptKey: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        refresh()
    }

    func openMicrophoneSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") else {
            return
        }
        NSWorkspace.shared.open(url)
    }

    func openAccessibilitySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") else {
            return
        }
        NSWorkspace.shared.open(url)
    }
}
