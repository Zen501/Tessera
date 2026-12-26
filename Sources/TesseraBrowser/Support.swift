import AppKit
import Combine
import CoreGraphics
import SwiftUI
import TesseraCore

/// A value that belongs to one view.
@MainActor
final class Local<Value>: ObservableObject {
    @Published var value: Value
    init(_ value: Value) { self.value = value }
}

@MainActor
@discardableResult
func every(_ seconds: TimeInterval, _ body: @escaping @MainActor () -> Void) -> Timer {
    let timer = Timer(timeInterval: seconds, repeats: true) { _ in MainActor.assumeIsolated { body() } }
    RunLoop.main.add(timer, forMode: .common)
    return timer
}

@MainActor
func after(_ seconds: TimeInterval, _ body: @escaping @MainActor () -> Void) {
    DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { MainActor.assumeIsolated { body() } }
}

extension NSColor {
    static func hex(_ c: Int, _ alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat(c >> 16 & 255) / 255, green: CGFloat(c >> 8 & 255) / 255, blue: CGFloat(c & 255) / 255, alpha: alpha)
    }
}

/// A menu item that runs a closure.
final class ActionItem: NSMenuItem {
    private let run: @MainActor () -> Void

    init(_ title: String, _ key: String = "", _ modifiers: NSEvent.ModifierFlags = .command, on: Bool = false, _ run: @escaping @MainActor () -> Void) {
        self.run = run
        super.init(title: L(title), action: #selector(fire), keyEquivalent: key)
        keyEquivalentModifierMask = modifiers
        target = self
        state = on ? .on : .off
    }

    required init(coder: NSCoder) { fatalError("not used") }

    @objc private func fire() { let run = run; MainActor.assumeIsolated { run() } }
}

/// What the browser remembers, and Tessera's colors.
@MainActor
final class BrowserSettings: ObservableObject {
    @Published var state = BrowserState() { didSet { if state != oldValue { saveSoon() } } }
    @Published private(set) var back = 0x1E1F26
    @Published private(set) var text = 0xE8E8F0
    @Published private(set) var accent = 0x8AB4F8
    private let file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Tessera Browser/state.json")
    private let tessera = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/tessera")
    private var saves = 0, seen: Date?

    init() {
        if let data = try? Data(contentsOf: file), let s = try? JSONDecoder().decode(BrowserState.self, from: data) { state = s }
        readTessera()
        every(2) { [weak self] in self?.readTessera() }
    }

    private func readTessera() {
        let colors = tessera.appendingPathComponent("colors.conf")
        let date = (try? FileManager.default.attributesOfItem(atPath: colors.path))?[.modificationDate] as? Date
        guard date != seen || date == nil && seen == nil else { return }
        seen = date
        if let t = try? String(contentsOf: colors, encoding: .utf8), let c = Browsing.colors(t), (c.back, c.text, c.accent) != (back, text, accent) { back = c.back; text = c.text; accent = c.accent }
        if let t = try? String(contentsOf: tessera.appendingPathComponent("tessera.conf"), encoding: .utf8) { Strings.use(Config(t).text("general:language")) }
    }

    private func saveSoon() {
        saves += 1
        let mine = saves
        after(0.5) { [weak self] in if let self, mine == self.saves { self.save() } }
    }

    func save() {
        let folder = file.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(state) else { return }
        try? data.write(to: file, options: .atomic)
        // Nobody else on this Mac needs to know what's open.
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    static func isLight(_ c: Int) -> Bool { Double(c >> 16 & 255) * 0.299 + Double(c >> 8 & 255) * 0.587 + Double(c & 255) * 0.114 > 140 }
}
