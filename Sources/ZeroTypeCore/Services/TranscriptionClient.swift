import Foundation

public protocol DictationProviderClient: Sendable {
    func processAudio(
        wavData: Data,
        selectedText: String?,
        settings: AppSettings,
        apiKey: String,
        onStage: @Sendable (DictationPhase) -> Void
    ) async throws -> DictationResult

    func testConnection(settings: AppSettings, apiKey: String) async throws
}

public extension DictationProviderClient {
    func processAudio(
        wavData: Data,
        settings: AppSettings,
        apiKey: String,
        onStage: @Sendable (DictationPhase) -> Void
    ) async throws -> DictationResult {
        try await processAudio(
            wavData: wavData,
            selectedText: nil,
            settings: settings,
            apiKey: apiKey,
            onStage: onStage
        )
    }
}

public final class CloudDictationService: DictationProviderClient, @unchecked Sendable {
    private let geminiClient: GeminiClient
    private let openAIClient: OpenAIClient
    private let groqClient: GroqClient

    public init(session: URLSession = CloudDictationService.makeDefaultSession()) {
        self.geminiClient = GeminiClient(session: session)
        self.openAIClient = OpenAIClient(session: session)
        self.groqClient = GroqClient(session: session)
    }

    public static func makeDefaultSession() -> URLSession {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 45
        config.timeoutIntervalForResource = 60
        return URLSession(configuration: config)
    }

    public func processAudio(
        wavData: Data,
        selectedText: String?,
        settings: AppSettings,
        apiKey: String,
        onStage: @Sendable (DictationPhase) -> Void
    ) async throws -> DictationResult {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else {
            throw DictationError.missingAPIKey(settings.provider)
        }

        let normalizedSelection: String?
        if let rawSelection = selectedText {
            let trimmed = rawSelection.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                normalizedSelection = nil
            } else if trimmed.count > 30_000 {
                normalizedSelection = String(trimmed.prefix(30_000))
            } else {
                normalizedSelection = trimmed
            }
        } else {
            normalizedSelection = nil
        }

        let rawResult: DictationResult
        switch settings.provider {
        case .gemini:
            rawResult = try await geminiClient.processAudio(
                wavData: wavData,
                selectedText: normalizedSelection,
                settings: settings,
                apiKey: trimmedKey,
                onStage: onStage
            )
        case .openai:
            rawResult = try await openAIClient.processAudio(
                wavData: wavData,
                selectedText: normalizedSelection,
                settings: settings,
                apiKey: trimmedKey,
                onStage: onStage
            )
        case .groq:
            rawResult = try await groqClient.processAudio(
                wavData: wavData,
                selectedText: normalizedSelection,
                settings: settings,
                apiKey: trimmedKey,
                onStage: onStage
            )
        }

        let cleanedText = TextPostProcessor.sanitizeOutput(rawResult.polishedText)
        guard !cleanedText.isEmpty else {
            throw DictationError.emptySpeech
        }

