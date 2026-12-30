import AppKit
import Combine
import CoreServices
import Foundation
import GrantKit
@_exported import OnboardKit

public enum PermissionGuidanceOwner: Equatable, Hashable, Sendable {
    case onboarding
    case settings
}

public struct PermissionGuidanceRequestToken: Equatable, Sendable {
    fileprivate let owner: PermissionGuidanceOwner
    fileprivate let generation: UInt64
}

public enum FinderExtensionProbeStatus: Equatable, Sendable {
    case enabled
    case disabled
    case unavailable(String)
}

public enum AutomationProbeStatus: Equatable, Sendable {
    case granted
    case denied
    case notDetermined
    case unavailable(String)

    var grantStatus: PermissionAuthorizationStatus {
        switch self {
        case .granted: .granted
        case .denied: .denied
        case .notDetermined: .notDetermined
        case .unavailable(let reason): .unavailable(reason)
        }
    }
}

@MainActor
public final class PermissionGuidance {
    public enum Status: Equatable, Sendable {
        case checking, granted, notGranted, unknown
    }

    public static let finderExtensionDisplayName = "Buckle Finder"
    public nonisolated static let systemEventsBundleIdentifier = "com.apple.systemevents"
    public static var finderExtensionPermission: PermissionKind {
        .finderExtension(displayName: finderExtensionDisplayName)
    }

    private let companion: CompanionPanelController?
    private let registry: PermissionRegistry
    private let locale: GrantLocale
    private let osProfile: OSProfile
    private let startGuidanceHandler:
        (PermissionKind, PermissionGuidanceOwner, OSProfile, GrantLocale, @escaping @MainActor () -> Void) -> Void
    private let dismissHandler: () -> Void
    private var activeOwner: PermissionGuidanceOwner?
    private var globalGeneration: UInt64 = 0
    private var ownerInvalidationGeneration: [PermissionGuidanceOwner: UInt64] = [:]
    private var settingsTerminationObserver: AnyCancellable?
    private var sessionStateObserver: AnyCancellable?
    private let systemEventsDeniedFallbackHint = OneShotFlag()

    public convenience init(
        appURL: URL = Bundle.main.bundleURL,
        localeIdentifier: String? = Bundle.main.preferredLocalizations.first,
        accessibilityGranted: (@Sendable () -> Bool)? = nil
    ) {
        self.init(
            appURL: appURL,
            localeIdentifier: localeIdentifier,
            osProfile: .detect(),
            registry: .shared,
            accessibilityGranted: accessibilityGranted)
    }

    public init(
        localeIdentifier: String? = Bundle.main.preferredLocalizations.first,
        accessibilityGranted: (@Sendable () -> Bool)? = nil,
        onOpenGuide: @escaping @MainActor (String, PermissionGuidanceOwner, (@MainActor () -> Void)?) -> Void,
        onCloseGuide: @escaping @MainActor () -> Void
    ) {
        let resolvedLocale = Self.resolveLocale(localeIdentifier)
        let registry = PermissionRegistry()
        self.companion = nil
        self.registry = registry
        self.locale = resolvedLocale
        self.osProfile = .detect()
        if let accessibilityGranted {
            registry.register(statusProbeFor: .accessibility) { _ in
                accessibilityGranted() ? .granted : .notDetermined
            }
        }
        Self.registerDefaultSystemEventsProbe(
            in: registry, deniedFallbackHint: systemEventsDeniedFallbackHint)
        self.startGuidanceHandler = { permission, owner, _, _, onGranted in
            onOpenGuide(permission.id, owner, onGranted)
        }
        self.dismissHandler = onCloseGuide
    }

    init(
        appURL: URL = Bundle.main.bundleURL,
        localeIdentifier: String? = Bundle.main.preferredLocalizations.first,
        osProfile: OSProfile = .detect(),
        registry: PermissionRegistry = .shared,
        accessibilityGranted: (@Sendable () -> Bool)? = nil
    ) {
        let resolvedLocale = Self.resolveLocale(localeIdentifier)
        self.registry = registry
        self.locale = resolvedLocale
        self.osProfile = osProfile
        if let accessibilityGranted {
            registry.register(statusProbeFor: .accessibility) { _ in
                accessibilityGranted() ? .granted : .notDetermined
            }
        }
        Self.registerDefaultSystemEventsProbe(
            in: registry, deniedFallbackHint: systemEventsDeniedFallbackHint)
        let controller = CompanionPanelController(appURL: appURL, locale: resolvedLocale, registry: registry)
        self.companion = controller
        self.startGuidanceHandler = { permission, _, profile, locale, onGranted in
            controller.startGuidance(for: permission, osProfile: profile, locale: locale) {
                onGranted()
            }
        }
        self.dismissHandler = { controller.dismiss() }
    }

