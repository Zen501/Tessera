import AppKit
import CoreGraphics
import Foundation
import SwiftUI
import TesseraCore
import TesseraLive

@MainActor
final class BrowserApp: NSObject, NSApplicationDelegate {
    private let settings = BrowserSettings()
    private var windows: [BrowserWindow] = []
    private var live: LiveMode?
    private var wantsURL: [URL] = [], isReady = false, isQuitting = false

    func applicationDidFinishLaunching(_ note: Notification) {
        Blocker.shared.onReady = { [weak self] in self?.windows.forEach { $0.applyBlocking() } }
        Blocker.shared.prepare()
        installMenu()
        live = LiveMode(.browser) { [weak self] n in self?.windows.lazy.compactMap { $0.window as? LiveWindow }.first { $0.windowNumber == n } }
        isReady = true
        let old = settings.state.tabs.prefix(40).compactMap { URL(string: $0) }.filter { ["http", "https"].contains($0.scheme?.lowercased() ?? "") }
        let w = newWindow(empty: !(old + wantsURL).isEmpty)
        w.restore(old + wantsURL)
        wantsURL = []
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { _ = newWindow() }
        return true
    }

    /// Links from other apps. Only websites.
    func application(_ application: NSApplication, open urls: [URL]) {
        let good = urls.filter { ["http", "https"].contains($0.scheme?.lowercased() ?? "") }
        guard isReady else { wantsURL += good; return }
        guard !good.isEmpty else { return }
        let w = windows.last { !$0.isPrivate } ?? newWindow(empty: true)
        good.forEach { w.newTab($0) }
        w.window?.makeKeyAndOrderFront(nil)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if Downloads.shared.isRunning {
            let a = NSAlert()
            a.messageText = L("Quit while something is downloading?")
            a.informativeText = L("It stops, and has to start again.")
            a.addButton(withTitle: L("Cancel"))
            a.addButton(withTitle: L("Quit"))
            guard a.runModal() == .alertSecondButtonReturn else { return .terminateCancel }
        }
        isQuitting = true
        settings.save()
        return .terminateNow
    }

    // MARK: Windows

    @discardableResult
    private func newWindow(isPrivate: Bool = false, empty: Bool = false) -> BrowserWindow {
        let w = BrowserWindow(settings, isPrivate: isPrivate)
        w.onClose = { [weak self] closed in
            guard let self else { return }
            // The last window with its tabs comes back next time; one that was closed on purpose doesn't.
            after(0) { self.windows.removeAll { $0 === closed }; self.remember() }
        }
        w.onChange = { [weak self] in self?.remember() }
        if let last = windows.last?.window, let new = w.window { new.setFrameOrigin(CGPoint(x: last.frame.minX + 24, y: last.frame.minY - 24)) }
        windows.append(w)
        if !empty { w.newTab() }
        NSApp.activate(ignoringOtherApps: true)
        w.showWindow(nil)
        w.window?.makeKeyAndOrderFront(nil)
        return w
    }

    private func remember() {
        guard !isQuitting else { return }
        let all = windows.filter { !$0.isPrivate }.flatMap(\.urls)
        if all != settings.state.tabs { settings.state.tabs = all }
    }

    private var front: BrowserWindow? { windows.first { $0.window?.isKeyWindow == true } ?? windows.first { $0.window?.isMainWindow == true } ?? windows.last }

    // MARK: Menu

    private func installMenu() {
        let main = NSMenu()
        func add(_ title: String, _ items: [NSMenuItem]) {
            let holder = NSMenuItem(title: L(title), action: nil, keyEquivalent: ""), menu = NSMenu(title: L(title))
            items.forEach(menu.addItem)
            holder.submenu = menu
            main.addItem(holder)
        }
        func on(_ title: String, _ key: String = "", _ mods: NSEvent.ModifierFlags = .command, _ run: @escaping @MainActor (BrowserWindow) -> Void) -> NSMenuItem {
            ActionItem(title, key, mods) { [weak self] in if let w = self?.front { run(w) } }
        }
        add("Browser", [
            NSMenuItem(title: L("About Tessera Browser"), action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: ""), .separator(),
            NSMenuItem(title: L("Hide"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h"),
            NSMenuItem(title: L("Quit Tessera Browser"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"),
        ])
        add("File", [
            ActionItem("New tab", "t") { [weak self] in if let w = self?.front { w.newTab() } else { self?.newWindow() } },
            ActionItem("New window", "n") { [weak self] in self?.newWindow() },
            ActionItem("New private window", "n", [.command, .shift]) { [weak self] in self?.newWindow(isPrivate: true) }, .separator(),
            on("Open address", "l") { $0.editAddress() },
            on("Close tab", "w") { $0.closeTab() }, on("Open the closed tab again", "t", [.command, .shift]) { $0.reopenTab() },
        ])
        add("Edit", [
            NSMenuItem(title: L("Undo"), action: Selector(("undo:")), keyEquivalent: "z"), NSMenuItem(title: L("Redo"), action: Selector(("redo:")), keyEquivalent: "Z"), .separator(),
            NSMenuItem(title: L("Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x"), NSMenuItem(title: L("Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c"),
            NSMenuItem(title: L("Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v"), NSMenuItem(title: L("Select all"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"), .separator(),
            on("Find on this page", "f") { $0.startFind() },
        ])
        add("View", [
            on("Reload", "r") { $0.page?.reload() }, on("Back", "[") { $0.page?.back() }, on("Forward", "]") { $0.page?.forward() }, .separator(),
            on("Bigger", "+") { $0.page?.zoom(1.1) }, on("Smaller", "-") { $0.page?.zoom(1 / 1.1) }, on("Original size", "0") { $0.page?.zoom(nil) }, .separator(),
            on("Add to favorites or remove", "d") { $0.toggleFavorite() },
            on("Next tab", "\t", .control) { $0.step(1) }, on("Previous tab", "\t", [.control, .shift]) { $0.step(-1) },
        ] + (1...9).map { n in on("Tab \(n)", "\(n)") { $0.select(number: n) } })
        NSApp.mainMenu = main
    }
}
