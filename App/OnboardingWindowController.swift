import AppKit
import BucklePermissionSupport
import Combine
import ServiceManagement
import SwiftUI

@MainActor
final class OnboardingWindowController {
    private let lifecycle: ApplicationLifecycle
    private let memoryPanel: SystemMemoryPanel
    private let finderAutomation: FinderAutomationPermission
    private let finder: FinderExtensionController
    private let updates: ApplicationUpdateController
    private let dock: DockMiddleClickController
    private let permissionGuidance: PermissionGuidance
    private let languagePreferences: ApplicationLanguagePreferences
    private let initialLanguage: ApplicationLanguage
    private let loginItemService: ApplicationSettingsViewController.LoginItemService
    private let presentError: @MainActor (Error, NSWindow?) -> Void
    private let didDismiss: () -> Void
    private let didComplete: () -> Void
    private var keyWindowObserver: AnyCancellable?
    private var wasVisibleBeforeTermination = false
    private var isRequestingSystemEventsAutomation = false

    private lazy var windowController = OnboardWindowController(
        steps: steps,
        configuration: configuration,
        windowTitle: "Buckle",
        onStepChanged: { [weak self] index, _ in
            guard let self, !self.lifecycle.terminationRequested else { return }
            if index == 1 {
                self.refreshPermissions()
            }
        },
        onCompleted: { [weak self] in
            self?.handleCompleted()
        },
        onDismissed: { [weak self] in
            self?.handleDismissed()
        }
    )

    init(
        lifecycle: ApplicationLifecycle,
        memoryPanel: SystemMemoryPanel,
        finderAutomation: FinderAutomationPermission,
        finder: FinderExtensionController,
        updates: ApplicationUpdateController,
        dock: DockMiddleClickController,
        permissionGuidance: PermissionGuidance,
        languagePreferences: ApplicationLanguagePreferences = ApplicationLanguagePreferences(),
        loginItemService: ApplicationSettingsViewController.LoginItemService = .mainApp,
        presentError: @escaping @MainActor (Error, NSWindow?) -> Void = { error, window in
            let alert = NSAlert(error: error)
            if let window, window.isVisible {
                alert.beginSheetModal(for: window)
            } else {
                NSApp.activate()
                alert.runModal()
            }
        },
        didDismiss: @escaping () -> Void,
        didComplete: @escaping () -> Void
    ) {
        self.lifecycle = lifecycle
        self.memoryPanel = memoryPanel
        self.finderAutomation = finderAutomation
        self.finder = finder
        self.updates = updates
        self.dock = dock
        self.permissionGuidance = permissionGuidance
        self.languagePreferences = languagePreferences
        self.initialLanguage = languagePreferences.selection
        self.loginItemService = loginItemService
        self.presentError = presentError
        self.didDismiss = didDismiss
        self.didComplete = didComplete
    }

    var window: NSWindow? {
        get { windowController.window }
        set { windowController.window = newValue }
    }

    var isVisible: Bool {
        windowController.window?.isVisible == true
    }

    var step: OnboardingStep {
        let allSteps = OnboardingStep.allCases
        let index = windowController.currentStepIndex
        return allSteps.indices.contains(index) ? allSteps[index] : .welcome
    }

    var currentSteps: [OnboardStep] { steps }

    func present() {
        guard !lifecycle.terminationRequested else { return }
        if isVisible {
            refresh()
            windowController.bringToFront()
            return
        }
        permissionGuidance.invalidateSession(for: .onboarding)
        refreshPermissions()
        windowController.present()
        if let window = windowController.window {
            keyWindowObserver = NotificationCenter.default
                .publisher(for: NSWindow.didBecomeKeyNotification, object: window)
                .sink { [weak self] _ in
                    guard let self, self.step == .permissions else { return }
                    self.refreshPermissions()
                }
        }
    }

    // External Finder actions take precedence without marking an unseen guide as dismissed.
    func suspend() {
        invalidateGuidanceSession()
        windowController.window?.orderOut(nil)
    }

    func suspendForTermination() {
        guard !lifecycle.terminationRequested else { return }
        wasVisibleBeforeTermination = isVisible
        suspend()
    }

