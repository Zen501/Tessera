import AppKit
import Combine
import CoreGraphics
import NewDockKit
import QuartzCore
import ScreenCaptureKit
import SwiftUI
import TesseraCore

@MainActor
final class ShieldState: ObservableObject {
    /// The window under the pointer, from the top left of the display.
    @Published var rect: CGRect?
    @Published var title = ""
    @Published var pid: pid_t = 0
    /// How big everything or one window is, for a moment after that changed.
    @Published var note: String?
    /// Without Screen Recording there are only names and icons.
    @Published var asks = false
}

/// The infinite desktop, on top of the real windows. Those stay exactly where they are while you look around: what you
/// move, zoom and pick up are pictures of them. Moving real windows means asking every app again and again, and
/// that can never be smooth.
///
/// A click goes into an app, a drag moves it, and everywhere else the desktop itself moves.
@MainActor
final class Shield {
    private struct Sheet { var panel: OverlayPanel; var view: ShieldView; var state: ShieldState }
    private var sheets: [UInt32: Sheet] = [:]
    private let pictures = BoardPictures()
    /// Tessera's own terminal is there for real.
    let live = LiveWindows()
    private var turn = 0, isOpening = false, isLeaving = false
    private(set) var isOpen = false
    var actions = ShieldView.Actions()
    /// The wallpaper comes up between the real windows and their pictures, or goes back down.
    var onRaise: (Bool) -> Void = { _ in }
    static let level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue - 2)

    /// `fliesBack`: the pictures return to where the real windows are before they go.
    func place(_ screens: [NSScreen], model: ShellModel, habits: ShieldView.Habits, fliesBack: Bool) {
        guard !screens.isEmpty else {
            if isOpening { drop() } else if isOpen, !isLeaving { if fliesBack, habits.animates { leave() } else { drop() } }
            return
        }
        if isLeaving { drop() }
        let ids = Set(screens.map(\.displayID))
        for (id, s) in sheets where !ids.contains(id) { s.panel.orderOut(nil); s.view.stop(); sheets[id] = nil }
        for screen in screens {
            let isNew = sheets[screen.displayID] == nil, s = sheets[screen.displayID] ?? make(model, screen.displayID)
            sheets[screen.displayID] = s
            s.view.actions = actions
            s.view.habits = habits
            if s.panel.frame != screen.frame { s.panel.setFrame(screen.frame, display: true); s.view.resized() }
            if isNew { s.view.sync(actions.cards(screen.displayID), animated: false); if isOpen { s.panel.orderFrontRegardless(); s.view.enter() } }
        }
        if !isOpen, !isOpening { open(model) }
    }

    /// Something of ours may have come up on the same level.
    func toFront() { if isOpen { for s in sheets.values { s.panel.orderFrontRegardless() } } }

    /// The windows changed: one came, went, or lies somewhere else.
    func refresh() {
        guard isOpen || isOpening, !isLeaving else { return }
        for (id, s) in sheets { s.view.sync(actions.cards(id), animated: isOpen); if id != NSScreen.screens.first?.displayID { s.view.look(at: actions.camera(id)) } }
        if sheets.values.contains(where: { $0.view.lacksPictures }) { pictures.hurry() }
    }

    func look(_ id: UInt32, at camera: CGPoint) { if !isLeaving { sheets[id]?.view.look(at: camera) } }
    func zoom(_ id: UInt32) -> CGFloat { isLeaving ? 1 : sheets[id]?.view.zoom ?? 1 }
    func seeEverything() { sheet()?.view.seeEverything() }
    func realSize() { sheet()?.view.realSize() }
    private func sheet() -> Sheet? { sheets.values.first { $0.panel.frame.contains(NSEvent.mouseLocation) } ?? sheets.values.first }

    /// What the shortcuts with the mouse do, in Core Graphics' coordinates.
    func pointer(_ e: PointerEvent) {
        guard isOpen, !isLeaving, let v = sheet()?.view else { return }
        func local(_ p: CGPoint) -> CGPoint { let f = flipped(CGRect(origin: p, size: .zero)); return v.local(CGPoint(x: f.minX, y: f.minY)) }
        switch e {
        case .began(_, let p), .grabbed(let p): v.hold(local(p))
        case .moved(let p): v.drag(to: local(p))
        case .ended: v.letGo()
        case .pan(let x, let y): v.scroll(x, y)
        default: break
        }
    }

    /// A window has its new size, so its picture is stretched until there's a new one.
    func renew() { pictures.renew() }

    // MARK: Coming and going

    private func open(_ model: ShellModel) {
        isOpening = true
        turn += 1
        let mine = turn, allowed = CGPreflightScreenCaptureAccess()
        for s in sheets.values { s.state.asks = !allowed; s.state.rect = nil }
        let show: @MainActor () -> Void = { [weak self] in
            guard let self, mine == self.turn, self.isOpening else { return }
            self.isOpening = false
            self.isOpen = true
            // The pictures lie exactly on the windows they show, so nothing jumps when the wallpaper comes up behind them.
            for s in self.sheets.values { s.panel.alphaValue = 1; s.panel.orderFrontRegardless() }
            self.onRaise(true)
            self.toFront()
            for s in self.sheets.values { s.view.enter() }
        }
        pictures.onPicture = { [weak self] id, image in self?.sheets.values.forEach { $0.view.picture(image, of: id) } }
        pictures.wants = { [weak self] all in self?.sheets.values.flatMap { $0.view.wants(all: all) } ?? [] }
        pictures.isCalm = { [weak self] in self?.sheets.values.allSatisfy { $0.view.isCalm } ?? false }
        live.onReady = { [weak self] in self?.sheets.values.forEach { $0.view.placeLive() } }
        pictures.onAllowed = { [weak self] in self?.sheets.values.forEach { $0.state.asks = false } }
        pictures.start(then: show)
        // A slow app can hand its picture in later.
        after(allowed ? 0.5 : 0) { show() }
    }

    private func leave() {
        isLeaving = true
        turn += 1
        let mine = turn
        pictures.stop()
        // One turn later the real windows know where they go.
        after(0) { [weak self] in
            guard let self, mine == self.turn else { return }
            let homes = self.actions.homes()
            for (id, s) in self.sheets { s.view.flyHome(homes, on: id) }
            self.live.land(homes, seconds: ShieldView.homeTime)
            after(ShieldView.homeTime) { [weak self] in
                guard let self, mine == self.turn else { return }
                self.onRaise(false)
                self.toFront()
                for s in self.sheets.values {
                    NSAnimationContext.runAnimationGroup { context in
                        context.duration = 0.16
                        s.panel.animator().alphaValue = 0
                    }
                }
                after(0.18) { [weak self] in if let self, mine == self.turn { self.drop() } }
            }
        }
    }

    private func drop() {
        turn += 1
        pictures.stop()
        let wasUp = isOpen
        isOpen = false; isOpening = false; isLeaving = false
        for s in sheets.values { s.view.stop(); s.panel.orderOut(nil) }
        sheets = [:]
        live.release()
        if wasUp { onRaise(false) }
    }

    private func make(_ model: ShellModel, _ id: UInt32) -> Sheet {
        let panel = OverlayPanel(level: Self.level), state = ShieldState(), view = ShieldView(state: state, model: model, display: id, live: live)
        let label = PanelHostingView(rootView: ShieldLabel(model: model, state: state))
        label.sizingOptions = []
        label.autoresizingMask = [.width, .height]
        view.addSubview(label)
        panel.contentView = view
        label.frame = view.bounds
        return Sheet(panel: panel, view: view, state: state)
    }
}

