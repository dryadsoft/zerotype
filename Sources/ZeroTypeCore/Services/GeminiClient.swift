import Foundation

public final class GeminiClient: DictationProviderClient, @unchecked Sendable {
    private let session: URLSession
    private let baseURL: String
    private let cacheLock = NSLock()
    private var resolvedModelAliases: [String: String] = [:]
    private var thinkingUnsupportedModels: Set<String> = []

    public init(
        session: URLSession = .shared,
        baseURL: String = "https://generativelanguage.googleapis.com/v1beta"
    ) {
        self.session = session
        self.baseURL = baseURL
    }

    static func thinkingConfig(for model: String) -> [String: Any]? {
        let lower = model.lowercased()
        if lower.hasPrefix("gemini-3") {
            return ["thinkingLevel": lower.contains("flash") ? "minimal" : "low"]
        }
        if lower.hasPrefix("gemini-2.5") {
            return ["thinkingBudget": lower.contains("pro") ? 128 : 0]
        }
        return nil
    }

    private func cachedResolvedModel(for configuredModel: String) -> String? {
        let key = configuredModel.lowercased()
        cacheLock.lock()
        defer { cacheLock.unlock() }
        return resolvedModelAliases[key]
    }

    private func cacheResolvedModel(_ resolvedModel: String, for configuredModel: String) {
        let key = configuredModel.lowercased()
        cacheLock.lock()
        defer { cacheLock.unlock() }
        resolvedModelAliases[key] = resolvedModel
    }

    private func clearResolvedModel(for configuredModel: String) {
        let key = configuredModel.lowercased()
        cacheLock.lock()
        defer { cacheLock.unlock() }
        resolvedModelAliases.removeValue(forKey: key)
    }

    private func isThinkingUnsupported(_ model: String) -> Bool {
        let key = model.lowercased()
        cacheLock.lock()
        defer { cacheLock.unlock() }
        return thinkingUnsupportedModels.contains(key)
    }

    private func markThinkingUnsupported(_ model: String) {
        let key = model.lowercased()
        cacheLock.lock()
        defer { cacheLock.unlock() }
        thinkingUnsupportedModels.insert(key)
    }

    private func makeAudioPayload(
        systemPrompt: String,
        userPrompt: String,
        wavData: Data,
        model: String,
        includeThinkingConfig: Bool
    ) -> [String: Any] {
        var generationConfig: [String: Any] = [
            "temperature": 0.0
        ]
        if includeThinkingConfig,
           !isThinkingUnsupported(model),
           let thinking = Self.thinkingConfig(for: model) {
            generationConfig["thinkingConfig"] = thinking
        }

        return [
            "system_instruction": [
                "parts": [["text": systemPrompt]]
            ],
            "contents": [
                [
                    "role": "user",
                    "parts": [
                        [
                            "inline_data": [
                                "mime_type": "audio/wav",
                                "data": wavData.base64EncodedString()
                            ]
                        ],
                        [
                            "text": userPrompt
                        ]
                    ]
                ]
            ],
            "generationConfig": generationConfig
        ]
    }

    private func generateAudioContent(
        model: String,
        systemPrompt: String,
        userPrompt: String,
        wavData: Data,
        apiKey: String
    ) async throws -> String {
        let willIncludeThinking = !isThinkingUnsupported(model) && Self.thinkingConfig(for: model) != nil
        let payload = makeAudioPayload(
            systemPrompt: systemPrompt,
            userPrompt: userPrompt,
            wavData: wavData,
            model: model,
            includeThinkingConfig: willIncludeThinking
        )

        do {
            return try await generateContent(model: model, payload: payload, apiKey: apiKey)
        } catch let error as DictationError {
            guard case .httpError(statusCode: 400, _) = error, willIncludeThinking else {
                throw error
            }
            markThinkingUnsupported(model)
            let fallbackPayload = makeAudioPayload(
                systemPrompt: systemPrompt,
                userPrompt: userPrompt,
                wavData: wavData,
                model: model,
                includeThinkingConfig: false
            )
            return try await generateContent(model: model, payload: fallbackPayload, apiKey: apiKey)
        }
    }

    public func processAudio(
        wavData: Data,
        selectedText: String?,
        settings: AppSettings,
        apiKey: String,
        onStage: @Sendable (DictationPhase) -> Void
    ) async throws -> DictationResult {
        let isEditMode = (selectedText?.isEmpty == false)
        if isEditMode {
            onStage(.editing)
        } else {
            onStage(settings.isCleanupActive ? .cleaning : .transcribing)
        }

        let prompts: (systemPrompt: String, userPrompt: String)
        if let selectedText, !selectedText.isEmpty {
            prompts = CleanupPromptBuilder.buildGeminiSpeakToEditPrompt(
                selectedText: selectedText,
                languageHint: settings.languageHint,
                personalDictionary: settings.personalDictionary,
                customInstructions: settings.customInstructions
            )
        } else {
            prompts = CleanupPromptBuilder.buildGeminiAudioPrompt(
                enableCleanup: settings.isCleanupActive,
                style: settings.cleanupStyle,
                languageHint: settings.languageHint,
                personalDictionary: settings.personalDictionary,
                customInstructions: settings.customInstructions
            )
        }

        let configuredModel = settings.effectiveGeminiModel()
        let initialModel = cachedResolvedModel(for: configuredModel) ?? configuredModel
        var usedModel = initialModel
        let text: String
        do {
            text = try await generateAudioContent(
                model: initialModel,
                systemPrompt: prompts.systemPrompt,
                userPrompt: prompts.userPrompt,
                wavData: wavData,
                apiKey: apiKey
            )
        } catch let primaryError as DictationError {
            guard case .httpError(statusCode: 404, _) = primaryError else {
                throw primaryError
            }
            clearResolvedModel(for: configuredModel)
            // Configured model is unavailable/deprecated — discover live models and retry top candidates
            let excluded = Set([configuredModel.lowercased(), initialModel.lowercased()])
            let candidates = (try? await listAvailableModels(apiKey: apiKey))?
                .filter { !excluded.contains($0.lowercased()) }
                .prefix(3) ?? []

            var resolvedText: String?
            for candidate in candidates {
                if let output = try? await generateAudioContent(
                    model: candidate,
                    systemPrompt: prompts.systemPrompt,
                    userPrompt: prompts.userPrompt,
                    wavData: wavData,
                    apiKey: apiKey
                ) {
                    resolvedText = output
                    usedModel = candidate
                    cacheResolvedModel(candidate, for: configuredModel)
                    break
                }
            }
            guard let resolvedText else {
                throw primaryError
            }
            text = resolvedText
        }

        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw DictationError.emptySpeech
        }

