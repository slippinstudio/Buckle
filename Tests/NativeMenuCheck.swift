import AppKit
import BucklePermissionSupport
import ServiceManagement

@main
enum NativeMenuCheck {
    @MainActor static func main() async throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let lifecycle = ApplicationLifecycle()
        let mouse = MouseResetController(operations: MenuCheckMouseOperations(), lifecycle: lifecycle)
        let restart = MenuBarRestartController(
            operations: MenuCheckRestartOperations(), lifecycle: lifecycle)
        let panelOperations = MenuCheckPanelOperations()
        let panel = SystemMemoryPanel(operations: panelOperations, lifecycle: lifecycle)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer {
            do { try FileManager.default.removeItem(at: directory) } catch {
                preconditionFailure("Cannot remove test configuration: \(error)")
            }
        }
        let store = FinderConfigurationStore(directory: directory)
        let finder = FinderExtensionController(configurationStore: { store })
        try verifyUpdateStartup(in: directory.appendingPathComponent("update-startup.bundle"))
        try await verifyFinderSaveFailure(in: directory.appendingPathComponent("read-only"))
        try await verifyActionKeyIsolation(in: directory.appendingPathComponent("damaged-action-key"))
        try await verifyOnboardingFailureRouting(in: directory.appendingPathComponent("onboarding-errors"))
        try await verifyOnboardingPermissionMappingAndCallbacks(
            in: directory.appendingPathComponent("onboarding-permissions"))
        try await verifyReentrancyAndRefreshGuards(
            in: directory.appendingPathComponent("reentrancy-guards"))
        verifyOnboardingTerminationRecovery()
        verifyLoginItemNotFoundRecovery(finder: FinderExtensionController(configurationStore: { store }))
        await verifySettingsRows(finder: FinderExtensionController(configurationStore: { store }))
        var openedCategories: [ApplicationSettingsViewController.Category?] = []
        var memoryRequests = 0
        var mouseRequests = 0
        let dockSuite = "Buckle.NativeMenuCheck.Dock.\(UUID().uuidString)"
        guard let dockDefaults = UserDefaults(suiteName: dockSuite) else {
            preconditionFailure("Cannot create isolated Dock preferences")
        }
        defer { dockDefaults.removePersistentDomain(forName: dockSuite) }
        let dock = DockMiddleClickController(
            lifecycle: lifecycle, defaults: dockDefaults, accessibilityGranted: { false })
        let controller = StatusMenuController(
            memoryPanel: panel, mouseReset: mouse, menuBarRestart: restart,
            finder: finder, lifecycle: lifecycle, dock: dock,
            openMemory: { memoryRequests += 1 }, openSettings: { openedCategories.append($0) },
            resetMouse: { mouseRequests += 1 })
        let menu = NSMenu()
        controller.menuNeedsUpdate(menu)
        guard let quitActions = menu.item(withTitle: localized("dock.quit.action"))?.submenu else {
            preconditionFailure("Missing Dock action submenu")
        }
        precondition(quitActions.items.map(\.title) == [localized("dock.quit.normal"), localized("dock.quit.force")])
        precondition(quitActions.items.map(\.state) == [.on, .off])
        quitActions.performActionForItem(at: 1)
        precondition(dock.quitAction == .force)
        controller.menuNeedsUpdate(menu)
        precondition(menu.item(withTitle: localized("dock.quit.action"))?.submenu?.items.map(\.state) == [.off, .on])
        precondition(!dock.isEnabled, "Selecting an action must not enable event filtering")
        precondition(
            menu.items.filter(\.isSectionHeader).map(\.title) == [
                localized("menu.system"), localized("menu.applications"), localized("settings.finder.actions"),
            ])
        precondition(menu.items.first?.view == nil, "The primary surface must use native menu items")
        precondition(menu.item(withTitle: localized("browser.launch"))?.submenu != nil)
        precondition(menu.item(withTitle: localized("menubar.restart")) != nil)
        precondition(
            menu.item(withTitle: localized("finder.checking")) != nil, "Finder status stays in the primary menu")
        let finderItems = menu.items.filter { item in
            FinderAction.allCases.contains { $0.rawValue == item.identifier?.rawValue }
        }
        precondition(
            finderItems.count == FinderAction.allCases.count
                && finderItems.allSatisfy { !$0.isEnabled && $0.state == .mixed },
            "Unexpected Finder items: \(finderItems.map { ($0.title, $0.identifier?.rawValue, $0.state.rawValue, $0.isEnabled) })"
        )
        await finder.refresh()
        controller.menuNeedsUpdate(menu)
        for action in FinderAction.allCases {
            guard let item = menu.items.first(where: { $0.identifier?.rawValue == action.rawValue }) else {
                preconditionFailure("Missing Finder toggle")
            }
            precondition(item.isEnabled && item.state == .off)
            menu.performActionForItem(at: menu.index(of: item))
            let saved = try store.load()
            precondition(saved.isEnabled(action))
            controller.menuNeedsUpdate(menu)
            precondition(menu.items.first { $0.identifier == item.identifier }?.state == .on)
        }
        for action in FinderAction.allCases {
            guard let item = menu.items.first(where: { $0.identifier?.rawValue == action.rawValue }) else {
                preconditionFailure("Missing Finder toggle")
            }
            menu.performActionForItem(at: menu.index(of: item))
            let saved = try store.load()
            precondition(!saved.isEnabled(action))
            controller.menuNeedsUpdate(menu)
            precondition(menu.items.first { $0.identifier == item.identifier }?.state == .off)
        }
        let saved = try store.load()
        precondition(saved == FinderConfiguration(language: Bundle.main.preferredLocalizations.first))
        let dockToggle = menu.item(withTitle: localized("dock.middleClick.title"))
        guard let dockToggle else { preconditionFailure("Missing Dock middle-click toggle") }
        precondition(dockToggle.state == .off)
        menu.performActionForItem(at: menu.index(of: dockToggle))
        precondition(dock.isEnabled && dock.status == .accessibilityRequired)
        precondition(
            openedCategories.last == .some(.permissions),
            "Enabling Dock middle-click without permissions must open Settings → Permissions")
        dock.setEnabled(false)
        openedCategories.removeAll()
        invoke(localized("memory.open.system"), in: menu)
        invoke(localized("mouse.reset"), in: menu)
        invoke(localized("settings.title"), in: menu)
        precondition(memoryRequests == 1 && mouseRequests == 1)
        precondition(openedCategories.count == 1 && openedCategories[0] == nil)
        precondition(menu.item(withTitle: localized("update.check")) == nil)
        precondition(menu.item(withTitle: localized("settings.about")) == nil)
        precondition(menu.item(withTitle: localized("settings.permissions")) == nil)
        precondition(menu.items.filter { $0.keyEquivalent == "," }.count == 1)
        precondition(menu.item(withTitle: localized("settings.title"))?.keyEquivalent == ",")
        precondition(menu.item(withTitle: localized("buckle.quit"))?.keyEquivalent == "q")

        panelOperations.suspends = true
        let authorization = Task { try await panel.requestAutomationPermission() }
        while panelOperations.continuation == nil { await Task.yield() }
        controller.menuNeedsUpdate(menu)
        precondition(menu.item(withTitle: localized("memory.open.system"))?.isEnabled == false)
        panelOperations.continuation?.resume()
        try await authorization.value
        controller.menuNeedsUpdate(menu)
        precondition(menu.item(withTitle: localized("memory.open.system"))?.isEnabled == true)

        precondition(lifecycle.begin(.mouseReset))
        controller.menuNeedsUpdate(menu)
        precondition(
            menu.item(withTitle: localized("mouse.reset"))?.isEnabled == false,
            "An idle reset controller cannot start work while startup recovery owns the operation")
        lifecycle.end(.mouseReset)
        controller.menuNeedsUpdate(menu)
        precondition(menu.item(withTitle: localized("mouse.reset"))?.isEnabled == true)

