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

        XCTAssertTrue(prompt.contains("Remove filler words"))
        XCTAssertTrue(prompt.contains("self-corrections"))
        XCTAssertTrue(prompt.contains("Primary language: Korean"))
        XCTAssertTrue(prompt.contains("ZeroType, Supabase"))
        XCTAssertTrue(prompt.contains("간결한 존댓말로 작성해줘."))
    }

    func testBuildGeminiAudioPromptDiffersBetweenCleanupAndRaw() {
        let cleanup = CleanupPromptBuilder.buildGeminiAudioPrompt(
            enableCleanup: true,
            languageHint: .auto,
            personalDictionary: "ZeroType",
            customInstructions: "불릿으로 정리"
        )
        XCTAssertTrue(cleanup.systemPrompt.contains("removing filler words"))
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
}
