import Foundation

public final class HistoryStore: @unchecked Sendable {
    public static let defaultMaxItems = 50

    private let fileURL: URL
    private let maxItems: Int
    private let lock = NSLock()
    private let fileManager: FileManager
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(
        fileURL: URL? = nil,
        maxItems: Int = HistoryStore.defaultMaxItems,
        fileManager: FileManager = .default
    ) {
        self.maxItems = max(1, maxItems)
        self.fileManager = fileManager
        self.encoder = JSONEncoder()
        self.encoder.dateEncodingStrategy = .iso8601
        self.encoder.outputFormatting = [.prettyPrinted]
        self.decoder = JSONDecoder()
        self.decoder.dateDecodingStrategy = .iso8601

        if let fileURL {
            self.fileURL = fileURL
        } else {
            let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
            self.fileURL = appSupport
                .appendingPathComponent("ZeroType", isDirectory: true)
                .appendingPathComponent("history.json", isDirectory: false)
        }
    }

    public func load() -> [DictationEntry] {
        lock.lock()
        defer { lock.unlock() }
        return readUnlocked()
    }

    @discardableResult
    public func append(_ entry: DictationEntry) -> [DictationEntry] {
        lock.lock()
        defer { lock.unlock() }
        var items = readUnlocked()
        items.insert(entry, at: 0)
        if items.count > maxItems {
            items = Array(items.prefix(maxItems))
        }
        writeUnlocked(items)
        return items
    }

    public func clear() {
        lock.lock()
        defer { lock.unlock() }
        writeUnlocked([])
    }

    private func readUnlocked() -> [DictationEntry] {
        guard let data = try? Data(contentsOf: fileURL),
              let items = try? decoder.decode([DictationEntry].self, from: data) else {
            return []
        }
        return items
    }

    private func writeUnlocked(_ items: [DictationEntry]) {
        let directory = fileURL.deletingLastPathComponent()
        if !fileManager.fileExists(atPath: directory.path) {
            try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        guard let data = try? encoder.encode(items) else { return }
        try? data.write(to: fileURL, options: [.atomic])
    }
}
