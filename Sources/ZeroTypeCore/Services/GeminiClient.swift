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
            onStage(settings.enableAICleanup ? .cleaning : .transcribing)
        }

        let model = settings.effectiveGeminiModel()
        let encodedModel = model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? model
        guard let url = URL(string: "\(baseURL)/models/\(encodedModel):generateContent") else {
            throw DictationError.invalidResponse("잘못된 Gemini URL")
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
                enableCleanup: settings.enableAICleanup,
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

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let data = try await HTTPClientHelper.perform(request, using: session)
        struct GeminiResponse: Decodable {
            struct Candidate: Decodable {
                struct Content: Decodable {
                    struct Part: Decodable {
                        let text: String?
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
            .compactMap(\.text)
            .joined() ?? ""

        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw DictationError.emptySpeech
        }

        return DictationResult(
            rawTranscript: settings.enableAICleanup ? nil : trimmed,
            polishedText: trimmed,
            provider: .gemini
        )
    }

    public func testConnection(settings: AppSettings, apiKey: String) async throws {
        let model = settings.effectiveGeminiModel()
        let encodedModel = model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? model
        guard let url = URL(string: "\(baseURL)/models/\(encodedModel)") else {
            throw DictationError.invalidResponse("잘못된 Gemini URL")
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        request.timeoutInterval = 15
        _ = try await HTTPClientHelper.perform(request, using: session)
    }
}
