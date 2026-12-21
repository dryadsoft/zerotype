import Foundation

public final class OpenAIClient: DictationProviderClient, @unchecked Sendable {
    private let pipeline: OpenAICompatiblePipeline

    public init(
        session: URLSession = .shared,
        baseURL: String = "https://api.openai.com/v1"
    ) {
        self.pipeline = OpenAICompatiblePipeline(
            provider: .openai,
            transcriptionsURL: URL(string: "\(baseURL)/audio/transcriptions")!,
            chatCompletionsURL: URL(string: "\(baseURL)/chat/completions")!,
            modelsURL: URL(string: "\(baseURL)/models")!,
            includeResponseFormatField: false,
            session: session
        )
    }

    public func processAudio(
        wavData: Data,
        selectedText: String?,
        settings: AppSettings,
        apiKey: String,
        onStage: @Sendable (DictationPhase) -> Void
    ) async throws -> DictationResult {
        try await pipeline.processAudio(
            wavData: wavData,
            selectedText: selectedText,
            sttModel: settings.effectiveOpenAISTTModel(),
            cleanupModel: settings.effectiveOpenAICleanupModel(),
            settings: settings,
            apiKey: apiKey,
            onStage: onStage
        )
    }

    public func testConnection(settings: AppSettings, apiKey: String) async throws {
        try await pipeline.testConnection(
            cleanupModel: settings.effectiveOpenAICleanupModel(),
            enableCleanup: settings.isCleanupActive,
            apiKey: apiKey
        )
    }

    public func listAvailableModels(apiKey: String) async throws -> [String] {
        try await pipeline.listChatModels(apiKey: apiKey)
    }
}
