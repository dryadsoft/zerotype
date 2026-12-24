import AppKit
import Combine
import Foundation
import os
import ZeroTypeCore

@MainActor
final class AppController: ObservableObject {
    nonisolated private static let logger = Logger(subsystem: "com.zerotype.app", category: "Dictation")
    @Published var settings: AppSettings {
        didSet {
            settingsStore.save(settings)
            if oldValue.hotkey != settings.hotkey
                || oldValue.triggerMode != settings.triggerMode
                || oldValue.cycleProviderShortcut != settings.cycleProviderShortcut
                || oldValue.cycleStyleShortcut != settings.cycleStyleShortcut {
                reconfigureHotkey()
            }
        }
    }
    @Published private(set) var phase: DictationPhase = .idle
    @Published private(set) var history: [DictationEntry] = []
    @Published private(set) var isMicTesting = false
    @Published private(set) var micTestLevel: Float = 0

    let permissionManager = PermissionManager()
    let audioDeviceManager = AudioInputDeviceManager()

    private let settingsStore = SettingsStore()
    private let secretStore = FileSecretStore()
    private let historyStore = HistoryStore()
    private let audioRecorder = AudioRecorder()
    private let hotkeyManager = GlobalHotkeyManager()
    private let textInjector = TextInjector()
    private let dictationService = CloudDictationService()
    private let hudController = FloatingHUDController()
    private lazy var settingsWindowController = SettingsWindowController(controller: self)

    private var processingTask: Task<Void, Never>?
    private var selectionCaptureTask: Task<String?, Never>?
    private var activeSelectedText: String?
    private var didBootstrap = false

    init() {
        self.settings = settingsStore.load()
        self.history = historyStore.load()

        audioRecorder.onLevelUpdate = { [weak self] level, elapsed in
            self?.hudController.updateLevel(level, elapsed: elapsed)
        }

        hudController.onCancelRequested = { [weak self] in
            self?.cancelActiveRecording()
        }

        hotkeyManager.onStart = { [weak self] in
            self?.startRecording()
        }
        hotkeyManager.onStop = { [weak self] in
            self?.stopRecordingAndProcess()
        }
        hotkeyManager.onToggle = { [weak self] in
            self?.handleToggleTrigger()
        }
        hotkeyManager.onCancel = { [weak self] in
            self?.cancelActiveRecording()
        }
        hotkeyManager.onCycleProvider = { [weak self] in
            self?.cycleProvider()
        }
        hotkeyManager.onCycleStyle = { [weak self] in
            self?.cycleCleanupStyle()
        }
    }