    func resumeAfterCancelledTermination() {
        guard wasVisibleBeforeTermination, !lifecycle.terminationRequested, let window = windowController.window else {
            return
        }
        wasVisibleBeforeTermination = false
        refresh()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        if step == .permissions {
            refreshPermissions()
        }
    }

    func selectStep(_ index: Int) {
        windowController.selectStep(index)
    }

    func refresh() {
        windowController.update(steps: steps)
    }

    func refreshPermissions() {
        guard !lifecycle.terminationRequested else { return }
        windowController.update(steps: steps)
        Task {
            await memoryPanel.refreshPermissions()
            guard !lifecycle.terminationRequested else { return }
            await finderAutomation.refresh()
            guard !lifecycle.terminationRequested else { return }
            await finder.refresh()
            guard !lifecycle.terminationRequested else { return }
            dock.refresh()
            windowController.update(steps: steps)
        }
    }

    func handleCompleted() {
        endPresentation()
        didDismiss()
        didComplete()
    }

    func handleDismissed() {
        endPresentation()
        didDismiss()
    }

    private func beginGuidanceSession() -> PermissionGuidanceRequestToken {
        permissionGuidance.beginRequest(for: .onboarding)
    }

    private func invalidateGuidanceSession() {
        permissionGuidance.invalidateSession(for: .onboarding)
    }

    private func isGuidanceSessionValid(_ token: PermissionGuidanceRequestToken) -> Bool {
        permissionGuidance.isRequestValid(token) && !lifecycle.terminationRequested && isVisible
    }

    private func endPresentation() {
        keyWindowObserver = nil
        wasVisibleBeforeTermination = false
        invalidateGuidanceSession()
    }

    private func permissionGranted() {
        guard !lifecycle.terminationRequested else { return }
        refreshPermissions()
        windowController.bringToFront()
    }

    private var configuration: OnboardConfiguration {
        let locale = Bundle.main.preferredLocalizations.first.flatMap(OnboardLocale.init(rawValue:)) ?? .en
        var copy = OnboardChromeCopy.resolved(for: locale)
        copy.back = localized("onboarding.back")
        copy.next = localized("onboarding.next")
        copy.start = localized("onboarding.start")
        copy.finish = localized("onboarding.finish")
        copy.grant = localized("permissions.authorize")
        #if DEBUG
            let showsRestartButton = true
        #else
            let showsRestartButton = false
        #endif
        return OnboardConfiguration(
            showsRestartButton: showsRestartButton,
            locale: locale,
            chromeCopy: copy)
    }

    private var steps: [OnboardStep] {
        [
            .welcome(
                .init(
                    title: localized("onboarding.title"),
                    subtitle: localized("onboarding.welcome.help")
                )),
            .permissions(permissionsContent),
            featureStep,
            .preferences(
                id: "generalPreferences",
                .init(
                    title: localized("onboarding.preferences.title"),
                    subtitle: localized("onboarding.preferences.help"),
                    items: generalPreferenceItems
                )),
            .complete(
                .init(
                    title: localized("onboarding.complete.title"),
                    subtitle: localized("onboarding.complete.help")
                )),
        ]
    }

    private var permissionsContent: OnboardPermissionsContent {
        OnboardPermissionsContent(
            title: localized("onboarding.permissions.title"),
            subtitle: localized("onboarding.permissions.help"),
            items: [
                OnboardPermissionItem(
                    id: "accessibility",
                    icon: .system("accessibility"),
                    title: permissionGuidance.accessibilityTitle,
                    description: localized("onboarding.permissions.accessibility.detail"),
                    isRequired: true,
                    status: accessibilityStatus,
                    onRequest: { [weak self] in
                        self?.requestAccessibility()
                    }
                ),
                OnboardPermissionItem(
                    id: "finderExtension",
                    icon: .system("puzzlepiece.extension"),
                    title: localized("settings.finder.actions"),
                    description: localized("onboarding.permissions.finderExtension.detail"),
                    isRequired: false,
                    status: finderExtensionStatus,
                    actionTitle: finderExtensionActionTitle,
                    onRequest: { [weak self] in
                        self?.requestFinderExtension()
                    }
                ),
                OnboardPermissionItem(
                    id: "systemEventsAutomation",
                    icon: .system("gearshape.2"),
                    title: localized("permissions.systemEvents.title"),
                    description: localized("onboarding.permissions.systemEvents.detail"),
                    isRequired: false,
                    status: systemEventsStatus,
                    onRequest: { [weak self] in
                        self?.requestSystemEventsAutomation()
                    }
                ),
                OnboardPermissionItem(
                    id: "finderAutomation",
                    icon: .system("folder"),
                    title: localized("permissions.finderAutomation.title"),
                    description: localized("onboarding.permissions.finderAutomation.detail"),
                    isRequired: false,
                    status: finderAutomationStatus,
                    onRequest: { [weak self] in
                        self?.requestFinderAutomation()
                    }
                ),
            ],
            allowsContinueWithoutRequired: true,
            onRefresh: { [weak self] in
                guard let self, self.isVisible else { return }
                self.refreshPermissions()
            }
        )
    }

