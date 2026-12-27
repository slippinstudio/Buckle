import AppKit
import BucklePermissionSupport
import Observation
import ServiceManagement
import UniformTypeIdentifiers

@MainActor
final class ApplicationSettingsViewController: NSViewController {
    enum Category: Int, CaseIterable {
        case general, permissions, mouseReset, about

        var title: String {
            switch self {
            case .general: localized("settings.general")
            case .mouseReset: localized("mouse.settings.title")
            case .permissions: localized("settings.permissions")
            case .about: localized("settings.about")
            }
        }

        var symbol: String {
            switch self {
            case .general: "gearshape"
            case .mouseReset: "computermouse"
            case .permissions: "hand.raised"
            case .about: "info.circle"
            }
        }

        var toolbarItemIdentifier: NSToolbarItem.Identifier {
            NSToolbarItem.Identifier("application-settings.\(rawValue)")
        }
    }

    struct LoginItemService {
        var status: @MainActor () -> SMAppService.Status
        var register: @MainActor () throws -> Void
        var unregister: @MainActor () throws -> Void
        var openSystemSettings: @MainActor () -> Void

        static let mainApp = LoginItemService(
            status: { SMAppService.mainApp.status },
            register: { try SMAppService.mainApp.register() },
            unregister: { try SMAppService.mainApp.unregister() },
            openSystemSettings: { SMAppService.openSystemSettingsLoginItems() })
    }

    private let dock: DockMiddleClickController
    private let lifecycle: ApplicationLifecycle
    private let memoryPanel: SystemMemoryPanel
    private let finderAutomation: FinderAutomationPermission
    private let finder: FinderExtensionController
    private let languagePreferences: ApplicationLanguagePreferences
    private let mouseResetPreferences: MouseResetPreferences
    private let updates: ApplicationUpdateController
    private let loginItemService: LoginItemService
    private let permissionGuidance: PermissionGuidance
    private let presentError: @MainActor (Error, NSWindow?) -> Void
    private static let presetMouseResetWaitSeconds = [0, 1, 2, 3, 5, 10, 15, 30, 60]
    private let contentStack = NSStackView()
    private let documentView = SettingsDocumentView()
    var onChange: (() -> Void)?
    var onPreferredHeightChanged: ((CGFloat) -> Void)?
    private var loginStatus: SMAppService.Status
    private(set) var selectedCategory = Category.general

