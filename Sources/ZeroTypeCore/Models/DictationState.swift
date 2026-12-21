import Foundation

public enum DictationMode: String, Codable, Sendable, Equatable {
    case dictation
    case edit
}

public enum DictationPhase: Sendable, Equatable {
    case idle
    case recording
    case transcribing
    case cleaning
    case editing
    case switchingProvider(from: AIProvider, to: AIProvider)
    case success(String)
    case error(String)

    public var isProcessing: Bool {
        switch self {
        case .transcribing, .cleaning, .editing, .switchingProvider: return true
        default: return false
        }
    }

    public var statusLabel: String {
        switch self {
        case .idle: return "대기 중"
        case .recording: return "듣고 있어요..."
        case .transcribing: return "음성 인식 중..."
        case .cleaning: return "AI 다듬는 중..."
        case .editing: return "AI 편집 중..."
        case .switchingProvider(let from, let to): return "\(from.displayName) → \(to.displayName) 전환 중..."
        case .success: return "입력 완료"
        case .error: return "오류"
        }
    }
}

public struct DictationResult: Sendable, Equatable {
    public let rawTranscript: String?
    public let polishedText: String
    public let provider: AIProvider
    public let modelName: String?

    public init(
        rawTranscript: String?,
        polishedText: String,
        provider: AIProvider,
        modelName: String? = nil
    ) {
        self.rawTranscript = rawTranscript
        self.polishedText = polishedText
        self.provider = provider
        self.modelName = modelName
    }
}

public enum DictationError: LocalizedError, Sendable, Equatable {
    case missingAPIKey(AIProvider)
    case recordingTooShort
    case emptySpeech
    case httpError(statusCode: Int, message: String)
    case invalidResponse(String)
    case networkError(String)
    case allProvidersFailed(String)

    public var isFailoverEligible: Bool {
        switch self {
        case .missingAPIKey, .networkError, .invalidResponse:
            return true
        case .httpError(let statusCode, _):
            return statusCode == 401 || statusCode == 403 || statusCode == 404 || statusCode == 408 || statusCode == 429 || (500...599).contains(statusCode)
        case .recordingTooShort, .emptySpeech, .allProvidersFailed:
            return false
        }
    }

    public var errorDescription: String? {
        switch self {
        case .missingAPIKey(let provider):
            return "\(provider.displayName) API 키가 설정되지 않았습니다."
        case .recordingTooShort:
            return "녹음이 너무 짧습니다."
        case .emptySpeech:
            return "인식된 음성이 없습니다."
        case .httpError(let statusCode, let message):
            let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                return "API 오류 (HTTP \(statusCode))"
            }
            return "API 오류 (\(statusCode)): \(trimmed)"
        case .invalidResponse(let detail):
            return "응답을 해석할 수 없습니다: \(detail)"
        case .networkError(let detail):
            return "네트워크 오류: \(detail)"
        case .allProvidersFailed(let detail):
            return "모든 AI 제공자 요청 실패: \(detail)"
        }
    }
}
