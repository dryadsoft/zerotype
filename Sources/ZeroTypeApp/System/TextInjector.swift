import AppKit
import ApplicationServices
import Foundation

enum InjectionOutcome: Equatable {
    case pasted
    case copiedOnlyAccessibilityMissing
    case copiedOnlyAutoPasteDisabled
}

private enum AXSelectionResult {
    case text(String)
    case confirmedEmpty
    case unavailable
}

@MainActor
final class TextInjector {
    nonisolated static let syntheticEventTag: Int64 = 0x5A544556

    private var restoreTask: Task<Void, Never>?

    func copyToClipboard(_ text: String) {
        restoreTask?.cancel()
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    func captureSelectedText() async -> String? {
        guard AXIsProcessTrusted(), !NSRunningApplication.current.isActive else {
            return nil
        }

        switch readAXSelectionWithFallback() {
        case .text(let selected):
            return selected
        case .confirmedEmpty:
            return nil
        case .unavailable:
            return await captureSelectionViaCommandC()
        }
    }

    func injectText(
        _ text: String,
        autoPaste: Bool,
        restoreClipboard: Bool
    ) -> InjectionOutcome {
        restoreTask?.cancel()

        let pasteboard = NSPasteboard.general
        let snapshot = restoreClipboard ? snapshotPasteboard(pasteboard) : nil

        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        let writtenChangeCount = pasteboard.changeCount

        guard autoPaste else {
            return .copiedOnlyAutoPasteDisabled
        }

        guard AXIsProcessTrusted() else {
            return .copiedOnlyAccessibilityMissing
        }

        simulateCommandKey(virtualKey: 0x09) // Cmd+V

        if let snapshot {
            restoreTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 350_000_000)
                guard !Task.isCancelled else { return }
                self?.restoreIfUnchanged(snapshot, expectedChangeCount: writtenChangeCount)
            }
        }

        return .pasted
    }

    private func readAXSelectionWithFallback() -> AXSelectionResult {
        let firstAttempt = readAXSelection()
        if case .unavailable = firstAttempt,
           let frontmostApp = NSWorkspace.shared.frontmostApplication,
           frontmostApp.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            // Enable manual accessibility for Chromium/Electron apps (Chrome, Slack, VS Code, Notion)
            let appElement = AXUIElementCreateApplication(frontmostApp.processIdentifier)
            AXUIElementSetAttributeValue(
                appElement,
                "AXManualAccessibility" as CFString,
                kCFBooleanTrue
            )
            return readAXSelection()
        }
        return firstAttempt
    }

    private func readAXSelection() -> AXSelectionResult {
        let systemWide = AXUIElementCreateSystemWide()
        var focusedRef: CFTypeRef?
        let focusedStatus = AXUIElementCopyAttributeValue(
            systemWide,
            "AXFocusedUIElement" as CFString,
            &focusedRef
        )
        guard focusedStatus == .success, let focusedRef else {
            return .unavailable
        }
        let focusedElement = focusedRef as! AXUIElement

        // First try reading selected text directly
        var selectedTextRef: CFTypeRef?
        let textStatus = AXUIElementCopyAttributeValue(
            focusedElement,
            "AXSelectedText" as CFString,
            &selectedTextRef
        )
        if textStatus == .success, let rawText = selectedTextRef as? String {
            let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return .text(rawText)
            }
            // Empty string — confirm whether selection range is truly zero-length
            if let length = selectedTextRangeLength(of: focusedElement), length == 0 {
                return .confirmedEmpty
            }
            return .confirmedEmpty
        }

        // If AXSelectedText failed, still check AXSelectedTextRange to avoid Cmd+C when caret has no selection
        if let length = selectedTextRangeLength(of: focusedElement), length == 0 {
            return .confirmedEmpty
        }

        return .unavailable
    }

    private func selectedTextRangeLength(of element: AXUIElement) -> Int? {
        var rangeRef: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(
            element,
            "AXSelectedTextRange" as CFString,
            &rangeRef
        )
        guard status == .success, let rangeRef else {
            return nil
        }
        let axValue = rangeRef as! AXValue
        guard AXValueGetType(axValue) == .cfRange else {
            return nil
        }
        var range = CFRange(location: 0, length: 0)
        guard AXValueGetValue(axValue, .cfRange, &range) else {
            return nil
        }
        return range.length
    }

    private func captureSelectionViaCommandC() async -> String? {
        restoreTask?.cancel()
        let pasteboard = NSPasteboard.general
        let snapshot = snapshotPasteboard(pasteboard)
        let beforeCount = pasteboard.changeCount

        simulateCommandKey(virtualKey: 0x08) // Cmd+C

        try? await Task.sleep(nanoseconds: 90_000_000)

        guard pasteboard.changeCount != beforeCount else {
            return nil
        }

        let captured = pasteboard.string(forType: .string)
        restoreSnapshot(snapshot, to: pasteboard)

        guard let captured, !captured.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return captured
    }

    private func simulateCommandKey(virtualKey: CGKeyCode) {
        let source = CGEventSource(stateID: .hidSystemState)
        guard let keyDown = CGEvent(keyboardEventSource: source, virtualKey: virtualKey, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: virtualKey, keyDown: false) else {
            return
        }

        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand
        keyDown.setIntegerValueField(.eventSourceUserData, value: Self.syntheticEventTag)
        keyUp.setIntegerValueField(.eventSourceUserData, value: Self.syntheticEventTag)

        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
    }

    private func snapshotPasteboard(_ pasteboard: NSPasteboard) -> [[NSPasteboard.PasteboardType: Data]] {
        guard let items = pasteboard.pasteboardItems else { return [] }
        return items.compactMap { item in
            var entry: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types {
                if let data = item.data(forType: type) {
                    entry[type] = data
                }
            }
            return entry.isEmpty ? nil : entry
        }
    }

    private func restoreIfUnchanged(
        _ snapshot: [[NSPasteboard.PasteboardType: Data]],
        expectedChangeCount: Int
    ) {
        let pasteboard = NSPasteboard.general
        guard pasteboard.changeCount == expectedChangeCount else {
            return
        }
        restoreSnapshot(snapshot, to: pasteboard)
    }

    private func restoreSnapshot(
        _ snapshot: [[NSPasteboard.PasteboardType: Data]],
        to pasteboard: NSPasteboard
    ) {
        pasteboard.clearContents()
        guard !snapshot.isEmpty else { return }

        let restoredItems = snapshot.map { dataByType -> NSPasteboardItem in
            let item = NSPasteboardItem()
            for (type, data) in dataByType {
                item.setData(data, forType: type)
            }
            return item
        }
        pasteboard.writeObjects(restoredItems)
    }
}