/// Takes the pictures, all of them at the start and then those you can see, again and again.
@MainActor
final class BoardPictures {
    var onPicture: (WindowID, CGImage) -> Void = { _, _ in }
    var wants: (Bool) -> [(id: WindowID, width: CGFloat)] = { _ in [] }
    var isCalm: () -> Bool = { true }
    var onAllowed: () -> Void = {}
    private var timer: Timer?, isBusy = false, turn = 0, wasAllowed = false

    func start(then: @escaping @MainActor () -> Void) {
        stop()
        wasAllowed = CGPreflightScreenCaptureAccess()
        if wasAllowed { round(all: true, then: then) }
        timer = every(1.5) { [weak self] in self?.again() }
    }
    func stop() { timer?.invalidate(); timer = nil; turn += 1; isBusy = false }

    /// Something new came: not only at the next turn.
    func hurry() { after(0.12) { [weak self] in if self?.timer != nil { self?.again() } } }

    /// Now and once more a little later, because apps need a moment to draw themselves again.
    func renew() {
        for s in [0.1, 0.45] { after(s) { [weak self] in if let self, self.timer != nil, !self.isBusy, self.wasAllowed { self.round(all: false) {} } } }
    }

    private func again() {
        guard !isBusy, isCalm() else { return }
        guard CGPreflightScreenCaptureAccess() else { return }
        if !wasAllowed { wasAllowed = true; onAllowed(); round(all: true) {} } else { round(all: false) {} }
    }

    private func round(all: Bool, then: @escaping @MainActor () -> Void) {
        isBusy = true
        let mine = turn, list = wants(all)
        Task { [weak self] in
            if !list.isEmpty, let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false) {
                for want in list {
                    guard let self, mine == self.turn else { return }
                    guard let w = content.windows.first(where: { $0.windowID == want.id }), let image = await Snapshots.shoot(w, width: want.width) else { continue }
                    guard mine == self.turn else { return }
                    self.onPicture(want.id, image)
                }
            }
            guard let self, mine == self.turn else { return }
            self.isBusy = false
            then()
        }
    }
}

