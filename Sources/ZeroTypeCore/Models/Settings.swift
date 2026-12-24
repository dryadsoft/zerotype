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
        case .groq: return "whisper-large-v3와 초고속 LLM(gpt-oss-120b) 기반의 빠른 처리 파이프라인입니다."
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
        case .gemini: return "gemini-3.5-flash-lite"
        case .openai: return "gpt-4o-mini-transcribe"
        case .groq: return "whisper-large-v3"
        }
    }

    public var defaultCleanupModel: String {
        switch self {
        case .gemini: return "gemini-3.5-flash-lite"
        case .openai: return "gpt-4o-mini"
        case .groq: return "openai/gpt-oss-120b"
        }
    }
}

public struct KeyShortcut: Codable, Sendable, Equatable {
    public var keyCode: UInt16
    public var command: Bool
    public var option: Bool
    public var control: Bool
    public var shift: Bool
    public var isEnabled: Bool

    public init(
        keyCode: UInt16,
        command: Bool = false,
        option: Bool = false,
        control: Bool = false,
        shift: Bool = false,
        isEnabled: Bool = true
    ) {
        self.keyCode = keyCode
        self.command = command
        self.option = option
        self.control = control
        self.shift = shift
        self.isEnabled = isEnabled
    }

    public static let defaultCycleProvider = KeyShortcut(
        keyCode: 0, // A
        command: false,
        option: true,
        control: true,
        shift: false,
        isEnabled: true
    )

    public static let defaultCycleStyle = KeyShortcut(
        keyCode: 1, // S
        command: false,
        option: true,
        control: true,
        shift: false,
        isEnabled: true
    )

    public var hasModifier: Bool {
        command || option || control || shift
    }

    public var keyComboString: String {
        var result = ""
        if control { result += "⌃" }
        if option { result += "⌥" }
        if shift { result += "⇧" }
        if command { result += "⌘" }
        result += Self.keyLabel(for: keyCode)
        return result
    }

    public var displayString: String {
        isEnabled ? keyComboString : "꺼짐"
    }

    public func matchesKeyCombo(_ other: KeyShortcut) -> Bool {
        keyCode == other.keyCode
            && command == other.command
            && option == other.option
            && control == other.control
            && shift == other.shift
    }

    public static func keyLabel(for keyCode: UInt16) -> String {
        switch keyCode {
        case 0: return "A"
        case 1: return "S"
        case 2: return "D"
        case 3: return "F"
        case 4: return "H"
        case 5: return "G"
        case 6: return "Z"
        case 7: return "X"
        case 8: return "C"
        case 9: return "V"
        case 11: return "B"
        case 12: return "Q"
        case 13: return "W"
        case 14: return "E"
        case 15: return "R"
        case 16: return "Y"
        case 17: return "T"
        case 18: return "1"
        case 19: return "2"
        case 20: return "3"
        case 21: return "4"
        case 22: return "6"
        case 23: return "5"
        case 24: return "="
        case 25: return "9"
        case 26: return "7"
        case 27: return "-"
        case 28: return "8"
        case 29: return "0"
        case 30: return "]"
        case 31: return "O"
        case 32: return "U"
        case 33: return "["
        case 34: return "I"
        case 35: return "P"
        case 36: return "↩"
        case 37: return "L"
        case 38: return "J"
        case 39: return "'"
        case 40: return "K"
        case 41: return ";"
        case 42: return "\\"
        case 43: return ","
        case 44: return "/"
        case 45: return "N"
        case 46: return "M"
        case 47: return "."
        case 48: return "⇥"
        case 49: return "Space"
        case 50: return "`"
        case 51: return "⌫"
        case 53: return "Esc"
        case 96: return "F5"
        case 97: return "F6"
        case 98: return "F7"
        case 99: return "F3"
        case 100: return "F8"
        case 101: return "F9"
        case 103: return "F11"
        case 109: return "F10"
        case 111: return "F12"
        case 117: return "⌦"
        case 118: return "F4"
        case 120: return "F2"
        case 122: return "F1"
        case 123: return "←"
        case 124: return "→"
        case 125: return "↓"
        case 126: return "↑"
        default: return "Key(\(keyCode))"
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

public enum CleanupStyle: String, CaseIterable, Codable, Sendable, Identifiable {
    case polish
    case summarize
    case aiPrompt
    case formal
    case minimal
    case raw

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .polish: return "깔끔 정제 (Typeless)"
        case .summarize: return "핵심 요약"
        case .aiPrompt: return "AI 프롬프트"
        case .formal: return "정중 / 비즈니스"
        case .minimal: return "최소 교정 (Handy)"
        case .raw: return "원문 그대로"
        }
    }

    public var shortName: String {
        switch self {
        case .polish: return "정제"
        case .summarize: return "요약"
        case .aiPrompt: return "프롬프트"
        case .formal: return "정중"
        case .minimal: return "최소"
        case .raw: return "원문"
        }
    }

    public var iconName: String {
        switch self {
        case .polish: return "sparkles"
        case .summarize: return "text.alignleft"
        case .aiPrompt: return "terminal"
        case .formal: return "envelope"
        case .minimal: return "wand.and.stars.inverse"
        case .raw: return "waveform"
        }
    }

    public var description: String {
        switch self {
        case .polish: return "추임새 완전 제거·말 정정 반영·구어체를 자연스럽고 간결한 문장으로 정제하고 목록을 자동 정리합니다."
        case .summarize: return "길거나 장황하게 말한 내용을 반복 없이 핵심 요점·불릿으로 압축 요약합니다."
        case .aiPrompt: return "코딩/AI 에이전트 지시용으로 목표·요구사항·제약조건을 명확한 구조로 정리합니다."
        case .formal: return "슬랙·이메일·보고서에 바로 쓸 수 있는 정중하고 명확한 비즈니스 문체로 정제합니다."
        case .minimal: return "Handy 스타일: 원문 표현은 그대로 유지하고 추임새·말 정정·구두점·음성 서식 명령(줄바꿈/새 문단)만 교정합니다."
        case .raw: return "AI 후처리 없이 음성 인식(STT) 결과를 그대로 입력합니다."
        }
    }

    public var processingLabel: String {
        switch self {
        case .polish: return "AI 다듬는 중..."
        case .summarize: return "AI 요약 중..."
        case .aiPrompt: return "AI 프롬프트 정리 중..."
        case .formal: return "비즈니스 문체로 다듬는 중..."
        case .minimal: return "최소 교정 중..."
        case .raw: return "음성 인식 중..."
        }
    }
}

public struct AppSettings: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 2

