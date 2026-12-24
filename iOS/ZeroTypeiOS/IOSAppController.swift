import Foundation
import SwiftUI
import UIKit
import ZeroTypeCore

@MainActor
final class IOSAppController: ObservableObject {
    enum Tab: Hashable {
        case dictate
        case history
        case settings
    }

    @Published var selectedTab: Tab = .dictate
    @Published var settings: AppSettings {
        didSet {
            settingsStore.save(settings)
        }
    }
    @Published private(set) var phase: DictationPhase = .idle
    @Published private(set) var history: [DictationEntry] = []
    @Published private(set) var levels: [CGFloat] = Array(repeating: 0.08, count: 18)
    @Published private(set) var elapsedSeconds: TimeInterval = 0
    @Published private(set) var lastResultText: String = ""
    @Published private(set) var lastResultProvider: AIProvider?
    @Published private(set) var lastResultModelName: String?
    @Published private(set) var lastResultMode: DictationMode = .dictation
    @Published private(set) var lastResultStyle: CleanupStyle?

    // Keyboard handoff state
    @Published private(set) var isKeyboardSession = false
    @Published private(set) var activeRequestID: UUID?
    @Published private(set) var activeMode: DictationMode = .dictation
    @Published private(set) var activeSelectedText: String?
    @Published private(set) var showReturnToKeyboardBanner = false

    // Standalone Speak-to-Edit input
    @Published var standaloneEditSource: String = ""
    @Published var useStandaloneEditSource = false

    private let settingsStore = SharedAppConfig.makeSettingsStore()
    private let secretStore = SharedAppConfig.makeSecretStore()
    private let historyStore = SharedAppConfig.makeHistoryStore()
    private let bridgeStore = SharedAppConfig.makeBridgeStore()
    private let audioRecorder = IOSAudioRecorder()
    private let dictationService = CloudDictationService()

    private var processingTask: Task<Void, Never>?

    init() {
        self.settings = settingsStore.load()
        self.history = historyStore.load()
        if let latest = history.first {
            self.lastResultText = latest.polishedText
            self.lastResultProvider = latest.provider
            self.lastResultModelName = latest.modelName
            self.lastResultMode = latest.mode
            self.lastResultStyle = latest.cleanupStyle
        }

        audioRecorder.onLevelUpdate = { [weak self] level, elapsed in
            self?.pushLevel(level, elapsed: elapsed)
        }
    }

    var isRecording: Bool {
        if case .recording = phase { return true }
        return false
    }