@MainActor
final class ShieldView: NSView {
    struct Actions {
        var cards: (UInt32) -> [BoardCard] = { _ in [] }
        var camera: (UInt32) -> CGPoint = { _ in .zero }
        /// Moves the view over the board, in the board's points.
        var move: (UInt32, CGFloat, CGFloat) -> Void = { _, _, _ in }
        /// The view changed; everything else on the desktop follows.
        var looked: (UInt32) -> Void = { _ in }
        var carry: (WindowID, CGFloat, CGFloat) -> Void = { _, _, _ in }
        /// This one lies on top now.
        var lift: (WindowID) -> Void = { _ in }
        /// Another size and place on the board, pulled by these edges. The real window gets it when `isDone`.
        var shape: (WindowID, CGRect, BoardEdges, Bool) -> Void = { _, _, _, _ in }
        /// Gives a window the keyboard without leaving.
        var focus: (WindowID) -> Void = { _ in }
        /// Where the real windows are going to be, from the top left of the main display.
        var homes: () -> [WindowID: CGRect] = { [:] }
        var enter: (WindowID) -> Void = { _ in }
        var clicked: () -> Void = {}
        var menu: (WindowID?) -> Void = { _ in }
        var ask: () -> Void = {}
    }
    struct Habits { var glides = true, edges = true, wheelZooms = true, animates = true, live = true }

    @MainActor
    private final class Card {
        let layer = CALayer(), image = CALayer(), icon = CALayer()
        var data: BoardCard
        var hasPicture = false
        init(_ data: BoardCard) { self.data = data }
    }

    var actions = Actions(), habits = Habits()
    static let homeTime = 0.34, askSize = CGSize(width: 470, height: 46)
    private(set) var zoom: CGFloat = 1
    private let state: ShieldState, model: ShellModel, display: UInt32, live: LiveWindows
    /// Holds all pictures. Moving or zooming the view changes only this one layer, however many windows there are.
    private let root = CALayer(), stage = NSView(frame: .zero)
    private var cards: [WindowID: Card] = [:], order: [WindowID] = []
    private let ticker = DisplayTicker()
    private var goal: CGFloat = 1, anchor = CGPoint.zero, flight: (from: BoardView, to: BoardView, t: CGFloat)?
    private var speed = CGPoint.zero, lastMove = 0.0, touched = 0.0, percentTurn = 0
    private var pressed: (at: CGPoint, id: WindowID?)?, carried: Card?, isMoving = false
    /// Where the desktop is held, and by which button.
    private var held: CGPoint?
    /// Being resized: by which edges, from which size, and where the pointer took hold.
    private var shaping: (card: Card, edges: BoardEdges, from: CGRect, at: CGPoint)?
    private var grip: (id: WindowID, edges: BoardEdges)?
    /// Where the view is drawn right now, and whether anybody can see it.
    private var shownCamera = CGPoint.zero, isUp = false
    private var rightHeld: (at: CGPoint, moves: Bool)?

