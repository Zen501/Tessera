import AppKit
import NewDockKit
import QuartzCore
import SwiftUI
import TesseraCore

/// The thick border around the screen with round inner corners. The bar and the dock are simply places
/// where it's wider, and drawers grow out of it in the same colour.
@MainActor
final class ScreenFrame {
    private struct Piece { var panel: OverlayPanel; var shape: CAShapeLayer; var hole: CGRect? }
    private var pieces: [UInt32: Piece] = [:]
    private var covered: Set<UInt32> = []

    /// Opens outwards and leaves the display to whatever fills it. Returns by closing in again at the next `layout`.
    func leave(_ id: UInt32, animated: Bool) {
        guard covered.insert(id).inserted, var p = pieces[id] else { return }
        let bounds = p.shape.bounds, away = path(bounds, bounds.insetBy(dx: -70, dy: -70), 60)
        if animated { p.shape.add(motion(from: p.shape.presentation()?.path ?? p.shape.path, to: away, 0.4), forKey: "path") }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        p.shape.path = away
        CATransaction.commit()
        p.hole = nil
        pieces[id] = p
        // An invisible window on top would still cost a game some speed.
        after(0.45) { [weak self] in if self?.covered.contains(id) == true { self?.pieces[id]?.panel.orderOut(nil) } }
    }

    func isCovered(_ id: UInt32) -> Bool { covered.contains(id) }
    func comeBack(_ id: UInt32) { covered.remove(id) }

    private func motion(from: CGPath?, to: CGPath, _ seconds: Double) -> CABasicAnimation {
        let move = CABasicAnimation(keyPath: "path")
        move.fromValue = from
        move.toValue = to
        move.duration = seconds
        move.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0, 0, 1)
        return move
    }

    /// `holes` is the free area of each display, in AppKit coordinates.
    func layout(_ holes: [(screen: NSScreen, hole: CGRect)], on: Bool, color: NSColor, radius: CGFloat, animated: Bool) {
        for (id, p) in pieces where !on || !holes.contains(where: { $0.screen.displayID == id }) {
            p.panel.orderOut(nil)
            pieces[id] = nil
        }
        guard on else { return }
        for (screen, hole) in holes where !covered.contains(screen.displayID) {
            let id = screen.displayID
            var p = pieces[id] ?? make()
            let local = hole.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY), bounds = CGRect(origin: .zero, size: screen.frame.size)
            p.panel.setFrame(screen.frame, display: true)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            p.shape.frame = bounds
            p.shape.contentsScale = screen.backingScaleFactor
            p.shape.fillColor = color.cgColor
            let new = path(bounds, local, radius), old = p.shape.presentation()?.path ?? p.shape.path
            p.shape.path = new
            CATransaction.commit()
            if animated, p.hole != local {
                // The first time it closes in from outside the screen.
                p.shape.add(motion(from: p.hole == nil ? path(bounds, bounds.insetBy(dx: -60, dy: -60), radius * 3) : old, to: new, p.hole == nil ? 0.7 : 0.5), forKey: "path")
            }
            p.hole = local
            pieces[id] = p
            if !p.panel.isVisible { p.panel.orderFrontRegardless() }
        }
    }

    private func path(_ outer: CGRect, _ hole: CGRect, _ radius: CGFloat) -> CGPath {
        let p = CGMutablePath(), r = max(min(radius, hole.width / 2, hole.height / 2), 0)
        p.addRect(outer.insetBy(dx: -100, dy: -100))
        p.addRoundedRect(in: hole, cornerWidth: r, cornerHeight: r)
        return p
    }

    private func make() -> Piece {
        let panel = OverlayPanel(level: NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue - 1)), view = NSView(), shape = CAShapeLayer()
        panel.ignoresMouseEvents = true
        view.layer = CALayer()
        view.wantsLayer = true
        panel.contentView = view
        shape.fillRule = .evenOdd
        view.layer?.addSublayer(shape)
        return Piece(panel: panel, shape: shape, hole: nil)
    }
}

