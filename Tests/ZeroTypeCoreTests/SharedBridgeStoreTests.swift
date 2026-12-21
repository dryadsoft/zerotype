import XCTest
@testable import ZeroTypeCore

final class SharedBridgeStoreTests: XCTestCase {
    func testKeyboardBridgeLifecycleAndSingleConsumption() {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("zerotype-bridge-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = SharedBridgeStore(fileURL: tempDir.appendingPathComponent("bridge.json"))
        let requestID = UUID()

        let started = store.beginKeyboardRequest(
            requestID: requestID,
            mode: .edit,
            selectedText: "이 문장 다듬어줘"
        )
        XCTAssertEqual(started.requestID, requestID)
        XCTAssertEqual(started.status, .recording)
        XCTAssertEqual(started.mode, .edit)
        XCTAssertEqual(started.selectedText, "이 문장 다듬어줘")
        XCTAssertNil(store.consumeReadyResult())

        store.updateStatus(.editing, message: "AI 편집 중...")
        XCTAssertEqual(store.load().status, .editing)

        store.completeRequest(
            requestID: requestID,
            text: "이 문장을 자연스럽게 다듬어 주세요.",
            provider: .gemini,
            mode: .edit
        )

        let consumed = store.consumeReadyResult()
        XCTAssertNotNil(consumed)
        XCTAssertEqual(consumed?.requestID, requestID)
        XCTAssertEqual(consumed?.resultText, "이 문장을 자연스럽게 다듬어 주세요.")
        XCTAssertEqual(consumed?.resultProvider, .gemini)
        XCTAssertEqual(consumed?.mode, .edit)

        // Second consume must return nil to prevent duplicate insertion
        XCTAssertNil(store.consumeReadyResult())
        XCTAssertEqual(store.load().status, .idle)
    }

    func testBridgeFailureAndReset() {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("zerotype-bridge-fail-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = SharedBridgeStore(fileURL: tempDir.appendingPathComponent("bridge.json"))
        let requestID = UUID()

        store.beginKeyboardRequest(requestID: requestID, mode: .dictation, selectedText: nil)
        store.failRequest(requestID: requestID, message: "API 키 누락")

        let failed = store.load()
        XCTAssertEqual(failed.status, .error)
        XCTAssertEqual(failed.statusMessage, "API 키 누락")
        XCTAssertNil(store.consumeReadyResult())

        store.reset()
        XCTAssertEqual(store.load().status, .idle)
    }

    func testSharedStorageLocationsFallback() {
        let locations = SharedStorageLocations(appGroupID: nil)
        XCTAssertNil(locations.appGroupID)
        XCTAssertEqual(locations.secretsURL.lastPathComponent, "secrets.json")
        XCTAssertEqual(locations.historyURL.lastPathComponent, "history.json")
        XCTAssertEqual(locations.bridgeURL.lastPathComponent, "bridge.json")
    }
}
