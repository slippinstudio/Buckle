import ApplicationServices
import Darwin

enum AccessibilityTrust {
    // On macOS 27.3+, AXIsProcessTrusted() can return true for per-app grants;
    // query the global all-applications target silently without prompting.
    static func isTrusted() -> Bool {
        if #available(macOS 27.3, *),
            let targetKey = loadAXConstant("kAXTrustedCheckOptionTargetBundleIdentifier"),
            let allAppsTarget = loadAXConstant("kAXTrustedCheckTargetAllApplications")
        {
            let options: [String: Any] = [
                "AXTrustedCheckOptionPrompt": false,
                targetKey as String: allAppsTarget as String,
            ]
            return AXIsProcessTrustedWithOptions(options as CFDictionary)
        }
        return AXIsProcessTrusted()
    }

    private static func loadAXConstant(_ symbolName: String) -> CFString? {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), symbolName) else {
            return nil
        }
        return symbol.assumingMemoryBound(to: CFString.self).pointee
    }
}
