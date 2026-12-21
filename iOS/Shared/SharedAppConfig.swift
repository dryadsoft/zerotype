import Foundation
import ZeroTypeCore

enum SharedAppConfig {
    static let defaultAppGroupID = "group.com.zerotype.shared"
    static let urlScheme = "zerotype"
    static let dictateHost = "dictate"
    static let darwinBridgeUpdatedName = "com.zerotype.bridge.updated"

    static var appGroupID: String {
        if let raw = Bundle.main.object(forInfoDictionaryKey: "ZeroTypeAppGroupID") as? String {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, !trimmed.contains("$(") {
                return trimmed
            }
        }
        return defaultAppGroupID
    }

    static var locations: SharedStorageLocations {
        SharedStorageLocations(appGroupID: appGroupID)
    }

    static var isAppGroupContainerAvailable: Bool {
        locations.appGroupID != nil
    }

    static func makeSettingsStore() -> SettingsStore {
        SettingsStore(defaults: locations.makeUserDefaults())
    }

    static func makeSecretStore() -> FileSecretStore {
        FileSecretStore(fileURL: locations.secretsURL)
    }

    static func makeHistoryStore() -> HistoryStore {
        HistoryStore(fileURL: locations.historyURL)
    }

    static func makeBridgeStore() -> SharedBridgeStore {
        SharedBridgeStore(fileURL: locations.bridgeURL)
    }

    static func makeDictateURL(requestID: UUID, mode: DictationMode) -> URL? {
        var components = URLComponents()
        components.scheme = urlScheme
        components.host = dictateHost
        components.queryItems = [
            URLQueryItem(name: "requestId", value: requestID.uuidString),
            URLQueryItem(name: "mode", value: mode.rawValue)
        ]
        return components.url
    }

    struct IncomingDictateRequest: Sendable, Equatable {
        let requestID: UUID
        let mode: DictationMode
    }

    static func parseDictateURL(_ url: URL) -> IncomingDictateRequest? {
        guard url.scheme?.lowercased() == urlScheme,
              url.host?.lowercased() == dictateHost,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return nil
        }

        let items = components.queryItems ?? []
        let idValue = items.first(where: { $0.name == "requestId" })?.value
        let requestID = idValue.flatMap(UUID.init(uuidString:)) ?? UUID()
        let modeRaw = items.first(where: { $0.name == "mode" })?.value ?? DictationMode.dictation.rawValue
        let mode = DictationMode(rawValue: modeRaw) ?? .dictation

        return IncomingDictateRequest(requestID: requestID, mode: mode)
    }
}
