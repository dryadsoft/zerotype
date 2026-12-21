import AppKit
import ZeroTypeCore

@MainActor
final class GlobalHotkeyManager {
    nonisolated(unsafe) private var globalMonitor: Any?
    nonisolated(unsafe) private var localMonitor: Any?

    private var hotkey: HotkeyOption = .rightOption
    private var triggerMode: TriggerMode = .hold

    private var isHoldActive = false
    private var modifierPressed = false
    private var comboKeyPressed = false
    private var interruptedByOtherKey = false
    private var isSessionActiveProvider: (() -> Bool)?

    var onStart: (() -> Void)?
    var onStop: (() -> Void)?
    var onToggle: (() -> Void)?
    var onCancel: (() -> Void)?

    func configure(
        hotkey: HotkeyOption,
        triggerMode: TriggerMode,
        isSessionActive: @escaping () -> Bool
    ) {
        self.hotkey = hotkey
        self.triggerMode = triggerMode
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
                self?.handleEvent(type: type, keyCode: keyCode, flags: flags, isRepeat: isRepeat)
            }
        }

        localMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            if event.cgEvent?.getIntegerValueField(.eventSourceUserData) == TextInjector.syntheticEventTag {
                return event
            }
            let type = event.type
            let keyCode = event.keyCode
            let flags = event.modifierFlags
            let isRepeat = event.type == .keyDown ? event.isARepeat : false
            Task { @MainActor [weak self] in
                self?.handleEvent(type: type, keyCode: keyCode, flags: flags, isRepeat: isRepeat)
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
        // Escape cancels an active recording session
        if type == .keyDown && keyCode == 53 && !isRepeat {
            if isSessionActiveProvider?() == true || isHoldActive {
                isHoldActive = false
                interruptedByOtherKey = true
                onCancel?()
            }
            return
        }

        if hotkey.isModifierOnly {
            handleModifierOnlyEvent(type: type, keyCode: keyCode, flags: flags)
        } else {
            handleComboEvent(type: type, keyCode: keyCode, flags: flags, isRepeat: isRepeat)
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