        await mouse.run()
        controller.menuNeedsUpdate(menu)
        precondition(menu.item(withTitle: localized("mouse.show.progress")) != nil)
        precondition(menu.item(withTitle: localized("mouse.show.progress"))?.isEnabled == true)
        precondition(menu.item(withTitle: localized("mouse.reset")) == nil)
        mouse.dismiss()
        precondition(lifecycle.requestTermination())
        controller.menuNeedsUpdate(menu)
        precondition(menu.item(withTitle: localized("memory.open.system"))?.isEnabled == false)
        precondition(menu.item(withTitle: localized("mouse.reset"))?.isEnabled == false)
        print(
            "Native status menu actions, settings routing, grouped commands, reset results and quit gating verified without showing UI."
        )
    }

    @MainActor private static func verifyUpdateStartup(in directory: URL) throws {
        let contents = directory.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let info: [String: Any] = [
            "CFBundleIdentifier": "studio.slippindylan.Buckle.UpdateStartupCheck",
            "AppUpdaterEnabled": "YES",
            "SUFeedURL": "invalid-feed",
            "SUPublicEDKey": "invalid-key",
        ]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
        guard let bundle = Bundle(url: directory) else { preconditionFailure("Missing test bundle") }
        let unconfigured = ApplicationUpdateController(bundle: bundle)
        guard case .disabled = unconfigured.state else {
            preconditionFailure(
                "Constructing the updater must not start it before application ownership is established")
        }
        unconfigured.start()
        guard case .unconfigured = unconfigured.state else {
            preconditionFailure("Application startup must validate update configuration without opening Settings")
        }
        precondition(!unconfigured.isAvailable && !unconfigured.canCheck)
        unconfigured.start()
        guard case .unconfigured = unconfigured.state else {
            preconditionFailure("Retrying invalid startup must preserve the configuration error")
        }

        let disabled = ApplicationUpdateController()
        disabled.start()
        disabled.start()
        guard case .disabled = disabled.state else { preconditionFailure("Test-binary updates must stay disabled") }
        precondition(disabled.status == nil && !disabled.isAvailable && !disabled.canCheck)

        let lifecycle = ApplicationLifecycle()
        let panel = SystemMemoryPanel(operations: MenuCheckPanelOperations(), lifecycle: lifecycle)
        let finder = FinderExtensionController(configurationStore: { FinderConfigurationStore(directory: directory) })
        for updates in [unconfigured, disabled] {
            let settings = ApplicationSettingsViewController(
                memoryPanel: panel, finder: finder, updates: updates, lifecycle: lifecycle)
            settings.view.setFrameSize(NSSize(width: 400, height: 450))
            settings.selectCategory(.about)
            settings.view.layoutSubtreeIfNeeded()
            let views = descendants(of: settings.view)
            let labels = views.compactMap { ($0 as? NSTextField)?.stringValue }
            let checks = views.compactMap { $0 as? NSButton }.filter { $0.title == localized("update.check") }
            precondition(checks.count == 1 && !checks[0].isEnabled)
            precondition(
                labels.contains(localized("update.unconfigured")) == (updates.status != nil),
                "About must explain update configuration errors without adding a Debug-mode message")
        }
    }

    @MainActor private static func verifyFinderSaveFailure(in directory: URL) async throws {
        let store = FinderConfigurationStore(directory: directory)
        try store.save(.initial)
        let finder = FinderExtensionController(configurationStore: { store })
        await finder.refresh()
        let beforeFailure = try store.load()
        precondition(beforeFailure == FinderConfiguration(language: Bundle.main.preferredLocalizations.first))
        precondition(finder.configuration == beforeFailure)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: directory.path)
        defer {
            do { try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path) } catch
            { preconditionFailure("Cannot restore test directory permissions: \(error)") }
        }
        do {
            try finder.setEnabled(true, for: .copyPath)
            preconditionFailure("Saving to a read-only directory must throw")
        } catch CocoaError.fileWriteNoPermission {}
        let saved = try store.load()
        precondition(saved == beforeFailure && finder.configuration == beforeFailure)
        if case .failed = finder.state {
            preconditionFailure("A configuration write error must not replace the extension registration state")
        }
        await finder.refresh()
        precondition(finder.configuration == saved)
    }

    @MainActor private static func verifyActionKeyIsolation(in directory: URL) async throws {
        let store = FinderConfigurationStore(directory: directory)
        try store.save(FinderConfiguration(airDropEnabled: true, copyPathEnabled: true, moveEnabled: true))
        let keyFile = directory.appendingPathComponent("move-request.key")
        try Data().write(to: keyFile)
        let finder = FinderExtensionController(configurationStore: { store })
        await finder.refresh()
        precondition(finder.configuration != nil, "A damaged action key must not discard menu configuration")
        precondition(finder.actionAuthorizationError != nil)
        if case .failed = finder.state { preconditionFailure("An action key failure must not replace extension state") }
        try finder.setEnabled(false, for: .copyPath)
        try finder.setEnabled(false, for: .airDrop)
        precondition(finder.actionAuthorizationError != nil, "Move still depends on the damaged key")
        try finder.setEnabled(false, for: .move)
        let disabled = try store.load()
        precondition(!disabled.moveEnabled && !disabled.copyPathEnabled && !disabled.airDropEnabled)
        precondition(finder.actionAuthorizationError == nil)
        for action in [FinderAction.airDrop, .terminal, .move] {
            do {
                try finder.setEnabled(true, for: action)
                preconditionFailure("A damaged key must prevent enabling a signed action")
            } catch CocoaError.fileReadCorruptFile {}
            let afterFailure = try store.load()
            precondition(afterFailure == disabled && finder.configuration == disabled)
        }
        await finder.restoreConfiguration()
        let restored = try store.load()
        precondition(!restored.airDropEnabled && !restored.terminalEnabled && !restored.moveEnabled)
        precondition(finder.configuration != nil, "Restoring menu defaults must not depend on the action key")
        precondition(finder.actionAuthorizationError == nil)
        try FileManager.default.removeItem(at: keyFile)
        try finder.setEnabled(true, for: .copyPath)
        precondition(!FileManager.default.fileExists(atPath: keyFile.path))
        // Previously enabled AirDrop and Terminal installations need a key during refresh.
        try store.save(FinderConfiguration(airDropEnabled: true, terminalEnabled: true))
        await finder.refresh()
        _ = try store.loadActionKey()
        try FileManager.default.removeItem(at: keyFile)
        try finder.setEnabled(true, for: .terminal)
        _ = try store.loadActionKey()
    }

    @MainActor private static func verifyOnboardingFailureRouting(in directory: URL) async throws {
        let store = FinderConfigurationStore(directory: directory)
        try store.save(.initial)
        let finder = FinderExtensionController(configurationStore: { store }, stateReader: { .disabled })
        await finder.refresh()
        let lifecycle = ApplicationLifecycle()
        let panel = SystemMemoryPanel(operations: MenuCheckPanelOperations(), lifecycle: lifecycle)
        let finderAutomation = FinderAutomationPermission(query: { _ in false })
        let dockSuite = "Buckle.NativeMenuCheck.OnboardingDock.\(UUID().uuidString)"
        guard let dockDefaults = UserDefaults(suiteName: dockSuite) else {
            preconditionFailure("Cannot create isolated Dock preferences")
        }
        defer { dockDefaults.removePersistentDomain(forName: dockSuite) }
        let dock = DockMiddleClickController(
            lifecycle: lifecycle, defaults: dockDefaults, accessibilityGranted: { false })
        let guidance = PermissionGuidance(accessibilityGranted: { false })
        var errorWindows: [NSWindow?] = []
        let guide = OnboardingWindowController(
            lifecycle: lifecycle,
            memoryPanel: panel,
            finderAutomation: finderAutomation,
            finder: finder,
            updates: ApplicationUpdateController(),
            dock: dock,
            permissionGuidance: guidance,
            presentError: { _, window in errorWindows.append(window) },
            didDismiss: {},
            didComplete: {})

        let initialSteps = guide.currentSteps
        precondition(initialSteps.count == 5, "Onboarding must follow the 5-step OnboardKit flow")
        guard case .welcome = initialSteps[0].kind,
            case .permissions(let permissions) = initialSteps[1].kind,
            case .preferences(let features) = initialSteps[2].kind,
            case .preferences(let general) = initialSteps[3].kind,
            case .complete = initialSteps[4].kind
        else { preconditionFailure("Unexpected 5-step onboarding structure") }
        precondition(permissions.allowsContinueWithoutRequired)
        precondition(
            permissions.items.map(\.id) == [
                "accessibility", "finderExtension", "systemEventsAutomation", "finderAutomation",
            ])
        precondition(permissions.items[0].isRequired && permissions.items.dropFirst().allSatisfy { !$0.isRequired })
        precondition(
            permissions.items[0].actionTitle == nil,
            "Accessibility row must use the concise default grant label instead of a long custom override")
        precondition(features.items.count == FinderAction.allCases.count)
        precondition(general.items.map(\.id) == ["launchAtLogin", "language"])

        // Toggle persistence failure must reconcile state and attach errors to the onboarding window.
        try Data("invalid json".utf8).write(to: directory.appendingPathComponent("menus.json"))
        guard case .toggle(_, _, _, _, _, let toggleAction) = features.items[0] else {
            preconditionFailure("Feature step must expose Finder toggle items")
        }
        toggleAction(true)
        precondition(
            errorWindows.count == 1 && errorWindows[0] === guide.window,
            "Save failures must remain attached to the onboarding window")
        await finder.refresh()
        guard case .custom = guide.currentSteps[2].kind else {
            preconditionFailure("A damaged Finder configuration must render a custom recovery view")
        }
        guard case .permissions(let invalidPermissions) = guide.currentSteps[1].kind,
            let finderPermissionItem = invalidPermissions.items.first(where: { $0.id == "finderExtension" }),
            finderPermissionItem.actionTitle == localized("finder.configuration.restore")
        else {
            preconditionFailure("A damaged Finder configuration must expose restore action in permissions")
        }
        await finder.restoreConfiguration()
        guard case .preferences(let restoredFeatures) = guide.currentSteps[2].kind,
            restoredFeatures.items.count == FinderAction.allCases.count
        else { preconditionFailure("Restoring Finder configuration must restore feature switches") }

        let unreadableFinder = FinderExtensionController(configurationStore: { throw CocoaError(.fileReadNoPermission) }
        )
        await unreadableFinder.refresh()
        let unreadableGuide = OnboardingWindowController(
            lifecycle: lifecycle,
            memoryPanel: panel,
            finderAutomation: finderAutomation,
            finder: unreadableFinder,
            updates: ApplicationUpdateController(),
            dock: dock,
            permissionGuidance: guidance,
            didDismiss: {},
            didComplete: {})
        guard case .custom = unreadableGuide.currentSteps[2].kind,
            case .permissions(let failedPermissions) = unreadableGuide.currentSteps[1].kind,
            let failedFinderItem = failedPermissions.items.first(where: { $0.id == "finderExtension" }),
            failedFinderItem.actionTitle == localized("finder.retry")
        else { preconditionFailure("Read failures must expose the retry recovery path") }

        var showedApplicationCount = 0
        let missingFinder = FinderExtensionController(
            configurationStore: { store },
            stateReader: { .missing },
            showApplicationHandler: { showedApplicationCount += 1 })
        await missingFinder.refresh()
        let missingGuide = OnboardingWindowController(
            lifecycle: lifecycle,
            memoryPanel: panel,
            finderAutomation: finderAutomation,
            finder: missingFinder,
            updates: ApplicationUpdateController(),
            dock: dock,
            permissionGuidance: guidance,
            didDismiss: {},
            didComplete: {})
        guard case .permissions(let missingPermissions) = missingGuide.currentSteps[1].kind,
            let missingFinderItem = missingPermissions.items.first(where: { $0.id == "finderExtension" })
        else { preconditionFailure("Missing extension must still render Finder row in permissions") }
        precondition(
            missingFinderItem.status == .denied(localized("finder.install.help")),
            "Missing extension must use a clickable status instead of buttonless .unavailable")
        precondition(
            missingFinderItem.actionTitle == localized("finder.show.app"),
            "Missing extension must keep the Show App in Finder action title")
        missingFinderItem.onRequest()
        precondition(
            showedApplicationCount == 1,
            "Clicking the missing Finder extension row must invoke finder.showApplication()")
        guard case .custom = missingGuide.currentSteps[2].kind else {
            preconditionFailure("Missing extension must show the recovery view on the features step")
        }
    }

    @MainActor private static func verifyOnboardingPermissionMappingAndCallbacks(in directory: URL) async throws {
        let store = FinderConfigurationStore(directory: directory)
        try store.save(.initial)
        let finder = FinderExtensionController(configurationStore: { store })
        await finder.refresh()
        let lifecycle = ApplicationLifecycle()
        let panelOperations = MenuCheckPanelOperations()
        panelOperations.accessibilityGranted = true
        panelOperations.automationGranted = false
        let panel = SystemMemoryPanel(operations: panelOperations, lifecycle: lifecycle)
        await panel.refreshPermissions()

        let finderAnswer = MenuCheckFinderPermission()
        let finderAutomation = FinderAutomationPermission(query: { request in
            finderAnswer.requests.append(request)
            if let error = finderAnswer.errorToThrow { throw error }
            return finderAnswer.granted
        })
        let dockSuite = "Buckle.NativeMenuCheck.PermissionMappingDock.\(UUID().uuidString)"
        guard let dockDefaults = UserDefaults(suiteName: dockSuite) else {
            preconditionFailure("Cannot create isolated Dock preferences")
        }
        defer { dockDefaults.removePersistentDomain(forName: dockSuite) }
        let dock = DockMiddleClickController(
            lifecycle: lifecycle, defaults: dockDefaults, accessibilityGranted: { false })

        var events: [String] = []
        var openedGuides: [String] = []
        var presentedErrors: [(NSError, NSWindow?)] = []
        let guidance = PermissionGuidance(
            accessibilityGranted: { false },
            onOpenGuide: { permissionID, _, _ in openedGuides.append(permissionID) },
            onCloseGuide: { events.append("guidanceClosed") })
        let guide = OnboardingWindowController(
            lifecycle: lifecycle,
            memoryPanel: panel,
            finderAutomation: finderAutomation,
            finder: finder,
            updates: ApplicationUpdateController(),
            dock: dock,
            permissionGuidance: guidance,
            presentError: { error, window in presentedErrors.append((error as NSError, window)) },
            didDismiss: { events.append("didDismiss") },
            didComplete: { events.append("didComplete") })
        let window = MenuCheckOnboardingWindow(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 520),
            styleMask: [.titled, .closable], backing: .buffered, defer: false)
        guide.window = window
        window.makeKeyAndOrderFront(nil)

        // Unrequested / required automation must map to .notGranted rather than red .denied.
        func permissionItems() -> [String: OnboardPermissionItem] {
            guard case .permissions(let content) = guide.currentSteps[1].kind else {
                preconditionFailure("Step 1 must be permissions")
            }
            return Dictionary(uniqueKeysWithValues: content.items.map { ($0.id, $0) })
        }

        var items = permissionItems()
        precondition(items["systemEventsAutomation"]?.status == .notGranted)
        precondition(items["finderAutomation"]?.status == .notGranted)

        await finderAutomation.refresh()
        precondition(finderAutomation.state == .required)
        items = permissionItems()
        precondition(
            items["finderAutomation"]?.status == .notGranted,
            "Required Finder automation must map to .notGranted, not .denied")

        // Real probe failure must surface as .denied(message) only on the failing row, not on Accessibility.
        let automationError = NSError(
            domain: "Buckle.NativeMenuCheck", code: 99,
            userInfo: [NSLocalizedDescriptionKey: "automation probe failed"])
        panelOperations.errorToThrow = automationError
        await panel.refreshPermissions()
        panelOperations.errorToThrow = nil
        finderAnswer.errorToThrow = automationError
        await finderAutomation.refresh()
        items = permissionItems()
        let expectedAccessibilityStatus: OnboardPermissionStatus =
            AccessibilityTrust.isTrusted() ? .granted : .notGranted
        precondition(
            items["accessibility"]?.status == expectedAccessibilityStatus,
            "Accessibility row must not inherit automation probe failures")
        precondition(items["systemEventsAutomation"]?.status == .denied("automation probe failed"))
        precondition(items["finderAutomation"]?.status == .denied("automation probe failed"))

        // Completion and dismissal callback order: close guidance -> didDismiss -> didComplete (completion only).
        events.removeAll()
        guidance.showAccessibility(owner: .onboarding)
        events.removeAll()
        guide.handleCompleted()
        precondition(
            events == ["guidanceClosed", "didDismiss", "didComplete"],
            "Unexpected completion callback order: \(events)")

        events.removeAll()
        guidance.showAccessibility(owner: .onboarding)
        events.removeAll()
        guide.handleDismissed()
        precondition(
            events == ["guidanceClosed", "didDismiss"],
            "Unexpected dismissal callback order: \(events)")

        // Suspending or closing Onboarding while an async automation request is in flight must suppress guidance.
        window.makeKeyAndOrderFront(nil)
        openedGuides.removeAll()
        panelOperations.accessibilityGranted = true
        panelOperations.automationGranted = false
        panelOperations.suspends = true
        guard let systemEventsItem = permissionItems()["systemEventsAutomation"] else {
            preconditionFailure("Missing systemEventsAutomation item")
        }
        systemEventsItem.onRequest()
        while panelOperations.continuation == nil { await Task.yield() }
        guide.suspend()
        panelOperations.suspends = false
        panelOperations.continuation?.resume()
        panelOperations.continuation = nil
        while panel.isCheckingPermissions { await Task.yield() }
        await Task.yield()
        precondition(
            openedGuides.isEmpty,
            "Stale onboarding async request must not open guidance after suspend")

        // Invalidating Settings guidance session while an async automation request is in flight must suppress guidance.
        var settingsOpenedGuides: [String] = []
        let settingsGuidance = PermissionGuidance(
            accessibilityGranted: { false },
            onOpenGuide: { permissionID, _, _ in settingsOpenedGuides.append(permissionID) },
            onCloseGuide: {})
        let settings = ApplicationSettingsViewController(
            memoryPanel: panel, finder: finder,
            updates: ApplicationUpdateController(), lifecycle: lifecycle,
            permissionGuidance: settingsGuidance, finderAutomation: finderAutomation)
        panelOperations.suspends = true
        settings.requestPermission(.automation(.systemEvents), from: NSView())
        while panelOperations.continuation == nil { await Task.yield() }
        settings.invalidateGuidanceSession()
        panelOperations.suspends = false
        panelOperations.continuation?.resume()
        panelOperations.continuation = nil
        while panel.isCheckingPermissions { await Task.yield() }
        await Task.yield()
        precondition(
            settingsOpenedGuides.isEmpty,
            "Stale settings async request must not open guidance after session invalidation")

        // Repeated clicks on System Events automation must not cancel the in-flight request or swallow denial/errors.
        window.makeKeyAndOrderFront(nil)
        openedGuides.removeAll()
        presentedErrors.removeAll()
        panelOperations.errorToThrow = nil
        panelOperations.accessibilityGranted = true
        panelOperations.automationGranted = false
        panelOperations.suspends = true
        guard let repeatedDeniedItem = permissionItems()["systemEventsAutomation"] else {
            preconditionFailure("Missing systemEventsAutomation item")
        }
        repeatedDeniedItem.onRequest()
        precondition(
            permissionItems()["systemEventsAutomation"]?.status == .checking,
            "In-flight System Events request must mark the onboarding row as .checking")
        // Synchronous double click before the Task starts, followed by an in-flight click while suspended.
        repeatedDeniedItem.onRequest()
        while panelOperations.continuation == nil { await Task.yield() }
        precondition(
            permissionItems()["systemEventsAutomation"]?.status == .checking,
            "Suspended System Events request must keep the onboarding row disabled as .checking")
        repeatedDeniedItem.onRequest()
        panelOperations.suspends = false
        panelOperations.continuation?.resume()
        panelOperations.continuation = nil
        while panel.isCheckingPermissions { await Task.yield() }
        await Task.yield()
        precondition(
            openedGuides.count == 1 && openedGuides[0].contains("com.apple.systemevents"),
            "Repeated clicks must not swallow System Events guidance after denial: \(openedGuides)")
        precondition(presentedErrors.isEmpty)

        // Repeated clicks when the in-flight request throws must still surface the real error.
        openedGuides.removeAll()
        presentedErrors.removeAll()
        let requestFailure = NSError(
            domain: "Buckle.NativeMenuCheck", code: 101,
            userInfo: [NSLocalizedDescriptionKey: "system events launch failed"])
        panelOperations.errorToThrow = requestFailure
        panelOperations.suspends = true
        guard let repeatedErrorItem = permissionItems()["systemEventsAutomation"] else {
            preconditionFailure("Missing systemEventsAutomation item")
        }
        repeatedErrorItem.onRequest()
        repeatedErrorItem.onRequest()
        while panelOperations.continuation == nil { await Task.yield() }
        repeatedErrorItem.onRequest()
        panelOperations.suspends = false
        panelOperations.continuation?.resume()
        panelOperations.continuation = nil
        while panel.isCheckingPermissions { await Task.yield() }
        await Task.yield()
        panelOperations.errorToThrow = nil
        precondition(
            presentedErrors.count == 1 && presentedErrors[0].0.code == requestFailure.code
                && presentedErrors[0].1 === window,
            "Repeated clicks must not swallow System Events request errors")

        // Enabling Finder extension closes an open companion guide for the current host before async work starts.
        var enableContinuation: CheckedContinuation<FinderExtensionController.State, Error>?
        let asyncFinder = FinderExtensionController(
            configurationStore: { store },
            stateReader: { .disabled },
            enableHandler: {
                try await withCheckedThrowingContinuation { enableContinuation = $0 }
            })
        await asyncFinder.refresh()
        events.removeAll()
        openedGuides.removeAll()
        let finderGuide = OnboardingWindowController(
            lifecycle: lifecycle,
            memoryPanel: panel,
            finderAutomation: finderAutomation,
            finder: asyncFinder,
            updates: ApplicationUpdateController(),
            dock: dock,
            permissionGuidance: guidance,
            didDismiss: {},
            didComplete: {})
        finderGuide.window = window
        window.makeKeyAndOrderFront(nil)
        guidance.showAccessibility(owner: .onboarding)
        events.removeAll()
        openedGuides.removeAll()
        guard case .permissions(let finderPermissions) = finderGuide.currentSteps[1].kind,
            let enableFinderItem = finderPermissions.items.first(where: { $0.id == "finderExtension" })
        else { preconditionFailure("Missing finderExtension item") }
        enableFinderItem.onRequest()
        precondition(
            events == ["guidanceClosed"],
            "Onboarding Finder enable must close its open guidance before async enable completes")
        while enableContinuation == nil { await Task.yield() }
        enableContinuation?.resume(returning: .disabled)
        enableContinuation = nil
        while asyncFinder.isBusy { await Task.yield() }
        await Task.yield()
        precondition(
            openedGuides.count == 1,
            "Finder enable that stays disabled must open Finder extension guidance")

        var settingsCloseEvents = 0
        var settingsEnableContinuation: CheckedContinuation<FinderExtensionController.State, Error>?
        let settingsAsyncFinder = FinderExtensionController(
            configurationStore: { store },
            stateReader: { .disabled },
            enableHandler: {
                try await withCheckedThrowingContinuation { settingsEnableContinuation = $0 }
            })
        await settingsAsyncFinder.refresh()
        let settingsEnableGuidance = PermissionGuidance(
            accessibilityGranted: { false },
            onOpenGuide: { _, _, _ in },
            onCloseGuide: { settingsCloseEvents += 1 })
        let settingsForFinder = ApplicationSettingsViewController(
            memoryPanel: panel, finder: settingsAsyncFinder,
            updates: ApplicationUpdateController(), lifecycle: lifecycle,
            permissionGuidance: settingsEnableGuidance, finderAutomation: finderAutomation)
        settingsForFinder.selectCategory(.permissions)
        settingsEnableGuidance.showAccessibility(owner: .settings)
        settingsCloseEvents = 0
        guard
            let enableButton = descendants(of: settingsForFinder.view).compactMap({ $0 as? NSButton })
                .first(where: { $0.action == NSSelectorFromString("enableFinder") })
        else { preconditionFailure("Missing Settings enableFinder button") }
        enableButton.performClick(nil)
        precondition(
            settingsCloseEvents == 1,
            "Settings enableFinder must close its open guidance before async enable completes")
        while settingsEnableContinuation == nil { await Task.yield() }
        settingsEnableContinuation?.resume(returning: .enabled)
        settingsEnableContinuation = nil
        while settingsAsyncFinder.isBusy { await Task.yield() }

        // Cross-window race: Settings opening a new guide invalidates an earlier in-flight Onboarding request.
        var sharedOpenedGuides: [(String, PermissionGuidanceOwner)] = []
        let sharedGuidance = PermissionGuidance(
            accessibilityGranted: { false },
            onOpenGuide: { permissionID, owner, _ in sharedOpenedGuides.append((permissionID, owner)) },
            onCloseGuide: {})
        let sharedOnboarding = OnboardingWindowController(
            lifecycle: lifecycle,
            memoryPanel: panel,
            finderAutomation: finderAutomation,
            finder: finder,
            updates: ApplicationUpdateController(),
            dock: dock,
            permissionGuidance: sharedGuidance,
            didDismiss: {},
            didComplete: {})
        sharedOnboarding.window = window
        window.makeKeyAndOrderFront(nil)
        let sharedSettings = ApplicationSettingsViewController(
            memoryPanel: panel, finder: finder,
            updates: ApplicationUpdateController(), lifecycle: lifecycle,
            permissionGuidance: sharedGuidance, finderAutomation: finderAutomation)
        panelOperations.accessibilityGranted = true
        panelOperations.automationGranted = false
        panelOperations.suspends = true
        guard case .permissions(let sharedPermissions) = sharedOnboarding.currentSteps[1].kind,
            let sharedSystemEventsItem = sharedPermissions.items.first(where: { $0.id == "systemEventsAutomation" })
        else { preconditionFailure("Missing shared onboarding systemEventsAutomation item") }
        sharedSystemEventsItem.onRequest()
        while panelOperations.continuation == nil { await Task.yield() }
        sharedSettings.requestPermission(.accessibility, from: NSView())
        panelOperations.suspends = false
        panelOperations.continuation?.resume()
        panelOperations.continuation = nil
        while panel.isCheckingPermissions { await Task.yield() }
        await Task.yield()
        precondition(
            sharedOpenedGuides.count == 1 && sharedOpenedGuides[0].1 == .settings,
            "Earlier onboarding request must not replace a newer guide opened from Settings: \(sharedOpenedGuides)")
    }

    @MainActor private static func verifyReentrancyAndRefreshGuards(in directory: URL) async throws {
        let store = FinderConfigurationStore(directory: directory)
        try store.save(.initial)
        let lifecycle = ApplicationLifecycle()
        let dockSuite = "Buckle.NativeMenuCheck.ReentrancyDock.\(UUID().uuidString)"
        guard let dockDefaults = UserDefaults(suiteName: dockSuite) else {
            preconditionFailure("Cannot create isolated Dock preferences")
        }
        defer { dockDefaults.removePersistentDomain(forName: dockSuite) }
        let dock = DockMiddleClickController(
            lifecycle: lifecycle, defaults: dockDefaults, accessibilityGranted: { false })
        let window = MenuCheckOnboardingWindow(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 520),
            styleMask: [.titled, .closable], backing: .buffered, defer: false)

        // 1. Onboarding & Settings Finder Automation synchronous double-click and in-flight click guards.
        var finderQueryCalls = 0
        var finderQueryContinuation: CheckedContinuation<Bool, Error>?
        let suspendingFinderAutomation = FinderAutomationPermission(query: { _ in
            finderQueryCalls += 1
            return try await withCheckedThrowingContinuation { finderQueryContinuation = $0 }
        })
        let panelOperations = MenuCheckPanelOperations()
        panelOperations.accessibilityGranted = true
        panelOperations.automationGranted = false
        let panel = SystemMemoryPanel(operations: panelOperations, lifecycle: lifecycle)
        let stableFinder = FinderExtensionController(configurationStore: { store }, stateReader: { .enabled })
        await stableFinder.refresh()

        var openedGuides: [String] = []
        var presentedErrors: [(NSError, NSWindow?)] = []
        let guidance = PermissionGuidance(
            accessibilityGranted: { false },
            onOpenGuide: { permissionID, _, _ in openedGuides.append(permissionID) },
            onCloseGuide: {})
        let guide = OnboardingWindowController(
            lifecycle: lifecycle,
            memoryPanel: panel,
            finderAutomation: suspendingFinderAutomation,
            finder: stableFinder,
            updates: ApplicationUpdateController(),
            dock: dock,
            permissionGuidance: guidance,
            presentError: { error, errorWindow in presentedErrors.append((error as NSError, errorWindow)) },
            didDismiss: {},
            didComplete: {})
        guide.window = window
        window.makeKeyAndOrderFront(nil)

        func permissionItems(of controller: OnboardingWindowController) -> [String: OnboardPermissionItem] {
            guard case .permissions(let content) = controller.currentSteps[1].kind else {
                preconditionFailure("Step 1 must be permissions")
            }
            return Dictionary(uniqueKeysWithValues: content.items.map { ($0.id, $0) })
        }

        guard let onboardingFinderAutoItem = permissionItems(of: guide)["finderAutomation"] else {
            preconditionFailure("Missing finderAutomation item")
        }
        onboardingFinderAutoItem.onRequest()
        precondition(
            lifecycle.isActive(.finderPermissions),
            "Onboarding Finder automation must acquire .finderPermissions synchronously before yielding")
        precondition(
            permissionItems(of: guide)["finderAutomation"]?.status == .checking,
            "Onboarding Finder automation row must immediately enter .checking")
        // Synchronous double click before the Task runs, followed by a click while suspended.
        onboardingFinderAutoItem.onRequest()
        while finderQueryContinuation == nil { await Task.yield() }
        onboardingFinderAutoItem.onRequest()
        precondition(finderQueryCalls == 1, "Repeated clicks must not start concurrent Finder automation queries")
        finderQueryContinuation?.resume(returning: false)
        finderQueryContinuation = nil
        while lifecycle.isActive(.finderPermissions) { await Task.yield() }
        await Task.yield()
        precondition(
            openedGuides.count == 1 && openedGuides[0].contains("com.apple.finder"),
            "Repeated clicks must not invalidate Onboarding Finder automation guidance: \(openedGuides)")
        precondition(
            permissionItems(of: guide)["finderAutomation"]?.status == .notGranted,
            "Onboarding Finder automation row must exit .checking once request finishes")

        // Onboarding Finder automation error path under repeated clicks.
        openedGuides.removeAll()
        presentedErrors.removeAll()
        let finderAutoError = NSError(
            domain: "Buckle.NativeMenuCheck", code: 202,
            userInfo: [NSLocalizedDescriptionKey: "finder automation failed"])
        guard let onboardingFinderAutoErrorItem = permissionItems(of: guide)["finderAutomation"] else {
            preconditionFailure("Missing finderAutomation item")
        }
        onboardingFinderAutoErrorItem.onRequest()
        onboardingFinderAutoErrorItem.onRequest()
        while finderQueryContinuation == nil { await Task.yield() }
        onboardingFinderAutoErrorItem.onRequest()
        finderQueryContinuation?.resume(throwing: finderAutoError)
        finderQueryContinuation = nil
        while lifecycle.isActive(.finderPermissions) { await Task.yield() }
        await Task.yield()
        precondition(
            presentedErrors.count == 1 && presentedErrors[0].0.code == finderAutoError.code
                && presentedErrors[0].1 === window,
            "Repeated clicks must not swallow Onboarding Finder automation errors")
        precondition(permissionItems(of: guide)["finderAutomation"]?.status == .denied("finder automation failed"))

        // Settings openFinderAutomation synchronous double-click & in-flight click guard.
        var settingsOpenedGuides: [String] = []
        var settingsPresentedErrors: [NSError] = []
        let settingsGuidance = PermissionGuidance(
            accessibilityGranted: { false },
            onOpenGuide: { permissionID, _, _ in settingsOpenedGuides.append(permissionID) },
            onCloseGuide: {})
        let settings = ApplicationSettingsViewController(
            memoryPanel: panel, finder: stableFinder,
            updates: ApplicationUpdateController(), lifecycle: lifecycle,
            permissionGuidance: settingsGuidance, finderAutomation: suspendingFinderAutomation,
            presentError: { error, _ in settingsPresentedErrors.append(error as NSError) })
        let queriesBeforeSettings = finderQueryCalls
        settings.requestPermission(.automation(.finder), from: NSView())
        precondition(
            lifecycle.isActive(.finderPermissions),
            "Settings Finder automation must acquire .finderPermissions synchronously")
        settings.requestPermission(.automation(.finder), from: NSView())
        while finderQueryContinuation == nil { await Task.yield() }
        settings.requestPermission(.automation(.finder), from: NSView())
        precondition(finderQueryCalls == queriesBeforeSettings + 1)
        finderQueryContinuation?.resume(returning: false)
        finderQueryContinuation = nil
        while lifecycle.isActive(.finderPermissions) { await Task.yield() }
        await Task.yield()
        precondition(
            settingsOpenedGuides.count == 1 && settingsOpenedGuides[0].contains("com.apple.finder"),
            "Repeated clicks must not invalidate Settings Finder automation guidance: \(settingsOpenedGuides)")

        // 2. Settings openAutomation (System Events) synchronous double-click & in-flight click guard.
        settingsOpenedGuides.removeAll()
        settingsPresentedErrors.removeAll()
        panelOperations.errorToThrow = nil
        panelOperations.accessibilityGranted = true
        panelOperations.automationGranted = false
        panelOperations.suspends = true
        let panelRequestsBefore = panelOperations.requests.count
        settings.requestPermission(.automation(.systemEvents), from: NSView())
        settings.requestPermission(.automation(.systemEvents), from: NSView())
        while panelOperations.continuation == nil { await Task.yield() }
        settings.requestPermission(.automation(.systemEvents), from: NSView())
        precondition(panelOperations.requests.count == panelRequestsBefore + 1)
        panelOperations.suspends = false
        panelOperations.continuation?.resume()
        panelOperations.continuation = nil
        while panel.isCheckingPermissions { await Task.yield() }
        await Task.yield()
        precondition(
            settingsOpenedGuides.count == 1 && settingsOpenedGuides[0].contains("com.apple.systemevents"),
            "Repeated clicks must not invalidate Settings System Events guidance: \(settingsOpenedGuides)")

        // Settings openAutomation error path under repeated clicks.
        settingsOpenedGuides.removeAll()
        settingsPresentedErrors.removeAll()
        let settingsAutoError = NSError(
            domain: "Buckle.NativeMenuCheck", code: 203,
            userInfo: [NSLocalizedDescriptionKey: "settings system events failed"])
        panelOperations.errorToThrow = settingsAutoError
        panelOperations.suspends = true
        settings.requestPermission(.automation(.systemEvents), from: NSView())
        settings.requestPermission(.automation(.systemEvents), from: NSView())
        while panelOperations.continuation == nil { await Task.yield() }
        settings.requestPermission(.automation(.systemEvents), from: NSView())
        panelOperations.suspends = false
        panelOperations.continuation?.resume()
        panelOperations.continuation = nil
        while panel.isCheckingPermissions { await Task.yield() }
        await Task.yield()
        panelOperations.errorToThrow = nil
        precondition(
            settingsPresentedErrors.count == 1 && settingsPresentedErrors[0].code == settingsAutoError.code,
            "Repeated clicks must not swallow Settings System Events errors")

        // 3. Onboarding requestFinderExtension synchronous double-click & in-flight click guard.
        var onboardingEnableCalls = 0
        var onboardingEnableContinuation: CheckedContinuation<FinderExtensionController.State, Error>?
        let onboardingAsyncFinder = FinderExtensionController(
            configurationStore: { store },
            stateReader: { .disabled },
            enableHandler: {
                onboardingEnableCalls += 1
                return try await withCheckedThrowingContinuation { onboardingEnableContinuation = $0 }
            })
        await onboardingAsyncFinder.refresh()
        openedGuides.removeAll()
        let finderGuide = OnboardingWindowController(
            lifecycle: lifecycle,
            memoryPanel: panel,
            finderAutomation: FinderAutomationPermission(query: { _ in false }),
            finder: onboardingAsyncFinder,
            updates: ApplicationUpdateController(),
            dock: dock,
            permissionGuidance: guidance,
            didDismiss: {},
            didComplete: {})
        finderGuide.window = window
        window.makeKeyAndOrderFront(nil)
        guard let onboardingEnableItem = permissionItems(of: finderGuide)["finderExtension"] else {
            preconditionFailure("Missing finderExtension item")
        }
        onboardingEnableItem.onRequest()
        precondition(
            onboardingAsyncFinder.isBusy && onboardingAsyncFinder.isEnabling,
            "Onboarding Finder enable must reserve enabling state synchronously")
        precondition(
            permissionItems(of: finderGuide)["finderExtension"]?.status == .checking,
            "Onboarding Finder extension row must synchronously enter .checking on explicit enable")
        // Double-click synchronously before Task runs and while pluginkit is suspended.
        onboardingEnableItem.onRequest()
        while onboardingEnableContinuation == nil { await Task.yield() }
        onboardingEnableItem.onRequest()
        for _ in 0..<4 { await Task.yield() }
        precondition(onboardingEnableCalls == 1, "Double-click must not invoke enableHandler twice")
        precondition(
            openedGuides.isEmpty,
            "Double-click must not prematurely open Finder extension guidance before enable finishes")
        onboardingEnableContinuation?.resume(returning: .enabled)
        onboardingEnableContinuation = nil
        while onboardingAsyncFinder.isBusy { await Task.yield() }
        await Task.yield()
        precondition(openedGuides.isEmpty, "Successful Finder enable must not open guidance")
        precondition(permissionItems(of: finderGuide)["finderExtension"]?.status == .granted)

        // When enable finishes still disabled after double-click, guidance must open once afterward.
        var onboardingDisabledCalls = 0
        var onboardingDisabledContinuation: CheckedContinuation<FinderExtensionController.State, Error>?
        let onboardingDisabledFinder = FinderExtensionController(
            configurationStore: { store },
            stateReader: { .disabled },
            enableHandler: {
                onboardingDisabledCalls += 1
                return try await withCheckedThrowingContinuation { onboardingDisabledContinuation = $0 }
            })
        await onboardingDisabledFinder.refresh()
        openedGuides.removeAll()
        let disabledFinderGuide = OnboardingWindowController(
            lifecycle: lifecycle,
            memoryPanel: panel,
            finderAutomation: FinderAutomationPermission(query: { _ in false }),
            finder: onboardingDisabledFinder,
            updates: ApplicationUpdateController(),
            dock: dock,
            permissionGuidance: guidance,
            didDismiss: {},
            didComplete: {})
        disabledFinderGuide.window = window
        window.makeKeyAndOrderFront(nil)
        guard let disabledEnableItem = permissionItems(of: disabledFinderGuide)["finderExtension"] else {
            preconditionFailure("Missing finderExtension item")
        }
        disabledEnableItem.onRequest()
        disabledEnableItem.onRequest()
        while onboardingDisabledContinuation == nil { await Task.yield() }
        for _ in 0..<4 { await Task.yield() }
        precondition(onboardingDisabledCalls == 1 && openedGuides.isEmpty)
        onboardingDisabledContinuation?.resume(returning: .disabled)
        onboardingDisabledContinuation = nil
        while onboardingDisabledFinder.isBusy { await Task.yield() }
        await Task.yield()
        precondition(
            openedGuides == [PermissionGuidance.finderExtensionPermission.id],
            "Finder enable remaining disabled after double-click must open guidance once: \(openedGuides)")

        // 4. Settings enableFinder synchronous double-click & in-flight click guard.
        var settingsEnableCalls = 0
        var settingsEnableContinuation: CheckedContinuation<FinderExtensionController.State, Error>?
        let settingsAsyncFinder = FinderExtensionController(
            configurationStore: { store },
            stateReader: { .disabled },
            enableHandler: {
                settingsEnableCalls += 1
                return try await withCheckedThrowingContinuation { settingsEnableContinuation = $0 }
            })
        await settingsAsyncFinder.refresh()
        settingsOpenedGuides.removeAll()
        let settingsForFinder = ApplicationSettingsViewController(
            memoryPanel: panel, finder: settingsAsyncFinder,
            updates: ApplicationUpdateController(), lifecycle: lifecycle,
            permissionGuidance: settingsGuidance, finderAutomation: FinderAutomationPermission(query: { _ in false }))
        settingsForFinder.selectCategory(.permissions)
        guard
            let enableButton = descendants(of: settingsForFinder.view).compactMap({ $0 as? NSButton })
                .first(where: { $0.action == NSSelectorFromString("enableFinder") })
        else { preconditionFailure("Missing Settings enableFinder button") }
        enableButton.performClick(nil)
        enableButton.performClick(nil)
        while settingsEnableContinuation == nil { await Task.yield() }
        enableButton.performClick(nil)
        for _ in 0..<4 { await Task.yield() }
        precondition(settingsEnableCalls == 1)
        precondition(
            settingsOpenedGuides.isEmpty,
            "Double-click in Settings must not open Finder guidance before enable completes")
        settingsEnableContinuation?.resume(returning: .disabled)
        settingsEnableContinuation = nil
        while settingsAsyncFinder.isBusy { await Task.yield() }
        await Task.yield()
        precondition(
            settingsOpenedGuides == [PermissionGuidance.finderExtensionPermission.id],
            "Settings enableFinder remaining disabled after double-click must open guidance once: \(settingsOpenedGuides)"
        )

        // 5. Suspended Onboarding permissions onRefresh must not trigger refreshPermissions().
        let silentRefreshState = MenuCheckSilentRefreshState()
        let silentRefreshFinder = FinderExtensionController(
            configurationStore: { store },
            stateReader: {
                silentRefreshState.reads += 1
                if silentRefreshState.suspends {
                    return try await withCheckedThrowingContinuation { silentRefreshState.continuation = $0 }
                }
                return silentRefreshState.stateToReturn
            })
        await silentRefreshFinder.refresh()
        var silentFinderAutoCalls = 0
        let silentFinderAuto = FinderAutomationPermission(query: { _ in
            silentFinderAutoCalls += 1
            return false
        })
        let refreshGuide = OnboardingWindowController(
            lifecycle: lifecycle,
            memoryPanel: panel,
            finderAutomation: silentFinderAuto,
            finder: silentRefreshFinder,
            updates: ApplicationUpdateController(),
            dock: dock,
            permissionGuidance: guidance,
            didDismiss: {},
            didComplete: {})
        refreshGuide.window = window
        refreshGuide.selectStep(1)
        window.makeKeyAndOrderFront(nil)
        refreshGuide.suspend()
        precondition(!refreshGuide.isVisible)
        let panelCountBeforeSuspendedRefresh = panelOperations.requests.count
        let finderAutoCountBeforeSuspendedRefresh = silentFinderAutoCalls
        let finderReadCountBeforeSuspendedRefresh = silentRefreshState.reads
        guard case .permissions(let suspendedPermissions) = refreshGuide.currentSteps[1].kind else {
            preconditionFailure("Step 1 must be permissions")
        }
        suspendedPermissions.onRefresh?()
        for _ in 0..<4 { await Task.yield() }
        precondition(
            panelOperations.requests.count == panelCountBeforeSuspendedRefresh
                && silentFinderAutoCalls == finderAutoCountBeforeSuspendedRefresh
                && silentRefreshState.reads == finderReadCountBeforeSuspendedRefresh,
            "Suspended Onboarding onRefresh must not trigger refreshPermissions()")

        // 6. Silent refresh() must not flicker Onboarding finderExtension row back to .checking.
        window.makeKeyAndOrderFront(nil)
        precondition(permissionItems(of: refreshGuide)["finderExtension"]?.status == .granted)
        silentRefreshState.suspends = true
        let enabledRefreshTask = Task { await silentRefreshFinder.refresh() }
        while silentRefreshState.continuation == nil { await Task.yield() }
        precondition(silentRefreshFinder.isBusy && !silentRefreshFinder.isEnabling)
        precondition(
            permissionItems(of: refreshGuide)["finderExtension"]?.status == .granted,
            "Silent refresh must keep an already-enabled Finder extension row in .granted")
        silentRefreshState.continuation?.resume(returning: .disabled)
        silentRefreshState.continuation = nil
        await enabledRefreshTask.value
        precondition(
            permissionItems(of: refreshGuide)["finderExtension"]?.status == .notGranted
                && permissionItems(of: refreshGuide)["finderExtension"]?.actionTitle == localized("finder.enable"))
        let disabledRefreshTask = Task { await silentRefreshFinder.refresh() }
        while silentRefreshState.continuation == nil { await Task.yield() }
        precondition(
            permissionItems(of: refreshGuide)["finderExtension"]?.status == .notGranted
                && permissionItems(of: refreshGuide)["finderExtension"]?.actionTitle == localized("finder.enable"),
            "Silent refresh must preserve stable .notGranted Finder extension row without flickering to .checking")
        silentRefreshState.continuation?.resume(returning: .disabled)
        silentRefreshState.continuation = nil
        await disabledRefreshTask.value
        silentRefreshState.suspends = false

        // 7. Onboarding Launch at Login .requiresApproval opens System Settings and shows pending subtitle.
        let loginState = MenuCheckLoginItemState()
        loginState.status = .notFound
        loginState.nextStatus = .requiresApproval
        let loginGuide = OnboardingWindowController(
            lifecycle: lifecycle,
            memoryPanel: panel,
            finderAutomation: silentFinderAuto,
            finder: stableFinder,
            updates: ApplicationUpdateController(),
            dock: dock,
            permissionGuidance: guidance,
            loginItemService: .init(
                status: { loginState.status },
                register: {
                    loginState.registerCount += 1
                    loginState.status = loginState.nextStatus
                },
                unregister: { loginState.status = .notRegistered },
                openSystemSettings: { loginState.openSettingsCount += 1 }),
            didDismiss: {},
            didComplete: {})
        guard case .preferences(let generalBefore) = loginGuide.currentSteps[3].kind,
            case .toggle("launchAtLogin", _, _, let subtitleBefore, let isOnBefore, let toggleLogin) =
                generalBefore.items[0]
        else { preconditionFailure("General preferences step must start with launchAtLogin toggle") }
        precondition(!isOnBefore && subtitleBefore == nil)
        toggleLogin(true)
        precondition(loginState.registerCount == 1 && loginState.openSettingsCount == 1)
        guard case .preferences(let generalAfter) = loginGuide.currentSteps[3].kind,
            case .toggle("launchAtLogin", _, _, let subtitleAfter, let isOnAfter, _) = generalAfter.items[0]
        else { preconditionFailure("Missing launchAtLogin toggle after registration") }
        precondition(isOnAfter && subtitleAfter == localized("login.pending"))
    }

    @MainActor private static func verifyOnboardingTerminationRecovery() {
        let lifecycle = ApplicationLifecycle()
        let panel = SystemMemoryPanel(operations: MenuCheckPanelOperations(), lifecycle: lifecycle)
        let finder = FinderExtensionController(configurationStore: { throw CocoaError(.fileReadNoSuchFile) })
        let dockSuite = "Buckle.NativeMenuCheck.TerminationDock.\(UUID().uuidString)"
        guard let dockDefaults = UserDefaults(suiteName: dockSuite) else {
            preconditionFailure("Cannot create isolated Dock preferences")
        }
        defer { dockDefaults.removePersistentDomain(forName: dockSuite) }
        let dock = DockMiddleClickController(
            lifecycle: lifecycle, defaults: dockDefaults, accessibilityGranted: { false })
        var dismissals = 0
        let guide = OnboardingWindowController(
            lifecycle: lifecycle,
            memoryPanel: panel,
            finderAutomation: FinderAutomationPermission(query: { _ in false }),
            finder: finder,
            updates: ApplicationUpdateController(),
            dock: dock,
            permissionGuidance: PermissionGuidance(accessibilityGranted: { false }),
            didDismiss: { dismissals += 1 },
            didComplete: {})
        let window = MenuCheckOnboardingWindow(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 520),
            styleMask: [.titled, .closable], backing: .buffered, defer: false)
        guide.window = window
        guide.selectStep(2)
        window.makeKeyAndOrderFront(nil)
        guide.suspendForTermination()
        precondition(!window.isVisible && dismissals == 0)
        precondition(lifecycle.requestTermination())
        guide.suspendForTermination()
        guide.resumeAfterCancelledTermination()
        precondition(!window.isVisible, "A pending quit must never reopen the guide")
        lifecycle.cancelTermination()
        guide.resumeAfterCancelledTermination()
        precondition(
            window.isVisible && guide.step == .finder && dismissals == 0,
            "Canceling quit must restore the existing window and step without dismissing setup")
        window.orderOut(nil)
        guide.suspendForTermination()
        precondition(lifecycle.requestTermination())
        lifecycle.cancelTermination()
        guide.resumeAfterCancelledTermination()
        precondition(!window.isVisible, "Canceling quit must not open a guide that was already hidden")
    }

    @MainActor private static func verifySettingsRows(
        finder: FinderExtensionController
    ) async {
        precondition(
            ApplicationSettingsViewController.Category.allCases == [.general, .permissions, .mouseReset, .about])
        let lifecycle = ApplicationLifecycle()
        let operations = MenuCheckPanelOperations()
        let panel = SystemMemoryPanel(operations: operations, lifecycle: lifecycle)
        await panel.refreshPermissions()
        let suite = "Buckle.MouseResetMenuTests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else { preconditionFailure("Missing test defaults") }
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = MouseResetPreferences(defaults: defaults)
        let finderAnswer = MenuCheckFinderPermission()
        let finderAutomation = FinderAutomationPermission(query: { request in
            finderAnswer.requests.append(request)
            return finderAnswer.granted
        })
        await finderAutomation.refresh()
        let updateSuite = "Buckle.NativeMenuCheck.Updates.\(UUID().uuidString)"
        guard let updateDefaults = UserDefaults(suiteName: updateSuite) else {
            preconditionFailure("Missing test update defaults")
        }
        defer { updateDefaults.removePersistentDomain(forName: updateSuite) }
        let updates = ApplicationUpdateController(defaults: updateDefaults)
        let settings = ApplicationSettingsViewController(
            memoryPanel: panel, finder: finder,
            updates: updates, lifecycle: lifecycle,
            finderAutomation: finderAutomation, mouseResetPreferences: preferences)
        settings.view.setFrameSize(NSSize(width: 400, height: 450))
        settings.view.layoutSubtreeIfNeeded()
        let generalButtons = descendants(of: settings.view).compactMap { $0 as? NSButton }
        precondition(!generalButtons.contains { $0.title == localized("update.check") })
        let popUps = descendants(of: settings.view).compactMap { $0 as? NSPopUpButton }
        guard
            let languages = popUps.first(where: {
                $0.identifier == NSUserInterfaceItemIdentifier("application-settings.language")
            })
        else {
            preconditionFailure("General settings must expose a language picker")
        }
        precondition(
            languages.itemArray.compactMap { $0.representedObject as? String }
                == ApplicationLanguage.allCases.map(\.rawValue))
        guard
            let updateSchedule = popUps.first(where: {
                $0.identifier == NSUserInterfaceItemIdentifier("application-settings.update-schedule")
            })
        else {
            preconditionFailure("General settings must expose an update schedule picker")
        }
        precondition(
            updateSchedule.itemArray.filter { !$0.isSeparatorItem }
                .compactMap { $0.representedObject as? String }
                == UpdateCheckSchedule.allCases.map(\.rawValue))
        precondition(
            ApplicationUpdateController().status == nil, "Debug updates remain disabled without a development message")
        let generalLabels = descendants(of: settings.view).compactMap { $0 as? NSTextField }
        precondition(
            !generalLabels.contains { $0.stringValue == localized("dock.middleClick.title") },
            "General settings must not duplicate the menu-bar Dock middle-click switch")
        precondition(
            !generalLabels.contains { $0.stringValue == localized("dock.status.disabled") },
            "General settings must not repeat a disabled status under the Dock switch")
        guard let languageHelp = generalLabels.first(where: { $0.stringValue == localized("language.restart.help") })
        else { preconditionFailure("General settings must display the language restart hint") }
        precondition(
            languageHelp.textColor == .secondaryLabelColor,
            "Inline subtitles must use secondary label color")
        precondition(
            sequence(first: languageHelp.superview, next: { $0?.superview })
                .contains(where: { $0 is ApplicationSettingsCardView }),
            "Language restart hint must live inside the Language settings card")
        guard
            let weekly = updateSchedule.itemArray.first(where: {
                $0.representedObject as? String == UpdateCheckSchedule.weekly.rawValue
            })
        else { preconditionFailure("Update schedule menu must include weekly") }
        updateSchedule.select(weekly)
        updateSchedule.sendAction(updateSchedule.action, to: updateSchedule.target)
        precondition(updates.checkSchedule == .weekly)
        precondition(UpdateCheckSchedule.load(from: updateDefaults) == .weekly)
        let switches = descendants(of: settings.view).compactMap { $0 as? NSSwitch }
        precondition(switches.count == 2)
        for control in switches {
            guard let row = control.superview as? NSStackView else {
                preconditionFailure("A switch must belong to a settings row")
            }
            precondition(
                row.arrangedSubviews.count == 2, "Settings rows should place label and switch without a spacer")
            precondition(
                abs(control.frame.maxX - row.bounds.maxX) < 0.5, "Settings switches must align to the trailing edge")
        }
        await finder.refresh()
        settings.selectCategory(.mouseReset)
        guard
            let wait = descendants(of: settings.view).compactMap({ $0 as? NSPopUpButton })
                .first(where: { $0.identifier == NSUserInterfaceItemIdentifier("mouse-reset.service-wait") })
        else {
            preconditionFailure("Mouse reset settings must expose a service wait control")
        }
        precondition(wait.selectedItem?.representedObject as? Int == 3)
        guard let fiveSeconds = wait.itemArray.first(where: { $0.representedObject as? Int == 5 }) else {
            preconditionFailure("Mouse reset wait menu must include 5 seconds")
        }
        wait.select(fiveSeconds)
        wait.sendAction(wait.action, to: wait.target)
        do {
            let savedWait = try preferences.loadServiceWaitSeconds()
            precondition(savedWait == 5)
        } catch { preconditionFailure("\(error)") }
        let mouseButtons = descendants(of: settings.view).compactMap { $0 as? NSButton }
        precondition(mouseButtons.contains { $0.identifier?.rawValue == "mouse-reset.add" })
        let removals = mouseButtons.filter { $0.action == NSSelectorFromString("removeMouseResetApplication:") }
        precondition(removals.count == MouseResetTool.defaults.count)
        guard let remove = removals.first else { preconditionFailure("Missing application removal") }
        remove.performClick(nil)
        do {
            let saved = try preferences.load()
            precondition(saved == Array(MouseResetTool.defaults.dropFirst()))
        } catch { preconditionFailure("\(error)") }
        precondition(lifecycle.begin(.mouseReset))
        settings.refresh()
        let busyButtons = descendants(of: settings.view).compactMap { $0 as? NSButton }
        precondition(busyButtons.allSatisfy { !$0.isEnabled })
        let busyWaits = descendants(of: settings.view).compactMap { $0 as? NSPopUpButton }
            .filter { $0.identifier == NSUserInterfaceItemIdentifier("mouse-reset.service-wait") }
        precondition(busyWaits.count == 1 && busyWaits.allSatisfy { !$0.isEnabled })
        lifecycle.end(.mouseReset)
        settings.selectCategory(.permissions)
        let permissionButtons = descendants(of: settings.view).compactMap { $0 as? NSButton }
        precondition(!permissionButtons.contains { $0.action == NSSelectorFromString("checkPermissions") })
        var grantedLabels = descendants(of: settings.view).compactMap { $0 as? NSTextField }
            .filter { $0.textColor == .systemGreen }
        precondition(grantedLabels.count == 2, "Granted permissions must use green status labels")
        precondition(grantedLabels.allSatisfy { !$0.stringValue.isEmpty })
        precondition(
            permissionButtons.contains { $0.action == NSSelectorFromString("openFinderAutomation:") },
            "Denied Finder automation needs its own grant action even when System Events is authorized")
        finderAnswer.granted = true
        await finderAutomation.refresh()
        settings.refresh()
        precondition(
            descendants(of: settings.view).compactMap { $0 as? NSTextField }
                .filter { $0.textColor == .systemGreen }.count == 3)
        finderAnswer.granted = false
        await finderAutomation.refresh()
        settings.refresh()

        let checks = operations.requests.count
        let finderChecks = finderAnswer.requests.count
        settings.refreshPermissionStatus()
        while operations.requests.count == checks { await Task.yield() }
        while panel.isCheckingPermissions { await Task.yield() }
        while finderAnswer.requests.count == finderChecks { await Task.yield() }
        while finderAutomation.state == .checking { await Task.yield() }
        precondition(finderAutomation.state == .required)
        precondition(finderAnswer.requests.allSatisfy { !$0 }, "Silent Finder checks requested consent")
        precondition(operations.requests.dropFirst(checks).elementsEqual([.background]))
        operations.automationGranted = nil
        await panel.refreshPermissions()
        settings.refresh()
        let uncheckedAutomation = descendants(of: settings.view).compactMap { $0 as? NSButton }
            .first { $0.action == NSSelectorFromString("openAutomation:") }
        precondition(uncheckedAutomation?.isEnabled == true && panel.permissionError == nil)
        operations.automationGranted = true
        // Finder error prompts must reuse the Settings authorization actions, even on another category.
        finderAnswer.granted = true
        let finderRequests = finderAnswer.requests.count
        settings.requestPermission(.automation(.finder), from: NSView())
        while finderAnswer.requests.count == finderRequests { await Task.yield() }
        while lifecycle.isActive(.finderPermissions) { await Task.yield() }
        precondition(finderAnswer.requests.last == true)
        precondition(finderAutomation.state == .granted)
        let automationRequests = operations.requests.count
        settings.requestPermission(.automation(.systemEvents), from: NSView())
        while operations.requests.count == automationRequests { await Task.yield() }
        while panel.isCheckingPermissions { await Task.yield() }
        precondition(
            operations.requests.dropFirst(automationRequests).elementsEqual([.userAction(requestPermission: true)]))
        finderAnswer.granted = false
        await finderAutomation.refresh()
        operations.accessibilityGranted = false
        await panel.refreshPermissions()
        settings.refresh()
        grantedLabels = descendants(of: settings.view).compactMap { $0 as? NSTextField }
            .filter { $0.textColor == .systemGreen }
        precondition(grantedLabels.count == 1, "Revoked permissions must stop displaying a granted status")
        let grantButtons = descendants(of: settings.view).compactMap { $0 as? NSButton }
        guard
            let accessibilityButton = grantButtons.first(where: {
                $0.action == NSSelectorFromString("openAccessibility:")
            })
        else {
            preconditionFailure("Revoked accessibility must show its authorization button")
        }
        let expectedAccessibilityButton = NSButton()
        PermissionGuidance().configure(expectedAccessibilityButton, status: .notGranted)
        precondition(
            accessibilityButton.title == expectedAccessibilityButton.title,
            "Accessibility button must reuse the concise PermissionGuidance grant label")
        precondition(lifecycle.requestTermination())
        settings.refresh()
        let pendingButtons = descendants(of: settings.view).compactMap { $0 as? NSButton }
        precondition(pendingButtons.allSatisfy { !$0.isEnabled }, "Quit must disable permission actions")
        let finishedChecks = operations.requests.count
        settings.refreshPermissionStatus()
        await Task.yield()
        precondition(operations.requests.count == finishedChecks)
        verifyPermissionsDockNotices(finder: finder)
    }

    @MainActor private static func verifyPermissionsDockNotices(finder: FinderExtensionController) {
        let suite = "Buckle.DockNoticeCheck.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else { preconditionFailure("Missing test defaults") }
        defer { defaults.removePersistentDomain(forName: suite) }
        let dockTitle = localized("dock.middleClick.title")

        let a11yLifecycle = ApplicationLifecycle()
        let a11yDock = DockMiddleClickController(
            lifecycle: a11yLifecycle, defaults: defaults, accessibilityGranted: { false })
        a11yDock.setEnabled(true)
        precondition(a11yDock.status == .accessibilityRequired)
        let a11ySettings = ApplicationSettingsViewController(
            memoryPanel: SystemMemoryPanel(operations: MenuCheckPanelOperations(), lifecycle: a11yLifecycle),
            finder: finder, updates: ApplicationUpdateController(), lifecycle: a11yLifecycle, dock: a11yDock)
        a11ySettings.selectCategory(.permissions)
        let a11yLabels = descendants(of: a11ySettings.view).compactMap { ($0 as? NSTextField)?.stringValue }
        precondition(a11yLabels.contains("\(dockTitle): \(localized("dock.status.accessibility"))"))
        let a11yButtons = descendants(of: a11ySettings.view).compactMap { $0 as? NSButton }
        precondition(
            a11yButtons.filter { $0.action == NSSelectorFromString("openAccessibility:") }.count == 1,
            "Permissions card must not duplicate the Accessibility authorize button")

        let unavailableLifecycle = ApplicationLifecycle()
        let unavailableDock = DockMiddleClickController(
            lifecycle: unavailableLifecycle, defaults: defaults,
            accessibilityGranted: { true },
            createTap: { _, _, _ in nil })
        unavailableDock.setEnabled(true)
        precondition(unavailableDock.status == .unavailable)
        let unavailableSettings = ApplicationSettingsViewController(
            memoryPanel: SystemMemoryPanel(operations: MenuCheckPanelOperations(), lifecycle: unavailableLifecycle),
            finder: finder, updates: ApplicationUpdateController(), lifecycle: unavailableLifecycle,
            dock: unavailableDock)
        unavailableSettings.selectCategory(.permissions)
        let unavailableViews = descendants(of: unavailableSettings.view)
        let unavailableLabels = unavailableViews.compactMap { $0 as? NSTextField }
        precondition(
            unavailableLabels.contains {
                $0.stringValue == "\(dockTitle): \(localized("dock.status.unavailable"))"
                    && $0.textColor == .systemRed
            })
        let unavailableButtons = unavailableViews.compactMap { $0 as? NSButton }
        precondition(unavailableButtons.count == a11yButtons.count)
    }

    @MainActor private static func verifyLoginItemNotFoundRecovery(finder: FinderExtensionController) {
        let lifecycle = ApplicationLifecycle()
        let panel = SystemMemoryPanel(operations: MenuCheckPanelOperations(), lifecycle: lifecycle)
        let suite = "Buckle.LoginItemCheck.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else { preconditionFailure("Missing test defaults") }
        defer { defaults.removePersistentDomain(forName: suite) }
        let state = MenuCheckLoginItemState()
        var presentedErrors: [NSError] = []
        let settings = ApplicationSettingsViewController(
            memoryPanel: panel, finder: finder,
            updates: ApplicationUpdateController(), lifecycle: lifecycle,
            mouseResetPreferences: MouseResetPreferences(defaults: defaults),
            loginItemService: .init(
                status: { state.status },
                register: {
                    state.registerCount += 1
                    if let error = state.registerError { throw error }
                    state.status = state.nextStatus
                },
                unregister: { state.status = .notRegistered },
                openSystemSettings: { state.openSettingsCount += 1 }),
            presentError: { error, _ in presentedErrors.append(error as NSError) })
        let loginSwitch = { () -> NSSwitch in
            guard
                let control = descendants(of: settings.view).compactMap({ $0 as? NSSwitch })
                    .first(where: { $0.accessibilityLabel() == localized("login.launch") })
            else { preconditionFailure("General settings must expose the Launch at Login switch") }
            return control
        }

        var control = loginSwitch()
        precondition(control.state == .off, ".notFound must render as off")
        precondition(control.isEnabled, ".notFound must remain interactive so users can register")

        // Turning on from .notFound registers and reflects .enabled.
        state.nextStatus = .enabled
        control.state = .on
        control.sendAction(control.action, to: control.target)
        control = loginSwitch()
        precondition(state.registerCount == 1)
        precondition(control.state == .on)
        precondition(state.openSettingsCount == 0)

        // Transitioning to .requiresApproval opens System Settings and displays approval UI.
        state.status = .notFound
        state.nextStatus = .requiresApproval
        settings.refresh()
        control = loginSwitch()
        control.state = .on
        control.sendAction(control.action, to: control.target)
        control = loginSwitch()
        precondition(state.registerCount == 2)
        precondition(state.openSettingsCount == 1)
        precondition(control.state == .on)
        let approvalTexts = descendants(of: settings.view).compactMap { ($0 as? NSTextField)?.stringValue }
        let approvalButtons = descendants(of: settings.view).compactMap { ($0 as? NSButton)?.title }
        precondition(approvalTexts.contains(localized("login.pending")))
        precondition(approvalButtons.contains(localized("login.approve")))

        // Failing register() refreshes back to off and surfaces the real error.
        let expectedError = NSError(domain: "Buckle.LoginItemCheck", code: 42)
        state.status = .notFound
        state.registerError = expectedError
        settings.refresh()
        control = loginSwitch()
        control.state = .on
        control.sendAction(control.action, to: control.target)
        control = loginSwitch()
        precondition(state.registerCount == 3)
        precondition(control.state == .off)
        precondition(presentedErrors.count == 1 && presentedErrors[0].code == expectedError.code)
    }

    @MainActor private static func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    @MainActor private static func invoke(_ title: String, in menu: NSMenu) {
        let index = menu.indexOfItem(withTitle: title)
        precondition(index >= 0, "Expected native menu item: \(title)")
        menu.performActionForItem(at: index)
    }
}

