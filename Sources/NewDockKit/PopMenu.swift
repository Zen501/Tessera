import AppKit
import Combine
import CoreGraphics
import QuartzCore
import SwiftUI

/// One line of a right-click menu.
public struct MenuEntry: Identifiable {
    public enum Kind: Sendable { case item, separator, header }
    public let id = UUID()
    public var kind = Kind.item
    public var title = ""
    public var symbol: String?
    public var image: NSImage?
    /// Two colours shown in place of a symbol, for themes.
    public var colors: [NSColor] = []
    /// The shortcut that does the same, only for showing.
    public var keys = ""
    public var isOn = false
    public var children: [MenuEntry] = []
    public var run: @MainActor () -> Void = {}

    public init(_ title: String, symbol: String? = nil, image: NSImage? = nil, colors: [NSColor] = [], keys: String = "", on: Bool = false, run: @escaping @MainActor () -> Void) {
        self.title = title; self.symbol = symbol; self.image = image; self.colors = colors; self.keys = keys; isOn = on; self.run = run
    }
    public init(_ title: String, symbol: String? = nil, children: [MenuEntry]) {
        self.title = title; self.symbol = symbol; self.children = children
    }
    private init(kind: Kind, title: String = "") { self.kind = kind; self.title = title }
    public static var separator: MenuEntry { MenuEntry(kind: .separator) }
    public static func header(_ title: String) -> MenuEntry { MenuEntry(kind: .header, title: title) }

    var height: CGFloat { kind == .item ? 34 : kind == .separator ? 9 : 26 }
}

/// What the menu takes from the theme.
public struct MenuColors {
    public var base: NSColor, text: NSColor, accent: NSColor, isLight: Bool, glass = false
    public init(base: NSColor, text: NSColor, accent: NSColor, isLight: Bool, glass: Bool = false) { self.glass = glass; self.base = base; self.text = text; self.accent = accent; self.isLight = isLight }
}

/// Tessera's own right-click menu: round corners, a row of quick buttons, and a highlight that glides.
/// There's only ever one open.
@MainActor
public final class PopMenu {
    public static let shared = PopMenu()
    /// false shows the Mac's own menus instead, with the same contents.
    public var isOn = true
    public var animates = true
    public var rightToLeft = false
    public var style: () -> MenuColors = { MenuColors(base: .black, text: .white, accent: .white, isLight: false) }
    public var translate: (String) -> String = { $0 }

    @MainActor
    fileprivate final class Level: ObservableObject {
        let entries: [MenuEntry], quick: [MenuEntry]
        let panel = MenuPanel()
        @Published var row: Int?
        @Published var shown = false
        /// Grows out of the side the pointer is on.
        var fromBelow = false, fromRight = false
        init(_ e: [MenuEntry], _ q: [MenuEntry]) { entries = e; quick = q }

        var top: CGFloat { MenuView.inset + (quick.isEmpty ? 0 : MenuView.quickHeight) }
        /// Where a row starts, from the top of the menu.
        func y(_ i: Int) -> CGFloat { entries[..<i].reduce(top) { $0 + $1.height } }
        var height: CGFloat { y(entries.count) + MenuView.inset }
        func row(at y: CGFloat) -> Int? {
            var edge = top
            for (i, e) in entries.enumerated() {
                if y >= edge, y < edge + e.height { return e.kind == .item ? i : nil }
                edge += e.height
            }
            return nil
        }
    }

    private var levels: [Level] = []
    private var watchers: [Any] = []
    private var waiting = 0
    /// What had the keyboard before the menu. It gets it back, or hears that it lost it once the menu has gone.
    private weak var before: NSWindow?

    public var isOpen: Bool { !levels.isEmpty }
    /// Room around the menu for its shadow.
    fileprivate static let margin: CGFloat = 26

    private init() {}

    // MARK: Opening and closing

