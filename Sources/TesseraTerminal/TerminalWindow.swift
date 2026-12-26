import AppKit
import CoreGraphics
import QuartzCore
import SwiftUI
import TerminalCore
import TesseraLive

/// Private window server call that kitty and others use for the blur behind a see-through window.
/// If Apple ever removes it, the window is simply clear instead of frosted.
private enum Blur {
    private typealias Connection = @convention(c) () -> Int32
    private typealias SetRadius = @convention(c) (Int32, Int, Int32) -> Int32
    private static func symbol<T>(_ name: String, as type: T.Type) -> T? {
        guard let p = dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) else { return nil }
        return unsafeBitCast(p, to: type)
    }
    @MainActor static func set(_ window: NSWindow, radius: Int) {
        guard window.windowNumber > 0, let connection = symbol("CGSMainConnectionID", as: Connection.self), let set = symbol("CGSSetWindowBackgroundBlurRadius", as: SetRadius.self) else { return }
        _ = set(connection(), window.windowNumber, Int32(radius))
    }
}

/// The window's background and everything on it.
private final class RootView: NSView {
    let back = CALayer()
    var onLayout: () -> Void = {}
    override var isFlipped: Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(back)
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        back.frame = bounds
        CATransaction.commit()
        onLayout()
    }
}

private final class FlippedView: NSView { override var isFlipped: Bool { true } }

/// Behind the tabs. Wherever there isn't one, the window can be dragged.
private final class DragArea: NSView {
    override var mouseDownCanMoveWindow: Bool { false }
    override func mouseDown(with e: NSEvent) {
        if e.clickCount == 2 { window?.performZoom(nil) } else { window?.performDrag(with: e) }
    }
}

private final class DividerView: NSView {
    var divider: Splits.Divider?
    var color = NSColor.gray
    var onDrag: (Splits.Divider, CGPoint) -> Void = { _, _ in }
    var onEnd: () -> Void = {}
    private var hovering = false
    override var mouseDownCanMoveWindow: Bool { false }
    override func draw(_ dirtyRect: NSRect) {
        guard let d = divider else { return }
        color.withAlphaComponent(hovering ? 0.9 : 0.22).setFill()
        let t: CGFloat = hovering ? 2 : 1
        (d.sideBySide ? CGRect(x: bounds.midX - t / 2, y: 0, width: t, height: bounds.height) : CGRect(x: 0, y: bounds.midY - t / 2, width: bounds.width, height: t)).fill()
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil))
    }
    override func resetCursorRects() { addCursorRect(bounds, cursor: divider?.sideBySide == true ? .resizeLeftRight : .resizeUpDown) }
    override func mouseEntered(with e: NSEvent) { hovering = true; needsDisplay = true }
    override func mouseExited(with e: NSEvent) { hovering = false; needsDisplay = true }
    override func mouseDown(with e: NSEvent) {}
    override func mouseDragged(with e: NSEvent) {
        if let d = divider, let s = superview { onDrag(d, s.convert(e.locationInWindow, from: nil)) }
    }
    override func mouseUp(with e: NSEvent) { onEnd() }
}

@MainActor
final class TerminalWindow: NSWindowController, NSWindowDelegate, NSTextFieldDelegate, TerminalViewOwner {
    @MainActor private final class Tab {
        let id: Int
        let holder = FlippedView()
        var splits: Splits
        var panes: [Int: TerminalView] = [:]
        var active: Int
        var zoomed: Int?
        init(_ first: TerminalView) { holder.wantsLayer = true; id = first.id; active = first.id; splits = Splits(first.id); panes[first.id] = first }
        var activePane: TerminalView? { panes[active] }
    }

    private var look: Appearance
    private let root = RootView(frame: .zero)
    private let strip = TabStripModel()
    private var stripHost: NSView!
    private let dragArea = DragArea()
    private var tabs: [Tab] = []
    private var selected = 0
    private var dividers: [DividerView] = []
    private var titleTimer: Timer?
    private var fontOffset: CGFloat = 0
    private var searchBar: NSView?
    private let searchField = NSTextField(), searchCount = NSTextField(labelWithString: "")
    /// The app keeps a list of windows.
    var onClose: (TerminalWindow) -> Void = { _ in }
    var onNewWindow: (String?) -> Void = { _ in }
    var onSettings: () -> Void = {}
    var onEditConfig: () -> Void = {}
    var onReload: () -> Void = {}