        return DictationResult(
            rawTranscript: rawResult.rawTranscript?.trimmingCharacters(in: .whitespacesAndNewlines),
            polishedText: cleanedText,
            provider: rawResult.provider
        )
    }

    public func processAudioWithFailover(
        wavData: Data,
        selectedText: String?,
        settings: AppSettings,
        secretStore: SecretStoring,
        onStage: @Sendable (DictationPhase) -> Void,
        onFallback: @Sendable (AIProvider, AIProvider, Error) -> Void = { _, _, _ in }
    ) async throws -> DictationResult {
        guard settings.enableProviderFailover else {
            return try await processAudio(
                wavData: wavData,
                selectedText: selectedText,
                settings: settings,
                apiKey: secretStore.apiKey(for: settings.provider),
                onStage: onStage
            )
        }

        let candidates = settings.candidateProviders(hasKey: { secretStore.hasAPIKey(for: $0) })
        guard !candidates.isEmpty else {
            throw DictationError.missingAPIKey(settings.provider)
        }

        var failures: [(AIProvider, String)] = []

        for (index, candidate) in candidates.enumerated() {
            var attemptSettings = settings
            attemptSettings.provider = candidate
            let apiKey = secretStore.apiKey(for: candidate)

            do {
                return try await processAudio(
                    wavData: wavData,
                    selectedText: selectedText,
                    settings: attemptSettings,
                    apiKey: apiKey,
                    onStage: onStage
                )
            } catch {
                failures.append((candidate, error.localizedDescription))
                let isEligible = (error as? DictationError)?.isFailoverEligible ?? true
                guard isEligible else {
                    throw error
                }

                if index + 1 < candidates.count {
                    let next = candidates[index + 1]
                    onFallback(candidate, next, error)
                    onStage(.switchingProvider(from: candidate, to: next))
                    continue
                }

                if failures.count == 1 {
                    throw error
                }

                let summary = failures
                    .map { "\($0.0.displayName)(\($0.1))" }
                    .joined(separator: " / ")
                throw DictationError.allProvidersFailed(summary)
            }
        }

        throw DictationError.missingAPIKey(settings.provider)
    }

    public func testConnection(settings: AppSettings, apiKey: String) async throws {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else {
            throw DictationError.missingAPIKey(settings.provider)
        }

        switch settings.provider {
        case .gemini:
            try await geminiClient.testConnection(settings: settings, apiKey: trimmedKey)
        case .openai:
            try await openAIClient.testConnection(settings: settings, apiKey: trimmedKey)
        case .groq:
            try await groqClient.testConnection(settings: settings, apiKey: trimmedKey)
        }
    }
}

enum TextPostProcessor {
    static func sanitizeOutput(_ text: String) -> String {
        var output = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Strip accidental wrapping quotes if the entire response is quoted
        if output.count >= 2 {
            let pairs: [(Character, Character)] = [("\"", "\""), ("“", "”")]
            for (open, close) in pairs {
                if output.first == open, output.last == close {
                    let inner = String(output.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !inner.contains(open) {
                        output = inner
                    }
                }
            }
        }
        return output
    }
}

enum HTTPClientHelper {
    static func perform(_ request: URLRequest, using session: URLSession) async throws -> Data {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw DictationError.networkError(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else {
            throw DictationError.invalidResponse("HTTP 응답이 아닙니다.")
        }

        guard (200..<300).contains(http.statusCode) else {
            let message = extractErrorMessage(from: data)
            throw DictationError.httpError(statusCode: http.statusCode, message: message)
        }

        return data
    }

    static func extractErrorMessage(from data: Data) -> String {
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let errorObj = json["error"] as? [String: Any],
               let message = errorObj["message"] as? String {
                return message
            }
            if let errorStr = json["error"] as? String {
                return errorStr
            }
            if let message = json["message"] as? String {
                return message
            }
        }
        return String(data: data, encoding: .utf8)?.prefix(240).description ?? ""
    }
}

struct OpenAICompatiblePipeline: Sendable {
    let provider: AIProvider
    let transcriptionsURL: URL
    let chatCompletionsURL: URL
    let modelsURL: URL
    let includeResponseFormatField: Bool
    let session: URLSession

    func processAudio(
        wavData: Data,
        selectedText: String?,
        sttModel: String,
        cleanupModel: String,
        settings: AppSettings,
        apiKey: String,
        onStage: @Sendable (DictationPhase) -> Void
    ) async throws -> DictationResult {
        onStage(.transcribing)
        let rawTranscript = try await transcribe(
            wavData: wavData,
            model: sttModel,
            languageHint: settings.languageHint,
            personalDictionary: settings.personalDictionary,
            apiKey: apiKey
        )

        let trimmedRaw = rawTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedRaw.isEmpty else {
            throw DictationError.emptySpeech
        }

        if let selectedText, !selectedText.isEmpty {
            onStage(.editing)
            let edited = try await editText(
                selectedText: selectedText,
                instruction: trimmedRaw,
                model: cleanupModel,
                settings: settings,
                apiKey: apiKey
            )

            return DictationResult(
                rawTranscript: trimmedRaw,
                polishedText: edited,
                provider: provider
            )
        }

        guard settings.enableAICleanup else {
            return DictationResult(
                rawTranscript: trimmedRaw,
                polishedText: trimmedRaw,
                provider: provider
            )
        }

        onStage(.cleaning)
        let polished = try await cleanup(
            rawTranscript: trimmedRaw,
            model: cleanupModel,
            settings: settings,
            apiKey: apiKey
        )

        return DictationResult(
            rawTranscript: trimmedRaw,
            polishedText: polished,
            provider: provider
        )
    }