    /// `p` is in screen coordinates.
    public func show(_ entries: [MenuEntry], quick: [MenuEntry] = [], at p: CGPoint = NSEvent.mouseLocation) {
        close(fast: true)
        let all = Self.tidy(entries)
        guard !all.isEmpty else { return }
        guard isOn else { (native(quick + (quick.isEmpty ? [] : [.separator]) + all)).popUp(positioning: nil, at: p, in: nil); return }
        // Our panels have the keyboard without Tessera being the active app, which keyWindow may not count.
        before = NSApp.windows.first { $0.isKeyWindow }
        let l = Level(all, quick)
        add(l, beside: CGRect(origin: p, size: .zero), child: false)
        watch()
    }

    /// No separators at the ends or next to each other.
    private static func tidy(_ all: [MenuEntry]) -> [MenuEntry] {
        var out: [MenuEntry] = []
        for e in all where !(e.kind == .separator && (out.isEmpty || out.last?.kind == .separator)) { out.append(e) }
        while out.last?.kind == .separator { out.removeLast() }
        return out
    }

    private func width(_ l: Level) -> CGFloat {
        let font = NSFont.systemFont(ofSize: 13)
        func measure(_ s: String) -> CGFloat { (s as NSString).size(withAttributes: [.font: font]).width }
        let widest = l.entries.map { measure(translate($0.title)) + ($0.keys.isEmpty ? 0 : measure($0.keys) + 24) + ($0.children.isEmpty ? 0 : 22) }.max() ?? 0
        return min(max(widest + 66, 210, CGFloat(l.quick.count) * 46 + 14), 380)
    }

    private func add(_ l: Level, beside r: CGRect, child: Bool) {
        let screen = NSScreen.screens.first { $0.frame.contains(CGPoint(x: r.midX, y: r.midY)) } ?? NSScreen.screens[0]
        let area = screen.frame.insetBy(dx: 8, dy: 8), size = CGSize(width: width(l), height: min(l.height, area.height))
        // To the right unless there's no room, the other way round for languages that read from the right.
        let right = r.maxX - (child ? 4 : 0), left = r.minX + (child ? 4 : 0) - size.width
        let fits = (right: right + size.width <= area.maxX, left: left >= area.minX)
        let goesLeft = rightToLeft ? fits.left || !fits.right : !fits.right && fits.left
        var origin = CGPoint(x: goesLeft ? left : min(right, area.maxX - size.width), y: r.maxY - size.height)
        if origin.y < area.minY {
            l.fromBelow = !child && r.minY + size.height <= area.maxY
            origin.y = l.fromBelow ? r.minY : area.minY
        }
        l.fromRight = goesLeft
        let host = FirstClickView(rootView: MenuView(menu: self, level: l, style: style(), width: size.width))
        host.sizingOptions = []
        l.panel.contentView = host
        l.panel.setFrame(CGRect(origin: origin, size: size).insetBy(dx: -Self.margin, dy: -Self.margin), display: true)
        levels.append(l)
        l.panel.orderFrontRegardless()
        if !child { l.panel.makeKey() }
        // One turn of the run loop, so the first frame is the closed one.
        DispatchQueue.main.async { MainActor.assumeIsolated { withAnimation(self.animates ? .timingCurve(0.1, 0.9, 0.2, 1, duration: child ? 0.2 : 0.26) : nil) { l.shown = true } } }
    }

    public func close() { close(fast: false) }