    init(
        localeIdentifier: String = "en",
        osProfile: OSProfile = .detect(),
        registry: PermissionRegistry = PermissionRegistry(),
        accessibilityGranted: (@Sendable () -> Bool)? = nil,
        systemEventsStatusQuery: @escaping @Sendable () -> OSStatus = {
            PermissionGuidance.queryAutomationStatus(bundleIdentifier: PermissionGuidance.systemEventsBundleIdentifier)
        },
        startGuidance: @escaping (PermissionKind, OSProfile, GrantLocale, @escaping @MainActor () -> Void) -> Void,
        dismiss: @escaping () -> Void
    ) {
        self.companion = nil
        self.registry = registry
        self.locale = Self.resolveLocale(localeIdentifier)
        self.osProfile = osProfile
        if let accessibilityGranted {
            registry.register(statusProbeFor: .accessibility) { _ in
                accessibilityGranted() ? .granted : .notDetermined
            }
        }
        Self.registerDefaultSystemEventsProbe(
            in: registry,
            deniedFallbackHint: systemEventsDeniedFallbackHint,
            statusQuery: systemEventsStatusQuery)
        self.startGuidanceHandler = { permission, _, profile, locale, onGranted in
            startGuidance(permission, profile, locale, onGranted)
        }
        self.dismissHandler = dismiss
    }

    public func registerFinderExtensionProbe(_ probe: @escaping @Sendable () async -> FinderExtensionProbeStatus) {
        registry.register(statusProbeFor: Self.finderExtensionPermission) { _ in
            switch await probe() {
            case .enabled: .granted
            case .disabled: .notDetermined
            case .unavailable(let reason): .unavailable(reason)
            }
        }
    }

    public func registerAutomationProbe(
        targetBundleIdentifier: String,
        probe: @escaping @Sendable () async -> AutomationProbeStatus
    ) {
        registry.register(
            statusProbeFor: .automation(
                targetBundleIdentifier: targetBundleIdentifier,
                targetAppName: targetBundleIdentifier)
        ) { _ in
            await probe().grantStatus
        }
    }

    public nonisolated static func mapAutomationOSStatus(
        _ status: OSStatus,
        treatNotRunningAsDenied: Bool = false
    ) -> AutomationProbeStatus {
        switch status {
        case noErr:
            return .granted
        case OSStatus(errAEEventNotPermitted):
            return .denied
        case OSStatus(errAEEventWouldRequireUserConsent):
            return .notDetermined
        case OSStatus(procNotFound):
            // System Events exits after idle; treat procNotFound (-600) as .denied on the initial
            // post-denial handoff so GrantKit enters deniedFallback instead of stalling on the
            // native prompt screen, while keeping ongoing background polls at .notDetermined.
            return treatNotRunningAsDenied ? .denied : .notDetermined
        default:
            return .unavailable("OSStatus \(status)")
        }
    }

    private static func registerDefaultSystemEventsProbe(
        in registry: PermissionRegistry,
        deniedFallbackHint: OneShotFlag,
        statusQuery: @escaping @Sendable () -> OSStatus = {
            PermissionGuidance.queryAutomationStatus(bundleIdentifier: PermissionGuidance.systemEventsBundleIdentifier)
        }
    ) {
        let kind = PermissionKind.automation(
            targetBundleIdentifier: systemEventsBundleIdentifier,
            targetAppName: "System Events")
        registry.register(statusProbeFor: kind) { _ in
            let treatNotRunningAsDenied = deniedFallbackHint.consume()
            let status = await Task.detached(priority: .userInitiated) {
                statusQuery()
            }.value
            return Self.mapAutomationOSStatus(
                status, treatNotRunningAsDenied: treatNotRunningAsDenied
            ).grantStatus
        }
    }

    private nonisolated static func queryAutomationStatus(bundleIdentifier: String) -> OSStatus {
        var target = AEAddressDesc()
        let createStatus = bundleIdentifier.withCString { cString in
            AECreateDesc(DescType(typeApplicationBundleID), cString, bundleIdentifier.utf8.count, &target)
        }
        guard createStatus == noErr else { return OSStatus(createStatus) }
        defer { AEDisposeDesc(&target) }
        return AEDeterminePermissionToAutomateTarget(
            &target,
            AEEventClass(typeWildCard),
            AEEventID(typeWildCard),
            false)
    }

    public var accessibilityTitle: String {
        GrantStrings.accessibilityPaneTitle(for: osProfile, locale: locale)
    }