    public var settingsSchemaVersion: Int
    public var provider: AIProvider
    public var hotkey: HotkeyOption
    public var triggerMode: TriggerMode
    public var cycleProviderShortcut: KeyShortcut
    public var cycleStyleShortcut: KeyShortcut
    public var languageHint: LanguageHint
    public var enableAICleanup: Bool
    public var cleanupStyle: CleanupStyle
    public var enableSpeakToEdit: Bool
    public var enableProviderFailover: Bool
    public var fallbackProviders: [AIProvider]
    public var selectedInputDeviceUID: String?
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
        settingsSchemaVersion: Int = AppSettings.currentSchemaVersion,
        provider: AIProvider = .gemini,
        hotkey: HotkeyOption = .rightOption,
        triggerMode: TriggerMode = .hold,
        cycleProviderShortcut: KeyShortcut = .defaultCycleProvider,
        cycleStyleShortcut: KeyShortcut = .defaultCycleStyle,
        languageHint: LanguageHint = .auto,
        enableAICleanup: Bool = true,
        cleanupStyle: CleanupStyle = .polish,
        enableSpeakToEdit: Bool = true,
        enableProviderFailover: Bool = true,
        fallbackProviders: [AIProvider] = [.groq, .openai],
        selectedInputDeviceUID: String? = nil,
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
        self.settingsSchemaVersion = settingsSchemaVersion
        self.provider = provider
        self.hotkey = hotkey
        self.triggerMode = triggerMode
        self.cycleProviderShortcut = cycleProviderShortcut
        self.cycleStyleShortcut = cycleStyleShortcut
        self.languageHint = languageHint
        self.enableAICleanup = enableAICleanup
        self.cleanupStyle = cleanupStyle
        self.enableSpeakToEdit = enableSpeakToEdit
        self.enableProviderFailover = enableProviderFailover
        self.fallbackProviders = fallbackProviders
        self.selectedInputDeviceUID = selectedInputDeviceUID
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
        let decodedSchemaVersion = try container.decodeIfPresent(Int.self, forKey: .settingsSchemaVersion) ?? 1
        self.settingsSchemaVersion = AppSettings.currentSchemaVersion
        self.provider = try container.decodeIfPresent(AIProvider.self, forKey: .provider) ?? defaults.provider
        self.hotkey = try container.decodeIfPresent(HotkeyOption.self, forKey: .hotkey) ?? defaults.hotkey
        self.triggerMode = try container.decodeIfPresent(TriggerMode.self, forKey: .triggerMode) ?? defaults.triggerMode
        self.cycleProviderShortcut = try container.decodeIfPresent(KeyShortcut.self, forKey: .cycleProviderShortcut) ?? defaults.cycleProviderShortcut
        self.cycleStyleShortcut = try container.decodeIfPresent(KeyShortcut.self, forKey: .cycleStyleShortcut) ?? defaults.cycleStyleShortcut
        self.languageHint = try container.decodeIfPresent(LanguageHint.self, forKey: .languageHint) ?? defaults.languageHint
        let decodedEnableCleanup = try container.decodeIfPresent(Bool.self, forKey: .enableAICleanup) ?? defaults.enableAICleanup
        self.enableAICleanup = decodedEnableCleanup
        if let decodedStyle = try container.decodeIfPresent(CleanupStyle.self, forKey: .cleanupStyle) {
            self.cleanupStyle = decodedStyle
        } else {
            self.cleanupStyle = decodedEnableCleanup ? .polish : .raw
        }
        self.enableSpeakToEdit = try container.decodeIfPresent(Bool.self, forKey: .enableSpeakToEdit) ?? defaults.enableSpeakToEdit
        self.enableProviderFailover = try container.decodeIfPresent(Bool.self, forKey: .enableProviderFailover) ?? defaults.enableProviderFailover
        self.fallbackProviders = try container.decodeIfPresent([AIProvider].self, forKey: .fallbackProviders) ?? defaults.fallbackProviders
        self.selectedInputDeviceUID = try container.decodeIfPresent(String.self, forKey: .selectedInputDeviceUID)
        self.autoPaste = try container.decodeIfPresent(Bool.self, forKey: .autoPaste) ?? defaults.autoPaste
        self.restoreClipboard = try container.decodeIfPresent(Bool.self, forKey: .restoreClipboard) ?? defaults.restoreClipboard
        self.soundFeedback = try container.decodeIfPresent(Bool.self, forKey: .soundFeedback) ?? defaults.soundFeedback
        self.geminiModel = try container.decodeIfPresent(String.self, forKey: .geminiModel) ?? defaults.geminiModel
        self.openAISTTModel = try container.decodeIfPresent(String.self, forKey: .openAISTTModel) ?? defaults.openAISTTModel
        self.openAICleanupModel = try container.decodeIfPresent(String.self, forKey: .openAICleanupModel) ?? defaults.openAICleanupModel
        let decodedGroqSTT = try container.decodeIfPresent(String.self, forKey: .groqSTTModel) ?? defaults.groqSTTModel
        // One-time migration from v1 turbo default to higher-accuracy whisper-large-v3
        if decodedSchemaVersion < 2 && decodedGroqSTT == "whisper-large-v3-turbo" {
            self.groqSTTModel = AIProvider.groq.defaultSTTModel
        } else {
            self.groqSTTModel = decodedGroqSTT
        }
        let decodedGroqCleanup = try container.decodeIfPresent(String.self, forKey: .groqCleanupModel) ?? defaults.groqCleanupModel
        // Auto-migrate Groq's retired default chat model (Aug 2026)
        self.groqCleanupModel = decodedGroqCleanup == "llama-3.3-70b-versatile"
            ? AIProvider.groq.defaultCleanupModel
            : decodedGroqCleanup
        self.personalDictionary = try container.decodeIfPresent(String.self, forKey: .personalDictionary) ?? defaults.personalDictionary
        self.customInstructions = try container.decodeIfPresent(String.self, forKey: .customInstructions) ?? defaults.customInstructions
    }

    public var isCleanupActive: Bool {
        enableAICleanup && cleanupStyle != .raw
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

    @discardableResult
    public mutating func cycleToNextProvider(availableProviders: [AIProvider]) -> AIProvider {
        let pool = availableProviders.isEmpty ? AIProvider.allCases : availableProviders
        let next: AIProvider
        if let index = pool.firstIndex(of: provider) {
            next = pool[(index + 1) % pool.count]
        } else {
            next = pool[0]
        }
        provider = next
        return next
    }

    @discardableResult
    public mutating func cycleToNextCleanupStyle() -> CleanupStyle {
        let all = CleanupStyle.allCases
        let next: CleanupStyle
        if let index = all.firstIndex(of: cleanupStyle) {
            next = all[(index + 1) % all.count]
        } else {
            next = .polish
        }
        cleanupStyle = next
        enableAICleanup = (next != .raw)
        return next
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