    init(
        memoryPanel: SystemMemoryPanel, finder: FinderExtensionController,
        updates: ApplicationUpdateController, lifecycle: ApplicationLifecycle,
        languagePreferences: ApplicationLanguagePreferences = ApplicationLanguagePreferences(),
        permissionGuidance: PermissionGuidance = PermissionGuidance(),
        finderAutomation: FinderAutomationPermission = FinderAutomationPermission(),
        mouseResetPreferences: MouseResetPreferences = MouseResetPreferences(),
        dock: DockMiddleClickController? = nil,
        loginItemService: LoginItemService = .mainApp,
        presentError: @escaping @MainActor (Error, NSWindow?) -> Void = { error, window in
            let alert = NSAlert(error: error)
            if let window, window.isVisible {
                alert.beginSheetModal(for: window)
            } else {
                NSApp.activate()
                alert.runModal()
            }
        }
    ) {
        self.lifecycle = lifecycle
        self.dock = dock ?? DockMiddleClickController(lifecycle: lifecycle)
        self.memoryPanel = memoryPanel
        self.finder = finder
        self.finderAutomation = finderAutomation
        self.updates = updates
        self.loginItemService = loginItemService
        self.loginStatus = loginItemService.status()
        self.languagePreferences = languagePreferences
        self.mouseResetPreferences = mouseResetPreferences
        self.permissionGuidance = permissionGuidance
        self.presentError = presentError
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func loadView() {
        let root = NSView()
        let separator = NSBox()
        separator.boxType = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(separator)
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(scroll)
        let document = documentView
        document.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = document
        contentStack.orientation = .vertical
        contentStack.alignment = .width
        contentStack.distribution = .fill
        contentStack.spacing = 14
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(contentStack)
        NSLayoutConstraint.activate([
            separator.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            separator.topAnchor.constraint(equalTo: root.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: separator.bottomAnchor),
            scroll.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            contentStack.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 20),
            contentStack.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -20),
            contentStack.topAnchor.constraint(equalTo: document.topAnchor, constant: 18),
            contentStack.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -18),
        ])
        view = root
        refresh()
        observeState()
    }

    func selectCategory(_ category: Category) {
        selectedCategory = category
        if isViewLoaded { showCategory() }
    }

    func refresh() {
        loginStatus = loginItemService.status()
        showCategory()
        onChange?()
    }

    private func observeState() {
        withObservationTracking {
            _ = dock.isEnabled
            _ = dock.status
            _ = lifecycle.terminationRequested
            _ = lifecycle.isActive(.mouseReset)
            _ = memoryPanel.permissionStatus
            _ = memoryPanel.error
            _ = memoryPanel.isOpening
            _ = memoryPanel.isCheckingPermissions
            _ = memoryPanel.automationGranted
            _ = finderAutomation.state
            _ = finder.state
            _ = finder.configuration
            _ = finder.newTextFileAuthorizationError
            _ = finder.moveAuthorizationError
            _ = finder.isBusy
            _ = updates.canCheck
            _ = updates.checkSchedule
            _ = updates.automaticallyInstallsUpdates
            _ = updates.state
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.refresh()
                self.observeState()
            }
        }
    }

    private func showCategory() {
        for item in contentStack.arrangedSubviews {
            contentStack.removeArrangedSubview(item)
            item.removeFromSuperview()
        }
        switch selectedCategory {
        case .general: showGeneral()
        case .mouseReset: showMouseReset()
        case .permissions: showPermissions()
        case .about: showAbout()
        }
        view.layoutSubtreeIfNeeded()
        if view.window != nil && view.bounds.width > 0 {
            onPreferredHeightChanged?(documentView.fittingSize.height + 1)
        }
    }

    private func showMouseReset() {
        addDescription(localized("mouse.settings.help"))
        do {
            let tools = try mouseResetPreferences.load()
            let editable = !lifecycle.terminationRequested && !lifecycle.isActive(.mouseReset)
            let waitSeconds = try mouseResetPreferences.loadServiceWaitSeconds()
            let waitOptions =
                Self.presetMouseResetWaitSeconds.contains(waitSeconds)
                ? Self.presetMouseResetWaitSeconds
                : (Self.presetMouseResetWaitSeconds + [waitSeconds]).sorted()
            let wait = NSPopUpButton()
            wait.identifier = NSUserInterfaceItemIdentifier("mouse-reset.service-wait")
            wait.target = self
            wait.action = #selector(changeMouseResetWait(_:))
            wait.setAccessibilityLabel(localized("mouse.settings.wait"))
            wait.isEnabled = editable
            for seconds in waitOptions {
                let item = NSMenuItem(
                    title: localizedFormat("mouse.settings.wait.seconds", String(seconds)),
                    action: nil, keyEquivalent: "")
                item.representedObject = seconds
                wait.menu?.addItem(item)
                if seconds == waitSeconds { wait.select(item) }
            }
            addSection(
                localized("mouse.settings.timing"),
                rows: [
                    settingRow(
                        localized("mouse.settings.wait"),
                        subtitle: localized("mouse.settings.wait.help"),
                        control: wait)
                ])
            let add = NSButton(
                title: localized("mouse.settings.add"), target: self, action: #selector(addMouseResetApplications))
            add.image = NSImage(systemSymbolName: "plus", accessibilityDescription: nil)
            add.imagePosition = .imageLeading
            add.bezelStyle = .rounded
            add.bezelColor = .controlAccentColor
            add.isEnabled = editable
            add.identifier = NSUserInterfaceItemIdentifier("mouse-reset.add")
            let rows: [NSView] =
                tools.isEmpty
                ? [noticeRow(localized("mouse.settings.empty"))]
                : tools.map { mouseResetRow($0, editable: editable) }
            addSection(localized("mouse.settings.applications"), rows: rows, accessory: add)
        } catch {
            addDescription(error.localizedDescription)
        }
    }

    @objc private func changeMouseResetWait(_ sender: NSPopUpButton) {
        guard !lifecycle.terminationRequested, !lifecycle.isActive(.mouseReset) else { return }
        guard let seconds = sender.selectedItem?.representedObject as? Int else {
            preconditionFailure("Mouse reset wait menu items must identify an integer second count")
        }
        do {
            try mouseResetPreferences.saveServiceWaitSeconds(seconds)
        } catch { present(error) }
    }

    private func mouseResetRow(_ tool: MouseResetTool, editable: Bool) -> NSView {
        let applicationURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: tool.identifier)
        let image = NSImageView()
        if let applicationURL {
            image.image = NSWorkspace.shared.icon(forFile: applicationURL.path)
        } else {
            image.image = NSImage(systemSymbolName: "app", accessibilityDescription: nil)
        }
        image.imageScaling = .scaleProportionallyUpOrDown
        image.setAccessibilityElement(false)
        image.widthAnchor.constraint(equalToConstant: 24).isActive = true
        image.heightAnchor.constraint(equalToConstant: 24).isActive = true
        let name = NSTextField(labelWithString: tool.name)
        name.lineBreakMode = .byTruncatingMiddle
        name.toolTip = applicationURL?.path ?? tool.identifier
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let remove = NSButton()
        remove.image = NSImage(systemSymbolName: "trash", accessibilityDescription: nil)
        remove.imagePosition = .imageOnly
        remove.isBordered = false
        remove.contentTintColor = .systemRed
        remove.target = self
        remove.action = #selector(removeMouseResetApplication(_:))
        remove.identifier = NSUserInterfaceItemIdentifier(tool.identifier)
        remove.toolTip = localizedFormat("mouse.settings.remove", tool.name)
        remove.setAccessibilityLabel(remove.toolTip)
        remove.isEnabled = editable
        remove.widthAnchor.constraint(equalToConstant: 28).isActive = true
        remove.heightAnchor.constraint(equalToConstant: 28).isActive = true
        let row = NSStackView(views: [image, name, spacer, remove])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 8
        row.heightAnchor.constraint(equalToConstant: 44).isActive = true
        return row
    }

    @objc private func addMouseResetApplications() {
        guard !lifecycle.terminationRequested, !lifecycle.isActive(.mouseReset), let window = view.window else {
            return
        }
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.applicationBundle]
        picker.canChooseDirectories = false
        picker.canChooseFiles = true
        picker.allowsMultipleSelection = true
        picker.directoryURL = URL(fileURLWithPath: "/Applications")
        picker.prompt = localized("mouse.settings.add")
        picker.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .OK,
                !self.lifecycle.terminationRequested, !self.lifecycle.isActive(.mouseReset)
            else { return }
            do {
                let selected: [MouseResetTool]
                do { selected = try picker.urls.map { try MouseResetTool(applicationURL: $0) } } catch {
                    throw CocoaError(
                        .fileReadCorruptFile,
                        userInfo: [NSLocalizedDescriptionKey: localized("mouse.settings.invalid")])
                }
                var tools = try self.mouseResetPreferences.load()
                for tool in selected where !tools.contains(where: { $0.identifier == tool.identifier }) {
                    tools.append(tool)
                }
                try self.mouseResetPreferences.save(tools)
                self.refresh()
            } catch { self.present(error) }
        }
    }

    @objc private func removeMouseResetApplication(_ sender: NSButton) {
        guard !lifecycle.terminationRequested, !lifecycle.isActive(.mouseReset), let identifier = sender.identifier
        else {
            return
        }
        do {
            let tools = try mouseResetPreferences.load().filter { $0.identifier != identifier.rawValue }
            try mouseResetPreferences.save(tools)
            refresh()
        } catch { present(error) }
    }

    private func showGeneral() {
        let languages = NSPopUpButton()
        languages.identifier = NSUserInterfaceItemIdentifier("application-settings.language")
        languages.target = self
        languages.action = #selector(changeLanguage(_:))
        for language in ApplicationLanguage.allCases {
            languages.addItem(withTitle: language == .system ? localized("language.system") : language.nativeName)
            languages.lastItem?.representedObject = language.rawValue
            if language == languagePreferences.selection { languages.select(languages.lastItem) }
        }
        languages.setAccessibilityLabel(localized("language.label"))
        addSection(
            localized("settings.language"),
            rows: [
                settingRow(
                    localized("language.label"),
                    subtitle: localized("language.restart.help"),
                    control: languages)
            ])
        addSection(localized("settings.startup"), rows: startupRows())
        addSection(localized("settings.updates"), rows: updateRows())
    }

    @objc private func openInputMonitoring() {
        guard !lifecycle.terminationRequested else { return }
        CGRequestListenEventAccess()
        dock.refresh()
        if dock.status == .inputMonitoringRequired,
            let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")
        {
            NSWorkspace.shared.open(url)
        }
    }

    private func startupRows() -> [NSView] {
        // Fresh installs, reinstalls, and ad-hoc re-signed builds have no BTM record yet, so
        // SMAppService.mainApp.status reports .notFound. Keep the toggle enabled so users can register.
        var rows = [
            settingRow(
                localized("login.launch"),
                control: toggle(
                    localized("login.launch"), enabled: loginStatus == .enabled || loginStatus == .requiresApproval,
                    action: #selector(changeLaunchAtLogin(_:)),
                    available: !lifecycle.terminationRequested))
        ]
        if loginStatus == .requiresApproval {
            rows.append(
                noticeRow(
                    localized("login.pending"), color: .systemOrange,
                    action: button(localized("login.approve"), action: #selector(approveLogin))))
        }
        return rows
    }

    private func updateRows() -> [NSView] {
        let picker = NSPopUpButton()
        picker.identifier = NSUserInterfaceItemIdentifier("application-settings.update-schedule")
        picker.target = self
        picker.action = #selector(changeUpdateSchedule(_:))
        picker.isEnabled = updates.isAvailable && !lifecycle.terminationRequested
        picker.setAccessibilityLabel(localized("update.schedule.title"))
        let groups: [[UpdateCheckSchedule]] = [
            [.onLaunch],
            [.daily, .weekly, .monthly],
            [.never],
        ]
        for (groupIndex, group) in groups.enumerated() {
            if groupIndex > 0 { picker.menu?.addItem(.separator()) }
            for schedule in group {
                let title: String
                switch schedule {
                case .onLaunch: title = localized("update.schedule.onLaunch")
                case .daily: title = localized("update.schedule.daily")
                case .weekly: title = localized("update.schedule.weekly")
                case .monthly: title = localized("update.schedule.monthly")
                case .never: title = localized("update.schedule.never")
                }
                picker.addItem(withTitle: title)
                picker.lastItem?.representedObject = schedule.rawValue
                if schedule == updates.checkSchedule { picker.select(picker.lastItem) }
            }
        }
        let controlsEnabled = updates.isAvailable && !lifecycle.terminationRequested
        let autoInstallAvailable = controlsEnabled && updates.checkSchedule != .never
        let autoInstallToggle = toggle(
            localized("update.autoInstall.title"),
            enabled: updates.checkSchedule != .never && updates.automaticallyInstallsUpdates,
            action: #selector(changeAutoInstallUpdates(_:)),
            available: autoInstallAvailable
        )
        var rows = [
            settingRow(
                localized("update.schedule.title"),
                subtitle: localized("update.schedule.help"),
                control: picker),
            settingRow(
                localized("update.autoInstall.title"),
                subtitle: localized("update.autoInstall.help"),
                control: autoInstallToggle),
        ]
        if let status = updates.status { rows.append(noticeRow(status, color: .systemRed)) }
        return rows
    }

    func onboardingRows(for step: OnboardingStep) -> [NSView] {
        switch step {
        case .welcome, .complete: return []
        case .permissions:
            var rows =
                permissionRows() + [
                    settingRow(localized("settings.finder.actions"), control: finderPermissionControl())
                ]
            if let error = memoryPanel.permissionError { rows.append(noticeRow(error, color: .systemRed)) }
            if case .failed(let message) = finderAutomation.state {
                rows.append(noticeRow(message, color: .systemRed))
            }
            if let message = finderStatusMessage { rows.append(noticeRow(message, color: .systemRed)) }
            return rows
        case .finder:
            var rows: [NSView] = []
            if let configuration = finder.configuration {
                for action in FinderAction.allCases {
                    let key: String
                    switch action {
                    case .airDrop: key = "finder.airdrop.toggle"
                    case .terminal: key = "finder.terminal.toggle"
                    case .copyPath: key = "finder.copyPath.toggle"
                    case .move: key = "finder.move.toggle"
                    case .newTextFile: key = "finder.newTextFile.toggle"
                    }
                    let control = toggle(
                        localized(key), enabled: configuration.isEnabled(action),
                        action: #selector(changeOnboardingFinder(_:)),
                        available: !finder.isBusy && !lifecycle.terminationRequested)
                    control.identifier = NSUserInterfaceItemIdentifier(action.rawValue)
                    rows.append(settingRow(localized(key), control: control))
                }
            } else {
                rows.append(settingRow(localized("settings.finder.actions"), control: finderPermissionControl()))
                if let message = finderStatusMessage { rows.append(noticeRow(message, color: .systemRed)) }
            }
            if let message = finder.moveAuthorizationError { rows.append(noticeRow(message, color: .systemRed)) }
            if let message = finder.newTextFileAuthorizationError {
                rows.append(noticeRow(message, color: .systemRed))
            }
            return rows
        case .preferences:
            var rows = startupRows() + updateRows()
            if case .disabled = updates.state { rows.append(noticeRow(localized("onboarding.updates.disabled"))) }
            rows.append(noticeRow(localized("onboarding.menu.help")))
            return rows
        }
    }

    @objc private func changeOnboardingFinder(_ sender: NSSwitch) {
        guard !lifecycle.terminationRequested else { return }
        guard let identifier = sender.identifier, let action = FinderAction(rawValue: identifier.rawValue) else {
            preconditionFailure("Onboarding switches must identify a Finder action")
        }
        let sourceWindow = sender.window
        do {
            try finder.setEnabled(sender.state == .on, for: action)
            refresh()
        } catch {
            refresh()
            present(error, in: sourceWindow)
        }
    }

    private func permissionRows() -> [NSView] {
        let accessibilityStatus: PermissionGuidance.Status
        let automationStatus: PermissionGuidance.Status
        switch memoryPanel.permissionStatus {
        case .unchecked:
            accessibilityStatus = .checking
            automationStatus = .checking
        case .granted:
            accessibilityStatus = .granted
            automationStatus = .granted
        case .required(.accessibility):
            accessibilityStatus = .notGranted
            automationStatus = .unknown
        case .required(.automation):
            accessibilityStatus = .granted
            automationStatus = .notGranted
        case .failed:
            accessibilityStatus = .unknown
            automationStatus = .unknown
        }
        let automationState =
            memoryPanel.automationGranted.map {
                $0 ? PermissionGuidance.Status.granted : .notGranted
            } ?? automationStatus
        return [
            settingRow(
                permissionGuidance.accessibilityTitle,
                control: permissionControl(status: accessibilityStatus, action: #selector(openAccessibility(_:)))),
            settingRow(
                localized("permissions.systemEvents.title"),
                control: permissionControl(status: automationState, action: #selector(openAutomation(_:)))),
            settingRow(
                localized("permissions.finderAutomation.title"),
                control: permissionControl(status: finderAutomationStatus, action: #selector(openFinderAutomation(_:)))),
        ]
    }

    private func showPermissions() {
        var rows =
            permissionRows() + [
                settingRow(localized("settings.finder.actions"), control: finderPermissionControl())
            ]
        let dockTitle = localized("dock.middleClick.title")
        switch dock.status {
        case .disabled, .running, .suspended:
            break
        case .accessibilityRequired:
            // Top Accessibility row already provides the Authorize button; only add context here.
            rows.append(noticeRow("\(dockTitle): \(dock.status.title)", color: .systemOrange))
        case .inputMonitoringRequired:
            rows.append(
                noticeRow(
                    "\(dockTitle): \(dock.status.title)", color: .systemOrange,
                    action: button(localized("permissions.authorize"), action: #selector(openInputMonitoring))))
        case .unavailable, .quitRejected:
            rows.append(noticeRow("\(dockTitle): \(dock.status.title)", color: .systemRed))
        }
        addSection(localized("settings.permissions"), rows: rows)
        if let error = memoryPanel.error ?? memoryPanel.permissionError { addDescription(error) }
        if case .failed(let message) = finderAutomation.state { addDescription(message) }
        if let message = finder.moveAuthorizationError { addDescription(message) }
        if let message = finder.newTextFileAuthorizationError { addDescription(message) }
        if let message = finderStatusMessage { addDescription(message) }
    }

    private var finderStatusMessage: String? {
        switch finder.state {
        case .missing: localized("finder.install.help")
        case .invalidConfiguration(let message): localized("finder.configuration.invalid") + "\n" + message
        case .failed(let message): message
        case .checking, .enabled, .disabled, .unregistered: nil
        }
    }

    private var finderAutomationStatus: PermissionGuidance.Status {
        switch finderAutomation.state {
        case .unchecked: .unknown
        case .checking: .checking
        case .granted: .granted
        case .required: .notGranted
        case .failed: .unknown
        }
    }

    private func permissionControl(status: PermissionGuidance.Status, action: Selector) -> NSView {
        let control = button("", action: action)
        permissionGuidance.configure(control, status: status)
        if case .granted = status { return grantedStatus(control.title) }
        if case .notGranted = status {
            control.bezelColor = .controlAccentColor
            control.contentTintColor = nil
        }
        control.isEnabled =
            !lifecycle.terminationRequested && !memoryPanel.isOpening && !memoryPanel.isCheckingPermissions
        if case .checking = status { control.isEnabled = false }
        return control
    }

    private func finderPermissionControl() -> NSView {
        let control: NSButton
        switch finder.state {
        case .enabled: return grantedStatus(localized("finder.enabled"))
        case .checking:
            control = button("", action: #selector(enableFinder))
            permissionGuidance.configure(control, status: .checking)
            control.isEnabled = false
            return control
        case .missing: control = button(localized("finder.show.app"), action: #selector(showApplication))
        case .unregistered, .disabled:
            control = button(localized("finder.enable"), action: #selector(enableFinder))
            control.bezelColor = .controlAccentColor
        case .invalidConfiguration:
            control = button(localized("finder.configuration.restore"), action: #selector(restoreFinder(_:)))
            control.bezelColor = .controlAccentColor
        case .failed: control = button(localized("finder.retry"), action: #selector(checkFinder))
        }
        control.isEnabled = !finder.isBusy && !lifecycle.terminationRequested
        return control
    }

    private func grantedStatus(_ title: String) -> NSView {
        let image = NSImageView()
        image.image = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: nil)
        image.contentTintColor = .systemGreen
        image.setAccessibilityElement(false)
        let label = NSTextField(labelWithString: title)
        label.textColor = .systemGreen
        let status = NSStackView(views: [image, label])
        status.orientation = .horizontal
        status.alignment = .centerY
        status.spacing = 5
        return status
    }

    func refreshPermissionStatus(forOnboarding: Bool = false) {
        guard selectedCategory == .permissions || forOnboarding, !lifecycle.terminationRequested else { return }
        Task {
            await memoryPanel.refreshPermissions()
            guard !lifecycle.terminationRequested else { return }
            await finderAutomation.refresh()
            guard !lifecycle.terminationRequested else { return }
            await finder.refresh()
        }
    }

    private func showAbout() {
        guard let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
            let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        else { preconditionFailure("The application bundle must contain its version and build") }
        let icon = NSImageView(image: NSApp.applicationIconImage)
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.setAccessibilityLabel("Buckle")
        icon.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 112), icon.heightAnchor.constraint(equalToConstant: 112),
        ])
        let name = NSTextField(labelWithString: "Buckle")
        name.font = .systemFont(ofSize: 30, weight: .bold)
        name.alignment = .center
        let versionBadge = VersionBadgeView(text: "\(version) (\(build))")
        let check = button(localized("update.check"), action: #selector(checkUpdates))
        check.isEnabled = updates.canCheck
        var views: [NSView] = [icon, name, versionBadge, check]
        if let status = updates.status {
            let label = description(status)
            label.textColor = .secondaryLabelColor
            label.alignment = .center
            views.append(label)
        }
        let currentYear = max(2024, Calendar(identifier: .gregorian).component(.year, from: Date()))
        let copyrightText =
            currentYear > 2024
            ? "Copyright © 2024-\(currentYear) SlippinDylan Studio"
            : "Copyright © 2024 SlippinDylan Studio"
        let copyrightLabel = description(copyrightText)
        copyrightLabel.font = .systemFont(ofSize: 12)
        copyrightLabel.textColor = .tertiaryLabelColor
        copyrightLabel.alignment = .center
        copyrightLabel.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 10
        stack.setCustomSpacing(16, after: versionBadge)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let container = NSView()
        container.addSubview(stack)
        container.addSubview(copyrightLabel)
        contentStack.addArrangedSubview(container)
        let containerHeightConstraint = container.heightAnchor.constraint(greaterThanOrEqualToConstant: 413)
        containerHeightConstraint.priority = .defaultHigh
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            stack.topAnchor.constraint(greaterThanOrEqualTo: container.topAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: container.leadingAnchor),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: container.trailingAnchor),
            copyrightLabel.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            copyrightLabel.topAnchor.constraint(greaterThanOrEqualTo: stack.bottomAnchor, constant: 12),
            copyrightLabel.leadingAnchor.constraint(greaterThanOrEqualTo: container.leadingAnchor),
            copyrightLabel.trailingAnchor.constraint(lessThanOrEqualTo: container.trailingAnchor),
            copyrightLabel.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            containerHeightConstraint,
            container.widthAnchor.constraint(equalTo: contentStack.widthAnchor),
        ])
    }

    private func addSection(_ title: String, rows: [NSView], accessory: NSView? = nil) {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 13, weight: .semibold)
        let header = NSView()
        label.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(label)
        if let accessory {
            accessory.translatesAutoresizingMaskIntoConstraints = false
            header.addSubview(accessory)
            NSLayoutConstraint.activate([
                accessory.trailingAnchor.constraint(equalTo: header.trailingAnchor),
                accessory.centerYAnchor.constraint(equalTo: header.centerYAnchor),
                label.trailingAnchor.constraint(lessThanOrEqualTo: accessory.leadingAnchor, constant: -8),
            ])
        }
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 10),
            label.trailingAnchor.constraint(lessThanOrEqualTo: header.trailingAnchor, constant: -10),
            label.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            header.heightAnchor.constraint(equalToConstant: 24),
        ])
        contentStack.addArrangedSubview(header)
        header.widthAnchor.constraint(equalTo: contentStack.widthAnchor).isActive = true
        contentStack.setCustomSpacing(6, after: header)
        let card = ApplicationSettingsCardView(rows: rows)
        contentStack.addArrangedSubview(card)
        card.widthAnchor.constraint(equalTo: contentStack.widthAnchor).isActive = true
    }

    private func paddedRow(_ content: NSView, vertical: CGFloat = 8) -> NSView {
        // Explicit container constraints prevent NSStackView from collapsing vertical edgeInsets
        // around multiline wrapping labels.
        let container = NSView()
        content.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            content.topAnchor.constraint(equalTo: container.topAnchor, constant: vertical),
            content.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -vertical),
        ])
        return container
    }

    private func settingRow(_ title: String, subtitle: String? = nil, control: NSView) -> NSView {
        let label = description(title)
        label.alignment = .left
        label.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        let leadingView: NSView
        if let subtitle {
            let subtitleLabel = NSTextField(wrappingLabelWithString: subtitle)
            subtitleLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            subtitleLabel.textColor = .secondaryLabelColor
            subtitleLabel.alignment = .left
            subtitleLabel.isSelectable = true
            subtitleLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
            subtitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let stack = NSStackView(views: [label, subtitleLabel])
            stack.orientation = .vertical
            stack.alignment = .leading
            stack.spacing = 2
            stack.setContentHuggingPriority(.defaultLow, for: .horizontal)
            stack.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            leadingView = stack
        } else {
            label.setContentHuggingPriority(.defaultLow, for: .horizontal)
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            leadingView = label
        }
        control.setContentHuggingPriority(.required, for: .horizontal)
        control.setContentCompressionResistancePriority(.required, for: .horizontal)
        let row = NSStackView(views: [leadingView, control])
        row.orientation = .horizontal
        row.distribution = .fill
        row.alignment = .centerY
        row.spacing = 12
        return paddedRow(row, vertical: 8)
    }

    private func noticeRow(_ text: String, color: NSColor = .secondaryLabelColor, action: NSView? = nil) -> NSView {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        label.textColor = color
        label.alignment = .left
        label.isSelectable = true
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let row: NSStackView
        if let action {
            // Stack action below the message so long localized buttons do not crush text at 400pt width.
            action.setContentHuggingPriority(.required, for: .horizontal)
            action.setContentCompressionResistancePriority(.required, for: .horizontal)
            row = NSStackView(views: [label, action])
            row.orientation = .vertical
            row.alignment = .leading
            row.spacing = 8
        } else {
            row = NSStackView(views: [label])
            row.orientation = .vertical
            row.alignment = .width
        }
        return paddedRow(row, vertical: 8)
    }

    private func toggle(_ title: String, enabled: Bool, action: Selector, available: Bool = true) -> NSSwitch {
        let control = NSSwitch()
        control.controlSize = .mini
        control.state = enabled ? .on : .off
        control.target = self
        control.action = action
        control.isEnabled = available
        control.setAccessibilityLabel(title)
        return control
    }

    private func button(_ title: String, action: Selector) -> NSButton {
        let button = NSButton(title: title, target: self, action: action)
        button.bezelStyle = .rounded
        return button
    }

    private func description(_ text: String) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: 13)
        label.isSelectable = true
        return label
    }

    private func addDescription(_ text: String) {
        let label = description(text)
        label.textColor = .secondaryLabelColor
        contentStack.addArrangedSubview(label)
        label.widthAnchor.constraint(equalTo: contentStack.widthAnchor).isActive = true
    }

    @objc private func changeLaunchAtLogin(_ sender: NSSwitch) {
        let sourceWindow = sender.window
        do {
            if sender.state == .on {
                try loginItemService.register()
            } else {
                try loginItemService.unregister()
            }
            refresh()
            if loginStatus == .requiresApproval { loginItemService.openSystemSettings() }
        } catch {
            refresh()
            present(error, in: sourceWindow)
        }
    }

    @objc private func changeLanguage(_ sender: NSPopUpButton) {
        guard let identifier = sender.selectedItem?.representedObject as? String,
            let language = ApplicationLanguage(rawValue: identifier)
        else { preconditionFailure("Language menu items must identify a supported language") }
        languagePreferences.select(language)
    }

    @objc private func approveLogin() { loginItemService.openSystemSettings() }
    @objc private func changeUpdateSchedule(_ sender: NSPopUpButton) {
        guard !lifecycle.terminationRequested else { return }
        guard let rawValue = sender.selectedItem?.representedObject as? String,
            let schedule = UpdateCheckSchedule(rawValue: rawValue)
        else { preconditionFailure("Update schedule menu items must identify a supported schedule") }
        updates.setCheckSchedule(schedule)
    }
    @objc private func changeAutoInstallUpdates(_ sender: NSSwitch) {
        guard !lifecycle.terminationRequested else { return }
        updates.setAutomaticallyInstallsUpdates(sender.state == .on)
    }
    @objc private func checkUpdates() { updates.checkForUpdates() }
    func requestPermission(_ requirement: PermissionRequirement, from view: NSView) {
        guard !lifecycle.terminationRequested else { return }
        switch requirement {
        case .accessibility: permissionGuidance.showAccessibility(from: view)
        case .automation(.finder): openFinderAutomation(view)
        case .automation(.systemEvents): openAutomation(view)
        }
    }

    @objc private func openAccessibility(_ sender: NSButton) {
        guard !lifecycle.terminationRequested else { return }
        permissionGuidance.showAccessibility(from: sender)
    }
    @objc private func openAutomation(_ sender: NSView) {
        let sourceWindow = sender.window
        permissionGuidance.close()
        Task {
            do {
                try await memoryPanel.requestAutomationPermission()
                guard !lifecycle.terminationRequested else { return }
                if memoryPanel.automationGranted == false { permissionGuidance.showAutomation() }
            } catch CocoaError.userCancelled {
                return
            } catch {
                guard !lifecycle.terminationRequested else { return }
                present(error, in: sourceWindow)
            }
        }
    }
    @objc private func openFinderAutomation(_ sender: NSView) {
        let sourceWindow = sender.window
        permissionGuidance.close()
        Task {
            guard lifecycle.begin(.finderPermissions) else { return }
            defer { lifecycle.end(.finderPermissions) }
            do {
                try await finderAutomation.request()
                guard !lifecycle.terminationRequested else { return }
                if finderAutomation.state == .required { permissionGuidance.showAutomation() }
            } catch {
                guard lifecycle.shouldPresentUserActionError(error) else { return }
                present(error, in: sourceWindow)
            }
        }
    }

    @objc private func showApplication() {
        guard !lifecycle.terminationRequested else { return }
        finder.showApplication()
    }
    @objc private func enableFinder() {
        Task {
            guard !lifecycle.terminationRequested else { return }
            await finder.enable()
            guard !lifecycle.terminationRequested else { return }
            if case .disabled = finder.state { finder.openSettings() }
        }
    }
    @objc private func checkFinder() {
        Task {
            guard !lifecycle.terminationRequested else { return }
            await finder.refresh()
        }
    }
    @objc private func restoreFinder(_ sender: NSButton) {
        guard !lifecycle.terminationRequested, let window = sender.window else { return }
        let alert = NSAlert()
        alert.messageText = localized("finder.configuration.restore")
        alert.informativeText = localized("finder.configuration.restore.help")
        alert.addButton(withTitle: localized("finder.configuration.restore"))
        alert.addButton(withTitle: localized("cancel"))
        alert.beginSheetModal(for: window) { [weak self] response in
            if response == .alertFirstButtonReturn {
                Task {
                    guard let self, !self.lifecycle.terminationRequested else { return }
                    await self.finder.restoreConfiguration()
                }
            }
        }
    }

    private func present(_ error: Error, in window: NSWindow? = nil) {
        presentError(error, window ?? view.window)
    }
}

private final class SettingsDocumentView: NSView {
    override var isFlipped: Bool { true }
}

@MainActor
final class ApplicationSettingsCardView: NSView {
    override var wantsUpdateLayer: Bool { true }

    init(rows: [NSView]) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.masksToBounds = true
        var views: [NSView] = []
        for (index, row) in rows.enumerated() {
            views.append(row)
            if index < rows.count - 1 {
                let separator = NSBox()
                separator.boxType = .separator
                views.append(separator)
            }
        }
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .width
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        for row in rows { row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor.quaternarySystemFill.cgColor
        }
    }
}

@MainActor
final class VersionBadgeView: NSView {
    override var wantsUpdateLayer: Bool { true }
    private let label: NSTextField

    init(text: String) {
        label = NSTextField(labelWithString: text)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.masksToBounds = true
        setAccessibilityLabel(text)
        label.font = .systemFont(ofSize: 13)
        label.alignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: centerXAnchor),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var intrinsicContentSize: NSSize { NSSize(width: label.intrinsicContentSize.width + 18, height: 22) }

    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor.quaternarySystemFill.cgColor
        }
    }
}
