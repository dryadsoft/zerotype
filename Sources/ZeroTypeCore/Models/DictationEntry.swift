import Foundation

public struct DictationEntry: Codable, Sendable, Identifiable, Equatable {
    public let id: UUID
    public let createdAt: Date
    public let rawTranscript: String?
    public let polishedText: String
    public let provider: AIProvider
    public let durationSeconds: TimeInterval
    public let mode: DictationMode
    public let sourceText: String?

    public init(
        id: UUID = UUID(),
        createdAt: Date = Date(),
        rawTranscript: String? = nil,
        polishedText: String,
        provider: AIProvider,
        durationSeconds: TimeInterval,
        mode: DictationMode = .dictation,
        sourceText: String? = nil
    ) {
        self.id = id
        self.createdAt = createdAt
        self.rawTranscript = rawTranscript
        self.polishedText = polishedText
        self.provider = provider
        self.durationSeconds = durationSeconds
        self.mode = mode
        self.sourceText = sourceText
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(UUID.self, forKey: .id)
        self.createdAt = try container.decode(Date.self, forKey: .createdAt)
        self.rawTranscript = try container.decodeIfPresent(String.self, forKey: .rawTranscript)
        self.polishedText = try container.decode(String.self, forKey: .polishedText)
        self.provider = try container.decode(AIProvider.self, forKey: .provider)
        self.durationSeconds = try container.decode(TimeInterval.self, forKey: .durationSeconds)
        self.mode = try container.decodeIfPresent(DictationMode.self, forKey: .mode) ?? .dictation
        self.sourceText = try container.decodeIfPresent(String.self, forKey: .sourceText)
    }
}
