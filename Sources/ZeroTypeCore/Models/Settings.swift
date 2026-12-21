import Foundation

public enum AIProvider: String, CaseIterable, Codable, Sendable, Identifiable {
    case gemini
    case openai
    case groq

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .gemini: return "Gemini"
        case .openai: return "OpenAI"
        case .groq: return "Groq"
        }
    }

    public var tagline: String {
        switch self {
        case .gemini: return "단일 호출로 음성 인식과 AI 다듬기를 한 번에 처리합니다 (한영 혼용 우수)."
        case .openai: return "gpt-4o-mini-transcribe로 받아쓰고 gpt-4o-mini로 자연스럽게 다듬습니다."
        case .groq: return "whisper-large-v3-turbo와 Llama 3.3 기반의 초고속 처리 파이프라인입니다."
        }
    }

    public var envVarName: String {
        switch self {
        case .gemini: return "GEMINI_API_KEY"
        case .openai: return "OPENAI_API_KEY"
        case .groq: return "GROQ_API_KEY"
        }
    }

    public var apiKeyURLString: String {
        switch self {
        case .gemini: return "https://aistudio.google.com/apikey"
        case .openai: return "https://platform.openai.com/api-keys"
        case .groq: return "https://console.groq.com/keys"
        }
    }

    public var defaultSTTModel: String {
        switch self {
        case .gemini: return "gemini-2.5-flash"
        case .openai: return "gpt-4o-mini-transcribe"
        case .groq: return "whisper-large-v3-turbo"
        }
    }

    public var defaultCleanupModel: String {
        switch self {
        case .gemini: return "gemini-2.5-flash"
        case .openai: return "gpt-4o-mini"
        case .groq: return "llama-3.3-70b-versatile"
        }
    }
}

public enum HotkeyOption: String, CaseIterable, Codable, Sendable, Identifiable {
    case rightOption
    case rightCommand
    case fn
    case optionSpace
    case controlSpace

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .rightOption: return "오른쪽 Option (⌥)"
        case .rightCommand: return "오른쪽 Command (⌘)"
        case .fn: return "Fn / 지구본 (🌐)"
        case .optionSpace: return "Option + Space (⌥Space)"
        case .controlSpace: return "Control + Space (⌃Space)"
        }
    }

    public var shortBadge: String {
        switch self {
        case .rightOption: return "R⌥"
        case .rightCommand: return "R⌘"
        case .fn: return "Fn"
        case .optionSpace: return "⌥Space"
        case .controlSpace: return "⌃Space"
        }
    }

    public var isModifierOnly: Bool {
        switch self {
        case .rightOption, .rightCommand, .fn: return true
        case .optionSpace, .controlSpace: return false
        }
    }

    public var keyCode: UInt16 {
        switch self {
        case .rightOption: return 61
        case .rightCommand: return 54
        case .fn: return 63
        case .optionSpace, .controlSpace: return 49
        }
    }
}

public enum TriggerMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case hold
    case toggle

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .hold: return "누르고 말하기 (Hold)"
        case .toggle: return "눌러서 시작/종료 (Toggle)"
        }
    }

    public var shortDescription: String {
        switch self {
        case .hold: return "단축키를 누르는 동안 녹음하고 손을 떼면 입력합니다."
        case .toggle: return "한 번 누르면 녹음 시작, 다시 누르면 종료하고 입력합니다."
        }
    }
}

public enum LanguageHint: String, CaseIterable, Codable, Sendable, Identifiable {
    case auto
    case korean
    case english
    case japanese

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .auto: return "자동 감지 (한/영 혼용)"
        case .korean: return "한국어"
        case .english: return "English"
        case .japanese: return "日本語"
        }
    }

    public var isoCode: String? {
        switch self {
        case .auto: return nil
        case .korean: return "ko"
        case .english: return "en"
        case .japanese: return "ja"
        }
    }
}

public struct AppSettings: Codable, Sendable, Equatable {
    public var provider: AIProvider
    public var hotkey: HotkeyOption
    public var triggerMode: TriggerMode
    public var languageHint: LanguageHint
    public var enableAICleanup: Bool
    public var enableSpeakToEdit: Bool
    public var enableProviderFailover: Bool
    public var fallbackProviders: [AIProvider]
    public var autoPaste: Bool
    public var restoreClipboard: Bool
    public var soundFeedback: Bool
    public var geminiModel: String
    public var openAISTTModel: String
    public var openAICleanupModel: String
    public var groqSTTModel: String
    public var groqCleanupModel: String
    public var personalDictionary: String
    public var customInstructions: String