    init(state: ShieldState, model: ShellModel, display: UInt32, live: LiveWindows) {
        self.live = live
        self.state = state
        self.model = model
        self.display = display
        super.init(frame: .zero)
        wantsLayer = true
        // Fully transparent pixels let the pointer through to whatever is below.
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.01).cgColor
        root.anchorPoint = .zero
        stage.wantsLayer = true
        stage.autoresizingMask = [.width, .height]
        addSubview(stage)
        stage.layer?.addSublayer(root)
        ticker.onTick = { [weak self] in self?.tick($0) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override func hitTest(_ point: NSPoint) -> NSView? { frame.contains(point) ? self : nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// From AppKit's place on all displays to one from the top left of this one.
    func local(_ p: CGPoint) -> CGPoint { let f = window?.frame ?? .zero; return CGPoint(x: p.x - f.minX, y: f.maxY - p.y) }
    private var pointer: CGPoint { local(NSEvent.mouseLocation) }
    private var view: BoardView { BoardView(zoom: zoom, camera: actions.camera(display), size: window?.frame.size ?? bounds.size) }
    private var uptime: Double { ProcessInfo.processInfo.systemUptime }
    var lacksPictures: Bool { cards.values.contains { !$0.hasPicture && !live.shows($0.data.id, zoom: zoom) } }
    var isCalm: Bool { uptime - touched > 0.5 && carried == nil && held == nil && shaping == nil }

    private func quiet(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }
    private func smooth(_ seconds: Double, _ change: () -> Void) {
        guard habits.animates else { quiet(change); return }
        CATransaction.begin()
        CATransaction.setAnimationDuration(seconds)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(controlPoints: 0.2, 0.85, 0.25, 1))
        change()
        CATransaction.commit()
    }

    // MARK: Pictures

    /// What to photograph and how many pixels wide.
    func wants(all: Bool) -> [(id: WindowID, width: CGFloat)] {
        let v = view, screen = CGRect(origin: .zero, size: v.size), scale = window?.backingScaleFactor ?? 2
        return order.reversed().compactMap { id in
            guard let c = cards[id], all || (v.seen(c.data.frame).intersects(screen) && !live.shows(id, zoom: zoom)) else { return nil }
            // Sharp up to its real size. Beyond that there's nothing more to see.
            return (id, min(c.data.frame.width * scale * (all ? 1 : min(max(zoom, 0.35), 1)), 2800))
        }
    }

    func picture(_ image: CGImage, of id: WindowID) {
        guard let c = cards[id] else { return }
        let isFirst = !c.hasPicture
        c.hasPicture = true
        quiet { c.image.contents = image; c.layer.backgroundColor = nil }
        if isFirst { quiet { dress(c) } }
    }

    func sync(_ all: [BoardCard], animated: Bool) {
        order = all.map(\.id)
        let there = Set(order)
        for (id, c) in cards where !there.contains(id) {
            cards[id] = nil
            if carried === c { carried = nil }
            if shaping?.card === c { shaping = nil }
            if live.ids.contains(id) { live.forget(id) }
            smooth(0.22) { c.layer.opacity = 0 }
            after(0.25) { c.layer.removeFromSuperlayer() }
        }
        for (i, d) in all.enumerated() {
            if let c = cards[d.id] {
                let inHand = carried === c || shaping?.card === c
                let moves = !inHand && !c.data.frame.isClose(to: d.frame, tolerance: 0.6)
                if inHand { var keep = d; keep.frame = c.data.frame; c.data = keep } else { c.data = d }
                if moves { if animated { smooth(0.4) { put(c) } } else { quiet { put(c) } } }
                quiet { c.layer.zPosition = inHand ? 10_000 : CGFloat(i) }
            } else {
                let c = Card(d)
                cards[d.id] = c
                quiet { build(c); put(c); c.layer.zPosition = CGFloat(i); root.addSublayer(c.layer) }
                if animated, habits.animates {
                    let a = CABasicAnimation(keyPath: "opacity")
                    a.fromValue = 0
                    a.toValue = 1
                    a.duration = 0.25
                    c.layer.add(a, forKey: "in")
                }
            }
        }
        placeLive()
    }

    // MARK: Real windows

    private func isLive(_ c: Card) -> Bool { habits.live && AppController.ownIDs.contains(c.data.bundleID) }

    /// Tells Tessera's own windows where they are now, and hides their pictures.
    func placeLive() {
        guard isUp, let screen = window.map({ flipped($0.frame) }) else { return }
        let v = BoardView(zoom: zoom, camera: shownCamera, size: screen.size)
        for c in cards.values where isLive(c) {
            let r = v.seen(c.data.frame), seen = r.offsetBy(dx: screen.minX, dy: screen.minY)
            live.place(c.data.id, of: c.data.bundleID == AppController.browserID ? .browser : .terminal, at: seen.origin, size: c.data.frame.size, zoom: zoom, visible: r.intersects(CGRect(origin: .zero, size: screen.size)))
            let hides = live.shows(c.data.id, zoom: zoom)
            if c.layer.isHidden != hides { quiet { c.layer.isHidden = hides } }
        }
    }

    /// At its real size and in the middle, ready to type.
    private func visit(_ c: Card) {
        fly(to: view.close(to: c.data.frame))
        actions.focus(c.data.id)
    }

    private func build(_ c: Card) {
        c.layer.cornerRadius = 11
        c.layer.backgroundColor = model.look.theme.surface.cgColor
        c.layer.shadowColor = NSColor.black.cgColor
        c.layer.shadowOpacity = 0.34
        c.layer.shadowRadius = 20
        c.layer.shadowOffset = CGSize(width: 0, height: -9)
        c.image.contentsGravity = .resize
        c.image.minificationFilter = .trilinear
        c.icon.contents = model.icon(path: nil, pid: c.data.pid).layerContents(forContentsScale: 2)
        c.icon.contentsGravity = .resizeAspect
        c.layer.addSublayer(c.image)
        c.layer.addSublayer(c.icon)
    }

    /// Puts a picture in its place. The layers count from the bottom.
    private func put(_ c: Card) {
        let f = c.data.frame, h = window?.frame.height ?? bounds.height, inside = CGRect(origin: .zero, size: f.size)
        c.layer.bounds = inside
        c.layer.position = CGPoint(x: f.midX, y: h - f.midY)
        // A corner bigger than half the window isn't allowed, and would end the whole app.
        let corner = max(min(11, f.width / 2 - 0.5, f.height / 2 - 0.5), 0)
        c.layer.shadowPath = CGPath(roundedRect: inside, cornerWidth: corner, cornerHeight: corner, transform: nil)
        c.image.frame = inside
        dress(c)
    }

    /// From far away the app's icon tells more than a tiny picture, so it stays the same size while the rest shrinks.
    private func dress(_ c: Card) {
        let size = c.data.frame.size, shown: CGFloat = c.hasPicture ? 42 : 84, room = min(size.width, size.height) * (c.hasPicture ? 0.42 : 0.6)
        let side = min(shown / zoom, room)
        c.icon.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        c.icon.position = CGPoint(x: size.width / 2, y: c.hasPicture ? side * 0.12 : size.height / 2)
        c.icon.opacity = c.hasPicture ? Float(min(max((0.72 - zoom) / 0.14, 0), 1)) : 1
    }

    // MARK: The view

    /// The display has another size now.
    func resized() { quiet { cards.values.forEach(put) }; look(at: actions.camera(display)) }

    func look(at camera: CGPoint) {
        let v = BoardView(zoom: zoom, camera: camera, size: window?.frame.size ?? bounds.size), o = v.layerOffset
        quiet { root.setAffineTransform(CGAffineTransform(a: zoom, b: 0, c: 0, d: zoom, tx: o.x, ty: o.y)) }
        shownCamera = camera
        placeLive()
    }

    private func show(_ v: BoardView) {
        let now = view, isNew = v.zoom != zoom
        zoom = v.zoom
        touched = uptime
        if state.rect != nil { state.rect = nil }
        if v.camera != now.camera { actions.move(display, v.camera.x - now.camera.x, v.camera.y - now.camera.y) }
        actions.looked(display)
        guard isNew else { return }
        quiet { cards.values.forEach(dress) }
        note("\(Int((zoom * 100).rounded()))%")
    }

    /// Shows a number for a moment. nil: until the moment is over.
    private func note(_ text: String?) {
        if let text, state.note != text { state.note = text }
        percentTurn += 1
        let mine = percentTurn
        after(0.9) { [weak self] in if let self, mine == self.percentTurn { self.state.note = nil } }
    }

    private func pan(_ dx: CGFloat, _ dy: CGFloat) {
        touched = uptime
        if state.rect != nil { state.rect = nil }
        actions.move(display, dx / zoom, dy / zoom)
        actions.looked(display)
    }

    private static let key = "boardZoom"
    /// Starts at the size things really are and goes to where you left it.
    func enter() {
        let saved = UserDefaults.standard.double(forKey: Self.key), size = window?.frame.size ?? bounds.size
        let to = saved > 0 ? BoardView.limited(CGFloat(saved)) : 0.8
        isUp = true
        placeLive()
        if habits.animates { goal = to; anchor = CGPoint(x: size.width / 2, y: size.height / 2); ticker.start() } else { goal = to; show(view.zoomed(to: to, holding: CGPoint(x: size.width / 2, y: size.height / 2))) }
    }

    private func zoom(to z: CGFloat, at p: CGPoint, now: Bool = false) {
        flight = nil
        speed = .zero
        goal = BoardView.limited(z)
        anchor = p
        if now || !habits.animates { show(view.zoomed(to: goal, holding: p)); remember() } else { ticker.start() }
    }
    private func remember() { UserDefaults.standard.set(Double(goal), forKey: Self.key) }

    func seeEverything() { fly(to: view.fitting(cards.values.map(\.data.frame))) }
    func realSize() { let s = view.size; zoom(to: 1, at: CGPoint(x: s.width / 2, y: s.height / 2)) }
    private func fly(to v: BoardView) {
        speed = .zero
        goal = v.zoom
        if habits.animates { flight = (view, v, 0); ticker.start() } else { show(v); remember() }
    }

    private func tick(_ seconds: Double) {
        let dt = CGFloat(min(seconds, 0.05))
        var goesOn = false
        if var f = flight {
            f.t = min(f.t + dt / 0.5, 1)
            let e = f.t * f.t * (3 - 2 * f.t)
            flight = f.t < 1 ? f : nil
            show(f.from.toward(f.to, e))
            if f.t < 1 { goesOn = true } else { goal = zoom; remember() }
        } else if zoom != goal {
            // Closes a part of the gap on every frame, so many small turns of the wheel become one movement.
            let near = abs(goal / zoom - 1) < 0.002
            let part = 1 - CGFloat(exp(-Double(dt) * 14))
            show(view.zoomed(to: near ? goal : zoom * CGFloat(pow(Double(goal / zoom), Double(part))), holding: anchor))
            if near { remember() } else { goesOn = true }
        }
        if held == nil, hypot(speed.x, speed.y) > 12 {
            pan(speed.x * dt, speed.y * dt)
            let slower = CGFloat(exp(-Double(dt) * 4.2))
            speed = CGPoint(x: speed.x * slower, y: speed.y * slower)
            goesOn = true
        }
        if let c = carried {
            goesOn = true
            if habits.edges { pull(c, dt) }
        }
        if !goesOn { ticker.stop(); lookUnder() }
    }

    /// Near an edge, the window you're carrying takes the view along.
    private func pull(_ c: Card, _ dt: CGFloat) {
        func part(_ p: CGFloat, _ high: CGFloat) -> CGFloat {
            let reach: CGFloat = 42
            return p < reach ? -(reach - max(p, 0)) / reach : p > high - reach ? (min(p, high) - high + reach) / reach : 0
        }
        let p = pointer, s = view.size, x = part(p.x, s.width) * 900 * dt, y = part(p.y, s.height) * 900 * dt
        guard x != 0 || y != 0 else { return }
        pan(x, y)
        bring(c, x / zoom, y / zoom)
    }

    private func bring(_ c: Card, _ dx: CGFloat, _ dy: CGFloat) {
        c.data.frame = c.data.frame.offsetBy(dx: dx, dy: dy)
        quiet { c.layer.position = CGPoint(x: c.layer.position.x + dx, y: c.layer.position.y - dy) }
        actions.carry(c.data.id, dx, dy)
        placeLive()
    }

    /// Every picture goes back to its real window, and the view with it.
    func flyHome(_ homes: [WindowID: CGRect], on id: UInt32) {
        stop()
        state.rect = nil; state.note = nil; state.asks = false
        guard let screen = window.map({ flipped($0.frame) }) else { return }
        zoom = 1
        isUp = false
        // Whatever is in front now is in front when it arrives.
        for (i, c) in actions.cards(id).enumerated() { if let mine = cards[c.id] { quiet { mine.layer.zPosition = CGFloat(i) } } }
        smooth(Self.homeTime) {
            root.setAffineTransform(.identity)
            for (id, c) in cards {
                if let h = homes[id], h.intersects(screen) { c.data.frame = h.offsetBy(dx: -screen.minX, dy: -screen.minY); put(c); c.layer.opacity = 1 } else { c.layer.opacity = 0 }
                if c.hasPicture { c.icon.opacity = 0 }
            }
        }
    }

    func stop() { ticker.stop(); flight = nil; speed = .zero; held = nil; carried = nil; shaping = nil; grip = nil; pressed = nil; rightHeld = nil; isMoving = false }

    // MARK: Holding the desktop

    func hold(_ p: CGPoint) { held = p; speed = .zero; flight = nil; goal = zoom; lastMove = uptime; state.rect = nil }
    func drag(to p: CGPoint) {
        guard let from = held else { return }
        let now = uptime, dt = CGFloat(max(now - lastMove, 1.0 / 240)), d = CGPoint(x: from.x - p.x, y: from.y - p.y)
        lastMove = now
        speed = CGPoint(x: speed.x * 0.6 + d.x / dt * 0.4, y: speed.y * 0.6 + d.y / dt * 0.4)
        held = p
        pan(d.x, d.y)
    }
    func letGo() {
        guard held != nil else { return }
        held = nil
        // Held still before letting go: it stays where it is.
        if !habits.glides || uptime - lastMove > 0.08 { speed = .zero } else { ticker.start() }
    }
    func scroll(_ x: CGFloat, _ y: CGFloat) { speed = .zero; flight = nil; pan(x, y) }

    // MARK: Mouse

    private func card(at p: CGPoint) -> Card? {
        let q = view.under(p)
        return order.reversed().lazy.compactMap { self.cards[$0] }.first { $0.data.frame.contains(q) }
    }

    /// The edge under the pointer, of the window that lies on top there.
    private func edges(at p: CGPoint) -> (id: WindowID, edges: BoardEdges)? {
        let v = view
        for id in order.reversed() {
            guard let c = cards[id] else { continue }
            let r = v.seen(c.data.frame), e = BoardEdges.near(p, of: r)
            if !e.isEmpty { return (id, e) }
            if r.contains(p) { return nil }
        }
        return nil
    }

    private func cursor(for e: BoardEdges) -> NSCursor {
        if #available(macOS 15.0, *) {
            switch e {
            case .left: return NSCursor.frameResize(position: .left, directions: .all)
            case .right: return NSCursor.frameResize(position: .right, directions: .all)
            case .top: return NSCursor.frameResize(position: .top, directions: .all)
            case .bottom: return NSCursor.frameResize(position: .bottom, directions: .all)
            case [.left, .top]: return NSCursor.frameResize(position: .topLeft, directions: .all)
            case [.right, .top]: return NSCursor.frameResize(position: .topRight, directions: .all)
            case [.left, .bottom]: return NSCursor.frameResize(position: .bottomLeft, directions: .all)
            default: return NSCursor.frameResize(position: .bottomRight, directions: .all)
            }
        }
        return e.isDisjoint(with: [.top, .bottom]) ? .resizeLeftRight : e.isDisjoint(with: [.left, .right]) ? .resizeUpDown : .crosshair
    }

