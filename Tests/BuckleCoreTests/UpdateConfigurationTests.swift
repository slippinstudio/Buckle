import Foundation
import Testing

@testable import BuckleCore

@Test func developmentUpdatesNeedNoFeedOrKey() throws {
    #expect(try UpdateConfiguration(enabled: false, feed: "", publicKey: "") == .disabled)
}

@Test func updatesRequireHTTPSAndAnEd25519PublicKey() throws {
    let key = Data(repeating: 3, count: 32).base64EncodedString()
    for feed in [
        "", "http://example.test/feed.xml", "https:///feed.xml", "https://:443/feed.xml",
        "https://user:password@example.test/feed.xml", "https://example.test/feed.xml#fragment",
        "https://example.test:0/feed.xml", "https://example.test:65536/feed.xml",
        "https://example.test:999999999999999999/feed.xml",
    ] {
        #expect(throws: UpdateConfiguration.ConfigurationError.self) {
            try UpdateConfiguration(enabled: true, feed: feed, publicKey: key)
        }
    }
    for invalidKey in ["", "invalid", Data(repeating: 0, count: 31).base64EncodedString()] {
        #expect(throws: UpdateConfiguration.ConfigurationError.self) {
            try UpdateConfiguration(enabled: true, feed: "https://example.test/feed.xml", publicKey: invalidKey)
        }
    }
    let feed = "https://slippinstudio.github.io/homebrew-tap/buckle/appcast.xml"
    let config = try UpdateConfiguration(enabled: true, feed: feed, publicKey: key)
    let url = try #require(URL(string: feed))
    #expect(config == .enabled(feed: url, publicKey: Data(repeating: 3, count: 32)))
}

@Test func updateCheckScheduleDefaultsMigratesPersistsAndMapsSparkleSettings() throws {
    let suite = "Buckle.UpdateScheduleTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }

    #expect(UpdateCheckSchedule.load(from: defaults) == .weekly)

    defaults.set(false, forKey: "SUEnableAutomaticChecks")
    #expect(UpdateCheckSchedule.load(from: defaults) == .never)

    defaults.set(true, forKey: "SUEnableAutomaticChecks")
    #expect(UpdateCheckSchedule.load(from: defaults) == .weekly)

    defaults.set("silent", forKey: UpdateCheckSchedule.defaultsKey)
    let migrated = UpdateCheckSchedule.loadPreferences(from: defaults)
    #expect(migrated.schedule == .weekly)
    #expect(migrated.autoInstall)
    #expect(defaults.string(forKey: UpdateCheckSchedule.defaultsKey) == "weekly")
    #expect(defaults.bool(forKey: UpdateCheckSchedule.autoInstallDefaultsKey) == true)

    defaults.set(false, forKey: UpdateCheckSchedule.autoInstallDefaultsKey)
    let reloaded = UpdateCheckSchedule.loadPreferences(from: defaults)
    #expect(reloaded.schedule == .weekly)
    #expect(!reloaded.autoInstall)

    // Explicit opt-out must win even if legacy "silent" is still stored.
    defaults.set("silent", forKey: UpdateCheckSchedule.defaultsKey)
    defaults.set(false, forKey: UpdateCheckSchedule.autoInstallDefaultsKey)
    let explicitOptOut = UpdateCheckSchedule.loadPreferences(from: defaults)
    #expect(explicitOptOut.schedule == .weekly)
    #expect(!explicitOptOut.autoInstall)
    #expect(defaults.string(forKey: UpdateCheckSchedule.defaultsKey) == "weekly")

    // Invalid raw values fall back to weekly without forcing auto-install on.
    defaults.removeObject(forKey: UpdateCheckSchedule.autoInstallDefaultsKey)
    defaults.set("invalid-schedule", forKey: UpdateCheckSchedule.defaultsKey)
    let invalidFallback = UpdateCheckSchedule.loadPreferences(from: defaults)
    #expect(invalidFallback.schedule == .weekly)
    #expect(!invalidFallback.autoInstall)

    UpdateCheckSchedule.monthly.save(to: defaults)
    #expect(UpdateCheckSchedule.load(from: defaults) == .monthly)

    #expect(!UpdateCheckSchedule.onLaunch.automaticallyChecksForUpdates)
    #expect(UpdateCheckSchedule.onLaunch.checksOnLaunch)
    #expect(UpdateCheckSchedule.onLaunch.updateCheckInterval == nil)

    #expect(UpdateCheckSchedule.daily.updateCheckInterval == 86_400)
    #expect(UpdateCheckSchedule.weekly.updateCheckInterval == 604_800)
    #expect(UpdateCheckSchedule.monthly.updateCheckInterval == 2_592_000)

    #expect(!UpdateCheckSchedule.never.automaticallyChecksForUpdates)
    #expect(!UpdateCheckSchedule.never.checksOnLaunch)
}