    private var tab: Tab? { tabs.first { $0.id == selected } }

    init(_ look: Appearance, directory: String?) {
        self.look = look
        let w = LiveWindow(contentRect: CGRect(x: 0, y: 0, width: 900, height: 560), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        super.init(window: w)
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.isOpaque = false
        w.backgroundColor = .clear
        w.isReleasedWhenClosed = false
        w.tabbingMode = .disallowed
        w.minSize = CGSize(width: 240, height: 140)
        w.contentView = root
        w.delegate = self
        w.center()
        w.setFrameAutosaveName("terminal")
        let host = NSHostingView(rootView: TabStrip(model: strip))
        host.sizingOptions = []
        stripHost = host
        root.addSubview(dragArea)
        root.addSubview(host)
        root.onLayout = { [weak self] in self?.arrange(animated: false) }
        strip.select = { [weak self] in self?.select($0) }
        strip.close = { [weak self] id in self?.closeTab(id) }
        strip.add = { [weak self] in self?.newTab() }
        strip.move = { [weak self] a, b in
            guard let self, a != b, self.tabs.indices.contains(a), self.tabs.indices.contains(b) else { return }
            self.tabs.insert(self.tabs.remove(at: a), at: b)
            self.updateStrip()
        }
        dress()
        newTab(in: directory)
        titleTimer = every(1) { [weak self] in self?.updateStrip() }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    // MARK: Look

    func apply(_ new: Appearance) {
        look = new
        look.fontSize = new.fontSize + fontOffset
        dress()
        tabs.flatMap { $0.panes.values }.forEach { $0.apply(look, fade: true) }
        arrange(animated: false)
    }

    private func dress() {
        guard let w = window else { return }
        let s = look.scheme, opacity = CGFloat(look.config.number("background_opacity"))
        CATransaction.begin()
        CATransaction.setAnimationDuration(look.config.bool("animations") ? 0.3 : 0)
        (w as? LiveWindow)?.seesThrough = opacity < 1
        root.back.backgroundColor = .hex(s.background, opacity)
        CATransaction.commit()
        w.appearance = NSAppearance(named: Scheme.luminance(s.background) > 0.4 ? .aqua : .darkAqua)
        Blur.set(w, radius: opacity < 1 ? Int(look.config.number("background_blur")) : 0)
        let bare = hidesTitle
        for b in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { w.standardWindowButton(b)?.isHidden = bare }
        strip.scheme = s
        strip.inset = bare || stripAtBottom ? 6 : 78
        strip.pill = look.config.text("tab_bar_style") != "separator"
        dividers.forEach { $0.color = .hex(s.foreground); $0.needsDisplay = true }
        w.invalidateShadow()
    }

    private var hidesTitle: Bool { !["no", "n", "false"].contains(look.config.text("hide_window_decorations")) }
    private var stripAtBottom: Bool { look.config.text("tab_bar_edge") == "bottom" }

    // MARK: Layout

    private func arrange(animated: Bool) {
        let full = root.bounds
        guard full.width > 10, full.height > 10 else { return }
        let many = tabs.count > 1, height: CGFloat = 34
        // With a title bar there's always a strip at the top, so the window can be dragged and its buttons have a place.
        let stripAt = stripAtBottom ? (many ? CGRect(x: 0, y: full.height - height, width: full.width, height: height) : .zero)
            : (many || !hidesTitle ? CGRect(x: 0, y: 0, width: full.width, height: height) : .zero)
        let top = !hidesTitle ? height : stripAtBottom ? 0 : stripAt.height, bottom = stripAtBottom ? stripAt.height : 0
        stripHost.isHidden = stripAt == .zero
        stripHost.frame = stripAt
        dragArea.frame = stripAt
        let area = CGRect(x: 0, y: top, width: full.width, height: max(full.height - top - bottom, 20))
        let move = animated && look.config.bool("animations")

        for t in tabs {
            t.holder.frame = area
            let inside = CGRect(origin: .zero, size: area.size), frames = t.splits.frames(in: inside, gap: 1)
            for (id, pane) in t.panes {
                let f = t.zoomed.map { $0 == id ? inside : .zero } ?? frames[id] ?? .zero
                pane.isHidden = f == .zero
                guard f != .zero else { continue }
                pane.place(f)
                if move, pane.frame != .zero, pane.frame != f {
                    NSAnimationContext.runAnimationGroup { c in
                        c.duration = 0.28
                        c.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.2, 1)
                        pane.animator().frame = f
                    }
                } else { pane.frame = f }
            }
        }
        placeDividers()
        placeSearch()
    }

    private func placeDividers() {
        let wanted = tab.map { $0.zoomed == nil ? $0.splits.dividers(in: CGRect(origin: .zero, size: $0.holder.bounds.size), gap: 1) : [] } ?? []
        while dividers.count > wanted.count { dividers.removeLast().removeFromSuperview() }
        while dividers.count < wanted.count {
            let d = DividerView()
            d.color = .hex(look.scheme.foreground)
            d.onDrag = { [weak self] divider, p in
                self?.tab?.splits.drag(divider, to: p)
                self?.arrange(animated: false)
            }
            dividers.append(d)
        }
        for (view, d) in zip(dividers, wanted) {
            view.divider = d
            if view.superview !== tab?.holder { tab?.holder.addSubview(view) }
            view.frame = d.sideBySide ? d.rect.insetBy(dx: -3, dy: 0) : d.rect.insetBy(dx: 0, dy: -3)
            view.needsDisplay = true
            window?.invalidateCursorRects(for: view)
        }
    }

    // MARK: Tabs and panes

    private func makePane(directory: String?, greeting: Bool) -> TerminalView {
        let v = TerminalView(look, scale: window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2)
        v.owner = self
        starts[v.id] = (directory, greeting)
        return v
    }
    private var starts: [Int: (directory: String?, greeting: Bool)] = [:]

    /// Gives every pane its place, and starts the shells of new ones now that their size is known.
    private func settle(animated: Bool) {
        root.layoutSubtreeIfNeeded()
        arrange(animated: animated)
        for t in tabs {
            for p in t.panes.values {
                guard let s = starts[p.id], p.goal != .zero else { continue }
                starts[p.id] = nil
                p.begin { $0.start(self.look.config, directory: s.directory, greeting: s.greeting) }
            }
        }
        updateStrip()
    }

    func newTab(in directory: String? = nil) {
        let folder = directory ?? tab?.activePane?.session.directory
        let pane = makePane(directory: folder, greeting: true), t = Tab(pane)
        t.holder.addSubview(pane)
        let at = tabs.firstIndex { $0.id == selected }.map { $0 + 1 } ?? tabs.count
        tabs.insert(t, at: at)
        root.addSubview(t.holder)
        select(t.id)
        settle(animated: false)
    }

    private func select(_ id: Int) {
        guard let new = tabs.first(where: { $0.id == id }) else { return }
        let old = tab, from = tabs.firstIndex { $0.id == selected }, to = tabs.firstIndex { $0.id == id }
        closeSearch()
        selected = id
        for t in tabs where t !== new && t !== old { t.holder.isHidden = true }
        new.holder.isHidden = false
        if let old, old !== new {
            old.holder.isHidden = true
            if look.config.bool("animations"), let layer = new.holder.layer {
                // The new tab comes in from the side it's on.
                let slide = CABasicAnimation(keyPath: "transform.translation.x"), fade = CABasicAnimation(keyPath: "opacity")
                slide.fromValue = (to ?? 0) >= (from ?? 0) ? 36 : -36
                slide.toValue = 0
                fade.fromValue = 0
                fade.toValue = 1
                for a in [slide, fade] {
                    a.duration = 0.24
                    a.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.2, 1)
                    layer.add(a, forKey: a.keyPath)
                }
            }
        }
        focus(new.active)
        arrange(animated: false)
        updateStrip()
    }