    /// `stays`: the panel the menu belongs to keeps the keyboard, wherever the pointer is.
    private func close(fast: Bool, stays: Bool = false) {
        waiting += 1
        guard !levels.isEmpty else { return }
        drop(from: 0, fast: fast)
        watchers.forEach(NSEvent.removeMonitor)
        watchers = []
        guard let w = before else { return }
        before = nil
        guard w.isVisible else { return }
        if stays || w.frame.contains(NSEvent.mouseLocation) { w.makeKey() }
        else { NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: w) }
    }

    private func drop(from n: Int, fast: Bool = false) {
        guard n < levels.count else { return }
        let gone = levels[n...]
        levels.removeSubrange(n...)
        for l in gone {
            guard !fast, animates else { l.panel.orderOut(nil); continue }
            l.panel.ignoresMouseEvents = true
            withAnimation(.easeIn(duration: 0.11)) { l.shown = false }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { MainActor.assumeIsolated { l.panel.orderOut(nil) } }
        }
    }

    private func watch() {
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        if let m = NSEvent.addGlobalMonitorForEvents(matching: clicks, handler: { [weak self] _ in MainActor.assumeIsolated { self?.close() } }) { watchers.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: clicks.union(.keyDown), handler: { [weak self] e in
            MainActor.assumeIsolated { self?.handles(e) == true } ? nil : e
        }) { watchers.append(m) }
    }

    /// Returns true when the event belongs to the menu alone.
    private func handles(_ e: NSEvent) -> Bool {
        guard e.type == .keyDown else {
            if !levels.contains(where: { $0.panel === e.window }) { close() }
            return false
        }
        guard let l = levels.last else { return false }
        switch e.keyCode {
        case 53: if levels.count > 1 { drop(from: levels.count - 1) } else { close(fast: false, stays: true) }
        case 125: step(l, 1)
        case 126: step(l, -1)
        case rightToLeft ? 123 : 124: if let i = l.row, !l.entries[i].children.isEmpty { open(i, in: l, byKey: true) }
        case rightToLeft ? 124 : 123: if levels.count > 1 { drop(from: levels.count - 1) }
        case 36, 49, 76: if let i = l.row { choose(i, in: l, byKey: true) }
        default:
            // A letter goes to the next line that starts with it.
            guard let c = e.charactersIgnoringModifiers?.lowercased(), !c.isEmpty else { return true }
            let n = l.entries.count, start = (l.row ?? -1) + 1
            if let i = (0..<n).map({ (start + $0) % n }).first(where: { l.entries[$0].kind == .item && translate(l.entries[$0].title).lowercased().hasPrefix(c) }) { l.row = i }
        }
        return true
    }

    private func step(_ l: Level, _ by: Int) {
        let n = l.entries.count
        var i = l.row ?? (by > 0 ? -1 : n)
        for _ in 0..<n {
            i = (i + by + n) % n
            if l.entries[i].kind == .item { l.row = i; return }
        }
    }

    // MARK: From the view

    fileprivate func hover(_ i: Int?, in l: Level) {
        guard let depth = levels.firstIndex(where: { $0 === l }) else { return }
        // Leaving for the open submenu keeps its line lit.
        guard let i else { if depth == levels.count - 1 { l.row = nil }; return }
        guard l.row != i else { return }
        l.row = i
        waiting += 1
        let mine = waiting
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, mine == self.waiting, l.row == i else { return }
                self.drop(from: depth + 1)
                if !l.entries[i].children.isEmpty { self.open(i, in: l, byKey: false) }
            }
        }
    }

    private func open(_ i: Int, in l: Level, byKey: Bool) {
        guard let depth = levels.firstIndex(where: { $0 === l }) else { return }
        drop(from: depth + 1)
        let f = l.panel.frame.insetBy(dx: Self.margin, dy: Self.margin)
        // The first line of the submenu sits next to the one it belongs to.
        let child = Level(Self.tidy(l.entries[i].children), [])
        add(child, beside: CGRect(x: f.minX, y: f.maxY - l.y(i) - 34, width: f.width, height: 34 + MenuView.inset), child: true)
        if byKey { step(child, 1) }
    }

    fileprivate func choose(_ i: Int, in l: Level, byKey: Bool = false) {
        guard l.entries.indices.contains(i), l.entries[i].kind == .item else { return }
        waiting += 1
        if !l.entries[i].children.isEmpty { l.row = i; open(i, in: l, byKey: byKey); return }
        run(l.entries[i])
    }

    fileprivate func run(_ e: MenuEntry) {
        close(fast: false, stays: true)
        // After the menu has let go of the keyboard.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) { MainActor.assumeIsolated { e.run() } }
    }

    // MARK: The Mac's menu

    private func native(_ entries: [MenuEntry]) -> NSMenu {
        let m = NSMenu()
        for e in entries {
            if e.kind == .separator { m.addItem(.separator()); continue }
            let item = ClosureMenuItem(title: translate(e.title)) { MainActor.assumeIsolated { e.run() } }
            item.image = e.image ?? e.symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
            item.state = e.isOn ? .on : .off
            if e.kind == .header { item.isEnabled = false }
            if !e.children.isEmpty { item.submenu = native(e.children) }
            m.addItem(item)
        }
        return m
    }

    // MARK: Places that have a menu

    private let places = NSHashTable<MenuPlaceView>.weakObjects()
    private var rightClicks: Any?

    fileprivate func register(_ v: MenuPlaceView) {
        places.add(v)
        guard rightClicks == nil else { return }
        // Looked up by position: whatever SwiftUI has drawn on top doesn't matter then.
        rightClicks = NSEvent.addLocalMonitorForEvents(matching: [.rightMouseDown, .leftMouseDown]) { [weak self] e in
            MainActor.assumeIsolated { self?.rightClicked(e) == true } ? nil : e
        }
    }

    private func rightClicked(_ e: NSEvent) -> Bool {
        guard e.type == .rightMouseDown || e.modifierFlags.contains(.control), let w = e.window, !levels.contains(where: { $0.panel === w }) else { return false }
        // Both: visibleRect leaves out what's scrolled away, but since macOS 14 it can reach past the view itself,
        // over its neighbours. That made the menu of one app open on another.
        let here = places.allObjects.compactMap { v -> (view: MenuPlaceView, size: CGFloat, away: CGFloat)? in
            guard v.window === w, !v.isHiddenOrHasHiddenAncestor else { return nil }
            let p = v.convert(e.locationInWindow, from: nil), b = v.bounds
            guard b.contains(p), v.visibleRect.contains(p) else { return nil }
            return (v, (b.width * b.height).rounded(), hypot(p.x - b.midX, p.y - b.midY))
        }
        // The smallest one is the innermost. Between two of a size, the one whose middle is closer.
        guard let v = here.min(by: { $0.size == $1.size ? $0.away < $1.away : $0.size < $1.size })?.view else { return false }
        let all = v.entries()
        guard !all.isEmpty else { return false }
        show(all, at: NSEvent.mouseLocation)
        return true
    }
}

