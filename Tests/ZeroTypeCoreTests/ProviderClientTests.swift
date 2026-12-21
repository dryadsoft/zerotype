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
    }

    func testGroqRawModeSkipsCleanupAndIncludesResponseFormat() async throws {
        let session = makeStubSession()
        let service = CloudDictationService(session: session)
        let settings = AppSettings(provider: .groq, enableAICleanup: false)

        StubURLProtocol.setHandler { request in
            XCTAssertEqual(request.url?.absoluteString, "https://api.groq.com/openai/v1/audio/transcriptions")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer groq-key")
            let bodyText = String(decoding: TestHTTPHelpers.readBody(from: request), as: UTF8.self)
            XCTAssertTrue(bodyText.contains("whisper-large-v3-turbo"))
            XCTAssertTrue(bodyText.contains("name=\"response_format\"\r\n\r\njson"))
            return (TestHTTPHelpers.makeResponse(url: request.url!), Data(#"{"text":"raw groq text"}"#.utf8))
        }

        let result = try await service.processAudio(wavData: Data("WAV".utf8), settings: settings, apiKey: "groq-key", onStage: { _ in })
        XCTAssertEqual(result.provider, .groq)
        XCTAssertEqual(result.polishedText, "raw groq text")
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
                XCTAssertEqual(json?["model"] as? String, "llama-3.3-70b-versatile")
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
        XCTAssertTrue(decoded.autoPaste)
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
