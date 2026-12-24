import AppKit
import ZeroTypeCore

@MainActor
final class GlobalHotkeyManager {
    nonisolated(unsafe) private var globalMonitor: Any?
    nonisolated(unsafe) private var localMonitor: Any?

    private var hotkey: HotkeyOption = .rightOption
    private var triggerMode: TriggerMode = .hold
    private var cycleProviderShortcut: KeyShortcut = .defaultCycleProvider
    private var cycleStyleShortcut: KeyShortcut = .defaultCycleStyle
    var isRecordingShortcut = false

    private var isHoldActive = false
    private var modifierPressed = false
    private var comboKeyPressed = false
    private var interruptedByOtherKey = false
    private var isSessionActiveProvider: (() -> Bool)?

    var onStart: (() -> Void)?
    var onStop: (() -> Void)?
    var onToggle: (() -> Void)?
    var onCancel: (() -> Void)?
    var onCycleProvider: (() -> Void)?
    var onCycleStyle: (() -> Void)?

    func configure(
        hotkey: HotkeyOption,
        triggerMode: TriggerMode,
        cycleProviderShortcut: KeyShortcut,
        cycleStyleShortcut: KeyShortcut,
        isSessionActive: @escaping () -> Bool
    ) {
        self.hotkey = hotkey
        self.triggerMode = triggerMode
        self.cycleProviderShortcut = cycleProviderShortcut
        self.cycleStyleShortcut = cycleStyleShortcut
        self.isSessionActiveProvider = isSessionActive
        resetState()
        restartMonitors()
    }