private final class MenuPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue + 1)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
    }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

private final class FirstClickView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private struct MenuView: View {
    static let inset: CGFloat = 5, quickHeight: CGFloat = 52
    let menu: PopMenu
    @ObservedObject var level: PopMenu.Level
    let style: MenuColors
    let width: CGFloat

    private var text: Color { Color(nsColor: style.text) }
    private var corner: UnitPoint { level.fromBelow ? (level.fromRight ? .bottomTrailing : .bottomLeading) : (level.fromRight ? .topTrailing : .topLeading) }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let i = level.row {
                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(text.opacity(0.1))
                    .frame(height: 32).padding(.horizontal, Self.inset)
                    .offset(y: level.y(i) + 1)
                    .transition(.opacity)
            }
            VStack(spacing: 0) {
                if !level.quick.isEmpty { quick }
                ForEach(Array(level.entries.enumerated()), id: \.element.id) { i, e in line(e, i) }
            }
            .padding(.vertical, Self.inset)
        }
        .animation(menu.animates ? .easeOut(duration: 0.12) : nil, value: level.row)
        .frame(width: width, height: level.height, alignment: .topLeading)
        .contentShape(Rectangle())
        .onContinuousHover { phase in
            switch phase {
            case .active(let p): menu.hover(level.row(at: p.y), in: level)
            case .ended: menu.hover(nil, in: level)
            }
        }
        .background(shape.fill(Color(nsColor: style.base).opacity(style.glass ? 0.45 : 0.88)))
        .background(shape.fill(.regularMaterial))
        .overlay(shape.strokeBorder(text.opacity(0.13), lineWidth: 1))
        .clipShape(shape)
        .shadow(color: Color.black.opacity(0.34), radius: 14, x: 0, y: 7)
        // Unrolls from the pointer, like a blind.
        .scaleEffect(x: level.shown ? 1 : 0.96, y: level.shown ? 1 : 0.55, anchor: corner)
        .opacity(level.shown ? 1 : 0)
        .padding(PopMenu.margin)
        .foregroundStyle(text)
        .environment(\.colorScheme, style.isLight ? .light : .dark)
        .environment(\.layoutDirection, menu.rightToLeft ? .rightToLeft : .leftToRight)
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 10, style: .continuous) }

    private var quick: some View {
        VStack(spacing: 5) {
            HStack(spacing: 2) {
                ForEach(level.quick) { e in QuickButton(entry: e, title: menu.translate(e.title), text: text, accent: Color(nsColor: style.accent)) { menu.run(e) } }
            }
            .padding(.horizontal, Self.inset)
            text.opacity(0.1).frame(height: 1)
        }
        .frame(height: Self.quickHeight, alignment: .top)
    }

    @ViewBuilder
    private func line(_ e: MenuEntry, _ i: Int) -> some View {
        switch e.kind {
        case .separator: text.opacity(0.1).frame(height: 1).frame(height: e.height)
        case .header:
            Text(menu.translate(e.title)).font(.system(size: 11, weight: .semibold)).opacity(0.6)
                .padding(.horizontal, 16).frame(maxWidth: .infinity, alignment: .leading).frame(height: e.height)
        case .item:
            HStack(spacing: 11) {
                icon(e).frame(width: 18)
                Text(menu.translate(e.title)).font(.system(size: 13)).lineLimit(1)
                Spacer(minLength: 8)
                if !e.keys.isEmpty { Text(e.keys).font(.system(size: 12)).opacity(0.55) }
                if !e.children.isEmpty { Image(systemName: menu.rightToLeft ? "chevron.left" : "chevron.right").font(.system(size: 10, weight: .semibold)).opacity(0.6) }
            }
            .padding(.horizontal, 15).frame(height: e.height)
            .contentShape(Rectangle())
            .onTapGesture { menu.choose(i, in: level) }
            .accessibilityElement(children: .combine)
            .accessibilityAction { menu.choose(i, in: level) }
        }
    }

    @ViewBuilder
    private func icon(_ e: MenuEntry) -> some View {
        if e.isOn { Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(Color(nsColor: style.accent)) }
        else if !e.colors.isEmpty { Circle().fill(LinearGradient(colors: e.colors.map { Color(nsColor: $0) }, startPoint: .topLeading, endPoint: .bottomTrailing)).frame(width: 14, height: 14) }
        else if let i = e.image { Image(nsImage: i).resizable().frame(width: 18, height: 18) }
        else if let s = e.symbol { Image(systemName: s).font(.system(size: 13)) }
        else { Color.clear.frame(width: 1, height: 1) }
    }
}

