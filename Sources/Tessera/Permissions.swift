import AppKit
import ApplicationServices
import Combine
import CoreBluetooth
import CoreLocation

/// What macOS lets Tessera do, read again every second while somebody is looking.
@MainActor
final class Permissions: ObservableObject {
    enum Answer: Equatable, Sendable { case yes, no, notAsked }
    struct Item: Identifiable, Equatable {
        var id: String
        var name: String
        var why: String
        var symbol: String
        var answer: Answer
        var required = false
    }
    @Published private(set) var items: [Item] = []
    @Published private(set) var menuBarHides = false
    private var automation = Answer.notAsked
    private var timer: Timer?
    private var viewers = 0
    private var bluetooth: CBCentralManager?
    private let location = CLLocationManager()

    var canMoveWindows: Bool { items.first { $0.required }?.answer == .yes }

    func start() {
        viewers += 1
        guard timer == nil else { return }
        refresh()
        timer = every(1) { [weak self] in self?.refresh() }
    }
    func stop() {
        viewers = max(viewers - 1, 0)
        guard viewers == 0 else { return }
        timer?.invalidate()
        timer = nil
    }

    private func refresh() {
        let l = location.authorizationStatus.rawValue, b = CBCentralManager.authorization.rawValue
        let new = [
            Item(id: "accessibility", name: "Accessibility", why: "Arranges windows and hears shortcuts. Tessera can't start without it.", symbol: "accessibility", answer: AXIsProcessTrusted() ? .yes : .no, required: true),
            Item(id: "automation", name: "System Events", why: "Hides the Mac's menu bar, and the buttons to log out, restart and shut down.", symbol: "gearshape.2", answer: automation),
            Item(id: "location", name: "Location", why: "Only for the names of Wi-Fi networks. Your position isn't used.", symbol: "location", answer: l == 0 ? .notAsked : [3, 4].contains(l) ? .yes : .no),
            Item(id: "bluetooth", name: "Bluetooth", why: "Lists your headphones, keyboard and mouse, and connects them.", symbol: "dot.radiowaves.left.and.right", answer: b == 0 ? .notAsked : b == 3 ? .yes : .no),
        ]
        if new != items { items = new }
        CFPreferencesAppSynchronize(kCFPreferencesAnyApplication)
        let hides = (CFPreferencesCopyAppValue("_HIHideMenuBar" as CFString, kCFPreferencesAnyApplication) as? NSNumber)?.boolValue ?? false
        if hides != menuBarHides { menuBarHides = hides }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let a = Self.systemEvents(ask: false)
            DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { if let a { self?.automation = a } } }
        }
    }

    /// nil when there's no telling, because System Events isn't running.
    private nonisolated static func systemEvents(ask: Bool) -> Answer? {
        let target = NSAppleEventDescriptor(bundleIdentifier: "com.apple.systemevents")
        guard let address = target.aeDesc else { return nil }
        switch AEDeterminePermissionToAutomateTarget(address, typeWildCard, typeWildCard, ask) {
        case 0: return .yes
        case -1743: return .no
        case -1744: return .notAsked
        default: return nil
        }
    }

    /// Asks if macOS still lets us, and otherwise opens the right page of System Settings.
    func allow(_ id: String) {
        let answer = items.first { $0.id == id }?.answer ?? .no
        switch id {
        case "accessibility":
            guard !AXIsProcessTrusted() else { return }
            // An entry from an older build looks switched on, but doesn't count for this one. It has to go first.
            DispatchQueue.global(qos: .userInitiated).async {
                Shell.tool("/usr/bin/tccutil", ["reset", "Accessibility", Bundle.main.bundleIdentifier ?? "dev.tessera.shell"])
                DispatchQueue.main.async { MainActor.assumeIsolated {
                    // Puts Tessera in the list.
                    _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
                    self.open("Privacy_Accessibility")
                } }
            }
        case "automation":
            if answer == .no { open("Privacy_Automation"); return }
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                // Only a running program can be asked about.
                Shell.tool("/usr/bin/open", ["-gj", "-b", "com.apple.systemevents"])
                Thread.sleep(forTimeInterval: 0.6)
                let a = Self.systemEvents(ask: true)
                DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { if let a { self?.automation = a } } }
            }
        case "location":
            if answer == .notAsked { location.requestWhenInUseAuthorization() } else { open("Privacy_LocationServices") }
        case "bluetooth":
            // Making one is what brings up the question.
            if answer == .notAsked { bluetooth = CBCentralManager(delegate: nil, queue: nil) } else { open("Privacy_Bluetooth") }
        default: break
        }
    }

    private func open(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?" + pane) { NSWorkspace.shared.open(url) }
    }

    func openMenuBarSettings() {
        // macOS 26 calls the old Control Center page "Menu Bar".
        if let url = URL(string: "x-apple.systempreferences:com.apple.ControlCenter-Settings.extension") { NSWorkspace.shared.open(url) }
    }
}

/// One part of Tessera and how it's doing.
struct PartState: Identifiable, Equatable {
    enum Health: Equatable, Sendable { case good, off, bad }
    var id: String { name }
    var name: String
    var detail: String
    var symbol: String
    var health: Health
}
