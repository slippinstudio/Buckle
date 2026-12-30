import AppKit
import BucklePermissionSupport

@MainActor
final class ApplicationSettingsWindowController: NSWindowController, NSToolbarDelegate, NSWindowDelegate {
    private static let contentWidth: CGFloat = 400
    private static let minimumContentHeight: CGFloat = 450
    private let settingsViewController: ApplicationSettingsViewController
    private let permissionGuidance: PermissionGuidance
    private let settingsToolbar = NSToolbar(identifier: "application-settings")
    private var lastFittingHeight: CGFloat = minimumContentHeight

    init(
        memoryPanel: SystemMemoryPanel, finder: FinderExtensionController,
        updates: ApplicationUpdateController, lifecycle: ApplicationLifecycle,
        permissionGuidance: PermissionGuidance = PermissionGuidance(accessibilityGranted: {
            AccessibilityTrust.isTrusted()
        }),
        finderAutomation: FinderAutomationPermission = FinderAutomationPermission(),
        dock: DockMiddleClickController? = nil
    ) {
        self.permissionGuidance = permissionGuidance
        settingsViewController = ApplicationSettingsViewController(
            memoryPanel: memoryPanel, finder: finder, updates: updates, lifecycle: lifecycle,
            permissionGuidance: permissionGuidance, finderAutomation: finderAutomation, dock: dock
        )
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 450),
            styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.contentViewController = settingsViewController
        window.setContentSize(NSSize(width: 400, height: 450))
        window.title = localized("settings.window.title")
        window.titleVisibility = .visible
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.standardWindowButton(.miniaturizeButton)?.isHidden = true
        window.standardWindowButton(.zoomButton)?.isHidden = true
        super.init(window: window)
        window.delegate = self
        shouldCascadeWindows = false
        settingsToolbar.delegate = self
        settingsToolbar.displayMode = .iconAndLabel
        settingsToolbar.allowsUserCustomization = false
        settingsToolbar.autosavesConfiguration = false
        window.toolbarStyle = .preference
        window.toolbar = settingsToolbar
        window.titlebarSeparatorStyle = .none
        settingsToolbar.selectedItemIdentifier =
            ApplicationSettingsViewController.Category.general.toolbarItemIdentifier
        settingsViewController.onPreferredHeightChanged = { [weak self] height in
            self?.resizeWindow(toFit: height)
        }
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleWindowScreenChange(_:)),
            name: NSWindow.didChangeScreenNotification,
            object: window
        )
    }

    @objc private func handleWindowScreenChange(_ notification: Notification) {
        resizeWindow(toFit: lastFittingHeight)
    }

    private func resizeWindow(toFit fittingHeight: CGFloat) {
        guard let window, fittingHeight.isFinite, fittingHeight > 0 else { return }
        lastFittingHeight = fittingHeight
        let visibleFrame = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame
        let chromeHeight =
            window.frameRect(
                forContentRect: NSRect(x: 0, y: 0, width: Self.contentWidth, height: 100)
            ).height - 100
        let maxAllowedContentHeight: CGFloat
        if let visibleFrame {
            maxAllowedContentHeight = max(0, min(720, visibleFrame.height - chromeHeight - 24))
        } else {
            maxAllowedContentHeight = 720
        }
        let effectiveMinHeight = min(Self.minimumContentHeight, maxAllowedContentHeight)
        let contentHeight = min(max(effectiveMinHeight, fittingHeight), maxAllowedContentHeight)
        let targetMinSize = NSSize(width: Self.contentWidth, height: effectiveMinHeight)
        if abs(window.contentMinSize.height - targetMinSize.height) > 0.5
            || abs(window.contentMinSize.width - targetMinSize.width) > 0.5
        {
            window.contentMinSize = targetMinSize
        }

        let oldFrame = window.frame
        let contentRect = NSRect(x: 0, y: 0, width: Self.contentWidth, height: contentHeight)
        var newFrame = window.frameRect(forContentRect: contentRect)
        newFrame.origin.x = oldFrame.origin.x
        newFrame.origin.y = oldFrame.maxY - newFrame.height
        if let visibleFrame {
            if newFrame.minY < visibleFrame.minY {
                newFrame.origin.y = visibleFrame.minY
            }
            if newFrame.maxY > visibleFrame.maxY {
                newFrame.origin.y = visibleFrame.maxY - newFrame.height
            }
            if newFrame.maxX > visibleFrame.maxX {
                newFrame.origin.x = visibleFrame.maxX - newFrame.width
            }
            if newFrame.minX < visibleFrame.minX {
                newFrame.origin.x = visibleFrame.minX
            }
        }
        guard
            abs(oldFrame.height - newFrame.height) > 0.5
                || abs(oldFrame.origin.x - newFrame.origin.x) > 0.5
                || abs(oldFrame.origin.y - newFrame.origin.y) > 0.5
        else { return }
        window.setFrame(newFrame, display: true, animate: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func present(category: ApplicationSettingsViewController.Category? = nil) {
        guard let window else { return }
        if let category {
            settingsViewController.selectCategory(category)
            settingsToolbar.selectedItemIdentifier = category.toolbarItemIdentifier
        } else {
            settingsViewController.refresh()
        }
        settingsViewController.refreshPermissionStatus()
        if !window.isVisible { window.center() }
        NSApp.activate()
        showWindow(nil)
        window.makeKeyAndOrderFront(nil)
    }

    func requestPermission(_ requirement: PermissionRequirement, from view: NSView) {
        settingsViewController.requestPermission(requirement, from: view)
    }

    var onChange: (() -> Void)? {
        get { settingsViewController.onChange }
        set { settingsViewController.onChange = newValue }
    }

    func windowWillClose(_ notification: Notification) {
        settingsViewController.invalidateGuidanceSession()
    }

    func refresh() {
        settingsViewController.refresh()
        if window?.isVisible == true { settingsViewController.refreshPermissionStatus() }
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        ApplicationSettingsViewController.Category.allCases.map(\.toolbarItemIdentifier)
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarAllowedItemIdentifiers(toolbar)
    }

    func toolbarSelectableItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarAllowedItemIdentifiers(toolbar)
    }

    func toolbar(
        _ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
        guard
            let category = ApplicationSettingsViewController.Category.allCases.first(where: {
                $0.toolbarItemIdentifier == identifier
            })
        else { return nil }
        let item = NSToolbarItem(itemIdentifier: identifier)
        item.label = category.title
        item.paletteLabel = category.title
        item.toolTip = category.title
        item.image = NSImage(systemSymbolName: category.symbol, accessibilityDescription: category.title)?
            .withSymbolConfiguration(.init(pointSize: 18, weight: .regular))
        item.target = self
        item.action = #selector(selectCategory(_:))
        item.tag = category.rawValue
        item.isBordered = false
        return item
    }

    @objc private func selectCategory(_ sender: NSToolbarItem) {
        guard let category = ApplicationSettingsViewController.Category(rawValue: sender.tag) else {
            preconditionFailure("Settings toolbar items must identify a category")
        }
        settingsViewController.selectCategory(category)
        settingsViewController.refreshPermissionStatus()
        settingsToolbar.selectedItemIdentifier = category.toolbarItemIdentifier
    }
}