@MainActor
final class DrawerState: ObservableObject {
    @Published private(set) var shown = false
    /// See DrawerShape: how far out and how wide it is.
    @Published private(set) var depth: CGFloat = 0
    @Published private(set) var spread: CGFloat = 0

    func set(_ open: Bool, animated: Bool) {
        guard animated else { shown = open; depth = open ? 1 : 0; spread = depth; return }
        withAnimation(open ? FrameMotion.open : FrameMotion.close) { shown = open; depth = open ? 1 : 0 }
        after(open ? 0.05 : 0.02) { [weak self] in
            guard let self, self.shown == open else { return }
            withAnimation(open ? FrameMotion.spread : FrameMotion.close) { self.spread = open ? 1 : 0 }
        }
    }
}

/// A panel that slides out of the frame.
@MainActor
final class Drawer {
    private let panel: OverlayPanel
    private let state = DrawerState()
    let edge: DrawerEdge
    private let size: CGSize
    private let model: ShellModel
    static let fillet: CGFloat = 22
    private static let room: CGFloat = 36   // for overshooting

    private(set) var isOpen = false
    private var place: (hole: CGRect, along: CGFloat) = (.zero, 0.5)
    var onOpen: () -> Void = {}
    var onClose: () -> Void = {}

    /// `size` is the content's, without the curves.
    /// `types`: it only takes the keyboard when you click a text field in it.
    init<V: View>(edge: DrawerEdge, size: CGSize, keys: Bool, types: Bool = false, model: ShellModel, @ViewBuilder content: () -> V) {
        self.edge = edge
        self.size = size
        self.model = model
        // Above the Mac's menu bar, which slides in when the pointer touches the same edge.
        panel = OverlayPanel(level: .popUpMenu)
        panel.acceptsKeys = keys || types
        panel.becomesKeyOnlyIfNeeded = types
        takesKeys = keys
        let h = PanelHostingView(rootView: DrawerView(state: state, model: model, edge: edge, size: size, room: Self.room, content: content()))
        h.sizingOptions = []
        panel.contentView = h
        if keys {
            NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: panel, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { if !PopMenu.shared.isOpen { self?.close() } }
            }
        }
    }

    private let takesKeys: Bool
    var isTyping: Bool { panel.isKeyWindow && panel.firstResponder is NSTextView }
    /// For a drawer that usually leaves the keyboard alone.
    func takeKeys(_ focus: (OverlayPanel) -> Void) { if isOpen { panel.makeKeyAndOrderFront(nil); focus(panel) } }

    var frame: CGRect { panel.frame }
    func owns(_ window: NSWindow?) -> Bool { window === panel }

    /// Opens against one side of `hole`. `along` is 0...1 on that side: left to right, or bottom to top.
    func open(in hole: CGRect, along: CGFloat) {
        guard !isOpen else { return }
        isOpen = true
        onOpen()
        panel.setFrame(rect(in: hole, along: along), display: true)
        place = (hole, along)
        if takesKeys { panel.makeKeyAndOrderFront(nil) } else { panel.orderFrontRegardless() }
        // One refresh in the closed position first, so there's something to animate from.
        after(0.016) { [weak self] in
            guard let self, self.isOpen else { return }
            self.state.set(true, animated: self.model.animates)
        }
    }

    /// Glides along the edge to another place.
    func slide(to along: CGFloat) {
        guard isOpen, abs(along - place.along) > 0.001 else { return }
        place.along = along
        let f = rect(in: place.hole, along: along)
        guard model.animates else { panel.setFrame(f, display: true); return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.34
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1)
            panel.animator().setFrame(f, display: true)
        }
    }

    /// Where along the edge its middle has to be to sit next to `p`, as far as there's room.
    func along(_ p: CGPoint, in hole: CGRect) -> CGFloat {
        let flat = edge == .left || edge == .right, corner = model.config.number("frame:rounding")
        let length = (flat ? size.height : size.width) + Self.fillet * 2, span = (flat ? hole.height : hole.width) - corner * 2 - length
        guard span > 1 else { return 0.5 }
        return min(max(((flat ? p.y - hole.minY : p.x - hole.minX) - corner - length / 2) / span, 0), 1)
    }

    private func rect(in hole: CGRect, along: CGFloat) -> CGRect {
        let flat = edge == .left || edge == .right
        let length = (flat ? size.height : size.width) + Self.fillet * 2, depth = (flat ? size.width : size.height) + Self.room
        // Clear of the frame's round corners.
        let corner = model.config.number("frame:rounding")
        let start = flat ? hole.minY : hole.minX, span = flat ? hole.height : hole.width
        let at = start + corner + max(span - corner * 2 - length, 0) * along
        switch edge {
        case .top: return CGRect(x: at, y: hole.maxY - depth, width: length, height: depth)
        case .bottom: return CGRect(x: at, y: hole.minY, width: length, height: depth)
        case .left: return CGRect(x: hole.minX, y: at, width: depth, height: length)
        case .right: return CGRect(x: hole.maxX - depth, y: at, width: depth, height: length)
        }
    }

    func close() {
        guard isOpen else { return }
        isOpen = false
        onClose()
        state.set(false, animated: model.animates)
        after(model.animates ? FrameMotion.closeTime : 0) { [weak self] in
            guard let self, !self.isOpen else { return }
            self.panel.orderOut(nil)
        }
    }

    func toggle(in hole: CGRect, along: CGFloat) { if isOpen { close() } else { open(in: hole, along: along) } }
}