    private var accessibilityStatus: OnboardPermissionStatus {
        switch memoryPanel.permissionStatus {
        case .unchecked:
            return AccessibilityTrust.isTrusted() ? .granted : .checking
        case .automationUnchecked, .granted, .required(.automation):
            return .granted
        case .required(.accessibility):
            return .notGranted
        case .failed:
            return AccessibilityTrust.isTrusted() ? .granted : .notGranted
        }
    }

    private var finderExtensionStatus: OnboardPermissionStatus {
        if finder.isEnabling { return .checking }
        switch finder.state {
        case .enabled:
            return .granted
        case .checking:
            return .checking
        case .unregistered, .disabled:
            return .notGranted
        case .missing:
            return .denied(localized("finder.install.help"))
        case .invalidConfiguration(let message):
            return .denied(localized("finder.configuration.invalid") + " " + message)
        case .failed(let message):
            return .denied(message)
        }
    }

    private var finderExtensionActionTitle: String? {
        if finder.isEnabling { return nil }
        switch finder.state {
        case .unregistered, .disabled:
            return localized("finder.enable")
        case .missing:
            return localized("finder.show.app")
        case .invalidConfiguration:
            return localized("finder.configuration.restore")
        case .failed:
            return localized("finder.retry")
        case .checking, .enabled:
            return nil
        }
    }

    private var systemEventsStatus: OnboardPermissionStatus {
        if memoryPanel.automationGranted == true {
            return .granted
        }
        if case .granted = memoryPanel.permissionStatus {
            return .granted
        }
        if isRequestingSystemEventsAutomation || memoryPanel.isCheckingPermissions || memoryPanel.isOpening {
            return .checking
        }
        if memoryPanel.automationGranted == false {
            return .notGranted
        }
        switch memoryPanel.permissionStatus {
        case .unchecked:
            return .checking
        case .granted:
            return .granted
        case .required(.automation), .automationUnchecked, .required(.accessibility):
            return .notGranted
        case .failed(let message):
            return .denied(message)
        }
    }

    private var finderAutomationStatus: OnboardPermissionStatus {
        if lifecycle.isActive(.finderPermissions) {
            return .checking
        }
        switch finderAutomation.state {
        case .unchecked, .required:
            return .notGranted
        case .checking:
            return .checking
        case .granted:
            return .granted
        case .failed(let message):
            return .denied(message)
        }
    }

    private var featureStep: OnboardStep {
        let isFinderMissing: Bool
        if case .missing = finder.state {
            isFinderMissing = true
        } else {
            isFinderMissing = false
        }
        guard !isFinderMissing, let configuration = finder.configuration else {
            return .custom(
                id: "features",
                OnboardCustomContent(
                    title: localized("onboarding.finder.title"),
                    subtitle: localized("onboarding.finder.help")
                ) { [weak self] in
                    OnboardingFinderErrorView(
                        message: self?.finderStatusMessage ?? localized("finder.checking"),
                        actionTitle: self?.finderRecoveryButtonTitle,
                        isChecking: self?.isFinderChecking ?? true,
                        onAction: { self?.handleFinderRecoveryAction() }
                    )
                }
            )
        }

        let items = FinderAction.allCases.map { action in
            OnboardPreferenceItem.toggle(
                id: action.rawValue,
                systemImage: featureSymbol(for: action),
                title: featureTitle(for: action),
                subtitle: featureErrorSubtitle(for: action),
                isOn: configuration.isEnabled(action),
                onChange: { [weak self] enabled in
                    self?.toggleFinderAction(action, enabled: enabled)
                }
            )
        }
        return .preferences(
            id: "features",
            .init(
                title: localized("onboarding.finder.title"),
                subtitle: localized("onboarding.finder.help"),
                items: items
            )
        )
    }

