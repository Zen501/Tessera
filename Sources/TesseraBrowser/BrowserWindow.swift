import AppKit
import Combine
import CoreGraphics
import QuartzCore
import SwiftUI
import TesseraCore
import TesseraLive
import WebKit

/// Behind the bar. Wherever there's no button, the window can be dragged.
private final class DragArea: NSView {
    override var mouseDownCanMoveWindow: Bool { false }
    override func mouseDown(with e: NSEvent) { if e.clickCount == 2 { window?.performZoom(nil) } else { window?.performDrag(with: e) } }
}

private final class RootView: NSView {
    var onLayout: () -> Void = {}
    override var isFlipped: Bool { true }
    override func layout() { super.layout(); onLayout() }
}

/// What the bar shows and does.
@MainActor
final class BarModel: ObservableObject {
    @Published var pages: [Page] = []
    @Published var selected: UUID?
    @Published var text = 0xE8E8F0
    @Published var isFinding = false
    @Published var notFound = false
    /// Counts up to put the cursor into the address.
    @Published var asksForAddress = 0
    /// Goes up when a page changed, so the bar is drawn again.
    @Published var changes = 0
    let isPrivate: Bool
    init(isPrivate: Bool) { self.isPrivate = isPrivate }
    var page: Page? { pages.first { $0.id == selected } }

    var go: (String) -> Void = { _ in }
    var select: (UUID) -> Void = { _ in }
    var close: (UUID) -> Void = { _ in }
    var move: (Int, Int) -> Void = { _, _ in }
    var add: () -> Void = {}
    var find: (String, Bool) -> Void = { _, _ in }
    var endFind: () -> Void = {}
    var toPage: () -> Void = {}
    var clearData: () -> Void = {}
}

@MainActor
final class BrowserWindow: NSWindowController, NSWindowDelegate, PageOwner {
    private let settings: BrowserSettings, model: BarModel, store: WKWebsiteDataStore
    private let root = RootView(frame: .zero), glass = NSVisualEffectView(frame: .zero), tint = NSView(frame: .zero), dragArea = DragArea(frame: .zero), content = NSView(frame: .zero)
    private var bar: NSView!, front: NSView?, frontKind = ""
    private var timer: Timer?, watching: AnyCancellable?
    private var closed: [URL] = [], shownTint = -1, shownAlpha: CGFloat = -1, shownSolid = false
    var onClose: (BrowserWindow) -> Void = { _ in }
    var onChange: () -> Void = {}
    static let barHeight: CGFloat = 44, tabsHeight: CGFloat = 36

    var urls: [String] { model.pages.compactMap { $0.url?.absoluteString } }
    var isPrivate: Bool { model.isPrivate }
    var page: Page? { model.page }

    init(_ settings: BrowserSettings, isPrivate: Bool) {
        self.settings = settings
        model = BarModel(isPrivate: isPrivate)
        store = isPrivate ? .nonPersistent() : .default()
        let w = LiveWindow(contentRect: CGRect(x: 0, y: 0, width: 1120, height: 740), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        super.init(window: w)
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.isOpaque = false
        w.backgroundColor = .clear
        w.isReleasedWhenClosed = false
        w.tabbingMode = .disallowed
        w.minSize = CGSize(width: 420, height: 300)
        w.collectionBehavior = [.fullScreenPrimary]
        w.contentView = root
        w.delegate = self
        w.center()
        if !isPrivate { _ = w.setFrameAutosaveName("browser") }
        root.wantsLayer = true
        glass.blendingMode = .behindWindow
        glass.material = .underWindowBackground
        glass.state = .active
        tint.wantsLayer = true
        content.wantsLayer = true
        let host = NSHostingView(rootView: BrowserBar(model: model, settings: settings, downloads: Downloads.shared))
        host.sizingOptions = []
        bar = host
        for v in [glass, tint, content, dragArea, host] { root.addSubview(v) }
        root.onLayout = { [weak self] in self?.arrange() }
        connect()
        watching = settings.objectWillChange.sink { [weak self] _ in
            // The news comes just before the change.
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.dress() } }
        }
        timer = every(0.2) { [weak self] in self?.page?.refresh() }
        dress()
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    private func connect() {
        model.go = { [weak self] in self?.typed($0) }
        model.select = { [weak self] in self?.select($0) }
        model.close = { [weak self] id in if let self, let p = self.model.pages.first(where: { $0.id == id }) { self.closePage(p) } }
        model.add = { [weak self] in self?.newTab() }
        model.move = { [weak self] a, b in
            guard let self, a != b, self.model.pages.indices.contains(a), self.model.pages.indices.contains(b) else { return }
            self.model.pages.insert(self.model.pages.remove(at: a), at: b)
            self.onChange()
        }
        model.find = { [weak self] text, backwards in
            self?.page?.find(text, backwards: backwards) { found in self?.model.notFound = !found }
        }
        model.endFind = { [weak self] in self?.model.isFinding = false; self?.model.notFound = false; self?.toPage() }
        model.toPage = { [weak self] in self?.toPage() }
        model.clearData = { [weak self] in self?.askToClear() }
    }

