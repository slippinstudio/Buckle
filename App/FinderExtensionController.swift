import AppKit
import FinderSync
import Observation

@MainActor @Observable
final class FinderExtensionController {
    enum State {
        case checking, missing, unregistered, disabled, enabled
        case invalidConfiguration(String)
        case failed(String)
    }

    private(set) var state: State = .checking
    private(set) var configuration: FinderConfiguration?
    private(set) var actionAuthorizationError: String?
    private(set) var newTextFileAuthorizationError: String?
    private(set) var isBusy = false
    private(set) var isEnabling = false
    @ObservationIgnored private let configurationStore: () throws -> FinderConfigurationStore
    @ObservationIgnored private let stateReader: (@MainActor () async throws -> State)?
    @ObservationIgnored private let enableHandler: (@MainActor () async throws -> State)?
    @ObservationIgnored private let showApplicationHandler: @MainActor () -> Void
    @ObservationIgnored private let language = Bundle.main.preferredLocalizations.first

    init(
        configurationStore: @escaping () throws -> FinderConfigurationStore = FinderConfigurationStore.standard,
        stateReader: (@MainActor () async throws -> State)? = nil,
        enableHandler: (@MainActor () async throws -> State)? = nil,
        showApplicationHandler: @escaping @MainActor () -> Void = {
            NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
        }
    ) {
        self.configurationStore = configurationStore
        self.stateReader = stateReader
        self.enableHandler = enableHandler
        self.showApplicationHandler = showApplicationHandler
    }

    private var extensionURL: URL {
        Bundle.main.bundleURL.appending(path: "Contents/PlugIns/\(FinderIntegration.bundleName)")
    }

    func refresh() async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        var loadedConfiguration: FinderConfiguration?
        var nextActionAuthorizationError: String?
        var nextNewTextFileAuthorizationError: String?
        do {
            do {
                let store = try configurationStore()
                var loaded = try store.load()
                // Use this process's resolved language; language changes take effect after restarting Buckle.
                if loaded.language != language {
                    loaded.language = language
                    try store.save(loaded)
                }
                loadedConfiguration = loaded
                if Self.usesActionKey(loaded) {
                    do { try store.prepareActionKey() } catch {
                        nextActionAuthorizationError = localizedFormat(
                            "finder.action.authorization.failed", error.localizedDescription)
                    }
                }
                if loaded.newTextFileEnabled {
                    do { try store.prepareNewTextFileKey() } catch {
                        nextNewTextFileAuthorizationError = localizedFormat(
                            "finder.newTextFile.authorization.failed", error.localizedDescription)
                    }
                }
            } catch let error as DecodingError {
                configuration = nil
                actionAuthorizationError = nil
                newTextFileAuthorizationError = nil
                state = .invalidConfiguration(error.localizedDescription)
                return
            }
            configuration = loadedConfiguration
            actionAuthorizationError = nextActionAuthorizationError
            newTextFileAuthorizationError = nextNewTextFileAuthorizationError
            state = try await readState()
        } catch {
            if loadedConfiguration == nil {
                configuration = nil
                actionAuthorizationError = nil
                newTextFileAuthorizationError = nil
            }
            state = .failed(error.localizedDescription)
        }
    }

    func restoreConfiguration() async {
        guard !isBusy else { return }
        do {
            try configurationStore().restoreDefaults()
            await refresh()
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    func setEnabled(_ enabled: Bool, for action: FinderAction) throws {
        let store = try configurationStore()
        var updated = try store.load()
        if action.usesSignedActionURL && enabled { try store.prepareActionKey() }
        if action == .newTextFile && enabled { try store.prepareNewTextFileKey() }
        updated.setEnabled(enabled, for: action)
        try store.save(updated)
        configuration = updated
        if (action.usesSignedActionURL && enabled) || !Self.usesActionKey(updated) {
            actionAuthorizationError = nil
        }
        if action == .newTextFile { newTextFileAuthorizationError = nil }
    }

    private static func usesActionKey(_ configuration: FinderConfiguration) -> Bool {
        FinderAction.allCases.contains { $0.usesSignedActionURL && configuration.isEnabled($0) }
    }

    func startEnabling() -> Task<Void, Never>? {
        guard !isBusy else { return nil }
        isBusy = true
        isEnabling = true
        return Task { @MainActor in
            defer {
                isEnabling = false
                isBusy = false
            }
            await performEnable()
        }
    }

    @discardableResult
    func enable() async -> Bool {
        guard let task = startEnabling() else { return false }
        await task.value
        return true
    }

    private func performEnable() async {
        do {
            if let enableHandler {
                state = try await enableHandler()
            } else {
                _ = try await CommandRunner.run("/usr/bin/pluginkit", arguments: ["-a", extensionURL.path])
                _ = try await CommandRunner.run(
                    "/usr/bin/pluginkit", arguments: ["-e", "use", "-i", FinderIntegration.identifier])
                state = try await readState()
            }
        } catch { state = .failed(error.localizedDescription) }
    }

    func openSettings() {
        FIFinderSyncController.showExtensionManagementInterface()
    }

    enum ExtensionProbeResult: Equatable, Sendable {
        case enabled
        case disabled
        case unavailable(String)
    }

    func showApplication() {
        showApplicationHandler()
    }

    func probeExtensionStatus() async -> ExtensionProbeResult {
        do {
            switch try await readState() {
            case .enabled: return .enabled
            case .missing: return .unavailable(localized("finder.install.help"))
            case .checking, .unregistered, .disabled, .invalidConfiguration, .failed: return .disabled
            }
        } catch {
            return .unavailable(error.localizedDescription)
        }
    }

    private func readState() async throws -> State {
        if let stateReader { return try await stateReader() }
        guard FileManager.default.fileExists(atPath: extensionURL.path) else { return .missing }
        let output = try await CommandRunner.run(
            "/usr/bin/pluginkit",
            arguments: [
                "-m", "-A", "-D", "-v", "-p", "com.apple.FinderSync", "-i", FinderIntegration.identifier,
            ])
        let paths = try FinderRegistration.paths(in: output)
        guard paths.contains(extensionURL.standardizedFileURL.resolvingSymlinksInPath()) else { return .unregistered }
        return FIFinderSyncController.isExtensionEnabled ? .enabled : .disabled
    }
}