private struct DrawerView<Content: View>: View {
    @ObservedObject var state: DrawerState
    @ObservedObject var model: ShellModel
    let edge: DrawerEdge
    let size: CGSize
    let room: CGFloat
    let content: Content

    private var flat: Bool { edge == .left || edge == .right }
    private var align: Alignment {
        switch edge {
        case .top: return .top
        case .bottom: return .bottom
        case .left: return .leading
        case .right: return .trailing
        }
    }

    var body: some View {
        let deep = flat ? size.width : size.height, away = (1 - state.depth) * deep
        let shape = DrawerShape(edge: edge, radius: model.config.number("frame:rounding"), fillet: Drawer.fillet, depth: state.depth, spread: state.spread)
        content
            .frame(width: size.width, height: size.height)
            .opacity(state.shown ? 1 : 0.2)
            .offset(x: edge == .left ? -away : edge == .right ? away : 0, y: edge == .top ? -away : edge == .bottom ? away : 0)
            .padding(flat ? .vertical : .horizontal, Drawer.fillet)
            .clipShape(shape)
            .drawerSurface(model.look, shape)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: align)
            .foregroundStyle(model.look.text)
            .clipped()
    }
}

/// An invisible strip on the frame that notices the pointer.
@MainActor
final class HoverStrip {
    private let panel = OverlayPanel(level: NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1))
    private let view = HoverView(frame: .zero)

    init(onEnter: @escaping () -> Void) {
        panel.contentView = view
        view.onEnter = onEnter
    }

    func place(_ frame: CGRect?) {
        guard let frame else { panel.orderOut(nil); return }
        panel.setFrame(frame, display: true)
        if !panel.isVisible { panel.orderFrontRegardless() }
    }
}

private final class HoverView: NSView {
    var onEnter: () -> Void = {}
    private var inside = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        // Fully transparent pixels let the pointer through to whatever is below.
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.01).cgColor
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func mouseEntered(with event: NSEvent) {
        inside = true
        // Passing by on the way to somewhere else shouldn't count.
        after(0.13) { [weak self] in if self?.inside == true { self?.onEnter() } }
    }
    override func mouseExited(with event: NSEvent) { inside = false }
    override func mouseDown(with event: NSEvent) { onEnter() }
}
