import Foundation

public protocol SecretStoring: Sendable {
    func apiKey(for provider: AIProvider) -> String
    func storedAPIKey(for provider: AIProvider) -> String
    func isUsingEnvironmentFallback(for provider: AIProvider) -> Bool
    func setAPIKey(_ key: String, for provider: AIProvider) throws
    func hasAPIKey(for provider: AIProvider) -> Bool
}

public final class FileSecretStore: SecretStoring, @unchecked Sendable {
    private let fileURL: URL
    private let lock = NSLock()
    private let fileManager: FileManager
    private let environment: [String: String]

    public init(
        fileURL: URL? = nil,
        fileManager: FileManager = .default,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) {
        self.fileManager = fileManager
        self.environment = environment
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
            self.fileURL = appSupport
                .appendingPathComponent("ZeroType", isDirectory: true)
                .appendingPathComponent("secrets.json", isDirectory: false)
        }
    }

    public func apiKey(for provider: AIProvider) -> String {
        let stored = storedAPIKey(for: provider)
        if !stored.isEmpty {
            return stored
        }
        return (environment[provider.envVarName] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public func storedAPIKey(for provider: AIProvider) -> String {
        lock.lock()
        defer { lock.unlock() }
        let dict = readSecretsUnlocked()
        return (dict[provider.rawValue] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public func isUsingEnvironmentFallback(for provider: AIProvider) -> Bool {
        let stored = storedAPIKey(for: provider)
        guard stored.isEmpty else { return false }
        let envValue = (environment[provider.envVarName] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return !envValue.isEmpty
    }

    public func setAPIKey(_ key: String, for provider: AIProvider) throws {
        lock.lock()
        defer { lock.unlock() }
        var dict = readSecretsUnlocked()
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            dict.removeValue(forKey: provider.rawValue)
        } else {
            dict[provider.rawValue] = trimmed
        }
        try writeSecretsUnlocked(dict)
    }

    public func hasAPIKey(for provider: AIProvider) -> Bool {
        !apiKey(for: provider).isEmpty
    }

    private func readSecretsUnlocked() -> [String: String] {
        guard let data = try? Data(contentsOf: fileURL),
              let dict = try? JSONDecoder().decode([String: String].self, from: data) else {
            return [:]
        }
        return dict
    }

    private func writeSecretsUnlocked(_ dict: [String: String]) throws {
        let directory = fileURL.deletingLastPathComponent()
        if !fileManager.fileExists(atPath: directory.path) {
            try fileManager.createDirectory(
                at: directory,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: NSNumber(value: 0o700)]
            )
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(dict)
        try data.write(to: fileURL, options: [.atomic])
        try fileManager.setAttributes(
            [.posixPermissions: NSNumber(value: 0o600)],
            ofItemAtPath: fileURL.path
        )
    }
}
