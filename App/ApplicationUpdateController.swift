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
    @ObservationIgnored private var controller: SPUStandardUpdaterController?
    @ObservationIgnored private var observations: Set<AnyCancellable> = []
    @ObservationIgnored private let bundle: Bundle
    @ObservationIgnored private let defaults: UserDefaults

    init(bundle: Bundle = .main, defaults: UserDefaults = .standard) {
        self.bundle = bundle
        self.defaults = defaults
        self.checkSchedule = UpdateCheckSchedule.load(from: defaults)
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
            applySchedule(checkSchedule, to: controller.updater)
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
            // Keep update.checkSchedule in sync when users opt into auto-updates inside Sparkle's own alert.
            controller.updater.publisher(for: \.automaticallyDownloadsUpdates)
                .dropFirst()
                .sink { [weak self] automaticallyDownloads in
                    guard let self, automaticallyDownloads, self.checkSchedule != .silent else { return }
                    self.setCheckSchedule(.silent)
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
        NSApp.activate(ignoringOtherApps: true)
        controller?.checkForUpdates(nil)
    }

    func setCheckSchedule(_ schedule: UpdateCheckSchedule) {
        checkSchedule = schedule
        schedule.save(to: defaults)
        if let updater = controller?.updater {
            applySchedule(schedule, to: updater)
        }
    }

    private func applySchedule(_ schedule: UpdateCheckSchedule, to updater: SPUUpdater) {
        updater.automaticallyChecksForUpdates = schedule.automaticallyChecksForUpdates
        updater.automaticallyDownloadsUpdates = schedule.automaticallyDownloadsUpdates
        if let interval = schedule.updateCheckInterval {
            updater.updateCheckInterval = interval
        }
    }
}