    private func focus(_ id: Int) {
        guard let t = tab, let pane = t.panes[id] else { return }
        t.active = id
        t.panes.values.forEach { $0.isActive = $0.id == id }
        window?.makeFirstResponder(pane)
        updateStrip()
    }

    private func split(sideBySide: Bool) {
        guard let t = tab, let from = t.activePane else { return }
        t.zoomed = nil
        let pane = makePane(directory: from.session.directory, greeting: false)
        t.panes[pane.id] = pane
        t.splits.add(pane.id, beside: from.id, sideBySide: sideBySide)
        t.holder.addSubview(pane)
        // It grows out of the edge it was split from.
        let f = from.frame
        pane.frame = sideBySide ? CGRect(x: f.maxX - 1, y: f.minY, width: 1, height: f.height) : CGRect(x: f.minX, y: f.maxY - 1, width: f.width, height: 1)
        settle(animated: true)
        focus(pane.id)
    }

    private func remove(_ pane: TerminalView) {
        guard let t = tabs.first(where: { $0.panes[pane.id] != nil }) else { return }
        closeSearch()
        t.panes[pane.id] = nil
        let heir = t.splits.remove(pane.id)
        if t.zoomed == pane.id { t.zoomed = nil }
        pane.close()
        if t.panes.isEmpty { drop(t); return }
        if t.active == pane.id, let next = heir ?? t.splits.panes.first { t.active = next; if t.id == selected { focus(next) } }
        arrange(animated: true)
    }