    func stop() {
        if let globalMonitor {
            NSEvent.removeMonitor(globalMonitor)
            self.globalMonitor = nil
        }
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
            self.localMonitor = nil
        }
        resetState()
    }

    deinit {
        if let globalMonitor {
            NSEvent.removeMonitor(globalMonitor)
        }
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
        }
    }

    private func resetState() {
        isHoldActive = false
        modifierPressed = false
        comboKeyPressed = false
        interruptedByOtherKey = false
    }

    private func restartMonitors() {
        stop()
        let mask: NSEvent.EventTypeMask = [.flagsChanged, .keyDown, .keyUp]

        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
            if event.cgEvent?.getIntegerValueField(.eventSourceUserData) == TextInjector.syntheticEventTag {
                return
            }
            let type = event.type
            let keyCode = event.keyCode
            let flags = event.modifierFlags
            let isRepeat = event.type == .keyDown ? event.isARepeat : false
            Task { @MainActor [weak self] in
                guard let self, !self.isRecordingShortcut else { return }
                self.handleEvent(type: type, keyCode: keyCode, flags: flags, isRepeat: isRepeat)
            }
        }

        localMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            if event.cgEvent?.getIntegerValueField(.eventSourceUserData) == TextInjector.syntheticEventTag {
                return event
            }
            guard let self else { return event }
            if self.isRecordingShortcut {
                return event
            }
            let type = event.type
            let keyCode = event.keyCode
            let flags = event.modifierFlags
            let isRepeat = event.type == .keyDown ? event.isARepeat : false

            // Consume quick-switch shortcuts locally so macOS does not emit an error beep
            if type == .keyDown && !isRepeat {
                if self.matches(self.cycleProviderShortcut, keyCode: keyCode, flags: flags) {
                    self.cancelModifierHoldForShortcut()
                    self.onCycleProvider?()
                    return nil
                }
                if self.matches(self.cycleStyleShortcut, keyCode: keyCode, flags: flags) {
                    self.cancelModifierHoldForShortcut()
                    self.onCycleStyle?()
                    return nil
                }
            }

            Task { @MainActor [weak self] in
                guard let self, !self.isRecordingShortcut else { return }
                self.handleEvent(type: type, keyCode: keyCode, flags: flags, isRepeat: isRepeat)
            }
            return event
        }
    }

    private func handleEvent(
        type: NSEvent.EventType,
        keyCode: UInt16,
        flags: NSEvent.ModifierFlags,
        isRepeat: Bool
    ) {
        if isRecordingShortcut {
            return
        }

        // Escape cancels an active recording session
        if type == .keyDown && keyCode == 53 && !isRepeat {
            if isSessionActiveProvider?() == true || isHoldActive {
                isHoldActive = false
                interruptedByOtherKey = true
                onCancel?()
            }
            return
        }

        if type == .keyDown && !isRepeat {
            if matches(cycleProviderShortcut, keyCode: keyCode, flags: flags) {
                cancelModifierHoldForShortcut()
                onCycleProvider?()
                return
            }
            if matches(cycleStyleShortcut, keyCode: keyCode, flags: flags) {
                cancelModifierHoldForShortcut()
                onCycleStyle?()
                return
            }
        }

        if hotkey.isModifierOnly {
            handleModifierOnlyEvent(type: type, keyCode: keyCode, flags: flags)
        } else {
            handleComboEvent(type: type, keyCode: keyCode, flags: flags, isRepeat: isRepeat)
        }
    }

    private func matches(_ shortcut: KeyShortcut, keyCode: UInt16, flags: NSEvent.ModifierFlags) -> Bool {
        guard shortcut.isEnabled, shortcut.hasModifier, keyCode == shortcut.keyCode else {
            return false
        }
        let relevant = flags.intersection([.command, .option, .control, .shift])
        var expected: NSEvent.ModifierFlags = []
        if shortcut.command { expected.insert(.command) }
        if shortcut.option { expected.insert(.option) }
        if shortcut.control { expected.insert(.control) }
        if shortcut.shift { expected.insert(.shift) }
        return relevant == expected
    }

    private func cancelModifierHoldForShortcut() {
        if modifierPressed {
            interruptedByOtherKey = true
            modifierPressed = false
        }
        if isHoldActive {
            isHoldActive = false
        }
    }

    private func handleModifierOnlyEvent(
        type: NSEvent.EventType,
        keyCode: UInt16,
        flags: NSEvent.ModifierFlags
    ) {
        let relevant = flags.intersection([.command, .option, .control, .shift, .function])

        if type == .keyDown {
            // If user presses another key while holding the modifier, treat it as a normal shortcut
            if modifierPressed {
                interruptedByOtherKey = true
                if triggerMode == .hold && isHoldActive {
                    isHoldActive = false
                    onCancel?()
                }
            }
            return
        }

        guard type == .flagsChanged else { return }

        guard keyCode == hotkey.keyCode else {
            // Another modifier was pressed while holding our hotkey
            if modifierPressed && !relevant.isEmpty {
                interruptedByOtherKey = true
                if triggerMode == .hold && isHoldActive {
                    isHoldActive = false
                    onCancel?()
                }
            }
            return
        }

        let targetFlag = requiredFlag(for: hotkey)
        let isDown = relevant.contains(targetFlag)
        let hasOtherModifiers = !relevant.subtracting([targetFlag]).isEmpty

        if isDown && !hasOtherModifiers {
            if !modifierPressed {
                modifierPressed = true
                interruptedByOtherKey = false
                if triggerMode == .hold {
                    isHoldActive = true
                    onStart?()
                }
            }
        } else if !isDown {
            if modifierPressed {
                let wasInterrupted = interruptedByOtherKey
                modifierPressed = false
                interruptedByOtherKey = false

                switch triggerMode {
                case .hold:
                    if isHoldActive {
                        isHoldActive = false
                        if !wasInterrupted {
                            onStop?()
                        }
                    }
                case .toggle:
                    if !wasInterrupted {
                        onToggle?()
                    }
                }
            }
        }
    }

    private func handleComboEvent(
        type: NSEvent.EventType,
        keyCode: UInt16,
        flags: NSEvent.ModifierFlags,
        isRepeat: Bool
    ) {
        let relevant = flags.intersection([.command, .option, .control, .shift])
        let targetFlag = requiredFlag(for: hotkey)

        if type == .keyDown && keyCode == hotkey.keyCode && !isRepeat {
            let matchesModifiers = relevant == targetFlag
            if matchesModifiers && !comboKeyPressed {
                comboKeyPressed = true
                switch triggerMode {
                case .hold:
                    isHoldActive = true
                    onStart?()
                case .toggle:
                    onToggle?()
                }
            }
        } else if type == .keyUp && keyCode == hotkey.keyCode {
            if comboKeyPressed {
                comboKeyPressed = false
                if triggerMode == .hold && isHoldActive {
                    isHoldActive = false
                    onStop?()
                }
            }
        } else if type == .flagsChanged && triggerMode == .hold && isHoldActive {
            // If user releases the modifier before releasing Space in hold mode
            if !relevant.contains(targetFlag) {
                comboKeyPressed = false
                isHoldActive = false
                onStop?()
            }
        }
    }

    private func requiredFlag(for option: HotkeyOption) -> NSEvent.ModifierFlags {
        switch option {
        case .rightOption, .optionSpace: return .option
        case .rightCommand: return .command
        case .fn: return .function
        case .controlSpace: return .control
        }
    }
}