        return DictationResult(
            rawTranscript: settings.isCleanupActive ? nil : trimmed,
            polishedText: trimmed,
            provider: .gemini,
            modelName: usedModel
        )
    }

    public func testConnection(settings: AppSettings, apiKey: String) async throws {
        let model = settings.effectiveGeminiModel()
        let pingPayload: [String: Any] = [
            "contents": [
                [
                    "role": "user",
                    "parts": [["text": "ping"]]
                ]
            ],
            "generationConfig": [
                "maxOutputTokens": 1
            ]
        ]

        do {
            _ = try await generateContent(model: model, payload: pingPayload, apiKey: apiKey, timeout: 15, requireNonEmptyText: false)
        } catch let error as DictationError {
            if case .httpError(statusCode: 404, _) = error {
                clearResolvedModel(for: model)
                let suggestions = (try? await listAvailableModels(apiKey: apiKey))?.prefix(3) ?? []
                if !suggestions.isEmpty {
                    let listText = suggestions.joined(separator: ", ")
                    throw DictationError.httpError(
                        statusCode: 404,
                        message: "모델 '\(model)'은 사용할 수 없습니다. 추천 모델: \(listText)"
                    )
                }
            }
            throw error
        }
    }

    public func listAvailableModels(apiKey: String) async throws -> [String] {
        guard let url = URL(string: "\(baseURL)/models") else {
            throw DictationError.invalidResponse("잘못된 Gemini URL")
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        request.timeoutInterval = 15

        let data = try await HTTPClientHelper.perform(request, using: session)
        struct ModelListResponse: Decodable {
            struct ModelInfo: Decodable {
                let name: String
                let supportedGenerationMethods: [String]?
            }
            let models: [ModelInfo]?
        }

        guard let decoded = try? JSONDecoder().decode(ModelListResponse.self, from: data) else {
            throw DictationError.invalidResponse("Gemini 모델 목록 파싱 실패")
        }

        let excludedSubstrings = [
            "embedding", "imagen", "veo", "aqa", "tts",
            "image-generation", "image", "robotics", "computer-use", "live"
        ]

        let eligible = (decoded.models ?? [])
            .filter { ($0.supportedGenerationMethods ?? []).contains("generateContent") }
            .map { $0.name.replacingOccurrences(of: "models/", with: "") }
            .filter { name in
                let lower = name.lowercased()
                guard lower.hasPrefix("gemini-") else { return false }
                return !excludedSubstrings.contains(where: { lower.contains($0) })
            }

        var seen = Set<String>()
        let unique = eligible.filter { seen.insert($0).inserted }

        return unique.sorted { lhs, rhs in
            Self.modelRank(lhs) > Self.modelRank(rhs)
        }
    }

    private func generateContent(
        model: String,
        payload: [String: Any],
        apiKey: String,
        timeout: TimeInterval? = nil,
        requireNonEmptyText: Bool = true
    ) async throws -> String {
        let encodedModel = model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? model
        guard let url = URL(string: "\(baseURL)/models/\(encodedModel):generateContent") else {
            throw DictationError.invalidResponse("잘못된 Gemini URL")
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let timeout {
            request.timeoutInterval = timeout
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let data = try await HTTPClientHelper.perform(request, using: session)
        struct GeminiResponse: Decodable {
            struct Candidate: Decodable {
                struct Content: Decodable {
                    struct Part: Decodable {
                        let text: String?
                        let thought: Bool?
                    }
                    let parts: [Part]?
                }
                let content: Content?
            }
            let candidates: [Candidate]?
        }

        guard let decoded = try? JSONDecoder().decode(GeminiResponse.self, from: data) else {
            throw DictationError.invalidResponse("Gemini 응답 JSON 파싱 실패")
        }

        let text = decoded.candidates?
            .first?
            .content?
            .parts?
            .filter { $0.thought != true }
            .compactMap(\.text)
            .joined() ?? ""

        if requireNonEmptyText && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw DictationError.emptySpeech
        }
        return text
    }

    private static func modelRank(_ name: String) -> (Int, Int, Int, Int, String) {
        let lower = name.lowercased()
        let isFlash = lower.contains("flash") ? 1 : 0
        let isStable = (!lower.contains("preview") && !lower.contains("exp")) ? 1 : 0
        let isLite = lower.contains("lite") ? 1 : 0

        // Parse major.minor version like gemini-3.5-flash -> (3, 5)
        var major = 0
        var minor = 0
        let parts = lower.split(separator: "-")
        if parts.count >= 2 {
            let verParts = parts[1].split(separator: ".")
            major = Int(verParts[0]) ?? 0
            if verParts.count >= 2 {
                minor = Int(verParts[1]) ?? 0
            }
        }
        let versionScore = major * 100 + minor
        return (isFlash, versionScore, isStable, isLite, name)
    }
}
