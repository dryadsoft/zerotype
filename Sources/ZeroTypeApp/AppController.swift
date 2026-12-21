import AppKit
import Combine
import Foundation
import ZeroTypeCore

@MainActor
final class AppController: ObservableObject {
    @Published var settings: AppSettings {
        didSet {
            settingsStore.save(settings)
            if oldValue.hotkey != settings.hotkey || oldValue.triggerMode != settings.triggerMode {
                reconfigureHotkey()
            }
        }
    }
    @Published private(set) var phase: DictationPhase = .idle
    @Published private(set) var history: [DictationEntry] = []

    let permissionManager = PermissionManager()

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
        try await dictationService.testConnection(settings: settings, apiKey: apiKey)
    }

    func copyEntry(_ entry: DictationEntry) {
        textInjector.copyToClipboard(entry.polishedText)
    }

    func clearHistory() {
        historyStore.clear()
        history = []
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
                self.selectionCaptureTask?.cancel()
                self.activeSelectedText = nil

                try self.audioRecorder.startRecording()
                self.phase = .recording
                self.hudController.showRecording()
                self.playSound(named: "Tink")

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
        guard recorded.peakPowerDB > -65 else {
            pendingSelectionTask?.cancel()
            reportError("감지된 음성이 없습니다.")
            return
        }

        let currentSettings = settings

        let initialIsEdit = capturedSoFar != nil
        if initialIsEdit && currentSettings.provider == .gemini {
            phase = .editing
        } else {
            phase = currentSettings.provider == .gemini && currentSettings.enableAICleanup ? .cleaning : .transcribing
        }
        hudController.showProcessing(phase)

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
                let result = try await self.dictationService.processAudioWithFailover(
                    wavData: recorded.wavData,
                    selectedText: selectedText,
                    settings: currentSettings,
                    secretStore: self.secretStore,
                    onStage: { stage in
                        Task { @MainActor [weak self] in
                            guard let self, self.phase.isProcessing else { return }
                            self.phase = stage
                            self.hudController.showProcessing(stage)
                        }
                    }
                )

                let entry = DictationEntry(
                    rawTranscript: result.rawTranscript,
                    polishedText: result.polishedText,
                    provider: result.provider,
                    durationSeconds: recorded.duration,
                    mode: selectedText != nil ? .edit : .dictation,
                    sourceText: selectedText
                )
                self.history = self.historyStore.append(entry)

                let outcome = self.textInjector.injectText(
                    result.polishedText,
                    autoPaste: currentSettings.autoPaste,
                    restoreClipboard: currentSettings.restoreClipboard
                )

                let fallbackPrefix = result.provider != currentSettings.provider
                    ? "[\(result.provider.displayName)] "
                    : ""

                switch outcome {
                case .pasted:
                    self.phase = .success(result.polishedText)
                    self.hudController.showSuccess(fallbackPrefix + result.polishedText, isWarning: false)
                case .copiedOnlyAccessibilityMissing:
                    self.phase = .success(result.polishedText)
                    self.hudController.showSuccess(fallbackPrefix + "복사됨 (자동 붙여넣기: 손쉬운 사용 허용 필요)", isWarning: true)
                case .copiedOnlyAutoPasteDisabled:
                    self.phase = .success(result.polishedText)
                    self.hudController.showSuccess(fallbackPrefix + "클립보드 복사됨: \(result.polishedText)", isWarning: false)
                }

                self.playSound(named: "Pop")

                Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 1_800_000_000)
                    guard let self else { return }
                    if case .success = self.phase {
                        self.phase = .idle
                    }
                }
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
