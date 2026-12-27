import AppKit
import Combine
import Observation
import Sparkle

@MainActor @Observable
final class ApplicationUpdateController {
    enum State {
        case disabled, unconfigured, ready
        case failed(String)
    }

    private(set) var state: State = .disabled
    private(set) var canCheck = false
    private(set) var checkSchedule: UpdateCheckSchedule
    private(set) var automaticallyInstallsUpdates: Bool
    @ObservationIgnored private var controller: SPUStandardUpdaterController?
    @ObservationIgnored private var observations: Set<AnyCancellable> = []
    @ObservationIgnored private var isApplyingPreferences = false
    @ObservationIgnored private let bundle: Bundle
    @ObservationIgnored private let defaults: UserDefaults

    init(bundle: Bundle = .main, defaults: UserDefaults = .standard) {
        self.bundle = bundle
        self.defaults = defaults
        let initial = UpdateCheckSchedule.loadPreferences(from: defaults)
        self.checkSchedule = initial.schedule
        self.automaticallyInstallsUpdates = initial.autoInstall
    }

    func start() {
        guard controller == nil else { return }
        do {
            let configuration = try UpdateConfiguration(
                enabled: bundle.object(forInfoDictionaryKey: "AppUpdaterEnabled") as? Bool == true
                    || bundle.object(forInfoDictionaryKey: "AppUpdaterEnabled") as? String == "YES",
                feed: bundle.object(forInfoDictionaryKey: "SUFeedURL") as? String ?? "",
                publicKey: bundle.object(forInfoDictionaryKey: "SUPublicEDKey") as? String ?? "")
            guard case .enabled = configuration else { return }
            let controller = SPUStandardUpdaterController(
                startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil)
            applyPreferences(to: controller.updater)
            try controller.updater.start()
            self.controller = controller
            state = .ready
            if checkSchedule.checksOnLaunch {
                controller.updater.checkForUpdatesInBackground()
            }
            // Sparkle delivers these KVO changes on the main thread.
            controller.updater.publisher(for: \.canCheckForUpdates)
                .sink { [weak self] in self?.canCheck = $0 }
                .store(in: &observations)
            controller.updater.publisher(for: \.automaticallyDownloadsUpdates)
                .dropFirst()
                .sink { [weak self] value in
                    guard let self, !self.isApplyingPreferences else { return }
                    if self.checkSchedule == .never {
                        if value, let updater = self.controller?.updater {
                            self.isApplyingPreferences = true
                            defer { self.isApplyingPreferences = false }
                            updater.automaticallyDownloadsUpdates = false
                        }
                        return
                    }
                    guard value != self.automaticallyInstallsUpdates else { return }
                    self.automaticallyInstallsUpdates = value
                    self.defaults.set(value, forKey: UpdateCheckSchedule.autoInstallDefaultsKey)
                }
                .store(in: &observations)
        } catch is UpdateConfiguration.ConfigurationError {
            state = .unconfigured
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    var status: String? {
        switch state {
        case .disabled: nil
        case .unconfigured: localized("update.unconfigured")
        case .ready: nil
        case .failed(let message): message
        }
    }

    var isAvailable: Bool { controller != nil }

    func checkForUpdates() {
        guard let controller else { return }
        NSApplication.shared.activate()
        controller.checkForUpdates(nil)
    }

    func setCheckSchedule(_ schedule: UpdateCheckSchedule) {
        checkSchedule = schedule
        schedule.save(to: defaults)
        if let updater = controller?.updater {
            applyPreferences(to: updater)
        }
    }

    func setAutomaticallyInstallsUpdates(_ enabled: Bool) {
        automaticallyInstallsUpdates = enabled
        defaults.set(enabled, forKey: UpdateCheckSchedule.autoInstallDefaultsKey)
        if let updater = controller?.updater {
            applyPreferences(to: updater)
        }
    }

    private func applyPreferences(to updater: SPUUpdater) {
        isApplyingPreferences = true
        defer { isApplyingPreferences = false }
        let effectiveAutoInstall = checkSchedule != .never && automaticallyInstallsUpdates
        updater.automaticallyChecksForUpdates = checkSchedule.automaticallyChecksForUpdates
        updater.automaticallyDownloadsUpdates = effectiveAutoInstall
        if let interval = checkSchedule.updateCheckInterval {
            updater.updateCheckInterval = interval
        }
    }
}
