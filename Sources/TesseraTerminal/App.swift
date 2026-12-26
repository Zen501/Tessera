import AppKit
import Foundation
import SwiftUI
import TerminalCore
import TesseraLive

@MainActor
final class TerminalApp: NSObject, NSApplicationDelegate {
    private var windows: [TerminalWindow] = []
    private var settingsWindow: NSWindow?
    private let preferences = PreferencesModel()
    private var config = TerminalConfig()
    private var scheme = Scheme.named[0].scheme
    private var dates: [String: Date] = [:]
    private var openedSomething = false
    private var live: LiveMode?

    private let folder: URL = {
        let base = ProcessInfo.processInfo.environment["XDG_CONFIG_HOME"].map { URL(fileURLWithPath: $0) } ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config")
        return base.appendingPathComponent("tessera")
    }()
    private var file: URL { folder.appendingPathComponent("terminal.conf") }
    /// Written by Tessera whenever its theme changes.
    private var tesseraColors: URL { folder.appendingPathComponent("colors.conf") }

    func applicationDidFinishLaunching(_ note: Notification) {
        load()
        installMenu()
        preferences.set = { [weak self] in self?.set($0, $1) }
        preferences.openFile = { [weak self] in self?.editConfig() }
        preferences.setUpFish = { [weak self] in self?.setUpFish() }
        // Tessera asks for a window this way. Nothing more than that can be asked.
        _ = DistributedNotificationCenter.default().addObserver(forName: Notification.Name("dev.tessera.terminal.new"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.askedForWindow() }
        }
        every(1) { [weak self] in self?.checkFiles() }
        live = LiveMode(.terminal) { [weak self] n in self?.windows.lazy.compactMap { $0.window as? LiveWindow }.first { $0.windowNumber == n } }
        if !openedSomething { askedForWindow() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { askedForWindow() }
        return true
    }

    /// Tessera's request and the click on the app's icon that comes with it arrive in any order. Together they mean one window.
    private var lastAsked = Date.distantPast
    private func askedForWindow() {
        guard Date().timeIntervalSince(lastAsked) > 0.4 else { return }
        lastAsked = Date()
        newWindow(in: nil)
    }

    /// Folders dropped on the icon, or opened with the terminal from Finder.
    func application(_ application: NSApplication, open urls: [URL]) {
        if config.values.isEmpty { load() }
        for u in urls where u.isFileURL {
            openedSomething = true
            var isFolder: ObjCBool = false
            _ = FileManager.default.fileExists(atPath: u.path, isDirectory: &isFolder)
            newWindow(in: isFolder.boolValue ? u.path : u.deletingLastPathComponent().path)
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard windows.contains(where: \.isBusy) else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "Quit while programs are running?"
        alert.informativeText = "Closing ends them, and anything unsaved is lost."
        alert.addButton(withTitle: "Quit")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn ? .terminateNow : .terminateCancel
    }

    // MARK: Config

    private func read(_ u: URL) -> String? { try? String(contentsOf: u, encoding: .utf8) }
    private var watched: Set<String> = []

    private func load() {
        if !FileManager.default.fileExists(atPath: file.path) {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var text = defaultTerminalConfig
            // Someone who already uses kitty keeps their settings.
            let kitty = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/kitty/kitty.conf")
            if FileManager.default.fileExists(atPath: kitty.path) { text += "\n# Found your kitty settings. What they say wins over everything above.\ninclude ~/.config/kitty/kitty.conf\n" }
            try? text.write(to: file, atomically: true, encoding: .utf8)
        }
        watched = [file.path, tesseraColors.path]
        // Includes are relative to the file they're in.
        var base = folder
        config = TerminalConfig(read(file) ?? defaultTerminalConfig) { [self] name in
            let path = (name as NSString).expandingTildeInPath
            let url = path.hasPrefix("/") ? URL(fileURLWithPath: path) : base.appendingPathComponent(path)
            watched.insert(url.path)
            guard let text = read(url) else { return nil }
            base = url.deletingLastPathComponent()
            return text
        }
        let start: Scheme
        switch config.text("theme") {
        case "tessera": start = read(tesseraColors).map { Scheme(TerminalConfig($0), base: Scheme.named[0].scheme) } ?? Scheme.named[0].scheme
        case "none": start = .plain
        case let name: start = Scheme.named.first { $0.name == name }?.scheme ?? Scheme.named[0].scheme
        }
        scheme = Scheme(config, base: start)
        dates = modified()
        preferences.config = config
        windows.forEach { $0.apply(appearance) }
    }

    private var appearance: Appearance { Appearance(config: config, scheme: scheme, fontSize: CGFloat(config.number("font_size"))) }

    private func modified() -> [String: Date] {
        var out: [String: Date] = [:]
        for p in watched { out[p] = (try? FileManager.default.attributesOfItem(atPath: p))?[.modificationDate] as? Date }
        return out
    }
    private func checkFiles() { if modified() != dates { load() } }

    private func set(_ key: String, _ value: String) {
        guard let source = read(file) else { return }
        do { try TerminalConfig.set(key, to: value, in: source).write(to: file.resolvingSymlinksInPath(), atomically: true, encoding: .utf8) } catch {
            NSAlert(error: error).runModal()
            return
        }
        load()
    }

    private func editConfig() { NSWorkspace.shared.open(file) }

    // MARK: Windows

    private func newWindow(in directory: String?) {
        let w = TerminalWindow(appearance, directory: directory)
        w.onClose = { [weak self] closed in after(0) { self?.windows.removeAll { $0 === closed } } }
        w.onNewWindow = { [weak self] in self?.newWindow(in: $0) }
        w.onSettings = { [weak self] in self?.openSettings() }
        w.onEditConfig = { [weak self] in self?.editConfig() }
        w.onReload = { [weak self] in self?.load() }
        if let last = windows.last?.window, let new = w.window { new.setFrameOrigin(CGPoint(x: last.frame.minX + 24, y: last.frame.minY - 24)) }
        windows.append(w)
        NSApp.activate(ignoringOtherApps: true)
        w.show()
    }

    private var front: TerminalWindow? { windows.first { $0.window?.isMainWindow == true } ?? windows.last }

    private func openSettings() {
        if settingsWindow == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: PreferencesView(model: preferences)))
            w.title = "Terminal Settings"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.center()
            settingsWindow = w
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    private func setUpFish() {
        if ShellChoice.fish != nil {
            let alert = NSAlert()
            alert.messageText = "fish is installed"
            alert.informativeText = "New windows and tabs use it already, unless the shell option in terminal.conf says otherwise."
            alert.runModal()
            return
        }
        let brew = ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"].first { FileManager.default.isExecutableFile(atPath: $0) }
        let alert = NSAlert()
        alert.messageText = "Set up fish"
        alert.informativeText = brew != nil ? "Homebrew can install it. The command is typed for you in a new tab; press Return there to run it. Windows you open afterwards use fish."
            : "Homebrew isn't on this Mac, so download the installer from fishshell.com. Windows you open afterwards use fish."
        alert.addButton(withTitle: brew != nil ? "Continue" : "Open fishshell.com")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        if let brew {
            if windows.isEmpty { newWindow(in: nil) } else { front?.newTab() }
            after(0.8) { [weak self] in self?.front?.type("\(brew) install fish") }
        } else if let url = URL(string: "https://fishshell.com") { NSWorkspace.shared.open(url) }
    }

    // MARK: Menu

    private func installMenu() {
        let main = NSMenu()
        func add(_ title: String, _ items: [NSMenuItem]) {
            let holder = NSMenuItem(title: title, action: nil, keyEquivalent: ""), menu = NSMenu(title: title)
            items.forEach(menu.addItem)
            holder.submenu = menu
            main.addItem(holder)
        }
        func item(_ title: String, _ action: String) -> NSMenuItem {
            let i = ActionItem(title) { [weak self] in
                if let w = self?.front { w.performOnActive(action) } else if ["new_os_window", "new_tab"].contains(action) { self?.newWindow(in: nil) }
            }
            if let c = config.chord(for: action), c.key.count == 1 {
                i.keyEquivalent = c.key
                var m: NSEvent.ModifierFlags = []
                if c.mods.contains(.command) { m.insert(.command) }
                if c.mods.contains(.shift) { m.insert(.shift) }
                if c.mods.contains(.option) { m.insert(.option) }
                if c.mods.contains(.control) { m.insert(.control) }
                i.keyEquivalentModifierMask = m
            }
            return i
        }
        let settings = ActionItem("Settings…") { [weak self] in self?.openSettings() }
        settings.keyEquivalent = ","
        add("Terminal", [
            NSMenuItem(title: "About Tessera Terminal", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: ""), .separator(),
            settings, ActionItem("Edit terminal.conf") { [weak self] in self?.editConfig() }, ActionItem("Reload Settings") { [weak self] in self?.load() }, .separator(),
            NSMenuItem(title: "Hide", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h"),
            NSMenuItem(title: "Quit Tessera Terminal", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"),
        ])
        add("Shell", [
            item("New Window", "new_os_window"), item("New Tab", "new_tab"), item("Split Right", "split_right"), item("Split Down", "split_down"), .separator(),
            item("Close", "close_window"), item("Close Tab", "close_tab"), .separator(),
            ActionItem("Set Up fish…") { [weak self] in self?.setUpFish() },
        ])
        add("Edit", [
            NSMenuItem(title: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x"),
            NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"),
            NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"),
            NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"), .separator(),
            item("Find…", "search"), item("Clear", "clear_terminal"),
        ])
        add("View", [
            item("Bigger", "change_font_size all +1"), item("Smaller", "change_font_size all -1"), item("Original Size", "change_font_size all 0"), .separator(),
            item("Zoom Pane", "toggle_zoom"), item("Next Tab", "next_tab"), item("Previous Tab", "previous_tab"), item("Full Screen", "toggle_fullscreen"),
        ])
        NSApp.mainMenu = main
    }
}