    private func lookUnder() {
        guard !isMoving, held == nil, carried == nil, shaping == nil, let window, window.frame.contains(NSEvent.mouseLocation) else { return }
        let c = card(at: pointer)
        // An open hand where the desktop can be held.
        if let e = edges(at: pointer) { cursor(for: e.edges).set() } else { (c == nil ? NSCursor.openHand : NSCursor.pointingHand).set() }
        if let c {
            let r = view.seen(c.data.frame)
            if state.title != c.data.title { state.title = c.data.title }
            if state.pid != c.data.pid { state.pid = c.data.pid }
            if state.rect != r { state.rect = r }
        } else if state.rect != nil { state.rect = nil }
    }

    private var askFrame: CGRect { CGRect(x: (view.size.width - Self.askSize.width) / 2, y: 26, width: Self.askSize.width, height: Self.askSize.height) }

    override func mouseMoved(with event: NSEvent) { lookUnder() }
    override func mouseExited(with event: NSEvent) { state.rect = nil; NSCursor.arrow.set() }
    override func mouseDown(with event: NSEvent) {
        guard rightHeld == nil else { return }
        if event.modifierFlags.contains(.control) { actions.menu(card(at: pointer)?.data.id); return }
        if state.asks, askFrame.contains(pointer) { actions.ask(); return }
        speed = .zero
        grip = edges(at: pointer)
        pressed = (pointer, grip?.id ?? card(at: pointer)?.data.id)
        if grip != nil { return }
        if pressed?.id == nil { NSCursor.closedHand.set() }
    }
    override func mouseDragged(with event: NSEvent) {
        guard let from = pressed else { return }
        let p = pointer
        if !isMoving {
            guard hypot(p.x - from.at.x, p.y - from.at.y) > 4 else { return }
            isMoving = true
            state.rect = nil
            if let g = grip, let c = cards[g.id] { shaping = (c, g.edges, c.data.frame, from.at); actions.lift(g.id); quiet { c.layer.zPosition = 10_000 } } else if let id = from.id, let c = cards[id] { pick(c); held = nil; pressed?.at = from.at } else { hold(from.at) }
        }
        if let s = shaping { pull(s, to: p); return }
        NSCursor.closedHand.set()
        if let c = carried, let last = pressed?.at {
            touched = uptime
            pressed?.at = p
            bring(c, (p.x - last.x) / zoom, (p.y - last.y) / zoom)
        } else { drag(to: p) }
    }
    override func mouseUp(with event: NSEvent) {
        defer { pressed = nil }
        if isMoving {
            isMoving = false
            if let s = shaping {
                shaping = nil
                actions.shape(s.card.data.id, s.card.data.frame, s.edges, true)
                note(nil)
            } else if let c = carried { setDown(c) } else { letGo() }
            lookUnder()
            return
        }
        guard let from = pressed else { return }
        if let id = from.id {
            state.rect = nil
            // This one is real, so there's no need to leave for it.
            if let c = cards[id], isLive(c), live.answered(id) { visit(c) } else { actions.enter(id) }
            return
        }
        if event.clickCount == 2 { toggleEverything() } else { actions.clicked() }
        lookUnder()
    }