    var isAppGroupActive: Bool {
        SharedAppConfig.isAppGroupContainerAvailable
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

    func effectiveAPIKey(for provider: AIProvider) -> String {
        secretStore.apiKey(for: provider)
    }

    func storedAPIKey(for provider: AIProvider) -> String {
        secretStore.storedAPIKey(for: provider)
    }

    func hasAPIKey(for provider: AIProvider) -> Bool {
        secretStore.hasAPIKey(for: provider)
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

    func copyText(_ text: String) {
        UIPasteboard.general.string = text
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    func clearHistory() {
        historyStore.clear()
        history = []
    }

    func reloadSharedData() {
        history = historyStore.load()
        settings = settingsStore.load()
    }

    func handleIncomingURL(_ url: URL) {
        guard let request = SharedAppConfig.parseDictateURL(url) else { return }

        let bridgePayload = bridgeStore.load()
        let selectedText = (request.mode == .edit && bridgePayload.requestID == request.requestID)
            ? bridgePayload.selectedText
            : nil

        isKeyboardSession = true
        activeRequestID = request.requestID
        activeMode = selectedText != nil ? .edit : request.mode
        activeSelectedText = selectedText
        showReturnToKeyboardBanner = false
        selectedTab = .dictate

        if audioRecorder.isRecording {
            audioRecorder.cancelRecording()
            phase = .idle
        }

        if !hasAnyUsableAPIKey {
            let message = "API 키를 먼저 설정 탭에서 등록해주세요."
            phase = .error(message)
            bridgeStore.failRequest(requestID: request.requestID, message: message)
            DarwinNotificationHelper.postBridgeUpdated()
            selectedTab = .settings
            return
        }

        startRecording(fromKeyboard: true)
    }

    func toggleRecording() {
        if audioRecorder.isRecording {
            stopRecordingAndProcess()
        } else if !phase.isProcessing {
            isKeyboardSession = false
            activeRequestID = nil
            showReturnToKeyboardBanner = false

            let trimmedStandalone = standaloneEditSource.trimmingCharacters(in: .whitespacesAndNewlines)
            if useStandaloneEditSource && !trimmedStandalone.isEmpty {
                activeMode = .edit
                activeSelectedText = trimmedStandalone
            } else {
                activeMode = .dictation
                activeSelectedText = nil
            }
            startRecording(fromKeyboard: false)
        }
    }

    func cancelRecording() {
        guard audioRecorder.isRecording else { return }
        audioRecorder.cancelRecording()
        phase = .idle
        resetLevels()
        if isKeyboardSession {
            bridgeStore.reset()
            DarwinNotificationHelper.postBridgeUpdated()
            isKeyboardSession = false
            activeRequestID = nil
            activeSelectedText = nil
            activeMode = .dictation
        }
    }

    func dismissReturnBanner() {
        showReturnToKeyboardBanner = false
    }

    private func startRecording(fromKeyboard: Bool) {
        guard !audioRecorder.isRecording, !phase.isProcessing else { return }

        guard hasAnyUsableAPIKey else {
            let message = "\(settings.provider.displayName) API 키를 먼저 설정해주세요."
            phase = .error(message)
            if fromKeyboard {
                bridgeStore.failRequest(requestID: activeRequestID, message: message)
                DarwinNotificationHelper.postBridgeUpdated()
            }
            return
        }

        Task { @MainActor [weak self] in
            guard let self else { return }
            let granted = await self.audioRecorder.requestPermission()
            guard granted else {
                let message = "마이크 권한이 필요합니다. iOS 설정에서 허용해주세요."
                self.phase = .error(message)
                if fromKeyboard {
                    self.bridgeStore.failRequest(requestID: self.activeRequestID, message: message)
                    DarwinNotificationHelper.postBridgeUpdated()
                }
                return
            }

            do {
                self.resetLevels()
                try self.audioRecorder.startRecording()
                self.phase = .recording
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                if fromKeyboard {
                    self.bridgeStore.updateStatus(.recording, message: nil)
                    DarwinNotificationHelper.postBridgeUpdated()
                }
            } catch {
                self.phase = .error(error.localizedDescription)
                if fromKeyboard {
                    self.bridgeStore.failRequest(requestID: self.activeRequestID, message: error.localizedDescription)
                    DarwinNotificationHelper.postBridgeUpdated()
                }
            }
        }
    }

    private func stopRecordingAndProcess() {
        guard audioRecorder.isRecording else { return }
        guard let recorded = audioRecorder.stopRecording() else {
            phase = .idle
            return
        }

        guard recorded.duration >= 0.35 else {
            cancelKeyboardIfNeeded()
            phase = .idle
            return
        }

        guard recorded.peakPowerDB > -65 else {
            let message = "감지된 음성이 없습니다."
            phase = .error(message)
            if isKeyboardSession {
                bridgeStore.failRequest(requestID: activeRequestID, message: message)
                DarwinNotificationHelper.postBridgeUpdated()
            }
            return
        }

        UIImpactFeedbackGenerator(style: .light).impactOccurred()

        let currentSettings = settings
        let selectedText = activeSelectedText
        let mode: DictationMode = selectedText != nil ? .edit : .dictation
        let requestID = activeRequestID
        let keyboardSession = isKeyboardSession

        let initialPhase: DictationPhase
        if mode == .edit && currentSettings.provider == .gemini {
            initialPhase = .editing
        } else {
            initialPhase = currentSettings.provider == .gemini && currentSettings.enableAICleanup ? .cleaning : .transcribing
        }
        phase = initialPhase
        if keyboardSession {
            bridgeStore.updateStatus(Self.bridgeStatus(from: initialPhase), message: initialPhase.statusLabel)
            DarwinNotificationHelper.postBridgeUpdated()
        }

        processingTask?.cancel()
        processingTask = Task { @MainActor [weak self] in
            guard let self else { return }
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
                            if keyboardSession {
                                self.bridgeStore.updateStatus(Self.bridgeStatus(from: stage), message: stage.statusLabel)
                                DarwinNotificationHelper.postBridgeUpdated()
                            }
                        }
                    }
                )

                if let resolvedModel = result.modelName, !resolvedModel.isEmpty {
                    let usedCleanupStage = (mode == .edit || currentSettings.isCleanupActive)
                    switch result.provider {
                    case .gemini:
                        if self.settings.effectiveGeminiModel() == currentSettings.effectiveGeminiModel(),
                           self.settings.effectiveGeminiModel().lowercased() != resolvedModel.lowercased() {
                            self.settings.geminiModel = resolvedModel
                        }
                    case .openai:
                        if usedCleanupStage {
                            if self.settings.effectiveOpenAICleanupModel() == currentSettings.effectiveOpenAICleanupModel(),
                               self.settings.effectiveOpenAICleanupModel().lowercased() != resolvedModel.lowercased() {
                                self.settings.openAICleanupModel = resolvedModel
                            }
                        } else if self.settings.effectiveOpenAISTTModel() == currentSettings.effectiveOpenAISTTModel(),
                                  self.settings.effectiveOpenAISTTModel().lowercased() != resolvedModel.lowercased() {
                            self.settings.openAISTTModel = resolvedModel
                        }
                    case .groq:
                        if usedCleanupStage {
                            if self.settings.effectiveGroqCleanupModel() == currentSettings.effectiveGroqCleanupModel(),
                               self.settings.effectiveGroqCleanupModel().lowercased() != resolvedModel.lowercased() {
                                self.settings.groqCleanupModel = resolvedModel
                            }
                        } else if self.settings.effectiveGroqSTTModel() == currentSettings.effectiveGroqSTTModel(),
                                  self.settings.effectiveGroqSTTModel().lowercased() != resolvedModel.lowercased() {
                            self.settings.groqSTTModel = resolvedModel
                        }
                    }
                }

                let entry = DictationEntry(
                    rawTranscript: result.rawTranscript,
                    polishedText: result.polishedText,
                    provider: result.provider,
                    modelName: result.modelName,
                    durationSeconds: recorded.duration,
                    mode: mode,
                    cleanupStyle: mode == .edit ? nil : currentSettings.cleanupStyle,
                    sourceText: selectedText
                )
                self.history = self.historyStore.append(entry)
                self.lastResultText = result.polishedText
                self.lastResultProvider = result.provider
                self.lastResultModelName = result.modelName
                self.lastResultMode = mode
                self.lastResultStyle = entry.cleanupStyle

                UIPasteboard.general.string = result.polishedText

                if keyboardSession {
                    self.bridgeStore.completeRequest(
                        requestID: requestID,
                        text: result.polishedText,
                        provider: result.provider,
                        mode: mode
                    )
                    DarwinNotificationHelper.postBridgeUpdated()
                    self.showReturnToKeyboardBanner = true
                }

                UINotificationFeedbackGenerator().notificationOccurred(.success)
                self.phase = .success(result.polishedText)
            } catch {
                self.phase = .error(error.localizedDescription)
                UINotificationFeedbackGenerator().notificationOccurred(.error)
                if keyboardSession {
                    self.bridgeStore.failRequest(requestID: requestID, message: error.localizedDescription)
                    DarwinNotificationHelper.postBridgeUpdated()
                }
            }
        }
    }

    private func cancelKeyboardIfNeeded() {
        if isKeyboardSession {
            bridgeStore.reset()
            DarwinNotificationHelper.postBridgeUpdated()
            isKeyboardSession = false
            activeRequestID = nil
            activeSelectedText = nil
            activeMode = .dictation
        }
    }

    private func pushLevel(_ value: Float, elapsed: TimeInterval) {
        let clamped = CGFloat(max(0.08, min(1.0, value)))
        levels.removeFirst()
        levels.append(clamped)
        elapsedSeconds = elapsed
    }

    private func resetLevels() {
        levels = Array(repeating: 0.08, count: 18)
        elapsedSeconds = 0
    }

    private static func bridgeStatus(from phase: DictationPhase) -> BridgeStatus {
        switch phase {
        case .idle: return .idle
        case .recording: return .recording
        case .transcribing: return .transcribing
        case .cleaning: return .cleaning
        case .editing: return .editing
        case .switchingProvider: return .switchingProvider
        case .success: return .ready
        case .error: return .error
        }
    }
}
