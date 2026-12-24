import Foundation
import XCTest
@testable import ZeroTypeCore

private final class StubURLProtocol: URLProtocol, @unchecked Sendable {
    typealias Handler = @Sendable (URLRequest) throws -> (HTTPURLResponse, Data)

    private static let lock = NSLock()
    nonisolated(unsafe) private static var handler: Handler?

    static func setHandler(_ newHandler: @escaping Handler) {
        lock.lock()
        handler = newHandler
        lock.unlock()
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.lock()
        let activeHandler = Self.handler
        Self.lock.unlock()

        guard let activeHandler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }

        do {
            let (response, data) = try activeHandler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

private enum TestHTTPHelpers {
    static func makeResponse(url: URL, statusCode: Int = 200) -> HTTPURLResponse {
        HTTPURLResponse(url: url, statusCode: statusCode, httpVersion: nil, headerFields: nil)!
    }

    static func readBody(from request: URLRequest) -> Data {
        if let body = request.httpBody {
            return body
        }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        let bufferSize = 4096
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
        defer { buffer.deallocate() }
        while stream.hasBytesAvailable {
            let read = stream.read(buffer, maxLength: bufferSize)
            if read > 0 {
                data.append(buffer, count: read)
            } else {
                break
            }
        }
        return data
    }
}

final class ProviderClientTests: XCTestCase {
    private func makeStubSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubURLProtocol.self]
        return URLSession(configuration: config)
    }

    func testGeminiClientSendsAPIKeyAndParsesPolishedText() async throws {
        let session = makeStubSession()
        let service = CloudDictationService(session: session)
        let dummyWAV = Data("RIFFtest".utf8)
        let settings = AppSettings(provider: .gemini, enableAICleanup: true, geminiModel: "gemini-2.5-flash")

        StubURLProtocol.setHandler { request in
            XCTAssertEqual(request.url?.absoluteString, "https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent")
            XCTAssertEqual(request.value(forHTTPHeaderField: "x-goog-api-key"), "gem-test-key")
            XCTAssertEqual(request.httpMethod, "POST")

            let body = TestHTTPHelpers.readBody(from: request)
            let json = try JSONSerialization.jsonObject(with: body) as? [String: Any]
            let contents = json?["contents"] as? [[String: Any]]
            let parts = contents?.first?["parts"] as? [[String: Any]]
            let inlineData = parts?.first?["inline_data"] as? [String: Any]
            XCTAssertEqual(inlineData?["mime_type"] as? String, "audio/wav")
            XCTAssertEqual(inlineData?["data"] as? String, dummyWAV.base64EncodedString())

            let generationConfig = json?["generationConfig"] as? [String: Any]
            XCTAssertEqual(generationConfig?["temperature"] as? Double, 0.0)
            let thinkingConfig = generationConfig?["thinkingConfig"] as? [String: Any]
            XCTAssertEqual(thinkingConfig?["thinkingBudget"] as? Int, 0)

            let responseJSON = """
            {"candidates":[{"content":{"parts":[{"text":"\\"내일 4시에 만나자.\\""}]}}]}
            """
            return (TestHTTPHelpers.makeResponse(url: request.url!), Data(responseJSON.utf8))
        }

        let result = try await service.processAudio(wavData: dummyWAV, settings: settings, apiKey: "gem-test-key", onStage: { _ in })
        XCTAssertEqual(result.provider, .gemini)
        XCTAssertEqual(result.polishedText, "내일 4시에 만나자.")
    }