    private func drop(_ t: Tab) {
        let i = tabs.firstIndex { $0 === t } ?? 0
        t.panes.values.forEach { $0.close() }
        t.panes = [:]
        t.holder.removeFromSuperview()
        tabs.removeAll { $0 === t }
        if tabs.isEmpty { window?.close(); return }
        if selected == t.id { select(tabs[min(i, tabs.count - 1)].id) } else { arrange(animated: false); updateStrip() }
    }

    private func closeTab(_ id: Int) {
        guard let t = tabs.first(where: { $0.id == id }), confirm(Array(t.panes.values)) else { return }
        drop(t)
    }

    /// Asks before closing something that's still working.
    private func confirm(_ panes: [TerminalView]) -> Bool {
        guard look.config.number("confirm_os_window_close") != 0 else { return true }
        let busy = Set(panes.compactMap(\.session.runningProgram)).sorted()
        guard !busy.isEmpty else { return true }
        let alert = NSAlert()
        alert.messageText = "Close while \(busy.joined(separator: ", ")) is running?"
        alert.informativeText = "Closing ends it, and anything unsaved is lost."
        alert.addButton(withTitle: "Close")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }
    var isBusy: Bool { tabs.flatMap { $0.panes.values }.contains { $0.session.runningProgram != nil } }

    private func updateStrip() {
        let items = tabs.map { t in TabStripModel.Item(id: t.id, title: t.activePane?.title ?? "", busy: t.id != selected && t.panes.values.contains { $0.session.runningProgram != nil }) }
        if items != strip.items { strip.items = items }
        if strip.selected != selected { strip.selected = selected }
        let title = tab?.activePane?.title ?? "Terminal"
        if window?.title != title { window?.title = title }
    }

    // MARK: TerminalViewOwner

    func becameActive(_ view: TerminalView) { if tab?.panes[view.id] != nil, tab?.active != view.id || !view.isActive { focus(view.id) } }
    func titleChanged(_ view: TerminalView) { updateStrip() }
    func rang(_ view: TerminalView) { if !NSApp.isActive { NSApp.requestUserAttention(.informationalRequest) } }
    func ended(_ view: TerminalView, failed: Bool) { if !failed { remove(view) } }

    func menu(for view: TerminalView) -> NSMenu {
        let m = NSMenu()
        func add(_ title: String, _ symbol: String, _ action: String) { m.addItem(ActionItem(title, symbol: symbol) { [weak self, weak view] in if let view { _ = self?.perform(action, from: view) } }) }
        if view.selectedText != nil { add("Copy", "doc.on.doc", "copy_to_clipboard") }
        add("Paste", "doc.on.clipboard", "paste_from_clipboard")
        m.addItem(.separator())
        add("Split Right", "rectangle.split.2x1", "split_right")
        add("Split Down", "rectangle.split.1x2", "split_down")
        add("New Tab", "plus.rectangle.on.rectangle", "new_tab")
        m.addItem(.separator())
        add("Find…", "magnifyingglass", "search")
        add("Clear", "eraser", "clear_terminal")
        add("Settings…", "gearshape", "settings")
        m.addItem(.separator())
        add("Close", "xmark", "close_window")
        return m
    }

    func performOnActive(_ action: String) { if let v = tab?.activePane { _ = perform(action, from: v) } }
    func type(_ text: String) { tab?.activePane?.paste(text: text) }

