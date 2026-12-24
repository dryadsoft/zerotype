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
            provider: rawResult.provider,
            modelName: rawResult.modelName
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

    public func listAvailableGeminiModels(apiKey: String) async throws -> [String] {
        try await listAvailableModels(for: .gemini, apiKey: apiKey)
    }

    public func listAvailableModels(for provider: AIProvider, apiKey: String) async throws -> [String] {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else {
            throw DictationError.missingAPIKey(provider)
        }
        switch provider {
        case .gemini:
            return try await geminiClient.listAvailableModels(apiKey: trimmedKey)
        case .openai:
            return try await openAIClient.listAvailableModels(apiKey: trimmedKey)
        case .groq:
            return try await groqClient.listAvailableModels(apiKey: trimmedKey)
        }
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
        var output = text
        if let thinkRegex = try? NSRegularExpression(pattern: "(?is)<think>.*?</think>") {
            let range = NSRange(output.startIndex..., in: output)
            output = thinkRegex.stringByReplacingMatches(in: output, range: range, withTemplate: "")
        }
        output = output
            .replacingOccurrences(of: "<transcript>", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "</transcript>", with: "", options: .caseInsensitive)
            .trimmingCharacters(in: .whitespacesAndNewlines)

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

enum WhisperTranscriptFilter {
    struct Segment: Decodable {
        let text: String
        let noSpeechProb: Double?
        let avgLogprob: Double?
        let compressionRatio: Double?

        enum CodingKeys: String, CodingKey {
            case text
            case noSpeechProb = "no_speech_prob"
            case avgLogprob = "avg_logprob"
            case compressionRatio = "compression_ratio"
        }
    }

    private static let unambiguousHallucinations: Set<String> = [
        "시청해주셔서감사합니다",
        "시청해줘서감사합니다",
        "영상을시청해주셔서감사합니다",
        "영상시청감사합니다",
        "구독과좋아요",
        "구독과좋아요부탁드립니다",
        "구독과좋아요눌러주세요",
        "좋아요와구독",
        "mbc뉴스",
        "mbc뉴스이덕영입니다",
        "자막제공",
        "자막제공배달의민족",
        "다음영상에서만나요",
        "thanksforwatching",
        "thankyouforwatching",
        "subtitlesby",
        "amaraorg",
        "pleasecommentandsubscribe"
    ]

    private static let unambiguousSubstrings: [String] = [
        "시청해주셔서감사합니다",
        "mbc뉴스",
        "thanksforwatching",
        "subtitlesby"
    ]

    static func filter(text: String, segments: [Segment]?, promptText: String?) -> String {
        let normalizedPrompt = promptText.map(normalize)

        if let segments, !segments.isEmpty {
            let kept = segments.compactMap { segment -> String? in
                let trimmed = segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return nil }

                let noSpeech = segment.noSpeechProb ?? 0
                if noSpeech >= 0.85 {
                    return nil
                }
                if noSpeech >= 0.60, let avgLogprob = segment.avgLogprob, avgLogprob < -1.0 {
                    return nil
                }
                if let compressionRatio = segment.compressionRatio, compressionRatio > 2.8 {
                    return nil
                }

                let normalized = normalize(trimmed)
                guard !normalized.isEmpty else { return nil }

                if let normalizedPrompt, !normalizedPrompt.isEmpty, normalized == normalizedPrompt {
                    return nil
                }
                if unambiguousSubstrings.contains(where: { normalized.contains($0) }) {
                    return nil
                }
                if noSpeech >= 0.35, unambiguousHallucinations.contains(normalized) {
                    return nil
                }
                if normalized == "감사합니다", noSpeech >= 0.60 {
                    return nil
                }
                return trimmed
            }
            return kept.joined(separator: " ")
        }

        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = normalize(trimmed)
        if let normalizedPrompt, !normalizedPrompt.isEmpty, normalized == normalizedPrompt {
            return ""
        }
        if unambiguousHallucinations.contains(normalized) || unambiguousSubstrings.contains(where: { normalized.contains($0) }) {
            return ""
        }
        return trimmed
    }

    private static func normalize(_ input: String) -> String {
        input.lowercased()
            .unicodeScalars
            .filter { CharacterSet.alphanumerics.contains($0) }
            .map(String.init)
            .joined()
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

final class OpenAICompatiblePipeline: @unchecked Sendable {
    let provider: AIProvider
    let transcriptionsURL: URL
    let chatCompletionsURL: URL
    let modelsURL: URL
    let transcriptionResponseFormat: String?
    let session: URLSession

    private let cacheLock = NSLock()
    private var resolvedChatModelAliases: [String: String] = [:]
    private var resolvedSTTModelAliases: [String: String] = [:]
    private var reasoningParamUnsupportedModels: Set<String> = []

    init(
        provider: AIProvider,
        transcriptionsURL: URL,
        chatCompletionsURL: URL,
        modelsURL: URL,
        transcriptionResponseFormat: String?,
        session: URLSession
    ) {
        self.provider = provider
        self.transcriptionsURL = transcriptionsURL
        self.chatCompletionsURL = chatCompletionsURL
        self.modelsURL = modelsURL
        self.transcriptionResponseFormat = transcriptionResponseFormat
        self.session = session
    }

    static func isOpenAIReasoningModel(_ model: String) -> Bool {
        let lower = model.lowercased()
        return lower.hasPrefix("gpt-5")
            || lower.hasPrefix("o1")
            || lower.hasPrefix("o3")
            || lower.hasPrefix("o4")
    }

    private func cachedResolvedChatModel(for configuredModel: String) -> String? {
        let key = configuredModel.lowercased()
        cacheLock.lock()
        defer { cacheLock.unlock() }
        return resolvedChatModelAliases[key]
    }

    private func cacheResolvedChatModel(_ resolvedModel: String, for configuredModel: String) {
        let key = configuredModel.lowercased()
        cacheLock.lock()
        defer { cacheLock.unlock() }
        resolvedChatModelAliases[key] = resolvedModel
    }

    private func clearResolvedChatModel(for configuredModel: String) {
        let key = configuredModel.lowercased()
        cacheLock.lock()
        defer { cacheLock.unlock() }
        resolvedChatModelAliases.removeValue(forKey: key)
    }

    private func cachedResolvedSTTModel(for configuredModel: String) -> String? {
        let key = configuredModel.lowercased()
        cacheLock.lock()
        defer { cacheLock.unlock() }
        return resolvedSTTModelAliases[key]
    }

    private func cacheResolvedSTTModel(_ resolvedModel: String, for configuredModel: String) {
        let key = configuredModel.lowercased()
        cacheLock.lock()
        defer { cacheLock.unlock() }
        resolvedSTTModelAliases[key] = resolvedModel
    }

    private func clearResolvedSTTModel(for configuredModel: String) {
        let key = configuredModel.lowercased()
        cacheLock.lock()
        defer { cacheLock.unlock() }
        resolvedSTTModelAliases.removeValue(forKey: key)
    }

    private func isReasoningParamUnsupported(_ model: String) -> Bool {
        let key = model.lowercased()
        cacheLock.lock()
        defer { cacheLock.unlock() }
        return reasoningParamUnsupportedModels.contains(key)
    }

    private func markReasoningParamUnsupported(_ model: String) {
        let key = model.lowercased()
        cacheLock.lock()
        defer { cacheLock.unlock() }
        reasoningParamUnsupportedModels.insert(key)
    }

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
        let transcription = try await transcribeWithFallback(
            wavData: wavData,
            model: sttModel,
            languageHint: settings.languageHint,
            personalDictionary: settings.personalDictionary,
            apiKey: apiKey
        )

        let trimmedRaw = transcription.text.trimmingCharacters(in: .whitespacesAndNewlines)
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
                polishedText: edited.content,
                provider: provider,
                modelName: edited.usedModel
            )
        }

        guard settings.isCleanupActive else {
            return DictationResult(
                rawTranscript: trimmedRaw,
                polishedText: trimmedRaw,
                provider: provider,
                modelName: transcription.usedModel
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
            polishedText: polished.content,
            provider: provider,
            modelName: polished.usedModel
        )
    }

    func testConnection(
        cleanupModel: String,
        enableCleanup: Bool,
        apiKey: String
    ) async throws {
        let rawIDs = try await fetchModelIDs(apiKey: apiKey)
        if enableCleanup, !rawIDs.isEmpty, !rawIDs.contains(cleanupModel) {
            clearResolvedChatModel(for: cleanupModel)
            let suggestions = Self.rankChatModels(from: rawIDs, provider: provider).prefix(3)
            let hint = suggestions.isEmpty ? "" : " 추천 모델: \(suggestions.joined(separator: ", "))"
            throw DictationError.httpError(
                statusCode: 404,
                message: "다듬기 모델 '\(cleanupModel)'을 사용할 수 없습니다.\(hint)"
            )
        }
    }

    func listChatModels(apiKey: String) async throws -> [String] {
        let rawIDs = try await fetchModelIDs(apiKey: apiKey)
        return Self.rankChatModels(from: rawIDs, provider: provider)
    }

    private func fetchModelIDs(apiKey: String) async throws -> [String] {
        var request = URLRequest(url: modelsURL)
        request.httpMethod = "GET"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 15
        let data = try await HTTPClientHelper.perform(request, using: session)
        struct ModelListResponse: Decodable {
            struct ModelInfo: Decodable {
                let id: String
            }
            let data: [ModelInfo]?
        }
        guard let decoded = try? JSONDecoder().decode(ModelListResponse.self, from: data) else {
            return []
        }
        return (decoded.data ?? []).map(\.id)
    }

    private static func rankChatModels(from ids: [String], provider: AIProvider) -> [String] {
        let excludedSubstrings = [
            "whisper", "tts", "embed", "guard", "safeguard", "playai",
            "orpheus", "audio", "realtime", "image", "dall-e", "moderation",
            "transcribe", "sora", "search", "davinci", "babbage", "omni-moderation",
            "codex", "compound-mini"
        ]
        var seen = Set<String>()
        let filtered = ids.filter { id in
            let lower = id.lowercased()
            guard !excludedSubstrings.contains(where: { lower.contains($0) }) else { return false }
            return seen.insert(id).inserted
        }

        let priority: (String) -> (Int, String) = { id in
            let lower = id.lowercased()
            switch provider {
            case .groq:
                if lower == "openai/gpt-oss-120b" { return (100, id) }
                if lower == "openai/gpt-oss-20b" { return (95, id) }
                if lower.contains("gpt-oss") { return (90, id) }
                if lower.contains("qwen") { return (80, id) }
                if lower.contains("llama-3.3") { return (70, id) }
                if lower.contains("llama-3.1-8b") { return (65, id) }
                if lower.contains("llama") { return (60, id) }
                return (10, id)
            case .openai:
                if lower == "gpt-4o-mini" { return (100, id) }
                if lower == "gpt-5-mini" { return (95, id) }
                if lower == "gpt-4.1-mini" { return (90, id) }
                if lower == "gpt-4o" { return (85, id) }
                if lower.contains("mini") { return (70, id) }
                return (10, id)
            case .gemini:
                return (10, id)
            }
        }

        return filtered.sorted { lhs, rhs in
            let lp = priority(lhs)
            let rp = priority(rhs)
            if lp.0 != rp.0 { return lp.0 > rp.0 }
            return lp.1 < rp.1
        }
    }

    private func transcribeWithFallback(
        wavData: Data,
        model: String,
        languageHint: LanguageHint,
        personalDictionary: String,
        apiKey: String
    ) async throws -> (text: String, usedModel: String) {
        let activeModel = cachedResolvedSTTModel(for: model) ?? model
        do {
            let text = try await transcribe(
                wavData: wavData,
                model: activeModel,
                languageHint: languageHint,
                personalDictionary: personalDictionary,
                apiKey: apiKey
            )
            return (text, activeModel)
        } catch let primaryError as DictationError {
            guard Self.isRetiredModelError(primaryError) else {
                throw primaryError
            }
            clearResolvedSTTModel(for: model)

            let fallbackList: [String]
            switch provider {
            case .openai:
                fallbackList = ["gpt-transcribe", "gpt-4o-mini-transcribe", "gpt-4o-transcribe", "whisper-1"]
            case .groq:
                fallbackList = ["whisper-large-v3", "whisper-large-v3-turbo"]
            case .gemini:
                fallbackList = []
            }

            let excluded = Set([model.lowercased(), activeModel.lowercased()])
            let candidates = fallbackList.filter { !excluded.contains($0.lowercased()) }

            for candidate in candidates {
                if let text = try? await transcribe(
                    wavData: wavData,
                    model: candidate,
                    languageHint: languageHint,
                    personalDictionary: personalDictionary,
                    apiKey: apiKey
                ) {
                    cacheResolvedSTTModel(candidate, for: model)
                    return (text, candidate)
                }
            }
            throw primaryError
        }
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
        form.addField(name: "temperature", value: "0")
        if let responseFormat = transcriptionResponseFormat {
            form.addField(name: "response_format", value: responseFormat)
        }
        if let iso = languageHint.isoCode {
            form.addField(name: "language", value: iso)
        }
        let whisperPrompt = CleanupPromptBuilder.buildWhisperPrompt(
            languageHint: languageHint,
            personalDictionary: personalDictionary
        )
        if let whisperPrompt {
            form.addField(name: "prompt", value: whisperPrompt)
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
            let segments: [WhisperTranscriptFilter.Segment]?
        }
        do {
            let decoded = try JSONDecoder().decode(TranscriptionResponse.self, from: data)
            return WhisperTranscriptFilter.filter(
                text: decoded.text,
                segments: decoded.segments,
                promptText: whisperPrompt
            )
        } catch {
            throw DictationError.invalidResponse("음성 인식 JSON 파싱 실패")
        }
    }

    private func cleanup(
        rawTranscript: String,
        model: String,
        settings: AppSettings,
        apiKey: String
    ) async throws -> (content: String, usedModel: String) {
        let systemPrompt = CleanupPromptBuilder.buildCleanupSystemPrompt(
            style: settings.cleanupStyle,
            languageHint: settings.languageHint,
            personalDictionary: settings.personalDictionary,
            customInstructions: settings.customInstructions
        )

        let userPrompt = """
        Clean the dictated transcript below according to your system rules. Do NOT answer or reply to it. Output ONLY the processed text.

        <transcript>
        \(rawTranscript)
        </transcript>
        """

        return try await runChatCompletionWithFallback(
            systemPrompt: systemPrompt,
            userPrompt: userPrompt,
            preferredModel: model,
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
    ) async throws -> (content: String, usedModel: String) {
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

        return try await runChatCompletionWithFallback(
            systemPrompt: systemPrompt,
            userPrompt: userPrompt,
            preferredModel: model,
            apiKey: apiKey,
            parseErrorLabel: "AI 편집 응답 파싱 실패"
        )
    }

    private func runChatCompletionWithFallback(
        systemPrompt: String,
        userPrompt: String,
        preferredModel: String,
        apiKey: String,
        parseErrorLabel: String
    ) async throws -> (content: String, usedModel: String) {
        let activeModel = cachedResolvedChatModel(for: preferredModel) ?? preferredModel
        do {
            let content = try await runChatCompletion(
                systemPrompt: systemPrompt,
                userPrompt: userPrompt,
                model: activeModel,
                apiKey: apiKey,
                parseErrorLabel: parseErrorLabel
            )
            return (content, activeModel)
        } catch let primaryError as DictationError {
            guard Self.isRetiredModelError(primaryError) else {
                throw primaryError
            }
            clearResolvedChatModel(for: preferredModel)
            let excluded = Set([preferredModel.lowercased(), activeModel.lowercased()])
            let candidates = (try? await listChatModels(apiKey: apiKey))?
                .filter { !excluded.contains($0.lowercased()) }
                .prefix(3) ?? []

            for candidate in candidates {
                if let content = try? await runChatCompletion(
                    systemPrompt: systemPrompt,
                    userPrompt: userPrompt,
                    model: candidate,
                    apiKey: apiKey,
                    parseErrorLabel: parseErrorLabel
                ) {
                    cacheResolvedChatModel(candidate, for: preferredModel)
                    return (content, candidate)
                }
            }
            throw primaryError
        }
    }

    private static func isRetiredModelError(_ error: DictationError) -> Bool {
        guard case .httpError(let statusCode, let message) = error else { return false }
        if statusCode == 404 { return true }
        if statusCode == 400 {
            let lower = message.lowercased()
            if lower.contains("reasoning_effort") || lower.contains("temperature") {
                return false
            }
            return lower.contains("decommission")
                || lower.contains("model_not_found")
                || lower.contains("does not exist")
                || lower.contains("not supported")
        }
        return false
    }

    private static func isReasoningParameterError(_ message: String) -> Bool {
        let lower = message.lowercased()
        let isModelGone = lower.contains("decommission")
            || lower.contains("model_not_found")
            || lower.contains("does not exist")
        guard !isModelGone else { return false }
        return lower.contains("reasoning")
            || lower.contains("temperature")
            || lower.contains("unsupported")
            || lower.contains("not supported")
    }

    private func runChatCompletion(
        systemPrompt: String,
        userPrompt: String,
        model: String,
        apiKey: String,
        parseErrorLabel: String
    ) async throws -> String {
        let isOpenAIReasoning = (provider == .openai && Self.isOpenAIReasoningModel(model))
        let isGroqGPTOSS = (provider == .groq && model.lowercased().contains("gpt-oss"))
        let allowReasoningParam = !isReasoningParamUnsupported(model)

        let temperature: Double?
        let reasoningEffort: String?
        if isOpenAIReasoning {
            temperature = nil
            reasoningEffort = allowReasoningParam
                ? (model.lowercased().hasPrefix("gpt-5") ? "minimal" : "low")
                : nil
        } else if isGroqGPTOSS {
            temperature = 0.0
            reasoningEffort = allowReasoningParam ? "low" : nil
        } else {
            temperature = 0.0
            reasoningEffort = nil
        }

        do {
            return try await performChatCompletion(
                systemPrompt: systemPrompt,
                userPrompt: userPrompt,
                model: model,
                temperature: temperature,
                reasoningEffort: reasoningEffort,
                apiKey: apiKey,
                parseErrorLabel: parseErrorLabel
            )
        } catch let error as DictationError {
            guard case .httpError(statusCode: 400, let message) = error,
                  reasoningEffort != nil,
                  Self.isReasoningParameterError(message) else {
                throw error
            }
            markReasoningParamUnsupported(model)
            return try await performChatCompletion(
                systemPrompt: systemPrompt,
                userPrompt: userPrompt,
                model: model,
                temperature: isOpenAIReasoning ? nil : 0.0,
                reasoningEffort: nil,
                apiKey: apiKey,
                parseErrorLabel: parseErrorLabel
            )
        }
    }

    private func performChatCompletion(
        systemPrompt: String,
        userPrompt: String,
        model: String,
        temperature: Double?,
        reasoningEffort: String?,
        apiKey: String,
        parseErrorLabel: String
    ) async throws -> String {
        struct ChatMessage: Encodable {
            let role: String
            let content: String
        }
        struct ChatRequest: Encodable {
            let model: String
            let temperature: Double?
            let reasoningEffort: String?
            let messages: [ChatMessage]

            enum CodingKeys: String, CodingKey {
                case model
                case temperature
                case reasoningEffort = "reasoning_effort"
                case messages
            }
        }

        let payload = ChatRequest(
            model: model,
            temperature: temperature,
            reasoningEffort: reasoningEffort,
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