    func testOpenAIClientRunsTwoStepTranscriptionAndCleanup() async throws {
        let session = makeStubSession()
        let service = CloudDictationService(session: session)
        let settings = AppSettings(provider: .openai, languageHint: .korean, enableAICleanup: true)

        final class Counter: @unchecked Sendable {
            var count = 0
        }
        let counter = Counter()

        StubURLProtocol.setHandler { request in
            counter.count += 1
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer oai-test-key")

            if request.url?.path.hasSuffix("/audio/transcriptions") == true {
                let bodyText = String(decoding: TestHTTPHelpers.readBody(from: request), as: UTF8.self)
                XCTAssertTrue(bodyText.contains("gpt-4o-mini-transcribe"))
                XCTAssertTrue(bodyText.contains("name=\"language\"\r\n\r\nko"))
                return (TestHTTPHelpers.makeResponse(url: request.url!), Data(#"{"text":"음 내일 3시 아니 4시에 만나자"}"#.utf8))
            } else if request.url?.path.hasSuffix("/chat/completions") == true {
                let body = TestHTTPHelpers.readBody(from: request)
                let json = try JSONSerialization.jsonObject(with: body) as? [String: Any]
                XCTAssertEqual(json?["model"] as? String, "gpt-4o-mini")
                return (TestHTTPHelpers.makeResponse(url: request.url!), Data(#"{"choices":[{"message":{"content":"내일 4시에 만나자."}}]}"#.utf8))
            }
            XCTFail("Unexpected URL: \(String(describing: request.url))")
            throw URLError(.badURL)
        }

        let result = try await service.processAudio(wavData: Data("WAV".utf8), settings: settings, apiKey: "oai-test-key", onStage: { _ in })
        XCTAssertEqual(counter.count, 2)
        XCTAssertEqual(result.rawTranscript, "음 내일 3시 아니 4시에 만나자")
        XCTAssertEqual(result.polishedText, "내일 4시에 만나자.")
        XCTAssertEqual(result.modelName, "gpt-4o-mini")
    }

    func testGroqRawModeSkipsCleanupAndIncludesResponseFormat() async throws {
        let session = makeStubSession()
        let service = CloudDictationService(session: session)
        let settings = AppSettings(provider: .groq, enableAICleanup: false)

        StubURLProtocol.setHandler { request in
            XCTAssertEqual(request.url?.absoluteString, "https://api.groq.com/openai/v1/audio/transcriptions")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer groq-key")
            let bodyText = String(decoding: TestHTTPHelpers.readBody(from: request), as: UTF8.self)
            XCTAssertTrue(bodyText.contains("name=\"model\"\r\n\r\nwhisper-large-v3\r\n"))
            XCTAssertTrue(bodyText.contains("name=\"response_format\"\r\n\r\nverbose_json"))
            XCTAssertTrue(bodyText.contains("name=\"temperature\"\r\n\r\n0"))
            XCTAssertTrue(bodyText.contains("name=\"prompt\"\r\n\r\n한국어와 영어 기술 용어"))
            return (TestHTTPHelpers.makeResponse(url: request.url!), Data(#"{"text":"raw groq text"}"#.utf8))
        }

        let result = try await service.processAudio(wavData: Data("WAV".utf8), settings: settings, apiKey: "groq-key", onStage: { _ in })
        XCTAssertEqual(result.provider, .groq)
        XCTAssertEqual(result.polishedText, "raw groq text")
        XCTAssertEqual(result.modelName, "whisper-large-v3")
    }

    func testEmptySpeechAndHTTPErrorHandling() async throws {
        let session = makeStubSession()
        let service = CloudDictationService(session: session)
        let settings = AppSettings(provider: .gemini, enableAICleanup: true)

        StubURLProtocol.setHandler { request in
            (TestHTTPHelpers.makeResponse(url: request.url!), Data(#"{"candidates":[{"content":{"parts":[{"text":"   "}]}}]}"#.utf8))
        }

        do {
            _ = try await service.processAudio(wavData: Data("WAV".utf8), settings: settings, apiKey: "key", onStage: { _ in })
            XCTFail("Expected emptySpeech")
        } catch let error as DictationError {
            XCTAssertEqual(error, .emptySpeech)
        }

        StubURLProtocol.setHandler { request in
            (TestHTTPHelpers.makeResponse(url: request.url!, statusCode: 401), Data(#"{"error":{"message":"Invalid API key"}}"#.utf8))
        }

        do {
            _ = try await service.processAudio(wavData: Data("WAV".utf8), settings: settings, apiKey: "bad-key", onStage: { _ in })
            XCTFail("Expected httpError")
        } catch let error as DictationError {
            XCTAssertEqual(error, .httpError(statusCode: 401, message: "Invalid API key"))
        }
    }

    func testMissingAPIKeyThrowsBeforeNetwork() async throws {
        let service = CloudDictationService(session: makeStubSession())
        do {
            _ = try await service.processAudio(wavData: Data("WAV".utf8), settings: AppSettings(provider: .openai), apiKey: "   ", onStage: { _ in })
            XCTFail("Expected missingAPIKey")
        } catch let error as DictationError {
            XCTAssertEqual(error, .missingAPIKey(.openai))
        }
    }

    func testGeminiSpeakToEditIncludesSelectedTextAndAudio() async throws {
        let session = makeStubSession()
        let service = CloudDictationService(session: session)
        let dummyWAV = Data("RIFFedit".utf8)
        let settings = AppSettings(provider: .gemini, enableAICleanup: false, geminiModel: "gemini-2.5-flash")

        final class StageBox: @unchecked Sendable {
            var stages: [DictationPhase] = []
        }
        let stageBox = StageBox()

        StubURLProtocol.setHandler { request in
            XCTAssertEqual(request.url?.absoluteString, "https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent")
            let body = TestHTTPHelpers.readBody(from: request)
            let json = try JSONSerialization.jsonObject(with: body) as? [String: Any]
            let contents = json?["contents"] as? [[String: Any]]
            let parts = contents?.first?["parts"] as? [[String: Any]]
            let inlineData = parts?.first?["inline_data"] as? [String: Any]
            let promptText = parts?.last?["text"] as? String ?? ""
            XCTAssertEqual(inlineData?["data"] as? String, dummyWAV.base64EncodedString())
            XCTAssertTrue(promptText.contains("<selected_text>\n이거 좀 더 공손하게\n</selected_text>"))

            let responseJSON = """
            {"candidates":[{"content":{"parts":[{"text":"조금 더 정중한 표현으로 부탁드립니다."}]}}]}
            """
            return (TestHTTPHelpers.makeResponse(url: request.url!), Data(responseJSON.utf8))
        }

        let result = try await service.processAudio(
            wavData: dummyWAV,
            selectedText: "  이거 좀 더 공손하게  ",
            settings: settings,
            apiKey: "gem-edit-key",
            onStage: { stageBox.stages.append($0) }
        )
        XCTAssertEqual(stageBox.stages, [.editing])
        XCTAssertEqual(result.provider, .gemini)
        XCTAssertEqual(result.polishedText, "조금 더 정중한 표현으로 부탁드립니다.")
    }

    func testOpenAISpeakToEditRunsEditEvenWhenCleanupDisabled() async throws {
        let session = makeStubSession()
        let service = CloudDictationService(session: session)
        let settings = AppSettings(provider: .openai, enableAICleanup: false)

        final class StateBox: @unchecked Sendable {
            var count = 0
            var stages: [DictationPhase] = []
        }
        let stateBox = StateBox()

        StubURLProtocol.setHandler { request in
            stateBox.count += 1
            if request.url?.path.hasSuffix("/audio/transcriptions") == true {
                return (TestHTTPHelpers.makeResponse(url: request.url!), Data(#"{"text":"영어로 번역해줘"}"#.utf8))
            } else if request.url?.path.hasSuffix("/chat/completions") == true {
                let body = TestHTTPHelpers.readBody(from: request)
                let json = try JSONSerialization.jsonObject(with: body) as? [String: Any]
                let messages = json?["messages"] as? [[String: Any]]
                let userContent = messages?.last?["content"] as? String ?? ""
                XCTAssertTrue(userContent.contains("<selected_text>\n내일 회의 취소합니다.\n</selected_text>"))
                XCTAssertTrue(userContent.contains("<instruction>\n영어로 번역해줘\n</instruction>"))
                return (TestHTTPHelpers.makeResponse(url: request.url!), Data(#"{"choices":[{"message":{"content":"Tomorrow's meeting is canceled."}}]}"#.utf8))
            }
            XCTFail("Unexpected URL: \(String(describing: request.url))")
            throw URLError(.badURL)
        }

        let result = try await service.processAudio(
            wavData: Data("WAV".utf8),
            selectedText: "내일 회의 취소합니다.",
            settings: settings,
            apiKey: "oai-edit-key",
            onStage: { stateBox.stages.append($0) }
        )
        XCTAssertEqual(stateBox.count, 2)
        XCTAssertEqual(stateBox.stages, [.transcribing, .editing])
        XCTAssertEqual(result.rawTranscript, "영어로 번역해줘")
        XCTAssertEqual(result.polishedText, "Tomorrow's meeting is canceled.")
    }

    func testGroqSpeakToEditSendsSelectedTextAndInstruction() async throws {
        let session = makeStubSession()
        let service = CloudDictationService(session: session)
        let settings = AppSettings(provider: .groq, enableAICleanup: false)

        StubURLProtocol.setHandler { request in
            if request.url?.path.hasSuffix("/audio/transcriptions") == true {
                return (TestHTTPHelpers.makeResponse(url: request.url!), Data(#"{"text":"한 줄로 요약해줘"}"#.utf8))
            } else if request.url?.path.hasSuffix("/chat/completions") == true {
                let body = TestHTTPHelpers.readBody(from: request)
                let json = try JSONSerialization.jsonObject(with: body) as? [String: Any]
                XCTAssertEqual(json?["model"] as? String, "openai/gpt-oss-120b")
                let messages = json?["messages"] as? [[String: Any]]
                let userContent = messages?.last?["content"] as? String ?? ""
                XCTAssertTrue(userContent.contains("<selected_text>\n긴 문서 내용입니다.\n</selected_text>"))
                XCTAssertTrue(userContent.contains("<instruction>\n한 줄로 요약해줘\n</instruction>"))
                return (TestHTTPHelpers.makeResponse(url: request.url!), Data(#"{"choices":[{"message":{"content":"핵심 요약입니다."}}]}"#.utf8))
            }
            XCTFail("Unexpected URL: \(String(describing: request.url))")
            throw URLError(.badURL)
        }

        let result = try await service.processAudio(
            wavData: Data("WAV".utf8),
            selectedText: "긴 문서 내용입니다.",
            settings: settings,
            apiKey: "groq-edit-key",
            onStage: { _ in }
        )
        XCTAssertEqual(result.provider, .groq)
        XCTAssertEqual(result.polishedText, "핵심 요약입니다.")
    }

    func testAppSettingsBackwardCompatibleDecoding() throws {
        let legacyJSON = #"{"provider":"openai","hotkey":"rightOption","triggerMode":"hold"}"#
        let decoded = try JSONDecoder().decode(AppSettings.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decoded.provider, .openai)
        XCTAssertTrue(decoded.enableSpeakToEdit)
        XCTAssertTrue(decoded.enableProviderFailover)
        XCTAssertEqual(decoded.resolvedFallbackOrder(), [.groq, .gemini])
        XCTAssertTrue(decoded.enableAICleanup)
        XCTAssertEqual(decoded.cleanupStyle, .polish)
        XCTAssertTrue(decoded.autoPaste)

        let legacyDisabledJSON = #"{"provider":"openai","enableAICleanup":false}"#
        let disabled = try JSONDecoder().decode(AppSettings.self, from: Data(legacyDisabledJSON.utf8))
        XCTAssertFalse(disabled.enableAICleanup)
        XCTAssertEqual(disabled.cleanupStyle, .raw)
        XCTAssertFalse(disabled.isCleanupActive)
    }

    func testCleanupStyleRawSkipsChatCompletionAndSummarizeUsesSummaryPrompt() async throws {
        let session = makeStubSession()
        let service = CloudDictationService(session: session)
        let rawSettings = AppSettings(provider: .openai, enableAICleanup: true, cleanupStyle: .raw)

        StubURLProtocol.setHandler { request in
            if request.url?.path.hasSuffix("/chat/completions") == true {
                XCTFail("Should skip chat completions when cleanupStyle == .raw")
            }
            return (TestHTTPHelpers.makeResponse(url: request.url!), Data(#"{"text":"raw only text"}"#.utf8))
        }

        let rawResult = try await service.processAudio(
            wavData: Data("WAV".utf8),
            settings: rawSettings,
            apiKey: "oai-key",
            onStage: { _ in }
        )
        XCTAssertEqual(rawResult.polishedText, "raw only text")

        let summarySettings = AppSettings(provider: .openai, enableAICleanup: true, cleanupStyle: .summarize)
        StubURLProtocol.setHandler { request in
            if request.url?.path.hasSuffix("/audio/transcriptions") == true {
                return (TestHTTPHelpers.makeResponse(url: request.url!), Data(#"{"text":"어 이거 두 개만 확인하고 빌드는 하지 마"}"#.utf8))
            }
            let body = TestHTTPHelpers.readBody(from: request)
            let json = try JSONSerialization.jsonObject(with: body) as? [String: Any]
            let messages = json?["messages"] as? [[String: Any]]
            let systemContent = messages?.first?["content"] as? String ?? ""
            XCTAssertTrue(systemContent.contains("Key Summary"))
            return (TestHTTPHelpers.makeResponse(url: request.url!), Data(#"{"choices":[{"message":{"content":"2개만 확인 (빌드 제외)"}}]}"#.utf8))
        }

        let summaryResult = try await service.processAudio(
            wavData: Data("WAV".utf8),
            settings: summarySettings,
            apiKey: "oai-key",
            onStage: { _ in }
        )
        XCTAssertEqual(summaryResult.polishedText, "2개만 확인 (빌드 제외)")
    }

    func testFailoverSwitchesToSecondaryProviderOnRateLimit() async throws {
        let session = makeStubSession()
        let service = CloudDictationService(session: session)
        let secrets = InMemorySecretStore([.gemini: "gem-key", .groq: "groq-key"])
        let settings = AppSettings(
            provider: .gemini,
            enableAICleanup: true,
            enableProviderFailover: true,
            fallbackProviders: [.groq, .openai]
        )

        final class TraceBox: @unchecked Sendable {
            var stages: [DictationPhase] = []
            var fallbacks: [(AIProvider, AIProvider)] = []
        }
        let trace = TraceBox()

        StubURLProtocol.setHandler { request in
            if request.url?.host == "generativelanguage.googleapis.com" {
                return (
                    TestHTTPHelpers.makeResponse(url: request.url!, statusCode: 429),
                    Data(#"{"error":{"message":"Quota exceeded"}}"#.utf8)
                )
            }
            if request.url?.host == "api.groq.com" {
                if request.url?.path.hasSuffix("/audio/transcriptions") == true {
                    return (TestHTTPHelpers.makeResponse(url: request.url!), Data(#"{"text":"폴백 테스트"}"#.utf8))
                }
                return (TestHTTPHelpers.makeResponse(url: request.url!), Data(#"{"choices":[{"message":{"content":"폴백 테스트입니다."}}]}"#.utf8))
            }
            XCTFail("Unexpected URL: \(String(describing: request.url))")
            throw URLError(.badURL)
        }

        let result = try await service.processAudioWithFailover(
            wavData: Data("WAV".utf8),
            selectedText: nil,
            settings: settings,
            secretStore: secrets,
            onStage: { trace.stages.append($0) },
            onFallback: { from, to, _ in trace.fallbacks.append((from, to)) }
        )

        XCTAssertEqual(result.provider, .groq)
        XCTAssertEqual(result.polishedText, "폴백 테스트입니다.")
        XCTAssertEqual(trace.fallbacks.count, 1)
        XCTAssertEqual(trace.fallbacks.first?.0, .gemini)
        XCTAssertEqual(trace.fallbacks.first?.1, .groq)
        XCTAssertTrue(trace.stages.contains(.switchingProvider(from: .gemini, to: .groq)))
    }

    func testFailoverSkipsUnconfiguredMiddleProviderAndUsesThird() async throws {
        let session = makeStubSession()
        let service = CloudDictationService(session: session)
        let secrets = InMemorySecretStore([.gemini: "gem-key", .openai: "oai-key"])
        let settings = AppSettings(
            provider: .gemini,
            enableAICleanup: false,
            enableProviderFailover: true,
            fallbackProviders: [.groq, .openai]
        )

        StubURLProtocol.setHandler { request in
            if request.url?.host == "generativelanguage.googleapis.com" {
                return (
                    TestHTTPHelpers.makeResponse(url: request.url!, statusCode: 503),
                    Data(#"{"error":{"message":"Service unavailable"}}"#.utf8)
                )
            }
            if request.url?.host == "api.openai.com" {
                return (TestHTTPHelpers.makeResponse(url: request.url!), Data(#"{"text":"OpenAI succeeded"}"#.utf8))
            }
            XCTFail("Unexpected URL: \(String(describing: request.url))")
            throw URLError(.badURL)
        }

        let result = try await service.processAudioWithFailover(
            wavData: Data("WAV".utf8),
            selectedText: nil,
            settings: settings,
            secretStore: secrets,
            onStage: { _ in }
        )

        XCTAssertEqual(result.provider, .openai)
        XCTAssertEqual(result.polishedText, "OpenAI succeeded")
    }

    func testFailoverDoesNotRetryOnEmptySpeech() async throws {
        let session = makeStubSession()
        let service = CloudDictationService(session: session)
        let secrets = InMemorySecretStore([.gemini: "gem-key", .groq: "groq-key"])
        let settings = AppSettings(provider: .gemini, enableProviderFailover: true, fallbackProviders: [.groq, .openai])

        StubURLProtocol.setHandler { request in
            if request.url?.host == "api.groq.com" {
                XCTFail("Should not fail over on emptySpeech")
            }
            return (TestHTTPHelpers.makeResponse(url: request.url!), Data(#"{"candidates":[{"content":{"parts":[{"text":"   "}]}}]}"#.utf8))
        }

        do {
            _ = try await service.processAudioWithFailover(
                wavData: Data("WAV".utf8),
                selectedText: nil,
                settings: settings,
                secretStore: secrets,
                onStage: { _ in }
            )
            XCTFail("Expected emptySpeech")
        } catch let error as DictationError {
            XCTAssertEqual(error, .emptySpeech)
        }
    }

    func testFailoverDisabledDoesNotRetryOnRateLimit() async throws {
        let session = makeStubSession()
        let service = CloudDictationService(session: session)
        let secrets = InMemorySecretStore([.gemini: "gem-key", .groq: "groq-key"])
        let settings = AppSettings(provider: .gemini, enableProviderFailover: false, fallbackProviders: [.groq, .openai])

        StubURLProtocol.setHandler { request in
            if request.url?.host == "api.groq.com" {
                XCTFail("Should not fail over when failover is disabled")
            }
            return (
                TestHTTPHelpers.makeResponse(url: request.url!, statusCode: 429),
                Data(#"{"error":{"message":"Quota exceeded"}}"#.utf8)
            )
        }

        do {
            _ = try await service.processAudioWithFailover(
                wavData: Data("WAV".utf8),
                selectedText: nil,
                settings: settings,
                secretStore: secrets,
                onStage: { _ in }
            )
            XCTFail("Expected httpError 429")
        } catch let error as DictationError {
            XCTAssertEqual(error, .httpError(statusCode: 429, message: "Quota exceeded"))
        }
    }

    func testAllProvidersFailedSurfacesCombinedError() async throws {
        let session = makeStubSession()
        let service = CloudDictationService(session: session)
        let secrets = InMemorySecretStore([.gemini: "gem-key", .groq: "groq-key"])
        let settings = AppSettings(provider: .gemini, enableProviderFailover: true, fallbackProviders: [.groq, .openai])

        StubURLProtocol.setHandler { request in
            if request.url?.host == "generativelanguage.googleapis.com" {
                return (
                    TestHTTPHelpers.makeResponse(url: request.url!, statusCode: 429),
                    Data(#"{"error":{"message":"Rate limit"}}"#.utf8)
                )
            }
            return (
                TestHTTPHelpers.makeResponse(url: request.url!, statusCode: 503),
                Data(#"{"error":{"message":"Overloaded"}}"#.utf8)
            )
        }

        do {
            _ = try await service.processAudioWithFailover(
                wavData: Data("WAV".utf8),
                selectedText: nil,
                settings: settings,
                secretStore: secrets,
                onStage: { _ in }
            )
            XCTFail("Expected allProvidersFailed")
        } catch let error as DictationError {
            if case .allProvidersFailed(let detail) = error {
                XCTAssertTrue(detail.contains("Gemini"))
                XCTAssertTrue(detail.contains("Groq"))
            } else {
                XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testGeminiAutoFallsBackToAvailableModelOn404() async throws {
        let session = makeStubSession()
        let service = CloudDictationService(session: session)
        let settings = AppSettings(provider: .gemini, geminiModel: "gemini-2.5-flash")

        StubURLProtocol.setHandler { request in
            if request.url?.path.hasSuffix("/gemini-2.5-flash:generateContent") == true {
                return (
                    TestHTTPHelpers.makeResponse(url: request.url!, statusCode: 404),
                    Data(#"{"error":{"message":"Model not found"}}"#.utf8)
                )
            }
            if request.httpMethod == "GET", request.url?.path.hasSuffix("/models") == true {
                let listJSON = """
                {
                  "models": [
                    {"name":"models/gemini-2.0-flash","supportedGenerationMethods":["generateContent"]},
                    {"name":"models/gemini-3.5-flash-lite","supportedGenerationMethods":["generateContent"]},
                    {"name":"models/text-embedding-004","supportedGenerationMethods":["embedContent"]}
                  ]
                }
                """
                return (TestHTTPHelpers.makeResponse(url: request.url!), Data(listJSON.utf8))
            }
            if request.url?.path.hasSuffix("/gemini-3.5-flash-lite:generateContent") == true {
                let responseJSON = """
                {"candidates":[{"content":{"parts":[{"text":"자동 전환 성공"}]}}]}
                """
                return (TestHTTPHelpers.makeResponse(url: request.url!), Data(responseJSON.utf8))
            }
            XCTFail("Unexpected request: \(String(describing: request.httpMethod)) \(String(describing: request.url))")
            throw URLError(.badURL)
        }

        let result = try await service.processAudio(
            wavData: Data("WAV".utf8),
            settings: settings,
            apiKey: "gem-key",
            onStage: { _ in }
        )
        XCTAssertEqual(result.provider, .gemini)
        XCTAssertEqual(result.polishedText, "자동 전환 성공")
        XCTAssertEqual(result.modelName, "gemini-3.5-flash-lite")
    }

    func testGeminiFiltersOutThoughtParts() async throws {
        let session = makeStubSession()
        let service = CloudDictationService(session: session)
        let settings = AppSettings(provider: .gemini, geminiModel: "gemini-2.5-flash")

        StubURLProtocol.setHandler { request in
            let responseJSON = """
            {"candidates":[{"content":{"parts":[{"text":"internal reasoning","thought":true},{"text":"깔끔한 결과"}]}}]}
            """
            return (TestHTTPHelpers.makeResponse(url: request.url!), Data(responseJSON.utf8))
        }

        let result = try await service.processAudio(
            wavData: Data("WAV".utf8),
            settings: settings,
            apiKey: "gem-key",
            onStage: { _ in }
        )
        XCTAssertEqual(result.polishedText, "깔끔한 결과")
    }

    func testGeminiTestConnectionUsesGenerateContentAndSuggestsModelsOn404() async throws {
        let session = makeStubSession()
        let service = CloudDictationService(session: session)
        let settings = AppSettings(provider: .gemini, geminiModel: "gemini-2.5-flash")

        StubURLProtocol.setHandler { request in
            if request.httpMethod == "POST", request.url?.path.hasSuffix("/gemini-2.5-flash:generateContent") == true {
                return (
                    TestHTTPHelpers.makeResponse(url: request.url!, statusCode: 404),
                    Data(#"{"error":{"message":"Model not found"}}"#.utf8)
                )
            }
            if request.httpMethod == "GET", request.url?.path.hasSuffix("/models") == true {
                let listJSON = """
                {
                  "models": [
                    {"name":"models/gemini-3.5-flash-lite","supportedGenerationMethods":["generateContent"]},
                    {"name":"models/gemini-2.0-flash","supportedGenerationMethods":["generateContent"]}
                  ]
                }
                """
                return (TestHTTPHelpers.makeResponse(url: request.url!), Data(listJSON.utf8))
            }
            XCTFail("Unexpected request: \(String(describing: request.httpMethod)) \(String(describing: request.url))")
            throw URLError(.badURL)
        }

        do {
            try await service.testConnection(settings: settings, apiKey: "gem-key")
            XCTFail("Expected 404 error with suggested models")
        } catch let error as DictationError {
            if case .httpError(let code, let message) = error {
                XCTAssertEqual(code, 404)
                XCTAssertTrue(message.contains("gemini-3.5-flash-lite"))
            } else {
                XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testGroqAutoFallsBackToAvailableChatModelOn404() async throws {
        let session = makeStubSession()
        let service = CloudDictationService(session: session)
        let settings = AppSettings(
            provider: .groq,
            enableAICleanup: true,
            groqCleanupModel: "retired-llama-model"
        )

        StubURLProtocol.setHandler { request in
            if request.url?.path.hasSuffix("/audio/transcriptions") == true {
                return (TestHTTPHelpers.makeResponse(url: request.url!), Data(#"{"text":"테스트 음성"}"#.utf8))
            }
            if request.httpMethod == "GET", request.url?.path.hasSuffix("/models") == true {
                let modelsJSON = """
                {"data":[{"id":"whisper-large-v3-turbo"},{"id":"openai/gpt-oss-120b"},{"id":"qwen/qwen3-32b"}]}
                """
                return (TestHTTPHelpers.makeResponse(url: request.url!), Data(modelsJSON.utf8))
            }
            if request.url?.path.hasSuffix("/chat/completions") == true {
                let body = TestHTTPHelpers.readBody(from: request)
                let json = try JSONSerialization.jsonObject(with: body) as? [String: Any]
                let model = json?["model"] as? String
                if model == "retired-llama-model" {
                    return (
                        TestHTTPHelpers.makeResponse(url: request.url!, statusCode: 404),
                        Data(#"{"error":{"message":"The model has been decommissioned"}}"#.utf8)
                    )
                }
                XCTAssertEqual(model, "openai/gpt-oss-120b")
                return (TestHTTPHelpers.makeResponse(url: request.url!), Data(#"{"choices":[{"message":{"content":"Groq 자동 전환 성공"}}]}"#.utf8))
            }
            XCTFail("Unexpected request: \(String(describing: request.httpMethod)) \(String(describing: request.url))")
            throw URLError(.badURL)
        }

        let result = try await service.processAudio(
            wavData: Data("WAV".utf8),
            settings: settings,
            apiKey: "groq-key",
            onStage: { _ in }
        )
        XCTAssertEqual(result.provider, .groq)
        XCTAssertEqual(result.modelName, "openai/gpt-oss-120b")
        XCTAssertEqual(result.polishedText, "Groq 자동 전환 성공")
    }

    func testGroqTestConnectionFlagsRetiredCleanupModel() async throws {
        let session = makeStubSession()
        let service = CloudDictationService(session: session)
        let settings = AppSettings(
            provider: .groq,
            enableAICleanup: true,
            groqCleanupModel: "retired-llama-model"
        )

        StubURLProtocol.setHandler { request in
            let modelsJSON = """
            {"data":[{"id":"whisper-large-v3-turbo"},{"id":"openai/gpt-oss-120b"}]}
            """
            return (TestHTTPHelpers.makeResponse(url: request.url!), Data(modelsJSON.utf8))
        }

        do {
            try await service.testConnection(settings: settings, apiKey: "groq-key")
            XCTFail("Expected 404 error suggesting active Groq chat model")
        } catch let error as DictationError {
            if case .httpError(let code, let message) = error {
                XCTAssertEqual(code, 404)
                XCTAssertTrue(message.contains("openai/gpt-oss-120b"))
            } else {
                XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testGroqVerboseJSONFiltersSilenceAndHallucinationSegments() async throws {
        let session = makeStubSession()
        let service = CloudDictationService(session: session)
        let settings = AppSettings(provider: .groq, enableAICleanup: false)

        StubURLProtocol.setHandler { request in
            let verboseJSON = """
            {
              "text": "시청해주셔서 감사합니다. 내일 회의 시작합니다. 반복반복반복",
              "segments": [
                {"text": "시청해주셔서 감사합니다.", "no_speech_prob": 0.12, "avg_logprob": -0.2, "compression_ratio": 1.1},
                {"text": "잡음 구간 텍스트", "no_speech_prob": 0.90, "avg_logprob": -0.3, "compression_ratio": 1.0},
                {"text": "내일 회의 시작합니다.", "no_speech_prob": 0.08, "avg_logprob": -0.25, "compression_ratio": 1.2},
                {"text": "반복반복반복", "no_speech_prob": 0.10, "avg_logprob": -0.4, "compression_ratio": 3.1},
                {"text": "감사합니다.", "no_speech_prob": 0.65, "avg_logprob": -0.5, "compression_ratio": 1.0}
              ]
            }
            """
            return (TestHTTPHelpers.makeResponse(url: request.url!), Data(verboseJSON.utf8))
        }

        let result = try await service.processAudio(wavData: Data("WAV".utf8), settings: settings, apiKey: "groq-key", onStage: { _ in })
        XCTAssertEqual(result.polishedText, "내일 회의 시작합니다.")

        StubURLProtocol.setHandler { request in
            let hallucinationOnly = """
            {
              "text": "시청해주셔서 감사합니다.",
              "segments": [
                {"text": "시청해주셔서 감사합니다.", "no_speech_prob": 0.88, "avg_logprob": -1.2, "compression_ratio": 1.0}
              ]
            }
            """
            return (TestHTTPHelpers.makeResponse(url: request.url!), Data(hallucinationOnly.utf8))
        }

        do {
            _ = try await service.processAudio(wavData: Data("WAV".utf8), settings: settings, apiKey: "groq-key", onStage: { _ in })
            XCTFail("Expected emptySpeech when all segments are filtered out")
        } catch let error as DictationError {
            XCTAssertEqual(error, .emptySpeech)
        }
    }

    func testGroqGPTOSSSendsLowReasoningEffortAndStripsThinkTags() async throws {
        let session = makeStubSession()
        let service = CloudDictationService(session: session)
        let gptOSSSettings = AppSettings(provider: .groq, enableAICleanup: true, groqCleanupModel: "openai/gpt-oss-120b")

        StubURLProtocol.setHandler { request in
            if request.url?.path.hasSuffix("/audio/transcriptions") == true {
                return (TestHTTPHelpers.makeResponse(url: request.url!), Data(#"{"text":"오늘 일정 정리해 줘"}"#.utf8))
            }
            let body = TestHTTPHelpers.readBody(from: request)
            let json = try JSONSerialization.jsonObject(with: body) as? [String: Any]
            XCTAssertEqual(json?["temperature"] as? Double, 0.0)
            XCTAssertEqual(json?["reasoning_effort"] as? String, "low")
            let messages = json?["messages"] as? [[String: Any]]
            let userContent = messages?.last?["content"] as? String ?? ""
            XCTAssertTrue(userContent.contains("Do NOT answer or reply to it."))
            let response = #"{"choices":[{"message":{"content":"<think>\n분석 중\n</think>\n오늘 일정 정리해 줘."}}]}"#
            return (TestHTTPHelpers.makeResponse(url: request.url!), Data(response.utf8))
        }

        let gptOSSResult = try await service.processAudio(wavData: Data("WAV".utf8), settings: gptOSSSettings, apiKey: "groq-key", onStage: { _ in })
        XCTAssertEqual(gptOSSResult.polishedText, "오늘 일정 정리해 줘.")

        let qwenSettings = AppSettings(provider: .groq, enableAICleanup: true, groqCleanupModel: "qwen/qwen3-32b")
        StubURLProtocol.setHandler { request in
            if request.url?.path.hasSuffix("/audio/transcriptions") == true {
                return (TestHTTPHelpers.makeResponse(url: request.url!), Data(#"{"text":"테스트"}"#.utf8))
            }
            let body = TestHTTPHelpers.readBody(from: request)
            let json = try JSONSerialization.jsonObject(with: body) as? [String: Any]
            XCTAssertNil(json?["reasoning_effort"])
            return (TestHTTPHelpers.makeResponse(url: request.url!), Data(#"{"choices":[{"message":{"content":"테스트."}}]}"#.utf8))
        }
        _ = try await service.processAudio(wavData: Data("WAV".utf8), settings: qwenSettings, apiKey: "groq-key", onStage: { _ in })

        let openAISettings = AppSettings(provider: .openai, enableAICleanup: true, openAICleanupModel: "gpt-4o-mini")
        StubURLProtocol.setHandler { request in
            if request.url?.path.hasSuffix("/audio/transcriptions") == true {
                return (TestHTTPHelpers.makeResponse(url: request.url!), Data(#"{"text":"테스트"}"#.utf8))
            }
            let body = TestHTTPHelpers.readBody(from: request)
            let json = try JSONSerialization.jsonObject(with: body) as? [String: Any]
            XCTAssertNil(json?["reasoning_effort"])
            return (TestHTTPHelpers.makeResponse(url: request.url!), Data(#"{"choices":[{"message":{"content":"테스트."}}]}"#.utf8))
        }
        _ = try await service.processAudio(wavData: Data("WAV".utf8), settings: openAISettings, apiKey: "oai-key", onStage: { _ in })
    }

    func testAppSettingsMigratesLegacyGroqTurboOnce() throws {
        let v1JSON = #"{"provider":"groq","groqSTTModel":"whisper-large-v3-turbo"}"#
        let migrated = try JSONDecoder().decode(AppSettings.self, from: Data(v1JSON.utf8))
        XCTAssertEqual(migrated.settingsSchemaVersion, AppSettings.currentSchemaVersion)
        XCTAssertEqual(migrated.groqSTTModel, "whisper-large-v3")

        let v2JSON = #"{"settingsSchemaVersion":2,"provider":"groq","groqSTTModel":"whisper-large-v3-turbo"}"#
        let preserved = try JSONDecoder().decode(AppSettings.self, from: Data(v2JSON.utf8))
        XCTAssertEqual(preserved.settingsSchemaVersion, 2)
        XCTAssertEqual(preserved.groqSTTModel, "whisper-large-v3-turbo")
    }

    func testGeminiThinkingConfigVariesByModelGeneration() async throws {
        let session = makeStubSession()
        let service = CloudDictationService(session: session)

        let gemini3Settings = AppSettings(provider: .gemini, geminiModel: "gemini-3.5-flash-lite")
        StubURLProtocol.setHandler { request in
            let body = TestHTTPHelpers.readBody(from: request)
            let json = try JSONSerialization.jsonObject(with: body) as? [String: Any]
            let generationConfig = json?["generationConfig"] as? [String: Any]
            let thinkingConfig = generationConfig?["thinkingConfig"] as? [String: Any]
            XCTAssertEqual(thinkingConfig?["thinkingLevel"] as? String, "minimal")
            XCTAssertNil(thinkingConfig?["thinkingBudget"])
            return (
                TestHTTPHelpers.makeResponse(url: request.url!),
                Data(#"{"candidates":[{"content":{"parts":[{"text":"gemini 3 ok"}]}}]}"#.utf8)
            )
        }
        let r3 = try await service.processAudio(wavData: Data("WAV".utf8), settings: gemini3Settings, apiKey: "gem-key", onStage: { _ in })
        XCTAssertEqual(r3.polishedText, "gemini 3 ok")

        let gemini2Settings = AppSettings(provider: .gemini, geminiModel: "gemini-2.0-flash")
        StubURLProtocol.setHandler { request in
            let body = TestHTTPHelpers.readBody(from: request)
            let json = try JSONSerialization.jsonObject(with: body) as? [String: Any]
            let generationConfig = json?["generationConfig"] as? [String: Any]
            XCTAssertNil(generationConfig?["thinkingConfig"])
            return (
                TestHTTPHelpers.makeResponse(url: request.url!),
                Data(#"{"candidates":[{"content":{"parts":[{"text":"gemini 2 ok"}]}}]}"#.utf8)
            )
        }
        let r2 = try await service.processAudio(wavData: Data("WAV".utf8), settings: gemini2Settings, apiKey: "gem-key", onStage: { _ in })
        XCTAssertEqual(r2.polishedText, "gemini 2 ok")
    }

    func testGeminiThinkingConfigFallsBackOn400AndCachesUnsupportedModel() async throws {
        let session = makeStubSession()
        let service = CloudDictationService(session: session)
        let settings = AppSettings(provider: .gemini, geminiModel: "gemini-3.5-flash-lite")

        final class Counter: @unchecked Sendable {
            var calls = 0
        }
        let counter = Counter()

        StubURLProtocol.setHandler { request in
            counter.calls += 1
            let body = TestHTTPHelpers.readBody(from: request)
            let json = try JSONSerialization.jsonObject(with: body) as? [String: Any]
            let generationConfig = json?["generationConfig"] as? [String: Any]
            if counter.calls == 1 {
                XCTAssertNotNil(generationConfig?["thinkingConfig"])
                return (
                    TestHTTPHelpers.makeResponse(url: request.url!, statusCode: 400),
                    Data(#"{"error":{"message":"thinkingConfig is not supported"}}"#.utf8)
                )
            }
            XCTAssertNil(generationConfig?["thinkingConfig"])
            return (
                TestHTTPHelpers.makeResponse(url: request.url!),
                Data(#"{"candidates":[{"content":{"parts":[{"text":"fallback ok"}]}}]}"#.utf8)
            )
        }

        let first = try await service.processAudio(wavData: Data("WAV".utf8), settings: settings, apiKey: "gem-key", onStage: { _ in })
        XCTAssertEqual(first.polishedText, "fallback ok")
        XCTAssertEqual(counter.calls, 2)

        counter.calls = 0
        StubURLProtocol.setHandler { request in
            counter.calls += 1
            let body = TestHTTPHelpers.readBody(from: request)
            let json = try JSONSerialization.jsonObject(with: body) as? [String: Any]
            let generationConfig = json?["generationConfig"] as? [String: Any]
            XCTAssertNil(generationConfig?["thinkingConfig"])
            return (
                TestHTTPHelpers.makeResponse(url: request.url!),
                Data(#"{"candidates":[{"content":{"parts":[{"text":"cached ok"}]}}]}"#.utf8)
            )
        }

        let second = try await service.processAudio(wavData: Data("WAV".utf8), settings: settings, apiKey: "gem-key", onStage: { _ in })
        XCTAssertEqual(second.polishedText, "cached ok")
        XCTAssertEqual(counter.calls, 1)
    }

    func testGeminiCachesResolvedFallbackModelAcrossCalls() async throws {
        let session = makeStubSession()
        let service = CloudDictationService(session: session)
        let settings = AppSettings(provider: .gemini, geminiModel: "gemini-2.5-flash")

        final class TraceBox: @unchecked Sendable {
            var paths: [String] = []
        }
        let trace = TraceBox()

        StubURLProtocol.setHandler { request in
            let path = request.url?.path ?? ""
            trace.paths.append(path)
            if path.hasSuffix("/gemini-2.5-flash:generateContent") {
                return (
                    TestHTTPHelpers.makeResponse(url: request.url!, statusCode: 404),
                    Data(#"{"error":{"message":"Model not found"}}"#.utf8)
                )
            }
            if request.httpMethod == "GET", path.hasSuffix("/models") {
                let listJSON = """
                {
                  "models": [
                    {"name":"models/gemini-3.5-flash-lite","supportedGenerationMethods":["generateContent"]},
                    {"name":"models/gemini-2.0-flash","supportedGenerationMethods":["generateContent"]}
                  ]
                }
                """
                return (TestHTTPHelpers.makeResponse(url: request.url!), Data(listJSON.utf8))
            }
            if path.hasSuffix("/gemini-3.5-flash-lite:generateContent") {
                let body = TestHTTPHelpers.readBody(from: request)
                let json = try JSONSerialization.jsonObject(with: body) as? [String: Any]
                let generationConfig = json?["generationConfig"] as? [String: Any]
                let thinkingConfig = generationConfig?["thinkingConfig"] as? [String: Any]
                XCTAssertEqual(thinkingConfig?["thinkingLevel"] as? String, "minimal")
                return (
                    TestHTTPHelpers.makeResponse(url: request.url!),
                    Data(#"{"candidates":[{"content":{"parts":[{"text":"resolved ok"}]}}]}"#.utf8)
                )
            }
            XCTFail("Unexpected request: \(path)")
            throw URLError(.badURL)
        }

        let first = try await service.processAudio(wavData: Data("WAV".utf8), settings: settings, apiKey: "gem-key", onStage: { _ in })
        XCTAssertEqual(first.modelName, "gemini-3.5-flash-lite")
        XCTAssertEqual(trace.paths.count, 3)

        trace.paths = []
        let second = try await service.processAudio(wavData: Data("WAV".utf8), settings: settings, apiKey: "gem-key", onStage: { _ in })
        XCTAssertEqual(second.modelName, "gemini-3.5-flash-lite")
        XCTAssertEqual(trace.paths.count, 1)
        XCTAssertTrue(trace.paths[0].hasSuffix("/gemini-3.5-flash-lite:generateContent"))
    }

    func testOpenAIReasoningModelOmitsTemperatureAndSetsReasoningEffort() async throws {
        let session = makeStubSession()
        let service = CloudDictationService(session: session)

        let gpt5Settings = AppSettings(provider: .openai, enableAICleanup: true, openAICleanupModel: "gpt-5-mini")
        StubURLProtocol.setHandler { request in
            if request.url?.path.hasSuffix("/audio/transcriptions") == true {
                return (TestHTTPHelpers.makeResponse(url: request.url!), Data(#"{"text":"테스트"}"#.utf8))
            }
            let body = TestHTTPHelpers.readBody(from: request)
            let json = try JSONSerialization.jsonObject(with: body) as? [String: Any]
            XCTAssertNil(json?["temperature"])
            XCTAssertEqual(json?["reasoning_effort"] as? String, "minimal")
            return (TestHTTPHelpers.makeResponse(url: request.url!), Data(#"{"choices":[{"message":{"content":"gpt-5 ok"}}]}"#.utf8))
        }
        let gpt5Result = try await service.processAudio(wavData: Data("WAV".utf8), settings: gpt5Settings, apiKey: "oai-key", onStage: { _ in })
        XCTAssertEqual(gpt5Result.polishedText, "gpt-5 ok")

        let o4Settings = AppSettings(provider: .openai, enableAICleanup: true, openAICleanupModel: "o4-mini")
        StubURLProtocol.setHandler { request in
            if request.url?.path.hasSuffix("/audio/transcriptions") == true {
                return (TestHTTPHelpers.makeResponse(url: request.url!), Data(#"{"text":"테스트"}"#.utf8))
            }
            let body = TestHTTPHelpers.readBody(from: request)
            let json = try JSONSerialization.jsonObject(with: body) as? [String: Any]
            XCTAssertNil(json?["temperature"])
            XCTAssertEqual(json?["reasoning_effort"] as? String, "low")
            return (TestHTTPHelpers.makeResponse(url: request.url!), Data(#"{"choices":[{"message":{"content":"o4 ok"}}]}"#.utf8))
        }
        let o4Result = try await service.processAudio(wavData: Data("WAV".utf8), settings: o4Settings, apiKey: "oai-key", onStage: { _ in })
        XCTAssertEqual(o4Result.polishedText, "o4 ok")

        let gpt4oSettings = AppSettings(provider: .openai, enableAICleanup: true, openAICleanupModel: "gpt-4o-mini")
        StubURLProtocol.setHandler { request in
            if request.url?.path.hasSuffix("/audio/transcriptions") == true {
                return (TestHTTPHelpers.makeResponse(url: request.url!), Data(#"{"text":"테스트"}"#.utf8))
            }
            let body = TestHTTPHelpers.readBody(from: request)
            let json = try JSONSerialization.jsonObject(with: body) as? [String: Any]
            XCTAssertEqual(json?["temperature"] as? Double, 0.0)
            XCTAssertNil(json?["reasoning_effort"])
            return (TestHTTPHelpers.makeResponse(url: request.url!), Data(#"{"choices":[{"message":{"content":"gpt-4o ok"}}]}"#.utf8))
        }
        let gpt4oResult = try await service.processAudio(wavData: Data("WAV".utf8), settings: gpt4oSettings, apiKey: "oai-key", onStage: { _ in })
        XCTAssertEqual(gpt4oResult.polishedText, "gpt-4o ok")
    }

    func testOpenAIReasoningParam400FallsBackAndCaches() async throws {
        let session = makeStubSession()
        let service = CloudDictationService(session: session)
        let settings = AppSettings(provider: .openai, enableAICleanup: true, openAICleanupModel: "gpt-5-mini")

        final class Counter: @unchecked Sendable {
            var chatCalls = 0
        }
        let counter = Counter()

        StubURLProtocol.setHandler { request in
            if request.url?.path.hasSuffix("/audio/transcriptions") == true {
                return (TestHTTPHelpers.makeResponse(url: request.url!), Data(#"{"text":"테스트"}"#.utf8))
            }
            if request.httpMethod == "GET", request.url?.path.hasSuffix("/models") == true {
                XCTFail("Should not treat reasoning_effort 400 as a retired model")
            }
            counter.chatCalls += 1
            let body = TestHTTPHelpers.readBody(from: request)
            let json = try JSONSerialization.jsonObject(with: body) as? [String: Any]
            XCTAssertNil(json?["temperature"])
            if counter.chatCalls == 1 {
                XCTAssertEqual(json?["reasoning_effort"] as? String, "minimal")
                return (
                    TestHTTPHelpers.makeResponse(url: request.url!, statusCode: 400),
                    Data(#"{"error":{"message":"Unsupported value: 'reasoning_effort' 'minimal' is not supported"}}"#.utf8)
                )
            }
            XCTAssertNil(json?["reasoning_effort"])
            return (TestHTTPHelpers.makeResponse(url: request.url!), Data(#"{"choices":[{"message":{"content":"fallback ok"}}]}"#.utf8))
        }

        let first = try await service.processAudio(wavData: Data("WAV".utf8), settings: settings, apiKey: "oai-key", onStage: { _ in })
        XCTAssertEqual(first.polishedText, "fallback ok")
        XCTAssertEqual(first.modelName, "gpt-5-mini")
        XCTAssertEqual(counter.chatCalls, 2)

        counter.chatCalls = 0
        StubURLProtocol.setHandler { request in
            if request.url?.path.hasSuffix("/audio/transcriptions") == true {
                return (TestHTTPHelpers.makeResponse(url: request.url!), Data(#"{"text":"테스트"}"#.utf8))
            }
            counter.chatCalls += 1
            let body = TestHTTPHelpers.readBody(from: request)
            let json = try JSONSerialization.jsonObject(with: body) as? [String: Any]
            XCTAssertNil(json?["temperature"])
            XCTAssertNil(json?["reasoning_effort"])
            return (TestHTTPHelpers.makeResponse(url: request.url!), Data(#"{"choices":[{"message":{"content":"cached ok"}}]}"#.utf8))
        }

        let second = try await service.processAudio(wavData: Data("WAV".utf8), settings: settings, apiKey: "oai-key", onStage: { _ in })
        XCTAssertEqual(second.polishedText, "cached ok")
        XCTAssertEqual(counter.chatCalls, 1)
    }

    func testOpenAIChatFallbackModelIsCachedAcrossCalls() async throws {
        let session = makeStubSession()
        let service = CloudDictationService(session: session)
        let settings = AppSettings(provider: .openai, enableAICleanup: true, openAICleanupModel: "retired-gpt-model")

        final class TraceBox: @unchecked Sendable {
            var events: [String] = []
        }
        let trace = TraceBox()

        StubURLProtocol.setHandler { request in
            let path = request.url?.path ?? ""
            if path.hasSuffix("/audio/transcriptions") {
                return (TestHTTPHelpers.makeResponse(url: request.url!), Data(#"{"text":"테스트"}"#.utf8))
            }
            if request.httpMethod == "GET", path.hasSuffix("/models") {
                trace.events.append("models")
                let modelsJSON = #"{"data":[{"id":"gpt-4o-mini"},{"id":"gpt-4o"}]}"#
                return (TestHTTPHelpers.makeResponse(url: request.url!), Data(modelsJSON.utf8))
            }
            if path.hasSuffix("/chat/completions") {
                let body = TestHTTPHelpers.readBody(from: request)
                let json = try JSONSerialization.jsonObject(with: body) as? [String: Any]
                let model = json?["model"] as? String ?? ""
                trace.events.append("chat:\(model)")
                if model == "retired-gpt-model" {
                    return (
                        TestHTTPHelpers.makeResponse(url: request.url!, statusCode: 404),
                        Data(#"{"error":{"message":"Model not found"}}"#.utf8)
                    )
                }
                return (TestHTTPHelpers.makeResponse(url: request.url!), Data(#"{"choices":[{"message":{"content":"resolved ok"}}]}"#.utf8))
            }
            XCTFail("Unexpected request: \(path)")
            throw URLError(.badURL)
        }

        let first = try await service.processAudio(wavData: Data("WAV".utf8), settings: settings, apiKey: "oai-key", onStage: { _ in })
        XCTAssertEqual(first.modelName, "gpt-4o-mini")
        XCTAssertEqual(trace.events, ["chat:retired-gpt-model", "models", "chat:gpt-4o-mini"])

        trace.events = []
        let second = try await service.processAudio(wavData: Data("WAV".utf8), settings: settings, apiKey: "oai-key", onStage: { _ in })
        XCTAssertEqual(second.modelName, "gpt-4o-mini")
        XCTAssertEqual(trace.events, ["chat:gpt-4o-mini"])
    }

    func testOpenAISTTFallsBackOn404AndCachesResolvedModel() async throws {
        let session = makeStubSession()
        let service = CloudDictationService(session: session)
        let settings = AppSettings(provider: .openai, enableAICleanup: false, openAISTTModel: "gpt-4o-mini-transcribe")

        final class TraceBox: @unchecked Sendable {
            var models: [String] = []
        }
        let trace = TraceBox()

        StubURLProtocol.setHandler { request in
            let bodyText = String(decoding: TestHTTPHelpers.readBody(from: request), as: UTF8.self)
            if bodyText.contains("name=\"model\"\r\n\r\ngpt-4o-mini-transcribe\r\n") {
                trace.models.append("gpt-4o-mini-transcribe")
                return (
                    TestHTTPHelpers.makeResponse(url: request.url!, statusCode: 404),
                    Data(#"{"error":{"message":"The model gpt-4o-mini-transcribe does not exist"}}"#.utf8)
                )
            }
            if bodyText.contains("name=\"model\"\r\n\r\ngpt-transcribe\r\n") {
                trace.models.append("gpt-transcribe")
                return (TestHTTPHelpers.makeResponse(url: request.url!), Data(#"{"text":"stt fallback ok"}"#.utf8))
            }
            XCTFail("Unexpected STT request body: \(bodyText)")
            throw URLError(.badURL)
        }

        let first = try await service.processAudio(wavData: Data("WAV".utf8), settings: settings, apiKey: "oai-key", onStage: { _ in })
        XCTAssertEqual(first.modelName, "gpt-transcribe")
        XCTAssertEqual(first.polishedText, "stt fallback ok")
        XCTAssertEqual(trace.models, ["gpt-4o-mini-transcribe", "gpt-transcribe"])

        trace.models = []
        let second = try await service.processAudio(wavData: Data("WAV".utf8), settings: settings, apiKey: "oai-key", onStage: { _ in })
        XCTAssertEqual(second.modelName, "gpt-transcribe")
        XCTAssertEqual(trace.models, ["gpt-transcribe"])
    }

    func testKeyShortcutFormattingAndBackwardCompatibleSettings() throws {
        XCTAssertEqual(KeyShortcut.defaultCycleProvider.displayString, "⌃⌥A")
        XCTAssertEqual(KeyShortcut.defaultCycleStyle.displayString, "⌃⌥S")

        let custom = KeyShortcut(keyCode: 18, command: true, option: false, control: false, shift: true, isEnabled: true)
        XCTAssertEqual(custom.displayString, "⇧⌘1")

        let disabled = KeyShortcut(keyCode: 0, command: false, option: true, control: true, shift: false, isEnabled: false)
        XCTAssertEqual(disabled.displayString, "꺼짐")
        XCTAssertTrue(disabled.matchesKeyCombo(.defaultCycleProvider))

        let legacyJSON = #"{"provider":"gemini","hotkey":"rightOption"}"#
        let decoded = try JSONDecoder().decode(AppSettings.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decoded.cycleProviderShortcut, .defaultCycleProvider)
        XCTAssertEqual(decoded.cycleStyleShortcut, .defaultCycleStyle)
        XCTAssertTrue(decoded.cycleProviderShortcut.isEnabled)
        XCTAssertTrue(decoded.cycleStyleShortcut.isEnabled)

        var updated = decoded
        updated.cycleProviderShortcut = disabled
        updated.cycleStyleShortcut = custom
        let roundTripped = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(updated))
        XCTAssertFalse(roundTripped.cycleProviderShortcut.isEnabled)
        XCTAssertEqual(roundTripped.cycleStyleShortcut, custom)
    }

    func testCycleProviderAndCleanupStyleHelpers() {
        var settings = AppSettings(provider: .gemini, enableAICleanup: true, cleanupStyle: .polish)

        XCTAssertEqual(settings.cycleToNextProvider(availableProviders: [.gemini, .groq]), .groq)
        XCTAssertEqual(settings.cycleToNextProvider(availableProviders: [.gemini, .groq]), .gemini)
        XCTAssertEqual(settings.cycleToNextProvider(availableProviders: []), .openai)
        XCTAssertEqual(settings.cycleToNextProvider(availableProviders: []), .groq)

        XCTAssertEqual(settings.cycleToNextCleanupStyle(), .summarize)
        XCTAssertTrue(settings.enableAICleanup)
        XCTAssertEqual(settings.cycleToNextCleanupStyle(), .aiPrompt)
        XCTAssertEqual(settings.cycleToNextCleanupStyle(), .formal)
        XCTAssertEqual(settings.cycleToNextCleanupStyle(), .minimal)
        XCTAssertEqual(settings.cycleToNextCleanupStyle(), .raw)
        XCTAssertFalse(settings.enableAICleanup)
        XCTAssertEqual(settings.cycleToNextCleanupStyle(), .polish)
        XCTAssertTrue(settings.enableAICleanup)
    }
}

private final class InMemorySecretStore: SecretStoring, @unchecked Sendable {
    private var storage: [AIProvider: String]

    init(_ storage: [AIProvider: String]) {
        self.storage = storage
    }

    func apiKey(for provider: AIProvider) -> String { storage[provider] ?? "" }
    func storedAPIKey(for provider: AIProvider) -> String { storage[provider] ?? "" }
    func isUsingEnvironmentFallback(for provider: AIProvider) -> Bool { false }
    func setAPIKey(_ key: String, for provider: AIProvider) throws { storage[provider] = key }
    func hasAPIKey(for provider: AIProvider) -> Bool { !(storage[provider] ?? "").isEmpty }
}