    /// Stretches the picture. The app itself is asked once, when you let go.
    private func pull(_ s: (card: Card, edges: BoardEdges, from: CGRect, at: CGPoint), to p: CGPoint) {
        cursor(for: s.edges).set()
        touched = uptime
        let f = s.edges.pull(s.from, (p.x - s.at.x) / zoom, (p.y - s.at.y) / zoom, least: CGSize(width: 260, height: 160)).rounded()
        guard f != s.card.data.frame else { return }
        s.card.data.frame = f
        quiet { put(s.card) }
        actions.shape(s.card.data.id, f, s.edges, false)
        placeLive()
        note("\(Int(f.width)) × \(Int(f.height))")
    }

    private func toggleEverything() {
        let all = view.fitting(cards.values.map(\.data.frame))
        if abs(zoom / all.zoom - 1) < 0.03 { zoom(to: 1, at: pointer) } else { fly(to: all) }
    }

    private func pick(_ c: Card) {
        carried = c
        actions.lift(c.data.id)
        quiet { c.layer.zPosition = 10_000 }
        smooth(0.2) { c.layer.shadowRadius = 34; c.layer.shadowOpacity = 0.5; c.layer.setAffineTransform(CGAffineTransform(scaleX: 1.025, y: 1.025)) }
        ticker.start()
    }
    private func setDown(_ c: Card) {
        carried = nil
        smooth(0.25) { c.layer.shadowRadius = 20; c.layer.shadowOpacity = 0.34; c.layer.setAffineTransform(.identity) }
        sync(actions.cards(display), animated: true)
    }

