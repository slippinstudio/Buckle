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
    case onLaunch
    case daily
    case weekly
    case monthly
    case never

    static let defaultsKey = "update.checkSchedule"
    static let autoInstallDefaultsKey = "update.automaticallyInstalls"
    private static let legacyAutomaticChecksKey = "SUEnableAutomaticChecks"
    private static let dailyInterval: TimeInterval = 86_400
    private static let weeklyInterval: TimeInterval = 604_800
    private static let monthlyInterval: TimeInterval = 2_592_000

    var automaticallyChecksForUpdates: Bool {
        switch self {
        case .daily, .weekly, .monthly: true
        case .onLaunch, .never: false
        }
    }

    var updateCheckInterval: TimeInterval? {
        switch self {
        case .daily: Self.dailyInterval
        case .weekly: Self.weeklyInterval
        case .monthly: Self.monthlyInterval
        case .onLaunch, .never: nil
        }
    }

    var checksOnLaunch: Bool { self == .onLaunch }

    static func load(from defaults: UserDefaults = .standard) -> UpdateCheckSchedule {
        loadPreferences(from: defaults).schedule
    }

    static func loadPreferences(
        from defaults: UserDefaults = .standard
    ) -> (schedule: UpdateCheckSchedule, autoInstall: Bool) {
        let rawValue = defaults.string(forKey: defaultsKey)
        let migratedFromSilent = rawValue == "silent"

        let schedule: UpdateCheckSchedule
        if migratedFromSilent {
            schedule = .weekly
        } else if let rawValue, let parsed = UpdateCheckSchedule(rawValue: rawValue) {
            schedule = parsed
        } else if let automaticChecks = defaults.object(forKey: legacyAutomaticChecksKey) as? Bool,
            !automaticChecks
        {
            schedule = .never
        } else {
            schedule = .weekly
        }

        // SUAutomaticallyUpdate is intentionally not migrated because auto-install is opt-in (default false).
        let hasExplicitAutoInstall = defaults.object(forKey: autoInstallDefaultsKey) != nil
        let autoInstall: Bool
        if hasExplicitAutoInstall {
            autoInstall = defaults.bool(forKey: autoInstallDefaultsKey)
        } else if migratedFromSilent {
            autoInstall = true
        } else {
            autoInstall = false
        }

        if migratedFromSilent {
            schedule.save(to: defaults)
            if !hasExplicitAutoInstall {
                defaults.set(autoInstall, forKey: autoInstallDefaultsKey)
            }
        }

        return (schedule, autoInstall)
    }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set(rawValue, forKey: Self.defaultsKey)
    }
}
