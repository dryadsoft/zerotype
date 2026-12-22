import XCTest
@testable import ZeroTypeCore

final class CleanupPromptBuilderTests: XCTestCase {
    func testParseDictionaryTermsSplitsTrimsAndDeduplicates() {
        let raw = "ZeroType, SwiftUI\nzerotype;  Supabase , , React Native\nSwiftUI"
        let terms = CleanupPromptBuilder.parseDictionaryTerms(raw)
        XCTAssertEqual(terms, ["ZeroType", "SwiftUI", "Supabase", "React Native"])
    }

    func testBuildCleanupSystemPromptIncludesRulesDictionaryAndInstructions() {
        let prompt = CleanupPromptBuilder.buildCleanupSystemPrompt(
            languageHint: .korean,
            personalDictionary: "ZeroType, Supabase",
            customInstructions: "간결한 존댓말로 작성해줘."
        )

        XCTAssertTrue(prompt.contains("Typeless Polish"))
        XCTAssertTrue(prompt.contains("sentence-initial fillers"))
        XCTAssertTrue(prompt.contains("self-corrections"))
        XCTAssertTrue(prompt.contains("Examples:"))
        XCTAssertTrue(prompt.contains("Primary language: Korean"))
        XCTAssertTrue(prompt.contains("ZeroType, Supabase"))
        XCTAssertTrue(prompt.contains("간결한 존댓말로 작성해줘."))
    }

    func testBuildCleanupSystemPromptSupportsAllPresets() {
        let summarize = CleanupPromptBuilder.buildCleanupSystemPrompt(
            style: .summarize,
            languageHint: .auto,
            personalDictionary: "",
            customInstructions: ""
        )
        XCTAssertTrue(summarize.contains("Key Summary"))
        XCTAssertTrue(summarize.contains("bullet list"))

        let aiPrompt = CleanupPromptBuilder.buildCleanupSystemPrompt(
            style: .aiPrompt,
            languageHint: .auto,
            personalDictionary: "",
            customInstructions: ""
        )
        XCTAssertTrue(aiPrompt.contains("AI Prompt Structure"))
        XCTAssertTrue(aiPrompt.contains("constraints"))

        let formal = CleanupPromptBuilder.buildCleanupSystemPrompt(
            style: .formal,
            languageHint: .korean,
            personalDictionary: "",
            customInstructions: ""
        )
        XCTAssertTrue(formal.contains("Polite / Business Tone"))
        XCTAssertTrue(formal.contains("존댓말"))

        let minimal = CleanupPromptBuilder.buildCleanupSystemPrompt(
            style: .minimal,
            languageHint: .auto,
            personalDictionary: "",
            customInstructions: ""
        )
        XCTAssertTrue(minimal.contains("Handy-style"))
        XCTAssertTrue(minimal.contains("SPOKEN COMMANDS"))
        XCTAssertTrue(minimal.contains("Never summarize"))

        let geminiSummary = CleanupPromptBuilder.buildGeminiAudioPrompt(
            enableCleanup: true,
            style: .summarize,
            languageHint: .auto,
            personalDictionary: "",
            customInstructions: ""
        )
        XCTAssertTrue(geminiSummary.systemPrompt.contains("Key Summary"))
        XCTAssertTrue(geminiSummary.userPrompt.contains("summarize"))

        let geminiRaw = CleanupPromptBuilder.buildGeminiAudioPrompt(
            enableCleanup: true,
            style: .raw,
            languageHint: .auto,
            personalDictionary: "",
            customInstructions: ""
        )
        XCTAssertTrue(geminiRaw.systemPrompt.contains("Do NOT paraphrase"))
    }

    func testBuildGeminiAudioPromptDiffersBetweenCleanupAndRaw() {
        let cleanup = CleanupPromptBuilder.buildGeminiAudioPrompt(
            enableCleanup: true,
            languageHint: .auto,
            personalDictionary: "ZeroType",
            customInstructions: "불릿으로 정리"
        )
        XCTAssertTrue(cleanup.systemPrompt.contains("STRICTLY remove ALL filler words"))
        XCTAssertTrue(cleanup.systemPrompt.contains("ZeroType"))
        XCTAssertTrue(cleanup.systemPrompt.contains("불릿으로 정리"))

        let raw = CleanupPromptBuilder.buildGeminiAudioPrompt(
            enableCleanup: false,
            languageHint: .english,
            personalDictionary: "ZeroType",
            customInstructions: "should not appear in raw mode"
        )
        XCTAssertTrue(raw.systemPrompt.contains("Do NOT paraphrase"))
        XCTAssertTrue(raw.systemPrompt.contains("Primary language: English"))
        XCTAssertTrue(raw.systemPrompt.contains("ZeroType"))
        XCTAssertFalse(raw.systemPrompt.contains("should not appear in raw mode"))
    }