    // The menu comes when the button goes up again without having moved.
    override func rightMouseDown(with event: NSEvent) { if pressed == nil { rightHeld = (pointer, false) } }
    override func rightMouseDragged(with event: NSEvent) {
        guard let from = rightHeld else { return }
        let p = pointer
        if !from.moves {
            guard hypot(p.x - from.at.x, p.y - from.at.y) > 4 else { return }
            rightHeld?.moves = true
            hold(from.at)
        }
        NSCursor.closedHand.set()
        drag(to: p)
    }
    override func rightMouseUp(with event: NSEvent) {
        guard let from = rightHeld else { return }
        rightHeld = nil
        if from.moves { letGo(); lookUnder() } else { actions.menu(card(at: from.at)?.data.id) }
    }

    /// The wheel of a mouse makes everything bigger or smaller, right where the pointer is. Two fingers on a trackpad
    /// move around as everywhere else, and pinching zooms.
    override func scrollWheel(with event: NSEvent) {
        let isWheel = event.phase.isEmpty && event.momentumPhase.isEmpty, keys = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let zooms = keys == .command || (isWheel && habits.wheelZooms && keys.isEmpty)
        let fine = event.hasPreciseScrollingDeltas
        if zooms {
            // Turning it away from you is always closer, whichever way your Mac scrolls.
            let turn = event.isDirectionInvertedFromDevice ? -event.scrollingDeltaY : event.scrollingDeltaY
            guard turn != 0 else { return }
            let step = fine ? min(max(turn * 0.006, -0.35), 0.35) : min(max(turn, -3), 3) * 0.13
            zoom(to: (flight == nil ? goal : zoom) * CGFloat(exp(Double(step))), at: pointer)
            return
        }
        let k: CGFloat = fine ? 1 : 36
        var x = -event.scrollingDeltaX * k, y = -event.scrollingDeltaY * k
        if isWheel, keys == .shift, x == 0 { swap(&x, &y) }
        scroll(x, y)
    }
    override func magnify(with event: NSEvent) { zoom(to: zoom * (1 + event.magnification), at: pointer, now: true) }
}