    public init(
        provider: AIProvider = .gemini,
        hotkey: HotkeyOption = .rightOption,
        triggerMode: TriggerMode = .hold,
        languageHint: LanguageHint = .auto,
        enableAICleanup: Bool = true,
        enableSpeakToEdit: Bool = true,
        enableProviderFailover: Bool = true,
        fallbackProviders: [AIProvider] = [.groq, .openai],
        autoPaste: Bool = true,
        restoreClipboard: Bool = true,
        soundFeedback: Bool = true,
        geminiModel: String = AIProvider.gemini.defaultSTTModel,
        openAISTTModel: String = AIProvider.openai.defaultSTTModel,
        openAICleanupModel: String = AIProvider.openai.defaultCleanupModel,
        groqSTTModel: String = AIProvider.groq.defaultSTTModel,
        groqCleanupModel: String = AIProvider.groq.defaultCleanupModel,
        personalDictionary: String = "",
        customInstructions: String = ""
    ) {
        self.provider = provider
        self.hotkey = hotkey
        self.triggerMode = triggerMode
        self.languageHint = languageHint
        self.enableAICleanup = enableAICleanup
        self.enableSpeakToEdit = enableSpeakToEdit
        self.enableProviderFailover = enableProviderFailover
        self.fallbackProviders = fallbackProviders
        self.autoPaste = autoPaste
        self.restoreClipboard = restoreClipboard
        self.soundFeedback = soundFeedback
        self.geminiModel = geminiModel
        self.openAISTTModel = openAISTTModel
        self.openAICleanupModel = openAICleanupModel
        self.groqSTTModel = groqSTTModel
        self.groqCleanupModel = groqCleanupModel
        self.personalDictionary = personalDictionary
        self.customInstructions = customInstructions
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = AppSettings()
        self.provider = try container.decodeIfPresent(AIProvider.self, forKey: .provider) ?? defaults.provider
        self.hotkey = try container.decodeIfPresent(HotkeyOption.self, forKey: .hotkey) ?? defaults.hotkey
        self.triggerMode = try container.decodeIfPresent(TriggerMode.self, forKey: .triggerMode) ?? defaults.triggerMode
        self.languageHint = try container.decodeIfPresent(LanguageHint.self, forKey: .languageHint) ?? defaults.languageHint
        self.enableAICleanup = try container.decodeIfPresent(Bool.self, forKey: .enableAICleanup) ?? defaults.enableAICleanup
        self.enableSpeakToEdit = try container.decodeIfPresent(Bool.self, forKey: .enableSpeakToEdit) ?? defaults.enableSpeakToEdit
        self.enableProviderFailover = try container.decodeIfPresent(Bool.self, forKey: .enableProviderFailover) ?? defaults.enableProviderFailover
        self.fallbackProviders = try container.decodeIfPresent([AIProvider].self, forKey: .fallbackProviders) ?? defaults.fallbackProviders
        self.autoPaste = try container.decodeIfPresent(Bool.self, forKey: .autoPaste) ?? defaults.autoPaste
        self.restoreClipboard = try container.decodeIfPresent(Bool.self, forKey: .restoreClipboard) ?? defaults.restoreClipboard
        self.soundFeedback = try container.decodeIfPresent(Bool.self, forKey: .soundFeedback) ?? defaults.soundFeedback
        self.geminiModel = try container.decodeIfPresent(String.self, forKey: .geminiModel) ?? defaults.geminiModel
        self.openAISTTModel = try container.decodeIfPresent(String.self, forKey: .openAISTTModel) ?? defaults.openAISTTModel
        self.openAICleanupModel = try container.decodeIfPresent(String.self, forKey: .openAICleanupModel) ?? defaults.openAICleanupModel
        self.groqSTTModel = try container.decodeIfPresent(String.self, forKey: .groqSTTModel) ?? defaults.groqSTTModel
        self.groqCleanupModel = try container.decodeIfPresent(String.self, forKey: .groqCleanupModel) ?? defaults.groqCleanupModel
        self.personalDictionary = try container.decodeIfPresent(String.self, forKey: .personalDictionary) ?? defaults.personalDictionary
        self.customInstructions = try container.decodeIfPresent(String.self, forKey: .customInstructions) ?? defaults.customInstructions
    }

    public func resolvedFallbackOrder() -> [AIProvider] {
        var result: [AIProvider] = []
        for candidate in fallbackProviders + AIProvider.allCases {
            guard candidate != provider, !result.contains(candidate) else { continue }
            result.append(candidate)
        }
        return result
    }

    public func candidateProviders(hasKey: (AIProvider) -> Bool) -> [AIProvider] {
        guard enableProviderFailover else {
            return [provider]
        }
        return ([provider] + resolvedFallbackOrder()).filter(hasKey)
    }

    public mutating func swapFallbackOrder() {
        fallbackProviders = Array(resolvedFallbackOrder().reversed())
    }

    public mutating func resetModelsToDefaults(for provider: AIProvider) {
        switch provider {
        case .gemini:
            geminiModel = AIProvider.gemini.defaultSTTModel
        case .openai:
            openAISTTModel = AIProvider.openai.defaultSTTModel
            openAICleanupModel = AIProvider.openai.defaultCleanupModel
        case .groq:
            groqSTTModel = AIProvider.groq.defaultSTTModel
            groqCleanupModel = AIProvider.groq.defaultCleanupModel
        }
    }

    public func effectiveGeminiModel() -> String {
        let trimmed = geminiModel.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? AIProvider.gemini.defaultSTTModel : trimmed
    }

    public func effectiveOpenAISTTModel() -> String {
        let trimmed = openAISTTModel.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? AIProvider.openai.defaultSTTModel : trimmed
    }

    public func effectiveOpenAICleanupModel() -> String {
        let trimmed = openAICleanupModel.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? AIProvider.openai.defaultCleanupModel : trimmed
    }

    public func effectiveGroqSTTModel() -> String {
        let trimmed = groqSTTModel.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? AIProvider.groq.defaultSTTModel : trimmed
    }

    public func effectiveGroqCleanupModel() -> String {
        let trimmed = groqCleanupModel.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? AIProvider.groq.defaultCleanupModel : trimmed
    }
}

public final class SettingsStore: @unchecked Sendable {
    private static let storageKey = "com.zerotype.settings.v1"
    private let defaults: UserDefaults
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func load() -> AppSettings {
        guard let data = defaults.data(forKey: Self.storageKey),
              let decoded = try? decoder.decode(AppSettings.self, from: data) else {
            return AppSettings()
        }
        return decoded
    }

    public func save(_ settings: AppSettings) {
        guard let data = try? encoder.encode(settings) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }
}
