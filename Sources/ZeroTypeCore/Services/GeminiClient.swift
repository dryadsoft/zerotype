import Foundation

public final class GeminiClient: DictationProviderClient, @unchecked Sendable {
    private let session: URLSession
    private let baseURL: String

    public init(
        session: URLSession = .shared,
        baseURL: String = "https://generativelanguage.googleapis.com/v1beta"
    ) {
        self.session = session
        self.baseURL = baseURL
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

        let payload: [String: Any] = [
            "system_instruction": [
                "parts": [["text": prompts.systemPrompt]]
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
                            "text": prompts.userPrompt
                        ]
                    ]
                ]
            ],
            "generationConfig": [
                "temperature": 0.1
            ]
        ]

        let preferredModel = settings.effectiveGeminiModel()
        var usedModel = preferredModel
        let text: String
        do {
            text = try await generateContent(model: preferredModel, payload: payload, apiKey: apiKey)
        } catch let primaryError as DictationError {
            guard case .httpError(statusCode: 404, _) = primaryError else {
                throw primaryError
            }
            // Configured model is unavailable/deprecated — discover live models and retry top candidates
            let candidates = (try? await listAvailableModels(apiKey: apiKey))?
                .filter { $0.lowercased() != preferredModel.lowercased() }
                .prefix(3) ?? []

            var resolvedText: String?
            for candidate in candidates {
                if let output = try? await generateContent(model: candidate, payload: payload, apiKey: apiKey) {
                    resolvedText = output
                    usedModel = candidate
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