    func bootstrap() {
        guard !didBootstrap else { return }
        didBootstrap = true
        NSApp.setActivationPolicy(.accessory)
        reconfigureHotkey()

        if !hasAnyUsableAPIKey {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                self?.openSettings()
            }
        }
    }

    var configuredProviders: [AIProvider] {
        AIProvider.allCases.filter { hasAPIKey(for: $0) }
    }

    var hasAnyUsableAPIKey: Bool {
        if settings.enableProviderFailover {
            return !settings.candidateProviders(hasKey: { hasAPIKey(for: $0) }).isEmpty
        }
        return hasAPIKey(for: settings.provider)
    }

    var menuBarIconName: String {
        switch phase {
        case .recording: return "mic.fill"
        case .transcribing, .cleaning, .editing: return "sparkles"
        case .switchingProvider: return "arrow.triangle.2.circlepath"
        case .error: return "exclamationmark.triangle"
        case .idle, .success: return "waveform.circle"
        }
    }

    func openSettings() {
        settingsWindowController.show()
    }

    func keepSettingsWindowInFront() {
        DispatchQueue.main.async { [weak self] in
            self?.settingsWindowController.bringToFrontIfVisible()
        }
    }

    func effectiveAPIKey(for provider: AIProvider) -> String {
        secretStore.apiKey(for: provider)
    }

    func storedAPIKey(for provider: AIProvider) -> String {
        secretStore.storedAPIKey(for: provider)
    }

    func hasAPIKey(for provider: AIProvider) -> Bool {
        secretStore.hasAPIKey(for: provider)
    }

    func isUsingEnvFallback(for provider: AIProvider) -> Bool {
        secretStore.isUsingEnvironmentFallback(for: provider)
    }

    func saveAPIKey(_ key: String, for provider: AIProvider) throws {
        try secretStore.setAPIKey(key, for: provider)
        objectWillChange.send()
    }

    func testConnection(using apiKey: String) async throws {
        try await testConnection(for: settings.provider, using: apiKey)
    }

    func testConnection(for provider: AIProvider, using apiKey: String) async throws {
        var testSettings = settings
        testSettings.provider = provider
        try await dictationService.testConnection(settings: testSettings, apiKey: apiKey)
    }

    func fetchAvailableGeminiModels(using apiKey: String) async throws -> [String] {
        try await fetchAvailableModels(for: .gemini, using: apiKey)
    }

    func fetchAvailableModels(for provider: AIProvider, using apiKey: String) async throws -> [String] {
        try await dictationService.listAvailableModels(for: provider, apiKey: apiKey)
    }

    func copyEntry(_ entry: DictationEntry) {
        textInjector.copyToClipboard(entry.polishedText)
    }

    func clearHistory() {
        historyStore.clear()
        history = []
    }

    var activeInputDevice: AudioInputDevice? {
        audioDeviceManager.currentInputDevice(preferredUID: settings.selectedInputDeviceUID)
    }

    var activeInputDeviceName: String {
        audioDeviceManager.activeInputDeviceName(preferredUID: settings.selectedInputDeviceUID)
    }

    func toggleMicTest() {
        if isMicTesting {
            stopMicTest()
            return
        }
        guard !audioRecorder.isRecording, !phase.isProcessing else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            let micGranted = await self.permissionManager.requestMicrophoneAccess()
            guard micGranted else {
                self.reportError("마이크 권한이 필요합니다. 설정 > 권한에서 허용해주세요.")
                return
            }
            do {
                let device = self.audioDeviceManager.resolveInputDevice(preferredUID: self.settings.selectedInputDeviceUID)
                try self.audioRecorder.startMicMonitor(targetDevice: device) { [weak self] level in
                    self?.micTestLevel = level
                }
                self.isMicTesting = true
            } catch {
                self.isMicTesting = false
                self.micTestLevel = 0
                self.reportError(error.localizedDescription)
            }
        }
    }

    func stopMicTest() {
        audioRecorder.stopMicMonitor()
        isMicTesting = false
        micTestLevel = 0
    }

    func setCleanupStyle(_ style: CleanupStyle) {
        settings.cleanupStyle = style
        settings.enableAICleanup = (style != .raw)
    }

    func setShortcutRecording(_ active: Bool) {
        hotkeyManager.isRecordingShortcut = active
    }

    func cycleProvider() {
        guard !audioRecorder.isRecording, !phase.isProcessing else { return }
        let next = settings.cycleToNextProvider(availableProviders: configuredProviders)
        let subtitle: String
        switch next {
        case .gemini:
            subtitle = settings.effectiveGeminiModel()
        case .groq:
            subtitle = settings.isCleanupActive
                ? "\(settings.effectiveGroqSTTModel()) → \(settings.effectiveGroqCleanupModel())"
                : settings.effectiveGroqSTTModel()
        case .openai:
            subtitle = settings.isCleanupActive
                ? "\(settings.effectiveOpenAISTTModel()) → \(settings.effectiveOpenAICleanupModel())"
                : settings.effectiveOpenAISTTModel()
        }
        hudController.showToast(
            icon: "cpu",
            title: "AI 엔진: \(next.displayName)",
            subtitle: subtitle,
            tint: .blue
        )
    }

    func cycleCleanupStyle() {
        guard !audioRecorder.isRecording, !phase.isProcessing else { return }
        let next = settings.cycleToNextCleanupStyle()
        hudController.showToast(
            icon: next.iconName,
            title: "변환 모드: \(next.displayName)",
            subtitle: next.description,
            tint: .purple
        )
    }

    func toggleRecordingFromMenu() {
        if audioRecorder.isRecording {
            stopRecordingAndProcess()
        } else {
            // Menu bar clicks steal focus from the target app, so start normal dictation
            startRecording(allowSpeakToEdit: false)
        }
    }

    private func reconfigureHotkey() {
        hotkeyManager.configure(
            hotkey: settings.hotkey,
            triggerMode: settings.triggerMode,
            cycleProviderShortcut: settings.cycleProviderShortcut,
            cycleStyleShortcut: settings.cycleStyleShortcut,
            isSessionActive: { [weak self] in
                self?.audioRecorder.isRecording ?? false
            }
        )
    }

    private func handleToggleTrigger() {
        if audioRecorder.isRecording {
            stopRecordingAndProcess()
        } else if !phase.isProcessing {
            startRecording()
        }
    }

    private func startRecording(allowSpeakToEdit: Bool = true) {
        guard !audioRecorder.isRecording, !phase.isProcessing else { return }

        guard hasAnyUsableAPIKey else {
            reportError("\(settings.provider.displayName) API 키를 먼저 설정해주세요.")
            return
        }

        let shouldCaptureSelection = allowSpeakToEdit && settings.enableSpeakToEdit

        Task { @MainActor [weak self] in
            guard let self else { return }
            let micGranted = await self.permissionManager.requestMicrophoneAccess()
            guard micGranted else {
                self.reportError("마이크 권한이 필요합니다. 설정 > 권한에서 허용해주세요.")
                return
            }

            do {
                self.stopMicTest()
                self.selectionCaptureTask?.cancel()
                self.activeSelectedText = nil

                let targetDevice = self.audioDeviceManager.resolveInputDevice(preferredUID: self.settings.selectedInputDeviceUID)
                try self.audioRecorder.startRecording(targetDevice: targetDevice)
                self.phase = .recording
                self.hudController.showRecording()

                // Avoid opening a Bluetooth output stream simultaneously with HFP input activation
                if targetDevice?.isBluetooth != true {
                    self.playSound(named: "Tink")
                }

                if shouldCaptureSelection {
                    self.selectionCaptureTask = Task { @MainActor [weak self] in
                        guard let self else { return nil }
                        let captured = await self.textInjector.captureSelectedText()
                        guard !Task.isCancelled, self.audioRecorder.isRecording else { return nil }
                        self.activeSelectedText = captured
                        if captured != nil {
                            self.hudController.setEditMode(true)
                        }
                        return captured
                    }
                }
            } catch {
                self.reportError(error.localizedDescription)
            }
        }
    }

    private func stopRecordingAndProcess() {
        guard audioRecorder.isRecording else { return }
        let pendingSelectionTask = selectionCaptureTask
        let capturedSoFar = activeSelectedText
        selectionCaptureTask = nil
        activeSelectedText = nil

        guard let recorded = audioRecorder.stopRecording() else {
            pendingSelectionTask?.cancel()
            phase = .idle
            hudController.hide()
            return
        }

        // Ignore accidental brief taps (< 0.35s)
        guard recorded.duration >= 0.35 else {
            pendingSelectionTask?.cancel()
            phase = .idle
            hudController.hide()
            return
        }

        // Ignore completely silent captures
        guard recorded.sampleCount > 0, recorded.peakPowerDB > -58 else {
            pendingSelectionTask?.cancel()
            Self.logger.warning(
                "Silence detected on device=\(recorded.deviceName, privacy: .public) samples=\(recorded.sampleCount) peakDB=\(recorded.peakPowerDB, format: .fixed(precision: 1)) rmsDB=\(recorded.rmsDB, format: .fixed(precision: 1))"
            )
            reportError("마이크(\(recorded.deviceName))에서 소리가 감지되지 않았습니다. 설정에서 마이크를 변경해보세요.")
            return
        }

        let currentSettings = settings

        let initialIsEdit = capturedSoFar != nil
        if initialIsEdit && currentSettings.provider == .gemini {
            phase = .editing
        } else {
            phase = currentSettings.provider == .gemini && currentSettings.isCleanupActive ? .cleaning : .transcribing
        }
        let initialLabel = phase == .cleaning ? currentSettings.cleanupStyle.processingLabel : nil
        hudController.showProcessing(phase, labelOverride: initialLabel)

        processingTask?.cancel()
        processingTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let selectedText: String?
            if let capturedSoFar {
                selectedText = capturedSoFar
            } else if let pendingSelectionTask {
                selectedText = await pendingSelectionTask.value
            } else {
                selectedText = nil
            }

            if selectedText != nil && currentSettings.provider == .gemini {
                self.phase = .editing
                self.hudController.showProcessing(.editing)
            }

            do {
                let apiStart = Date()
                let result = try await self.dictationService.processAudioWithFailover(
                    wavData: recorded.wavData,
                    selectedText: selectedText,
                    settings: currentSettings,
                    secretStore: self.secretStore,
                    onStage: { stage in
                        Task { @MainActor [weak self] in
                            guard let self, self.phase.isProcessing else { return }
                            self.phase = stage
                            let override = (stage == .cleaning) ? currentSettings.cleanupStyle.processingLabel : nil
                            self.hudController.showProcessing(stage, labelOverride: override)
                        }
                    },
                    onFallback: { from, to, error in
                        Self.logger.warning(
                            "Provider failover \(from.displayName, privacy: .public) -> \(to.displayName, privacy: .public): \(error.localizedDescription, privacy: .public)"
                        )
                    }
                )
                let elapsedMs = Int(Date().timeIntervalSince(apiStart) * 1000)
                Self.logger.info(
                    "Dictation succeeded provider=\(result.provider.displayName, privacy: .public) model=\(result.modelName ?? "unknown", privacy: .public) elapsedMs=\(elapsedMs)"
                )

                if let resolvedModel = result.modelName, !resolvedModel.isEmpty {
                    let usedCleanupStage = (selectedText != nil || currentSettings.isCleanupActive)
                    switch result.provider {
                    case .gemini:
                        if self.settings.effectiveGeminiModel() == currentSettings.effectiveGeminiModel(),
                           self.settings.effectiveGeminiModel().lowercased() != resolvedModel.lowercased() {
                            let previousModel = self.settings.effectiveGeminiModel()
                            self.settings.geminiModel = resolvedModel
                            Self.logger.info(
                                "Auto-updated Gemini model setting \(previousModel, privacy: .public) -> \(resolvedModel, privacy: .public)"
                            )
                        }
                    case .openai:
                        if usedCleanupStage {
                            if self.settings.effectiveOpenAICleanupModel() == currentSettings.effectiveOpenAICleanupModel(),
                               self.settings.effectiveOpenAICleanupModel().lowercased() != resolvedModel.lowercased() {
                                let previousModel = self.settings.effectiveOpenAICleanupModel()
                                self.settings.openAICleanupModel = resolvedModel
                                Self.logger.info(
                                    "Auto-updated OpenAI cleanup model setting \(previousModel, privacy: .public) -> \(resolvedModel, privacy: .public)"
                                )
                            }
                        } else if self.settings.effectiveOpenAISTTModel() == currentSettings.effectiveOpenAISTTModel(),
                                  self.settings.effectiveOpenAISTTModel().lowercased() != resolvedModel.lowercased() {
                            let previousModel = self.settings.effectiveOpenAISTTModel()
                            self.settings.openAISTTModel = resolvedModel
                            Self.logger.info(
                                "Auto-updated OpenAI STT model setting \(previousModel, privacy: .public) -> \(resolvedModel, privacy: .public)"
                            )
                        }
                    case .groq:
                        if usedCleanupStage {
                            if self.settings.effectiveGroqCleanupModel() == currentSettings.effectiveGroqCleanupModel(),
                               self.settings.effectiveGroqCleanupModel().lowercased() != resolvedModel.lowercased() {
                                let previousModel = self.settings.effectiveGroqCleanupModel()
                                self.settings.groqCleanupModel = resolvedModel
                                Self.logger.info(
                                    "Auto-updated Groq cleanup model setting \(previousModel, privacy: .public) -> \(resolvedModel, privacy: .public)"
                                )
                            }
                        } else if self.settings.effectiveGroqSTTModel() == currentSettings.effectiveGroqSTTModel(),
                                  self.settings.effectiveGroqSTTModel().lowercased() != resolvedModel.lowercased() {
                            let previousModel = self.settings.effectiveGroqSTTModel()
                            self.settings.groqSTTModel = resolvedModel
                            Self.logger.info(
                                "Auto-updated Groq STT model setting \(previousModel, privacy: .public) -> \(resolvedModel, privacy: .public)"
                            )
                        }
                    }
                }

                let entry = DictationEntry(
                    rawTranscript: result.rawTranscript,
                    polishedText: result.polishedText,
                    provider: result.provider,
                    modelName: result.modelName,
                    durationSeconds: recorded.duration,
                    mode: selectedText != nil ? .edit : .dictation,
                    cleanupStyle: selectedText != nil ? nil : currentSettings.cleanupStyle,
                    sourceText: selectedText
                )
                self.history = self.historyStore.append(entry)

                let outcome = self.textInjector.injectText(
                    result.polishedText,
                    autoPaste: currentSettings.autoPaste,
                    restoreClipboard: currentSettings.restoreClipboard
                )

                let modeLabel = selectedText != nil ? "편집" : currentSettings.cleanupStyle.shortName
                let successSubtitle = "\(entry.aiDisplayLabel) · \(modeLabel)"
                let fallbackPrefix = result.provider != currentSettings.provider
                    ? "[\(result.provider.displayName)] "
                    : ""

                switch outcome {
                case .pasted:
                    self.phase = .success(result.polishedText)
                    self.hudController.showSuccess(fallbackPrefix + result.polishedText, subtitle: successSubtitle, isWarning: false)
                case .copiedOnlyAccessibilityMissing:
                    self.phase = .success(result.polishedText)
                    self.hudController.showSuccess(fallbackPrefix + "복사됨 (자동 붙여넣기: 손쉬운 사용 허용 필요)", subtitle: successSubtitle, isWarning: true)
                case .copiedOnlyAutoPasteDisabled:
                    self.phase = .success(result.polishedText)
                    self.hudController.showSuccess(fallbackPrefix + "클립보드 복사됨: \(result.polishedText)", subtitle: successSubtitle, isWarning: false)
                }

                self.playSound(named: "Pop")

                Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 1_800_000_000)
                    guard let self else { return }
                    if case .success = self.phase {
                        self.phase = .idle
                    }
                }
            } catch DictationError.emptySpeech {
                Self.logger.warning(
                    "Empty speech from provider despite non-silent audio device=\(recorded.deviceName, privacy: .public) peakDB=\(recorded.peakPowerDB, format: .fixed(precision: 1)) rmsDB=\(recorded.rmsDB, format: .fixed(precision: 1))"
                )
                self.reportError("음성이 인식되지 않았습니다 (\(recorded.deviceName)). 마이크 설정이나 주변 소음을 확인해주세요.")
            } catch {
                self.reportError(error.localizedDescription)
            }
        }
    }

    private func cancelActiveRecording() {
        guard audioRecorder.isRecording else { return }
        selectionCaptureTask?.cancel()
        selectionCaptureTask = nil
        activeSelectedText = nil
        audioRecorder.cancelRecording()
        phase = .idle
        hudController.hide()
    }

    private func reportError(_ message: String) {
        phase = .error(message)
        hudController.showError(message)
        playSound(named: "Basso")
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 3_400_000_000)
            guard let self else { return }
            if case .error = self.phase {
                self.phase = .idle
            }
        }
    }

    private func playSound(named name: String) {
        guard settings.soundFeedback else { return }
        NSSound(named: NSSound.Name(name))?.play()
    }
}
