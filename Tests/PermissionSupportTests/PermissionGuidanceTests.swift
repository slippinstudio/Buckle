import AppKit
import CoreServices
import GrantKit
import Testing

@testable import BucklePermissionSupport

@Test @MainActor func permissionGuidanceUsesGrantKitTranslationsForAllAppLanguages() throws {
    let grantedTitles = [
        "en": "Granted", "zh-Hans": "已授权", "zh-Hant": "已授權", "ja": "許可済み",
        "ko": "허용됨", "de": "Erlaubt", "fr": "Autorisé", "es": "Permitido",
    ]
    let accessibilityTitles: [OSProfile: [String: String]] = [
        .macOS13To26: [
            "en": "Accessibility",
            "zh-Hans": "辅助功能",
            "zh-Hant": "輔助使用",
            "ja": "アクセシビリティ",
            "ko": "손쉬운 사용",
            "de": "Bedienungshilfen",
            "fr": "Accessibilité",
            "es": "Accesibilidad",
        ],
        .macOS27_0To27_2: [
            "en": "Device Control and Data Access",
            "zh-Hans": "设备控制和数据访问",
            "zh-Hant": "裝置控制與資料取用",
            "ja": "デバイス制御とデータアクセス",
            "ko": "기기 제어 및 데이터 접근",
            "de": "Gerätesteuerung und Datenzugriff",
            "fr": "Contrôle de l’appareil et accès aux données",
            "es": "Control de dispositivos y acceso a datos",
        ],
        .macOS27_3Plus: [
            "en": "System & App Protection Override",
            "zh-Hans": "系统与App保护覆盖",
            "zh-Hant": "覆蓋系統與App防護",
            "ja": "システムとアプリの保護の上書き",
            "ko": "시스템 및 앱 보호 기능 오버라이드",
            "de": "Umgehen von Schutzfunktionen für System und Apps",
            "fr": "Ignorer les protections du système et des apps",
            "es": "Anulación de las protecciones del sistema y las apps",
        ],
    ]

    for (language, title) in grantedTitles {
        for (profile, titlesByLanguage) in accessibilityTitles {
            let guidance = PermissionGuidance(
                localeIdentifier: language,
                osProfile: profile,
                registry: PermissionRegistry(),
                startGuidance: { _, _, _, _ in },
                dismiss: {})
            let button = NSButton()
            guidance.configure(button, status: .granted)
            #expect(button.title == title)
            #expect(button.image != nil)
            #expect(button.contentTintColor == .systemGreen)
            let expectedTitle = try #require(titlesByLanguage[language])
            #expect(guidance.accessibilityTitle == expectedTitle)
            guidance.close()
        }
    }
}

@Test @MainActor func permissionGuidanceKeepsUnknownDeniedAndCustomActionTitleDistinctFromGranted() {
    let guidance = PermissionGuidance(
        localeIdentifier: "en",
        registry: PermissionRegistry(),
        startGuidance: { _, _, _, _ in },
        dismiss: {})
    defer { guidance.close() }
    let button = NSButton()
    for (status, title) in [
        (PermissionGuidance.Status.checking, "Checking…"), (.notGranted, "Grant"), (.unknown, "Open"),
    ] {
        guidance.configure(button, status: status)
        #expect(button.title == title)
        #expect(button.contentTintColor == .systemBlue)
    }
    guidance.configure(button, status: .notGranted, actionTitle: "Request Accessibility")
    #expect(button.title == "Request Accessibility")
    #expect(button.contentTintColor == .systemBlue)
}

@Test @MainActor func permissionGuidanceInjectsSilentAccessibilityAndFinderExtensionProbes() async {
    let registry = PermissionRegistry()
    final class Box: @unchecked Sendable {
        var trusted = false
        var finderStatus: FinderExtensionProbeStatus = .disabled
    }
    let box = Box()
    let guidance = PermissionGuidance(
        localeIdentifier: "en",
        registry: registry,
        accessibilityGranted: { box.trusted },
        startGuidance: { _, _, _, _ in },
        dismiss: {})
    defer { guidance.close() }

    #expect(await PermissionChecker.status(for: .accessibility, registry: registry) == .notDetermined)
    box.trusted = true
    #expect(await PermissionChecker.status(for: .accessibility, registry: registry) == .granted)

    let beforeProbePlan = registry.plan(
        for: PermissionGuidance.finderExtensionPermission,
        context: GuidanceContext(appName: "Buckle", osProfile: .macOS13To26, locale: .en))
    #expect(!beforeProbePlan.canAutoVerify)

    guidance.registerFinderExtensionProbe { box.finderStatus }
    let afterProbePlan = registry.plan(
        for: PermissionGuidance.finderExtensionPermission,
        context: GuidanceContext(appName: "Buckle", osProfile: .macOS13To26, locale: .en))
    #expect(afterProbePlan.canAutoVerify)
    #expect(
        await PermissionChecker.status(for: PermissionGuidance.finderExtensionPermission, registry: registry)
            == .notDetermined)
    box.finderStatus = .enabled
    #expect(
        await PermissionChecker.status(for: PermissionGuidance.finderExtensionPermission, registry: registry)
            == .granted)
    box.finderStatus = .unavailable("missing")
    #expect(
        await PermissionChecker.status(for: PermissionGuidance.finderExtensionPermission, registry: registry)
            == .unavailable("missing"))
}