    private var generalPreferenceItems: [OnboardPreferenceItem] {
        let loginStatus = loginItemService.status()
        var items: [OnboardPreferenceItem] = [
            .toggle(
                id: "launchAtLogin",
                systemImage: "power",
                title: localized("login.launch"),
                subtitle: loginStatus == .requiresApproval ? localized("login.pending") : nil,
                isOn: loginStatus == .enabled || loginStatus == .requiresApproval,
                onChange: { [weak self] enabled in
                    self?.setLaunchAtLogin(enabled)
                }
            ),
            .picker(
                id: "language",
                systemImage: "globe",
                title: localized("language.label"),
                subtitle: languagePreferences.selection != initialLanguage
                    ? localized("language.restart.help")
                    : nil,
                options: ApplicationLanguage.allCases.map {
                    OnboardPickerOption(
                        id: $0.rawValue,
                        title: $0 == .system ? localized("language.system") : $0.nativeName)
                },
                selection: languagePreferences.selection.rawValue,
                onChange: { [weak self] rawValue in
                    guard let self, let language = ApplicationLanguage(rawValue: rawValue) else { return }
                    self.languagePreferences.select(language)
                    self.windowController.update(steps: self.steps)
                }
            ),
        ]

        guard updates.isAvailable else { return items }

        items.append(
            .picker(
                id: "updateCheckSchedule",
                systemImage: "arrow.triangle.2.circlepath",
                title: localized("update.schedule.title"),
                options: UpdateCheckSchedule.allCases.map {
                    OnboardPickerOption(id: $0.rawValue, title: Self.updateScheduleTitle($0))
                },
                selection: updates.checkSchedule.rawValue,
                onChange: { [weak self] rawValue in
                    guard let self, !self.lifecycle.terminationRequested,
                        let schedule = UpdateCheckSchedule(rawValue: rawValue)
                    else { return }
                    let wasNever = self.updates.checkSchedule == .never
                    self.updates.setCheckSchedule(schedule)
                    if wasNever != (schedule == .never) {
                        self.windowController.update(steps: self.steps)
                    }
                }
            )
        )

        if updates.checkSchedule != .never {
            items.append(
                .toggle(
                    id: "automaticallyInstallsUpdates",
                    systemImage: "arrow.down.circle",
                    title: localized("update.autoInstall.title"),
                    isOn: updates.automaticallyInstallsUpdates,
                    onChange: { [weak self] enabled in
                        guard let self, !self.lifecycle.terminationRequested else { return }
                        self.updates.setAutomaticallyInstallsUpdates(enabled)
                        if self.updates.automaticallyInstallsUpdates != enabled {
                            self.windowController.update(steps: self.steps)
                        }
                    }
                )
            )
        }

        return items
    }

    private func requestAccessibility() {
        guard !lifecycle.terminationRequested else { return }
        permissionGuidance.showAccessibility(owner: .onboarding) { [weak self] in
            self?.permissionGranted()
        }
    }

    private func requestFinderExtension() {
        guard !lifecycle.terminationRequested else { return }
        switch finder.state {
        case .unregistered, .disabled:
            guard let enableTask = finder.startEnabling() else { return }
            let sessionToken = beginGuidanceSession()
            permissionGuidance.close(for: .onboarding)
            windowController.update(steps: steps)
            Task { [weak self] in
                await enableTask.value
                guard let self, !self.lifecycle.terminationRequested else { return }
                self.windowController.update(steps: self.steps)
                guard self.isGuidanceSessionValid(sessionToken) else { return }
                switch self.finder.state {
                case .disabled, .unregistered:
                    self.permissionGuidance.showFinderExtension(owner: .onboarding) { [weak self] in
                        self?.permissionGranted()
                    }
                default:
                    break
                }
            }
        case .invalidConfiguration:
            guard !finder.isBusy else { return }
            confirmRestoreFinderConfiguration()
        case .failed:
            guard !finder.isBusy else { return }
            Task { [weak self] in
                guard let self else { return }
                await self.finder.refresh()
                guard !self.lifecycle.terminationRequested else { return }
                self.windowController.update(steps: self.steps)
            }
        case .missing:
            finder.showApplication()
        case .checking, .enabled:
            break
        }
    }

