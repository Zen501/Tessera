import AppKit
import QuartzCore

/// Calls back once per screen refresh, so motion runs at 120 Hz on ProMotion displays.
@MainActor
final class DisplayTicker: NSObject {
    private var link: CADisplayLink?
    private var last: CFTimeInterval?
    var onTick: ((Double) -> Void)?

    func start() {
        guard link == nil, let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let l = screen.displayLink(target: self, selector: #selector(tick(_:)))
        l.add(to: .main, forMode: .common)
        link = l
        last = nil
    }

    func stop() {
        link?.invalidate()
        link = nil
    }

    @objc private func tick(_ l: CADisplayLink) {
        let now = l.timestamp
        onTick?(last.map { now - $0 } ?? l.duration)
        last = now
    }
}

/// A menu item that runs a closure.
final class ActionItem: NSMenuItem {
    private let run: @MainActor () -> Void

    init(_ title: String, symbol: String? = nil, on: Bool = false, _ run: @escaping @MainActor () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
        state = on ? .on : .off
        if let symbol { image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
    }

    required init(coder: NSCoder) { fatalError("not used") }

    @objc private func fire() { let run = run; MainActor.assumeIsolated { run() } }
}

enum MainMenu {
    /// Tessera is a normal app, so it has a menu bar. The Edit menu also makes ⌘C and ⌘V work in its text fields.
    @MainActor
    static func install(settings: @escaping @MainActor () -> Void, leave: @escaping @MainActor () -> Void) {
        let main = NSMenu()
        func add(_ title: String, _ items: [NSMenuItem]) {
            let holder = NSMenuItem(title: title, action: nil, keyEquivalent: ""), menu = NSMenu(title: title)
            items.forEach(menu.addItem)
            holder.submenu = menu
            main.addItem(holder)
        }
        let open = ActionItem("Settings…", settings)
        open.keyEquivalent = ","
        add("Tessera", [
            NSMenuItem(title: "About Tessera", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: ""),
            .separator(), open, ActionItem("Show or Hide Tessera Desktop", leave), .separator(),
            NSMenuItem(title: "Quit Tessera", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"),
        ])
        add("Edit", [
            NSMenuItem(title: "Undo", action: Selector(("undo:")), keyEquivalent: "z"),
            NSMenuItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "Z"),
            .separator(),
            NSMenuItem(title: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x"),
            NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"),
            NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"),
            NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"),
        ])
        add("Window", [NSMenuItem(title: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")])
        NSApp.mainMenu = main
    }
}
