import Foundation

public struct AppSettings: Codable, Sendable, Equatable {
    public enum Keys {
        public static let defaultProfileID = "defaultProfileID"
    }

    public var defaultProfileID: String

    public init(defaultProfileID: String = ScanProfile.documentID) {
        self.defaultProfileID = defaultProfileID
    }
}

public struct AppSettingsStore: Sendable {
    public var suiteName: String?

    public init(suiteName: String? = nil) {
        self.suiteName = suiteName
    }

    private var defaults: UserDefaults {
        suiteName.flatMap { UserDefaults(suiteName: $0) } ?? .standard
    }

    public func load() -> AppSettings {
        let fallback = AppSettings()
        return AppSettings(
            defaultProfileID: defaults.string(forKey: AppSettings.Keys.defaultProfileID) ?? fallback.defaultProfileID
        )
    }

    public func save(_ settings: AppSettings) {
        defaults.set(settings.defaultProfileID, forKey: AppSettings.Keys.defaultProfileID)
    }
}