    func testConnection(apiKey: String) async throws {
        var request = URLRequest(url: modelsURL)
        request.httpMethod = "GET"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 15
        _ = try await HTTPClientHelper.perform(request, using: session)
    }

    private func transcribe(
        wavData: Data,
        model: String,
        languageHint: LanguageHint,
        personalDictionary: String,
        apiKey: String
    ) async throws -> String {
        var form = MultipartFormData()
        form.addField(name: "model", value: model)
        if includeResponseFormatField {
            form.addField(name: "response_format", value: "json")
        }
        if let iso = languageHint.isoCode {
            form.addField(name: "language", value: iso)
        }
        if let prompt = CleanupPromptBuilder.buildWhisperPrompt(personalDictionary: personalDictionary) {
            form.addField(name: "prompt", value: prompt)
        }
        form.addFile(name: "file", filename: "audio.wav", mimeType: "audio/wav", data: wavData)

        let (contentType, body) = form.finalize()

        var request = URLRequest(url: transcriptionsURL)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        request.httpBody = body

        let data = try await HTTPClientHelper.perform(request, using: session)
        struct TranscriptionResponse: Decodable {
            let text: String
        }
        do {
            return try JSONDecoder().decode(TranscriptionResponse.self, from: data).text
        } catch {
            throw DictationError.invalidResponse("음성 인식 JSON 파싱 실패")
        }
    }

    private func cleanup(
        rawTranscript: String,
        model: String,
        settings: AppSettings,
        apiKey: String
    ) async throws -> String {
        let systemPrompt = CleanupPromptBuilder.buildCleanupSystemPrompt(
            languageHint: settings.languageHint,
            personalDictionary: settings.personalDictionary,
            customInstructions: settings.customInstructions
        )

        return try await runChatCompletion(
            systemPrompt: systemPrompt,
            userPrompt: "<transcript>\n\(rawTranscript)\n</transcript>",
            model: model,
            apiKey: apiKey,
            parseErrorLabel: "AI 다듬기 응답 파싱 실패"
        )
    }

    private func editText(
        selectedText: String,
        instruction: String,
        model: String,
        settings: AppSettings,
        apiKey: String
    ) async throws -> String {
        let systemPrompt = CleanupPromptBuilder.buildSpeakToEditSystemPrompt(
            languageHint: settings.languageHint,
            personalDictionary: settings.personalDictionary,
            customInstructions: settings.customInstructions
        )
        let userPrompt = """
        <selected_text>
        \(selectedText)
        </selected_text>

        <instruction>
        \(instruction)
        </instruction>
        """

        return try await runChatCompletion(
            systemPrompt: systemPrompt,
            userPrompt: userPrompt,
            model: model,
            apiKey: apiKey,
            parseErrorLabel: "AI 편집 응답 파싱 실패"
        )
    }

    private func runChatCompletion(
        systemPrompt: String,
        userPrompt: String,
        model: String,
        apiKey: String,
        parseErrorLabel: String
    ) async throws -> String {
        struct ChatMessage: Encodable {
            let role: String
            let content: String
        }
        struct ChatRequest: Encodable {
            let model: String
            let temperature: Double
            let messages: [ChatMessage]
        }

        let payload = ChatRequest(
            model: model,
            temperature: 0.1,
            messages: [
                ChatMessage(role: "system", content: systemPrompt),
                ChatMessage(role: "user", content: userPrompt)
            ]
        )

        var request = URLRequest(url: chatCompletionsURL)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(payload)

        let data = try await HTTPClientHelper.perform(request, using: session)
        struct ChatResponse: Decodable {
            struct Choice: Decodable {
                struct Message: Decodable {
                    let content: String?
                }
                let message: Message
            }
            let choices: [Choice]
        }

        guard let decoded = try? JSONDecoder().decode(ChatResponse.self, from: data),
              let content = decoded.choices.first?.message.content else {
            throw DictationError.invalidResponse(parseErrorLabel)
        }
        return content
    }
}