    /// kitty's action names. Returns false for ones it doesn't know, so the key goes on to the program.
    func perform(_ action: String, from view: TerminalView) -> Bool {
        let words = action.split(separator: " ").map(String.init), rest = words.dropFirst()
        let index = tabs.firstIndex { $0.id == selected } ?? 0
        switch words.first ?? "" {
        case "new_tab", "new_tab_with_cwd": newTab()
        case "new_os_window", "new_os_window_with_cwd": onNewWindow(view.session.directory)
        case "new_window", "new_window_with_cwd": split(sideBySide: view.bounds.width > view.bounds.height * 1.2)
        case "split_right": split(sideBySide: true)
        case "split_down": split(sideBySide: false)
        case "close_window": if confirm([view]) { remove(view) }
        case "close_tab": closeTab(selected)
        case "close_os_window": window?.performClose(nil)
        case "next_tab": select(tabs[(index + 1) % tabs.count].id)
        case "previous_tab": select(tabs[(index + tabs.count - 1) % tabs.count].id)
        case "goto_tab":
            guard let n = rest.first.flatMap({ Int($0) }), tabs.indices.contains(n - 1) else { return true }
            select(tabs[n - 1].id)
        case "move_tab_forward", "move_tab_backward":
            strip.move(index, min(max(index + (words[0] == "move_tab_forward" ? 1 : -1), 0), tabs.count - 1))
        case "next_window", "previous_window":
            guard let t = tab, let i = t.splits.panes.firstIndex(of: view.id) else { return true }
            let all = t.splits.panes
            focus(all[(i + (words[0] == "next_window" ? 1 : all.count - 1)) % all.count])
            if t.zoomed != nil { t.zoomed = t.active; arrange(animated: true) }
        case "neighboring_window":
            let names: [String: Splits.Side] = ["left": .left, "right": .right, "up": .up, "down": .down, "top": .up, "bottom": .down]
            if let side = rest.first.flatMap({ names[$0] }), let next = tab?.splits.neighbor(of: view.id, side) { focus(next) }
        case "resize_window":
            guard let t = tab else { return true }
            switch rest.first ?? "" {
            case "narrower": t.splits.grow(view.id, sideBySide: true, by: -0.04)
            case "wider": t.splits.grow(view.id, sideBySide: true, by: 0.04)
            case "shorter": t.splits.grow(view.id, sideBySide: false, by: -0.04)
            case "taller": t.splits.grow(view.id, sideBySide: false, by: 0.04)
            default: break
            }
            arrange(animated: true)
        case "toggle_zoom", "toggle_layout":
            guard let t = tab, t.panes.count > 1 else { return true }
            t.zoomed = t.zoomed == nil ? view.id : nil
            arrange(animated: false)
        case "toggle_fullscreen": window?.toggleFullScreen(nil)
        case "copy_to_clipboard": view.copy(nil)
        case "copy_or_interrupt":
            // Without a selection the key goes on to the program.
            guard view.selectedText != nil else { return false }
            view.copy(nil)
        case "paste_from_clipboard", "paste_from_selection": view.paste(nil)
        case "select_all": view.selectAll(nil)
        case "search", "show_scrollback": openSearch()
        case "clear_terminal": view.clear()
        case "scroll_line_up": view.scrollBy(lines: 1)
        case "scroll_line_down": view.scrollBy(lines: -1)
        case "scroll_page_up": view.scrollBy(lines: view.visibleRows - 1)
        case "scroll_page_down": view.scrollBy(lines: 1 - view.visibleRows)
        case "scroll_home": view.scrollToEnd(top: true)
        case "scroll_end": view.scrollToEnd(top: false)
        case "change_font_size":
            guard let word = rest.last, let n = Double(word) else { return true }
            let original = look.fontSize - fontOffset
            let new = word.hasPrefix("+") || word.hasPrefix("-") ? look.fontSize + CGFloat(n) : n == 0 ? original : CGFloat(n)
            look.fontSize = min(max(new, 6), 72)
            fontOffset = look.fontSize - original
            tabs.flatMap { $0.panes.values }.forEach { $0.apply(look, fade: false) }
        case "send_text":
            // "send_text all something", as kitty writes it.
            let parts = action.split(separator: " ", maxSplits: 2).map(String.init)
            if parts.count == 3 { view.session.send(Array(unescape(parts[2]).replacingOccurrences(of: "\n", with: "\r").utf8)) }
        case "settings": onSettings()
        case "edit_config_file": onEditConfig()
        case "load_config_file": onReload()
        case "quit": NSApp.terminate(nil)
        default: return false
        }
        return true
    }