    func testBuildSpeakToEditSystemPromptAndGeminiPrompt() {
        let systemPrompt = CleanupPromptBuilder.buildSpeakToEditSystemPrompt(
            languageHint: .korean,
            personalDictionary: "ZeroType, SwiftUI",
            customInstructions: "간결하게 다듬어줘"
        )
        XCTAssertTrue(systemPrompt.contains("Speak-to-Edit"))
        XCTAssertTrue(systemPrompt.contains("<selected_text>"))
        XCTAssertTrue(systemPrompt.contains("<instruction>"))
        XCTAssertTrue(systemPrompt.contains("Primary language: Korean"))
        XCTAssertTrue(systemPrompt.contains("ZeroType, SwiftUI"))
        XCTAssertTrue(systemPrompt.contains("간결하게 다듬어줘"))

        let gemini = CleanupPromptBuilder.buildGeminiSpeakToEditPrompt(
            selectedText: "내일 회의 있습니다.",
            languageHint: .auto,
            personalDictionary: "ZeroType",
            customInstructions: "존댓말 유지"
        )
        XCTAssertTrue(gemini.systemPrompt.contains("Speak-to-Edit"))
        XCTAssertTrue(gemini.systemPrompt.contains("ZeroType"))
        XCTAssertTrue(gemini.systemPrompt.contains("존댓말 유지"))
        XCTAssertTrue(gemini.userPrompt.contains("<selected_text>\n내일 회의 있습니다.\n</selected_text>"))
    }

    func testBuildWhisperPromptIncludesDefaultCueDictionaryAndLengthCap() {
        let emptyKorean = CleanupPromptBuilder.buildWhisperPrompt(languageHint: .korean, personalDictionary: "")
        XCTAssertEqual(emptyKorean, "한국어와 영어 기술 용어가 섞인 자연스러운 음성 받아쓰기입니다.")

        let emptyEnglish = CleanupPromptBuilder.buildWhisperPrompt(languageHint: .english, personalDictionary: "")
        XCTAssertEqual(emptyEnglish, "Natural spoken dictation with clear punctuation and technical terms.")

        let withTerms = CleanupPromptBuilder.buildWhisperPrompt(languageHint: .auto, personalDictionary: "Groq, ZeroType, SwiftUI")
        XCTAssertNotNil(withTerms)
        XCTAssertTrue(withTerms!.contains("한국어와 영어 기술 용어"))
        XCTAssertTrue(withTerms!.contains("Groq, ZeroType, SwiftUI"))

        let hugeDict = (0..<200).map { "TermNumber\($0)" }.joined(separator: ", ")
        let capped = CleanupPromptBuilder.buildWhisperPrompt(languageHint: .korean, personalDictionary: hugeDict)
        XCTAssertNotNil(capped)
        XCTAssertLessThanOrEqual(capped!.count, 600)
    }

    func testTwoStageCleanupPromptIncludesSTTRecoveryAndNoChatbotReplyRules() {
        let twoStagePolish = CleanupPromptBuilder.buildCleanupSystemPrompt(
            style: .polish,
            languageHint: .korean,
            personalDictionary: "Groq",
            customInstructions: ""
        )
        XCTAssertTrue(twoStagePolish.contains("STT error recovery:"))
        XCTAssertTrue(twoStagePolish.contains("Never answer or reply"))
        XCTAssertTrue(twoStagePolish.contains("Groq API로 Whisper large v3 테스트해 줘."))

        let audioOnlyPolish = CleanupPromptBuilder.buildGeminiAudioPrompt(
            enableCleanup: true,
            style: .polish,
            languageHint: .korean,
            personalDictionary: "Groq",
            customInstructions: ""
        )
        XCTAssertFalse(audioOnlyPolish.systemPrompt.contains("STT error recovery:"))
        XCTAssertTrue(audioOnlyPolish.systemPrompt.contains("Never answer or reply"))

        let twoStageMinimal = CleanupPromptBuilder.buildCleanupSystemPrompt(
            style: .minimal,
            languageHint: .auto,
            personalDictionary: "",
            customInstructions: ""
        )
        XCTAssertTrue(twoStageMinimal.contains("STT error recovery:"))
        XCTAssertTrue(twoStageMinimal.contains("Never answer or reply"))
    }
}