/// An outline that flows from window to window, with the name below it.
private struct ShieldLabel: View {
    @ObservedObject var model: ShellModel
    @ObservedObject var state: ShieldState
    @StateObject private var last = Local((rect: CGRect.zero, text: "100%"))
    private var look: Look { model.look }

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .topLeading) {
                Color.clear
                outline(g.size)
                percent.frame(width: g.size.width).offset(y: g.size.height - 84)
                if state.asks { ask.frame(width: g.size.width).offset(y: 26) }
            }
        }
        .foregroundStyle(look.text)
        .environment(\.layoutDirection, .leftToRight)
        .allowsHitTesting(false)
        .onChange(of: state.rect) { _, new in if let new { last.value.rect = new } }
        .onChange(of: state.note) { _, new in if let new { last.value.text = new } }
    }

    private func outline(_ size: CGSize) -> some View {
        let r = state.rect ?? last.value.rect, on = state.rect != nil
        let y = min(r.height > 170 ? r.maxY - 48 : r.maxY + 9, size.height - 46)
        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(look.sweep, lineWidth: 3)
                .frame(width: r.width + 8, height: r.height + 8).offset(x: r.minX - 4, y: r.minY - 4)
            HStack(spacing: 8) {
                Image(nsImage: model.icon(path: nil, pid: state.pid)).resizable().frame(width: 20, height: 20)
                Text(state.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                Text(L("Click to open")).font(.system(size: 11)).foregroundStyle(look.dim)
            }
            .padding(.horizontal, 14).frame(height: 34).frame(maxWidth: 420).fixedSize(horizontal: true, vertical: false)
            .panel(look, radius: 17)
            .frame(width: 440).offset(x: r.midX - 220, y: y)
        }
        .opacity(on ? 1 : 0)
        .animation(model.animates ? FrameMotion.move : nil, value: state.rect)
    }

    private var percent: some View {
        Text(verbatim: state.note ?? last.value.text).font(.system(size: 14, weight: .semibold)).monospacedDigit()
            .padding(.horizontal, 16).frame(height: 36).panel(look, radius: 18)
            .opacity(state.note == nil ? 0 : 1).animation(model.animates ? .easeOut(duration: 0.2) : nil, value: state.note == nil)
    }

    private var ask: some View {
        HStack(spacing: 10) {
            Image(systemName: "rectangle.on.rectangle").font(.system(size: 15, weight: .semibold)).foregroundStyle(look.accent)
            Text(L("Click here to see your windows instead of their icons")).font(.system(size: 13, weight: .semibold))
        }
        .frame(width: ShieldView.askSize.width, height: ShieldView.askSize.height).panel(look, radius: 23)
    }
}