    private func requestSystemEventsAutomation() {
        guard !lifecycle.terminationRequested, !isRequestingSystemEventsAutomation,
            !memoryPanel.isOpening, !memoryPanel.isCheckingPermissions
        else { return }
        let sourceWindow = window
        isRequestingSystemEventsAutomation = true
        let sessionToken = beginGuidanceSession()
        permissionGuidance.close(for: .onboarding)
        windowController.update(steps: steps)
        Task { [weak self] in
            guard let self else { return }
            defer { self.isRequestingSystemEventsAutomation = false }
            do {
                try await self.memoryPanel.requestAutomationPermission()
                self.isRequestingSystemEventsAutomation = false
                guard !self.lifecycle.terminationRequested else { return }
                self.windowController.update(steps: self.steps)
                guard self.isGuidanceSessionValid(sessionToken) else { return }
                if self.memoryPanel.automationGranted == false {
                    self.permissionGuidance.showAutomation(
                        targetBundleIdentifier: AutomationTarget.systemEvents.rawValue,
                        targetAppName: AutomationTarget.systemEvents.targetAppName,
                        owner: .onboarding,
                        knownDenied: true
                    ) { [weak self] in
                        self?.permissionGranted()
                    }
                }
            } catch CocoaError.userCancelled {
                self.isRequestingSystemEventsAutomation = false
                if !self.lifecycle.terminationRequested {
                    self.windowController.update(steps: self.steps)
                }
            } catch {
                self.isRequestingSystemEventsAutomation = false
                guard !self.lifecycle.terminationRequested else { return }
                self.windowController.update(steps: self.steps)
                guard self.isGuidanceSessionValid(sessionToken) else { return }
                self.presentError(error, sourceWindow)
            }
        }
    }

    private func requestFinderAutomation() {
        guard lifecycle.begin(.finderPermissions) else { return }
        let sourceWindow = window
        let sessionToken = beginGuidanceSession()
        permissionGuidance.close(for: .onboarding)
        windowController.update(steps: steps)
        Task { [weak self, lifecycle] in
            var didEnd = false
            let endOperation = {
                guard !didEnd else { return }
                didEnd = true
                lifecycle.end(.finderPermissions)
            }
            defer { endOperation() }
            guard let self else { return }
            do {
                try await self.finderAutomation.request()
                endOperation()
                guard !self.lifecycle.terminationRequested else { return }
                self.windowController.update(steps: self.steps)
                guard self.isGuidanceSessionValid(sessionToken) else { return }
                if self.finderAutomation.state == .required {
                    self.permissionGuidance.showAutomation(
                        targetBundleIdentifier: AutomationTarget.finder.rawValue,
                        targetAppName: AutomationTarget.finder.targetAppName,
                        owner: .onboarding
                    ) { [weak self] in
                        self?.permissionGranted()
                    }
                }
            } catch {
                endOperation()
                if !self.lifecycle.terminationRequested {
                    self.windowController.update(steps: self.steps)
                }
                guard self.lifecycle.shouldPresentUserActionError(error),
                    self.isGuidanceSessionValid(sessionToken)
                else { return }
                self.presentError(error, sourceWindow)
            }
        }
    }

    private func toggleFinderAction(_ action: FinderAction, enabled: Bool) {
        guard !lifecycle.terminationRequested else {
            windowController.update(steps: steps)
            return
        }
        let sourceWindow = window
        do {
            try finder.setEnabled(enabled, for: action)
            windowController.update(steps: steps)
        } catch {
            // Reconcile the kit's optimistic toggle override when persistence fails.
            windowController.update(steps: steps)
            presentError(error, sourceWindow)
        }
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        guard !lifecycle.terminationRequested else {
            windowController.update(steps: steps)
            return
        }
        let sourceWindow = window
        do {
            if enabled {
                try loginItemService.register()
            } else {
                try loginItemService.unregister()
            }
            let status = loginItemService.status()
            if status == .requiresApproval { loginItemService.openSystemSettings() }
            windowController.update(steps: steps)
        } catch {
            // Reconcile the kit's optimistic toggle override if registration fails.
            windowController.update(steps: steps)
            presentError(error, sourceWindow)
        }
    }

