import XCTest
@testable import ZeroTypeCore

final class HistoryStoreTests: XCTestCase {
    func testHistoryPersistsOrdersNewestFirstCapsAtMaxAndClears() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("zerotype-history-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let fileURL = tempDir.appendingPathComponent("history.json")
        let store = HistoryStore(fileURL: fileURL, maxItems: 50)

        for index in 1...55 {
            store.append(
                DictationEntry(
                    polishedText: "Item \(index)",
                    provider: .gemini,
                    durationSeconds: Double(index)
                )
            )
        }

        let reloaded = HistoryStore(fileURL: fileURL, maxItems: 50).load()
        XCTAssertEqual(reloaded.count, 50)
        XCTAssertEqual(reloaded.first?.polishedText, "Item 55")
        XCTAssertEqual(reloaded.last?.polishedText, "Item 6")

        store.clear()
        XCTAssertTrue(store.load().isEmpty)
    }

    func testFileSecretStorePermissionsAndEnvFallback() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("zerotype-secret-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let fileURL = tempDir.appendingPathComponent("secrets.json")
        let store = FileSecretStore(
            fileURL: fileURL,
            environment: ["GROQ_API_KEY": "env-groq-key"]
        )

        XCTAssertTrue(store.isUsingEnvironmentFallback(for: .groq))
        XCTAssertEqual(store.apiKey(for: .groq), "env-groq-key")

        try store.setAPIKey("saved-gemini-key", for: .gemini)
        XCTAssertEqual(store.apiKey(for: .gemini), "saved-gemini-key")
        XCTAssertFalse(store.isUsingEnvironmentFallback(for: .gemini))

        let attrs = try FileManager.default.attributesOfItem(atPath: fileURL.path)
        let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue
        XCTAssertEqual(perms, 0o600)
    }

    func testDictationEntryEditModeAndLegacyDecoding() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("zerotype-entry-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let fileURL = tempDir.appendingPathComponent("history.json")
        let store = HistoryStore(fileURL: fileURL)

        let editEntry = DictationEntry(
            rawTranscript: "더 정중하게 바꿔줘",
            polishedText: "확인 부탁드립니다.",
            provider: .gemini,
            modelName: "gemini-3.5-flash-lite",
            durationSeconds: 2.1,
            mode: .edit,
            cleanupStyle: .formal,
            sourceText: "이거 확인해줘."
        )
        store.append(editEntry)

        let reloaded = store.load()
        XCTAssertEqual(reloaded.first?.mode, .edit)
        XCTAssertEqual(reloaded.first?.modelName, "gemini-3.5-flash-lite")
        XCTAssertEqual(reloaded.first?.cleanupStyle, .formal)
        XCTAssertEqual(reloaded.first?.aiDisplayLabel, "Gemini · gemini-3.5-flash-lite")
        XCTAssertEqual(reloaded.first?.sourceText, "이거 확인해줘.")

        let legacyJSON = """
        [{"id":"00000000-0000-0000-0000-000000000001","createdAt":"2026-12-21T00:00:00Z","polishedText":"Legacy","provider":"gemini","durationSeconds":1.5}]
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let legacyEntries = try decoder.decode([DictationEntry].self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(legacyEntries.first?.mode, .dictation)
        XCTAssertNil(legacyEntries.first?.modelName)
        XCTAssertNil(legacyEntries.first?.cleanupStyle)
        XCTAssertEqual(legacyEntries.first?.aiDisplayLabel, "Gemini")
        XCTAssertNil(legacyEntries.first?.sourceText)
    }
}