@Test @MainActor func permissionGuidanceToleratesSystemEventsIdleExitDuringPolling() async {
    #expect(PermissionGuidance.mapAutomationOSStatus(noErr) == .granted)
    #expect(PermissionGuidance.mapAutomationOSStatus(OSStatus(errAEEventNotPermitted)) == .denied)
    #expect(PermissionGuidance.mapAutomationOSStatus(OSStatus(errAEEventWouldRequireUserConsent)) == .notDetermined)
    #expect(PermissionGuidance.mapAutomationOSStatus(OSStatus(procNotFound)) == .notDetermined)
    #expect(
        PermissionGuidance.mapAutomationOSStatus(OSStatus(procNotFound), treatNotRunningAsDenied: true) == .denied)
    #expect(PermissionGuidance.mapAutomationOSStatus(-1234) == .unavailable("OSStatus -1234"))

    let registry = PermissionRegistry()
    let guidance = PermissionGuidance(
        localeIdentifier: "en",
        registry: registry,
        systemEventsStatusQuery: { OSStatus(procNotFound) },
        startGuidance: { _, _, _, _ in },
        dismiss: {})
    defer { guidance.close() }

    let systemEventsKind = PermissionKind.automation(
        targetBundleIdentifier: PermissionGuidance.systemEventsBundleIdentifier,
        targetAppName: "System Events")
    let finderKind = PermissionKind.automation(
        targetBundleIdentifier: "com.apple.finder",
        targetAppName: "Finder")
    #expect(registry.statusProbe(for: systemEventsKind) != nil)
    #expect(registry.statusProbe(for: finderKind) == nil)

    // Without a post-denial handoff, procNotFound (-600) maps to .notDetermined.
    #expect(await PermissionChecker.status(for: systemEventsKind, registry: registry) == .notDetermined)

    // Immediately after an explicit System Events denial, the initial preStatus probe treats -600
    // as .denied so GrantKit enters deniedFallback, while subsequent polls return .notDetermined.
    guidance.showAutomation(
        targetBundleIdentifier: PermissionGuidance.systemEventsBundleIdentifier,
        targetAppName: "System Events",
        owner: .onboarding,
        knownDenied: true)
    #expect(await PermissionChecker.status(for: systemEventsKind, registry: registry) == .denied)
    #expect(await PermissionChecker.status(for: systemEventsKind, registry: registry) == .notDetermined)

    // Closing the guide disarms an unconsumed post-denial hint so it cannot leak to later probes.
    guidance.showAutomation(
        targetBundleIdentifier: PermissionGuidance.systemEventsBundleIdentifier,
        targetAppName: "System Events",
        owner: .settings,
        knownDenied: true)
    guidance.close()
    #expect(await PermissionChecker.status(for: systemEventsKind, registry: registry) == .notDetermined)

    guidance.registerAutomationProbe(targetBundleIdentifier: PermissionGuidance.systemEventsBundleIdentifier) {
        PermissionGuidance.mapAutomationOSStatus(OSStatus(procNotFound))
    }
    #expect(await PermissionChecker.status(for: systemEventsKind, registry: registry) == .notDetermined)
}