@MainActor
private struct MenuCheckMouseOperations: MouseResetOperations {
    func perform(_ step: MouseResetStep) async throws {}
    func restoreApps() async throws {}
}

@MainActor
private struct MenuCheckRestartOperations: MenuBarRestartOperations {
    func restart() async throws { preconditionFailure("Menu checks must not restart system services") }
}

@MainActor
private final class MenuCheckPanelOperations: SystemMemoryPanelOperations {
    var accessibilityGranted = true
    var automationGranted: Bool? = true
    var errorToThrow: Error?
    var requests: [MemoryPanelPermissionCheck] = []
    var suspends = false
    var continuation: CheckedContinuation<Void, Never>?

    func debugValue() -> CFPropertyList? { nil }
    func setDebugValue(_ value: CFPropertyList?) throws {
        preconditionFailure("Settings checks must not change system preferences")
    }
    func trigger() async throws { preconditionFailure("Settings checks must not open system windows") }
    func permissions(_ check: MemoryPanelPermissionCheck) async throws -> MemoryPanelPermissions {
        requests.append(check)
        if suspends { await withCheckedContinuation { continuation = $0 } }
        if let errorToThrow { throw errorToThrow }
        return MemoryPanelPermissions(accessibilityGranted: accessibilityGranted, automationGranted: automationGranted)
    }
}

@MainActor
private final class MenuCheckFinderPermission {
    var granted = false
    var errorToThrow: Error?
    var requests: [Bool] = []
}

@MainActor
private final class MenuCheckSilentRefreshState {
    var reads = 0
    var suspends = false
    var stateToReturn: FinderExtensionController.State = .enabled
    var continuation: CheckedContinuation<FinderExtensionController.State, Error>?
}

@MainActor
private final class MenuCheckLoginItemState {
    var status: SMAppService.Status = .notFound
    var nextStatus: SMAppService.Status = .enabled
    var registerError: Error?
    var registerCount = 0
    var openSettingsCount = 0
}

@MainActor private final class MenuCheckOnboardingWindow: NSWindow {
    private var visibleForCheck = false
    override var isVisible: Bool { visibleForCheck }
    override func makeKeyAndOrderFront(_ sender: Any?) { visibleForCheck = true }
    override func orderFront(_ sender: Any?) { visibleForCheck = true }
    override func orderOut(_ sender: Any?) { visibleForCheck = false }
}
