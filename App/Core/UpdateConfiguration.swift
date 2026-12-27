import Foundation

enum UpdateConfiguration: Equatable {
    case disabled
    case enabled(feed: URL, publicKey: Data)

    init(enabled: Bool, feed: String, publicKey: String) throws {
        guard enabled else {
            self = .disabled
            return
        }
        guard let components = URLComponents(string: feed), let url = components.url,
            components.scheme == "https", let host = components.host, !host.isEmpty,
            components.user == nil, components.password == nil, components.fragment == nil
        else { throw ConfigurationError.invalidFeed }
        if components.rangeOfPort != nil {
            guard let port = components.port, (1...65535).contains(port) else {
                throw ConfigurationError.invalidFeed
            }
        }
        guard let key = Data(base64Encoded: publicKey), key.count == 32 else {
            throw ConfigurationError.invalidPublicKey
        }
        self = .enabled(feed: url, publicKey: key)
    }

    enum ConfigurationError: Error { case invalidFeed, invalidPublicKey }
}

enum UpdateCheckSchedule: String, CaseIterable, Sendable {
    case silent
    case onLaunch
    case daily
    case weekly
    case monthly
    case never

    static let defaultsKey = "update.checkSchedule"
    private static let legacyAutomaticChecksKey = "SUEnableAutomaticChecks"
    private static let dailyInterval: TimeInterval = 86_400
    private static let weeklyInterval: TimeInterval = 604_800
    private static let monthlyInterval: TimeInterval = 2_592_000

    var automaticallyChecksForUpdates: Bool {
        switch self {
        case .silent, .daily, .weekly, .monthly: true
        case .onLaunch, .never: false
        }
    }

    var automaticallyDownloadsUpdates: Bool { self == .silent }

    var updateCheckInterval: TimeInterval? {
        switch self {
        case .silent, .daily: Self.dailyInterval
        case .weekly: Self.weeklyInterval
        case .monthly: Self.monthlyInterval
        case .onLaunch, .never: nil
        }
    }

    var checksOnLaunch: Bool { self == .onLaunch }

    static func load(from defaults: UserDefaults = .standard) -> UpdateCheckSchedule {
        if let rawValue = defaults.string(forKey: defaultsKey),
            let schedule = UpdateCheckSchedule(rawValue: rawValue)
        {
            return schedule
        }
        if defaults.object(forKey: legacyAutomaticChecksKey) as? Bool == true {
            return .daily
        }
        // Keep automatic update checks opt-in to match Info.plist (SUEnableAutomaticChecks = false).
        return .never
    }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set(rawValue, forKey: Self.defaultsKey)
    }
}