private struct QuickButton: View {
    final class Hover: ObservableObject { @Published var isOn = false }
    let entry: MenuEntry
    let title: String
    let text: Color, accent: Color
    let action: () -> Void
    @StateObject private var hover = Hover()

    var body: some View {
        Button(action: action) {
            Image(systemName: entry.symbol ?? "circle").font(.system(size: 15, weight: .medium))
                .foregroundStyle(entry.isOn ? accent : text)
                .scaleEffect(hover.isOn ? 1.12 : 1)
                .frame(maxWidth: .infinity).frame(height: 40)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(text.opacity(hover.isOn ? 0.1 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover.isOn = $0 }
        .animation(.easeOut(duration: 0.12), value: hover.isOn)
        .help(title).accessibilityLabel(title)
    }
}

/// Marks an area that has a menu. It draws nothing and takes no clicks itself.
fileprivate final class MenuPlaceView: NSView {
    var entries: @MainActor () -> [MenuEntry] = { [] }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { PopMenu.shared.register(self) }
    }
}

private struct MenuPlace: NSViewRepresentable {
    let entries: @MainActor () -> [MenuEntry]
    func makeNSView(context: Context) -> MenuPlaceView { let v = MenuPlaceView(); v.entries = entries; return v }
    func updateNSView(_ v: MenuPlaceView, context: Context) { v.entries = entries }
}

public extension View {
    /// A right-click menu in Tessera's style. Where several overlap, the smallest area wins.
    func popMenu(_ entries: @escaping @MainActor () -> [MenuEntry]) -> some View { background(MenuPlace(entries: entries)) }
}
