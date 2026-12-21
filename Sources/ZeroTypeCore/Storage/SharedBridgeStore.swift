import Foundation

public enum BridgeStatus: String, Codable, Sendable, Equatable {
    case idle
    case recording
    case transcribing
    case cleaning
    case editing
    case switchingProvider
    case ready
    case error

    public var isProcessing: Bool {
        switch self {
        case .transcribing, .cleaning, .editing, .switchingProvider:
            return true
        default:
            return false
        }
    }

    public var statusLabel: String {
        switch self {
        case .idle: return "대기 중"
        case .recording: return "듣고 있어요..."
        case .transcribing: return "음성 인식 중..."
        case .cleaning: return "AI 다듬는 중..."
        case .editing: return "AI 편집 중..."
        case .switchingProvider: return "제공자 전환 중..."
        case .ready: return "입력 준비됨"
        case .error: return "오류"
        }
    }
}

public struct BridgePayload: Codable, Sendable, Equatable {
    public var requestID: UUID?
    public var consumedRequestID: UUID?
    public var status: BridgeStatus
    public var statusMessage: String?
    public var resultText: String?
    public var resultProvider: AIProvider?
    public var mode: DictationMode
    public var selectedText: String?
    public var updatedAt: Date

    public init(
        requestID: UUID? = nil,
        consumedRequestID: UUID? = nil,
        status: BridgeStatus = .idle,
        statusMessage: String? = nil,
        resultText: String? = nil,
        resultProvider: AIProvider? = nil,
        mode: DictationMode = .dictation,
        selectedText: String? = nil,
        updatedAt: Date = Date()
    ) {
        self.requestID = requestID
        self.consumedRequestID = consumedRequestID
        self.status = status
        self.statusMessage = statusMessage
        self.resultText = resultText
        self.resultProvider = resultProvider
        self.mode = mode
        self.selectedText = selectedText
        self.updatedAt = updatedAt
    }
}

public final class SharedBridgeStore: @unchecked Sendable {
    private let fileURL: URL
    private let lock = NSLock()
    private let fileManager: FileManager
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(
        fileURL: URL? = nil,
        fileManager: FileManager = .default
    ) {
        self.fileManager = fileManager
        self.encoder = JSONEncoder()
        self.encoder.dateEncodingStrategy = .iso8601
        self.encoder.outputFormatting = [.prettyPrinted]
        self.decoder = JSONDecoder()
        self.decoder.dateDecodingStrategy = .iso8601

        if let fileURL {
            self.fileURL = fileURL
        } else {
            self.fileURL = SharedStorageLocations.fallbackDirectory(fileManager: fileManager)
                .appendingPathComponent("bridge.json", isDirectory: false)
        }
    }

    public func load() -> BridgePayload {
        lock.lock()
        defer { lock.unlock() }
        return readUnlocked()
    }

    @discardableResult
    public func beginKeyboardRequest(
        requestID: UUID = UUID(),
        mode: DictationMode,
        selectedText: String?
    ) -> BridgePayload {
        lock.lock()
        defer { lock.unlock() }
        let existing = readUnlocked()
        let payload = BridgePayload(
            requestID: requestID,
            consumedRequestID: existing.consumedRequestID,
            status: .recording,
            statusMessage: nil,
            resultText: nil,
            resultProvider: nil,
            mode: mode,
            selectedText: selectedText,
            updatedAt: Date()
        )
        writeUnlocked(payload)
        return payload
    }

    public func updateStatus(_ status: BridgeStatus, message: String? = nil) {
        lock.lock()
        defer { lock.unlock() }
        var payload = readUnlocked()
        payload.status = status
        payload.statusMessage = message
        payload.updatedAt = Date()
        writeUnlocked(payload)
    }

    public func completeRequest(
        requestID: UUID?,
        text: String,
        provider: AIProvider,
        mode: DictationMode
    ) {
        lock.lock()
        defer { lock.unlock() }
        var payload = readUnlocked()
        let resolvedID = requestID ?? payload.requestID ?? UUID()
        payload.requestID = resolvedID
        payload.status = .ready
        payload.statusMessage = nil
        payload.resultText = text
        payload.resultProvider = provider
        payload.mode = mode
        payload.updatedAt = Date()
        writeUnlocked(payload)
    }

    public func failRequest(requestID: UUID?, message: String) {
        lock.lock()
        defer { lock.unlock() }
        var payload = readUnlocked()
        if let requestID {
            payload.requestID = requestID
        }
        payload.status = .error
        payload.statusMessage = message
        payload.resultText = nil
        payload.updatedAt = Date()
        writeUnlocked(payload)
    }

    public func consumeReadyResult() -> BridgePayload? {
        lock.lock()
        defer { lock.unlock() }
        var payload = readUnlocked()
        guard payload.status == .ready,
              let text = payload.resultText,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }

        if let requestID = payload.requestID, requestID == payload.consumedRequestID {
            return nil
        }

        let consumed = payload
        payload.consumedRequestID = payload.requestID ?? UUID()
        payload.status = .idle
        payload.statusMessage = nil
        payload.selectedText = nil
        payload.updatedAt = Date()
        writeUnlocked(payload)
        return consumed
    }

    public func reset() {
        lock.lock()
        defer { lock.unlock() }
        let existing = readUnlocked()
        let payload = BridgePayload(
            requestID: nil,
            consumedRequestID: existing.consumedRequestID,
            status: .idle,
            statusMessage: nil,
            resultText: nil,
            resultProvider: nil,
            mode: .dictation,
            selectedText: nil,
            updatedAt: Date()
        )
        writeUnlocked(payload)
    }

    private func readUnlocked() -> BridgePayload {
        guard let data = try? Data(contentsOf: fileURL),
              let payload = try? decoder.decode(BridgePayload.self, from: data) else {
            return BridgePayload()
        }
        return payload
    }

    private func writeUnlocked(_ payload: BridgePayload) {
        let directory = fileURL.deletingLastPathComponent()
        if !fileManager.fileExists(atPath: directory.path) {
            try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        guard let data = try? encoder.encode(payload) else { return }
        try? data.write(to: fileURL, options: [.atomic])
    }
}

public struct SharedStorageLocations: Sendable {
    public let baseDirectory: URL
    public let secretsURL: URL
    public let historyURL: URL
    public let bridgeURL: URL
    public let appGroupID: String?

    public init(appGroupID: String?, fileManager: FileManager = .default) {
        let trimmedGroup = appGroupID?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let trimmedGroup, !trimmedGroup.isEmpty,
           let groupURL = fileManager.containerURL(forSecurityApplicationGroupIdentifier: trimmedGroup) {
            self.baseDirectory = groupURL.appendingPathComponent("ZeroType", isDirectory: true)
            self.appGroupID = trimmedGroup
        } else {
            self.baseDirectory = Self.fallbackDirectory(fileManager: fileManager)
            self.appGroupID = nil
        }
        self.secretsURL = baseDirectory.appendingPathComponent("secrets.json", isDirectory: false)
        self.historyURL = baseDirectory.appendingPathComponent("history.json", isDirectory: false)
        self.bridgeURL = baseDirectory.appendingPathComponent("bridge.json", isDirectory: false)
    }

    public func makeUserDefaults() -> UserDefaults {
        if let appGroupID, let suite = UserDefaults(suiteName: appGroupID) {
            return suite
        }
        return .standard
    }

    public static func fallbackDirectory(fileManager: FileManager = .default) -> URL {
        let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport.appendingPathComponent("ZeroType", isDirectory: true)
    }
}