    // MARK: Search

    private func openSearch() {
        if searchBar == nil {
            let bar = NSView()
            bar.wantsLayer = true
            bar.layer?.cornerRadius = 10
            bar.layer?.borderWidth = 1
            searchField.isBordered = false
            searchField.drawsBackground = false
            searchField.focusRingType = .none
            searchField.font = .systemFont(ofSize: 13)
            searchField.placeholderString = "Find"
            searchField.delegate = self
            searchCount.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
            searchCount.alignment = .right
            bar.addSubview(searchField)
            bar.addSubview(searchCount)
            searchBar = bar
        }
        guard let bar = searchBar else { return }
        let s = look.scheme
        bar.layer?.backgroundColor = .hex(Scheme.mix(s.background, s.foreground, 0.08))
        bar.layer?.borderColor = .hex(s.cursor, 0.5)
        searchField.textColor = .hex(s.foreground)
        searchCount.textColor = .hex(s.foreground, 0.6)
        if bar.superview == nil { root.addSubview(bar) }
        placeSearch()
        window?.makeFirstResponder(searchField)
        runSearch()
    }

    private func placeSearch() {
        guard let bar = searchBar, bar.superview != nil, let pane = tab?.activePane else { return }
        let f = root.convert(pane.goal, from: pane.superview), w = min(300, f.width - 24)
        bar.frame = CGRect(x: f.maxX - w - 12, y: f.minY + 10, width: w, height: 34)
        searchField.frame = CGRect(x: 12, y: 8, width: w - 90, height: 18)
        searchCount.frame = CGRect(x: w - 78, y: 8, width: 66, height: 16)
    }

    private func runSearch() {
        guard let pane = tab?.activePane else { return }
        pane.search(searchField.stringValue)
        showCount(pane)
    }
    private func showCount(_ pane: TerminalView) {
        searchCount.stringValue = searchField.stringValue.isEmpty ? "" : pane.matches.isEmpty ? "None" : "\(pane.currentMatch + 1) of \(pane.matches.count)"
    }

    private func closeSearch() {
        guard let bar = searchBar, bar.superview != nil else { return }
        bar.removeFromSuperview()
        tab?.activePane?.search("")
        if let pane = tab?.activePane { window?.makeFirstResponder(pane) }
    }

    func controlTextDidChange(_ note: Notification) { runSearch() }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard let pane = tab?.activePane else { return false }
        switch selector {
        case #selector(NSResponder.cancelOperation(_:)): closeSearch()
        case #selector(NSResponder.insertNewline(_:)): pane.nextMatch(NSEvent.modifierFlags.contains(.shift) ? 1 : -1); showCount(pane)
        case #selector(NSResponder.moveUp(_:)): pane.nextMatch(-1); showCount(pane)
        case #selector(NSResponder.moveDown(_:)): pane.nextMatch(1); showCount(pane)
        default: return false
        }
        return true
    }

    // MARK: NSWindowDelegate

    func windowDidBecomeKey(_ note: Notification) { tab?.panes.values.forEach { $0.windowFocusChanged(true) } }
    func windowDidResignKey(_ note: Notification) { tab?.panes.values.forEach { $0.windowFocusChanged(false) } }
    func windowDidMove(_ note: Notification) { (window as? LiveWindow)?.onMoved() }
    func windowDidResize(_ note: Notification) { (window as? LiveWindow)?.onMoved() }
    func windowDidChangeScreen(_ note: Notification) { dress() }
    func windowShouldClose(_ sender: NSWindow) -> Bool { confirm(tabs.flatMap { $0.panes.values }) }
    func windowWillClose(_ note: Notification) {
        titleTimer?.invalidate()
        tabs.forEach { $0.panes.values.forEach { $0.close() } }
        tabs = []
        onClose(self)
    }

    func show() {
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        // The blur needs a window that's on screen.
        dress()
        settle(animated: false)
        if let pane = tab?.activePane { window?.makeFirstResponder(pane) }
    }
}