    // MARK: Tabs

    func newTab(_ url: URL? = nil) {
        let p = Page(settings, store)
        p.owner = self
        let at = model.pages.firstIndex { $0.id == model.selected }.map { $0 + 1 } ?? model.pages.count
        withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) { model.pages.insert(p, at: at) }
        if let url { p.go(url) }
        select(p.id)
        if url == nil { model.asksForAddress += 1 }
    }

    /// The tabs from last time. Only the last one loads right away.
    func restore(_ urls: [URL]) {
        for u in urls {
            let p = Page(settings, store)
            p.owner = self
            p.sleep(at: u)
            model.pages.append(p)
        }
        if let last = model.pages.last { select(last.id) }
    }

    func openTab(_ url: URL?, like c: WKWebViewConfiguration?, inBackground: Bool) -> Page? {
        // Nobody needs hundreds, except a site that wants to hurt.
        guard model.pages.count < 200 else { return nil }
        let p = Page(settings, store)
        p.owner = self
        if let c { p.makeWeb(c) }
        let at = model.pages.firstIndex { $0.id == model.selected }.map { $0 + 1 } ?? model.pages.count
        withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) { model.pages.insert(p, at: at) }
        if let url { p.go(url) }
        if !inBackground { select(p.id) }
        onChange()
        return p
    }

    func select(_ id: UUID) {
        guard model.pages.contains(where: { $0.id == id }) else { return }
        withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) { model.selected = id }
        model.isFinding = false
        page?.wake()
        page?.refresh()
        show()
        toPage()
    }
    func step(_ n: Int) {
        guard let i = model.pages.firstIndex(where: { $0.id == model.selected }), !model.pages.isEmpty else { return }
        select(model.pages[(i + n + model.pages.count) % model.pages.count].id)
    }
    func select(number n: Int) { if let p = n == 9 ? model.pages.last : model.pages.indices.contains(n - 1) ? model.pages[n - 1] : nil { select(p.id) } }

    func closePage(_ p: Page) {
        guard let i = model.pages.firstIndex(where: { $0 === p }) else { return }
        if let u = p.url, !model.isPrivate { closed.append(u) }
        let wasFront = p.id == model.selected
        withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) { _ = model.pages.remove(at: i) }
        p.close()
        if model.pages.isEmpty { window?.close(); return }
        if wasFront { select(model.pages[min(i, model.pages.count - 1)].id) }
        onChange()
    }
    func closeTab() { if let page { closePage(page) } }
    func reopenTab() { if let u = closed.popLast() { newTab(u) } }

    // MARK: Pages

    private func typed(_ text: String) {
        guard let u = Browsing.destination(text, engine: settings.state.engine) else { return }
        if page == nil { newTab() }
        page?.go(u)
        show()
        toPage()
    }
    func editAddress() { model.asksForAddress += 1 }
    func startFind() { if page?.web != nil { model.isFinding = true; arrange() } }
    func toggleFavorite() { if let p = page, let u = p.url?.absoluteString { settings.state.toggleFavorite(p.name, u) } }

    func pageChanged(_ p: Page) {
        guard p.id == model.selected else { model.changes += 1; return }
        model.changes += 1
        window?.title = p.name
        show()
        dress()
        onChange()
    }

    /// Puts the page, the start page or what went wrong into the window.
    private func show() {
        guard let p = page else { return }
        let kind: String, view: NSView
        if !settings.state.knowsLimits {
            kind = "welcome"
            if kind == frontKind { return }
            view = hosting(WelcomeView(settings: settings) { [weak self] in
                self?.settings.state.knowsLimits = true
                self?.show()
                self?.toPage()
            })
        } else if let problem = p.problem {
            kind = "problem \(p.id) \(problem.title)"
            if kind == frontKind { return }
            view = hosting(ProblemView(problem: problem, model: model, page: p))
        } else if let web = p.web {
            kind = "web \(p.id)"
            if kind == frontKind { return }
            view = web
        } else {
            kind = "start"
            if kind == frontKind { return }
            view = hosting(StartPage(model: model, settings: settings))
        }
        frontKind = kind
        front?.removeFromSuperview()
        front = view
        view.frame = content.bounds
        view.autoresizingMask = [.width, .height]
        content.addSubview(view)
        dress()
    }
    private func hosting<V: View>(_ v: V) -> NSView {
        let h = NSHostingView(rootView: v)
        h.sizingOptions = []
        return h
    }
    private func toPage() { if let w = page?.web, page?.problem == nil { window?.makeFirstResponder(w) } }

    // MARK: Look

    private func arrange() {
        let b = root.bounds
        guard b.width > 10 else { return }
        let top = Self.barHeight + (model.pages.count > 1 ? Self.tabsHeight : 0) + (model.isFinding ? 40 : 0)
        glass.frame = b
        tint.frame = b
        bar.frame = CGRect(x: 0, y: 0, width: b.width, height: top)
        dragArea.frame = bar.frame
        content.frame = CGRect(x: 0, y: top, width: b.width, height: max(b.height - top, 1))
    }

    /// The glass takes the page's own color, so the page's letters can still be read on it.
    private func dress() {
        arrange()
        let s = settings.state, isPage = page?.web != nil && page?.problem == nil
        let color = isPage ? page?.color ?? settings.back : settings.back
        let alpha = 1 - CGFloat(s.clearness)
        (window as? LiveWindow)?.seesThrough = s.clearness > 0.01
        glass.isHidden = !s.isFrosted || s.clearness < 0.01
        if color != shownTint || alpha != shownAlpha || shownSolid != (isPage && !s.clearsPages) {
            shownSolid = isPage && !s.clearsPages
            let isFirst = shownTint < 0
            shownTint = color
            shownAlpha = alpha
            CATransaction.begin()
            CATransaction.setAnimationDuration(isFirst ? 0 : 0.3)
            tint.layer?.backgroundColor = NSColor.hex(color, alpha).cgColor
            content.layer?.backgroundColor = isPage && !s.clearsPages ? NSColor.hex(color).cgColor : nil
            CATransaction.commit()
            let light = BrowserSettings.isLight(color), text = color == settings.back ? settings.text : light ? 0x1C1C22 : 0xF2F2F6
            if model.text != text { model.text = text }
            window?.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
            window?.invalidateShadow()
        }
        if look != [s.clearsPages, s.clearness > 0.01] { look = [s.clearsPages, s.clearness > 0.01]; model.pages.forEach { $0.applyLook() } }
        if blocks != s.blocks { blocks = s.blocks; model.pages.forEach { $0.applyBlocking() } }
    }
    private var look: [Bool] = [], blocks: Bool?
    func applyBlocking() { model.pages.forEach { $0.applyBlocking() } }

    private func askToClear() {
        guard let w = window else { return }
        let a = NSAlert()
        a.messageText = L("Sign out everywhere and clear everything?")
        a.informativeText = L("Cookies, stored pages and what sites keep on this Mac are removed. Favorites stay.")
        a.addButton(withTitle: L("Cancel"))
        a.addButton(withTitle: L("Clear"))
        a.beginSheetModal(for: w) { answer in
            guard answer == .alertSecondButtonReturn else { return }
            MainActor.assumeIsolated { WKWebsiteDataStore.default().removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) {} }
        }
    }

    // MARK: NSWindowDelegate

    func windowDidMove(_ note: Notification) { (window as? LiveWindow)?.onMoved() }
    func windowDidResize(_ note: Notification) { (window as? LiveWindow)?.onMoved() }
    func windowWillClose(_ note: Notification) {
        timer?.invalidate()
        watching = nil
        model.pages.forEach { $0.close() }
        onClose(self)
    }
}
