import AppKit
import ApplicationServices

/// Accessibility permission helpers. Tessera's input tap watches for the ⌘ tap itself, because it
/// also knows which shortcuts it swallowed; see `InputTap`.
@MainActor
enum CommandKeyMonitor {
    static var isTrusted: Bool { AXIsProcessTrusted() }

    /// Shows the macOS "allow Accessibility" prompt.
    static func requestPermission() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}

extension TaskbarSettings.StartKey {
    func accepts(keyCode: UInt16) -> Bool {
        switch self {
        case .off:    return false
        case .either: return keyCode == 55 || keyCode == 54
        case .left:   return keyCode == 55
        case .right:  return keyCode == 54
        }
    }
}