    private func confirmRestoreFinderConfiguration() {
        guard !lifecycle.terminationRequested else { return }
        let alert = NSAlert()
        alert.messageText = localized("finder.configuration.restore")
        alert.informativeText = localized("finder.configuration.restore.help")
        alert.addButton(withTitle: localized("finder.configuration.restore"))
        alert.addButton(withTitle: localized("cancel"))
        let runRestore = { [weak self] (response: NSApplication.ModalResponse) in
            guard response == .alertFirstButtonReturn else { return }
            Task {
                guard let self, !self.lifecycle.terminationRequested else { return }
                await self.finder.restoreConfiguration()
                guard !self.lifecycle.terminationRequested else { return }
                self.windowController.update(steps: self.steps)
            }
        }
        if let window, window.isVisible {
            alert.beginSheetModal(for: window, completionHandler: runRestore)
        } else {
            runRestore(alert.runModal())
        }
    }

    private func handleFinderRecoveryAction() {
        switch finder.state {
        case .invalidConfiguration:
            confirmRestoreFinderConfiguration()
        case .failed:
            Task {
                guard !lifecycle.terminationRequested else { return }
                await finder.refresh()
                guard !lifecycle.terminationRequested else { return }
                windowController.update(steps: steps)
            }
        case .missing:
            finder.showApplication()
        case .unregistered, .disabled:
            requestFinderExtension()
        case .checking, .enabled:
            break
        }
    }

    private var isFinderChecking: Bool {
        if finder.isBusy { return true }
        if case .checking = finder.state { return true }
        return false
    }

    private var finderStatusMessage: String? {
        switch finder.state {
        case .missing: localized("finder.missing") + "\n" + localized("finder.install.help")
        case .invalidConfiguration(let message): localized("finder.configuration.invalid") + "\n" + message
        case .failed(let message): message
        case .checking: localized("finder.checking")
        case .unregistered: localized("finder.unregistered")
        case .disabled: localized("finder.disabled")
        case .enabled: nil
        }
    }

    private var finderRecoveryButtonTitle: String? {
        switch finder.state {
        case .invalidConfiguration: localized("finder.configuration.restore")
        case .failed: localized("finder.retry")
        case .missing: localized("finder.show.app")
        case .unregistered, .disabled: localized("finder.enable")
        case .checking, .enabled: nil
        }
    }

    private func featureTitle(for action: FinderAction) -> String {
        switch action {
        case .airDrop: localized("finder.airdrop.toggle")
        case .terminal: localized("finder.terminal.toggle")
        case .copyPath: localized("finder.copyPath.toggle")
        case .move: localized("finder.move.toggle")
        case .newTextFile: localized("finder.newTextFile.toggle")
        }
    }

    private func featureSymbol(for action: FinderAction) -> String {
        switch action {
        case .airDrop: "wave.3.right"
        case .terminal: "apple.terminal"
        case .copyPath: "doc.on.doc"
        case .move: "tray.and.arrow.down"
        case .newTextFile: "square.and.pencil"
        }
    }

    private func featureErrorSubtitle(for action: FinderAction) -> String? {
        if action.usesSignedActionURL, let error = finder.actionAuthorizationError {
            return error
        }
        if action == .newTextFile, let error = finder.newTextFileAuthorizationError {
            return error
        }
        return nil
    }

    private static func updateScheduleTitle(_ schedule: UpdateCheckSchedule) -> String {
        switch schedule {
        case .onLaunch: localized("update.schedule.onLaunch")
        case .daily: localized("update.schedule.daily")
        case .weekly: localized("update.schedule.weekly")
        case .monthly: localized("update.schedule.monthly")
        case .never: localized("update.schedule.never")
        }
    }
}

private struct OnboardingFinderErrorView: View {
    let message: String
    let actionTitle: String?
    let isChecking: Bool
    let onAction: @MainActor () -> Void

    var body: some View {
        VStack(spacing: 14) {
            if isChecking {
                ProgressView()
                    .controlSize(.regular)
            } else {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(.orange)
            }

            Text(message)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            if let actionTitle {
                Button(actionTitle) {
                    onAction()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(18)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.primary.opacity(0.05))
        )
    }
}