    public func configure(_ button: NSButton, status: Status, actionTitle: String? = nil) {
        switch status {
        case .checking:
            button.title = GrantStrings.text(
                locale: locale,
                en: "Checking…",
                zhHans: "检测中…",
                zhHant: "檢查中…",
                ja: "確認中…",
                ko: "확인 중…",
                de: "Prüfen…",
                fr: "Vérification…",
                es: "Comprobando…")
            button.image = NSImage(systemSymbolName: "hourglass", accessibilityDescription: nil)
            button.contentTintColor = .systemBlue
        case .granted:
            button.title = PermissionAuthorizationStatus.granted.label(locale: locale)
            button.image = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: nil)
            button.contentTintColor = .systemGreen
        case .notGranted:
            button.title =
                actionTitle
                ?? GrantStrings.text(
                    locale: locale,
                    en: "Grant",
                    zhHans: "去授权",
                    zhHant: "去授權",
                    ja: "許可",
                    ko: "허용",
                    de: "Erlauben",
                    fr: "Autoriser",
                    es: "Permitir")
            button.image = NSImage(systemSymbolName: "lock.open", accessibilityDescription: nil)
            button.contentTintColor = .systemBlue
        case .unknown:
            button.title =
                actionTitle
                ?? GrantStrings.text(
                    locale: locale,
                    en: "Open",
                    zhHans: "打开",
                    zhHant: "打開",
                    ja: "開く",
                    ko: "열기",
                    de: "Öffnen",
                    fr: "Ouvrir",
                    es: "Abrir")
            button.image = NSImage(systemSymbolName: "arrow.up.forward.square", accessibilityDescription: nil)
            button.contentTintColor = .systemBlue
        }
        button.imagePosition = .imageLeading
    }

    public func showAccessibility(
        owner: PermissionGuidanceOwner = .settings,
        onGranted: (@MainActor () -> Void)? = nil
    ) {
        openGuide(for: .accessibility, owner: owner, onGranted: onGranted)
    }

    public func showAutomation(
        targetBundleIdentifier: String,
        targetAppName: String,
        owner: PermissionGuidanceOwner = .settings,
        knownDenied: Bool = false,
        onGranted: (@MainActor () -> Void)? = nil
    ) {
        openGuide(
            for: .automation(targetBundleIdentifier: targetBundleIdentifier, targetAppName: targetAppName),
            owner: owner,
            armSystemEventsDeniedFallback: knownDenied && targetBundleIdentifier == Self.systemEventsBundleIdentifier,
            onGranted: onGranted)
    }

    public func showFinderExtension(
        owner: PermissionGuidanceOwner = .settings,
        onGranted: (@MainActor () -> Void)? = nil
    ) {
        openGuide(for: Self.finderExtensionPermission, owner: owner, onGranted: onGranted)
    }

    public func beginRequest(for owner: PermissionGuidanceOwner) -> PermissionGuidanceRequestToken {
        globalGeneration &+= 1
        return PermissionGuidanceRequestToken(owner: owner, generation: globalGeneration)
    }

    public func isRequestValid(_ token: PermissionGuidanceRequestToken) -> Bool {
        token.generation == globalGeneration
            && token.generation > (ownerInvalidationGeneration[token.owner] ?? 0)
    }

    public func invalidateSession(for owner: PermissionGuidanceOwner) {
        ownerInvalidationGeneration[owner] = globalGeneration
        close(for: owner)
    }

    public func close(for owner: PermissionGuidanceOwner) {
        guard activeOwner == owner else { return }
        dismissPanel()
    }

    public func close() {
        globalGeneration &+= 1
        dismissPanel()
    }

    func applicationTerminated(bundleIdentifier: String?) {
        guard bundleIdentifier == "com.apple.systempreferences", let owner = activeOwner else { return }
        close(for: owner)
    }

    private func dismissPanel() {
        clearSession()
        dismissHandler()
    }

    private func clearSession() {
        activeOwner = nil
        settingsTerminationObserver = nil
        sessionStateObserver = nil
        systemEventsDeniedFallbackHint.arm(false)
    }

    private func openGuide(
        for permission: PermissionKind,
        owner: PermissionGuidanceOwner,
        armSystemEventsDeniedFallback: Bool = false,
        onGranted: (@MainActor () -> Void)?
    ) {
        globalGeneration &+= 1
        dismissPanel()
        activeOwner = owner
        systemEventsDeniedFallbackHint.arm(armSystemEventsDeniedFallback)
        settingsTerminationObserver = NSWorkspace.shared.notificationCenter
            .publisher(for: NSWorkspace.didTerminateApplicationNotification)
            .receive(on: DispatchQueue.main)
            .compactMap { $0.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication }
            .sink { [weak self] app in self?.applicationTerminated(bundleIdentifier: app.bundleIdentifier) }

        startGuidanceHandler(permission, owner, osProfile, locale) { [weak self] in
            self?.settingsTerminationObserver = nil
            self?.activeOwner = nil
            onGranted?()
        }
        if let companion {
            sessionStateObserver = companion.objectWillChange
                // Read the updated state after objectWillChange fires.
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in
                    guard let self, companion.sessionState == .idle else { return }
                    self.clearSession()
                }
        }
    }

    private static func resolveLocale(_ identifier: String?) -> GrantLocale {
        guard let identifier, !identifier.isEmpty else { return .en }
        if let exact = GrantLocale(rawValue: identifier) { return exact }
        return GrantLocale.resolveLanguage(preferredLanguages: [identifier]).locale
    }
}

private final class OneShotFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var armed = false

    func arm(_ value: Bool) {
        lock.lock()
        armed = value
        lock.unlock()
    }

    func consume() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let wasArmed = armed
        armed = false
        return wasArmed
    }
}