@Suite(.serialized) struct PermissionGuidanceLifecycleTests {
    @Test @MainActor func guidanceRoutesAccessibilityAutomationAndFinderExtensionAndHandlesGrant() {
        var started: [PermissionKind] = []
        var pendingGrant: (@MainActor () -> Void)?
        var dismissals = 0
        var grantedCount = 0
        let guidance = PermissionGuidance(
            localeIdentifier: "en",
            registry: PermissionRegistry(),
            startGuidance: { permission, _, _, onGranted in
                started.append(permission)
                pendingGrant = onGranted
            },
            dismiss: { dismissals += 1 })
        defer { guidance.close() }

        guidance.showAccessibility(owner: .onboarding) { grantedCount += 1 }
        #expect(started == [.accessibility])
        guidance.close(for: .settings)
        #expect(dismissals == 1)

        pendingGrant?()
        #expect(grantedCount == 1)

        guidance.showAutomation(
            targetBundleIdentifier: "com.apple.systemevents", targetAppName: "System Events", owner: .settings)
        guidance.showAutomation(
            targetBundleIdentifier: "com.apple.finder", targetAppName: "Finder", owner: .settings)
        guidance.showFinderExtension(owner: .settings)
        #expect(
            started == [
                .accessibility,
                .automation(targetBundleIdentifier: "com.apple.systemevents", targetAppName: "System Events"),
                .automation(targetBundleIdentifier: "com.apple.finder", targetAppName: "Finder"),
                PermissionGuidance.finderExtensionPermission,
            ])
    }

    @Test @MainActor func guidanceClosesOnlyWhenSystemSettingsTerminates() {
        var dismissals = 0
        let guidance = PermissionGuidance(
            localeIdentifier: "en",
            registry: PermissionRegistry(),
            startGuidance: { _, _, _, _ in },
            dismiss: { dismissals += 1 })
        defer { guidance.close() }

        guidance.showAccessibility(owner: .settings)
        let afterOpenDismissals = dismissals
        guidance.applicationTerminated(bundleIdentifier: "com.apple.finder")
        #expect(dismissals == afterOpenDismissals)
        guidance.applicationTerminated(bundleIdentifier: "com.apple.systempreferences")
        #expect(dismissals == afterOpenDismissals + 1)
        guidance.applicationTerminated(bundleIdentifier: "com.apple.systempreferences")
        #expect(dismissals == afterOpenDismissals + 1)
    }

    @Test @MainActor func crossWindowRequestTokensInvalidateEarlierRequestsWithoutDisruptingOtherOwners() {
        var dismissals = 0
        let guidance = PermissionGuidance(
            localeIdentifier: "en",
            registry: PermissionRegistry(),
            startGuidance: { _, _, _, _ in },
            dismiss: { dismissals += 1 })
        defer { guidance.close() }

        // Opening a guide in another window invalidates an earlier in-flight async request.
        let onboardingToken = guidance.beginRequest(for: .onboarding)
        #expect(guidance.isRequestValid(onboardingToken))
        guidance.showAccessibility(owner: .settings)
        #expect(!guidance.isRequestValid(onboardingToken))

        // Starting a new request in another window supersedes any earlier pending request.
        let earlierSettingsToken = guidance.beginRequest(for: .settings)
        #expect(guidance.isRequestValid(earlierSettingsToken))
        let newerOnboardingToken = guidance.beginRequest(for: .onboarding)
        #expect(!guidance.isRequestValid(earlierSettingsToken))
        #expect(guidance.isRequestValid(newerOnboardingToken))

        // Closing one window only invalidates that owner's pending requests and guide, not the other window's.
        guidance.showAccessibility(owner: .onboarding)
        let activeSettingsToken = guidance.beginRequest(for: .settings)
        let dismissalsBeforeOnboardingClose = dismissals
        guidance.invalidateSession(for: .onboarding)
        #expect(dismissals == dismissalsBeforeOnboardingClose + 1)
        #expect(guidance.isRequestValid(activeSettingsToken))

        // Closing the owning window invalidates its own pending request; a subsequent request becomes valid again.
        guidance.invalidateSession(for: .settings)
        #expect(!guidance.isRequestValid(activeSettingsToken))
        let recoveredSettingsToken = guidance.beginRequest(for: .settings)
        #expect(guidance.isRequestValid(recoveredSettingsToken))

        // Closing a host's existing guide before starting async work keeps the newly issued request token valid.
        guidance.showAccessibility(owner: .settings)
        let finderEnableToken = guidance.beginRequest(for: .settings)
        let dismissalsBeforeClose = dismissals
        guidance.close(for: .settings)
        #expect(dismissals == dismissalsBeforeClose + 1)
        #expect(guidance.isRequestValid(finderEnableToken))

        // A global close (e.g. app termination) invalidates all pending requests.
        guidance.close()
        #expect(!guidance.isRequestValid(finderEnableToken))
    }
}
