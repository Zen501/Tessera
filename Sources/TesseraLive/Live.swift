import AppKit
import CoreGraphics
import Foundation
import QuartzCore
import TesseraCore

/// On the infinite desktop everything else is a picture, but the terminal and the browser belong to Tessera, so they can come along for
/// real. Tessera only says where, and each window goes there by itself. Nobody has to ask and wait.
@MainActor
public final class LiveMode {
    private struct State {
        var level: NSWindow.Level, name: String, pid: Int32
        var isScaled = false, movedAt = 0.0
        /// Where we put it, to tell our own moves from yours.
        var ours = CGRect.zero
        /// How it's drawn now.
        var at = CGPoint.zero, zoom: CGFloat = 1
    }
    private var fresh: [Int: Refresher] = [:]
    private var states: [Int: State] = [:]
    private var link: LiveLink?, watch: Timer?
    private let find: (Int) -> LiveWindow?

    public init(_ end: LiveLink.End, _ find: @escaping (Int) -> LiveWindow?) {
        self.find = find
        link = LiveLink(end) { [weak self] all in MainActor.assumeIsolated { all.forEach { self?.heard($0) } } }
    }

    private var height: CGFloat { NSScreen.screens.first?.frame.height ?? 0 }
    /// Between the places Tessera uses, from the top left, and AppKit's.
    private func flip(_ r: CGRect) -> CGRect { CGRect(x: r.minX, y: height - r.maxY, width: r.width, height: r.height) }

    private func heard(_ m: LiveMessage) {
        switch m {
        case .place(let id, let pid, let p, let size, let zoom, let visible): place(Int(id), pid, p, size, zoom, visible)
        case .free(let id, let home): free(Int(id), home)
        case .ready, .moved: break
        }
    }

    private func place(_ id: Int, _ pid: Int32, _ p: CGPoint, _ size: CGSize, _ zoom: CGFloat, _ visible: Bool) {
        guard let w = find(id) else { return }
        if states[id] == nil {
            states[id] = State(level: w.level, name: w.frameAutosaveName, pid: pid)
            w.isLive = true
            // Places on the infinite desktop aren't worth remembering for the next start.
            _ = w.setFrameAutosaveName("")
            // Over the pictures, under Tessera's bars and menus.
            w.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue - 1)
            w.onMoved = { [weak self] in self?.moved(id) }
            if watch == nil { watch = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.check() } } }
            link?.send(.ready(id: UInt32(id), scales: Scale.works == true), to: .shell)
        }
        guard var s = states[id] else { return }
        s.pid = pid
        s.at = p
        s.zoom = zoom
        defer { states[id] = s; keepFresh(id, w, visible) }
        // You have it in your hand; what comes in now was sent before that.
        if NSEvent.pressedMouseButtons != 0, ProcessInfo.processInfo.systemUptime - s.movedAt < 0.3 { return }
        let isReal = abs(zoom - 1) < 0.001
        guard visible, isReal || Scale.works != false else { w.alphaValue = 0; w.ignoresMouseEvents = true; return }
        let there = flip(CGRect(origin: p, size: size)), now = w.frame
        if isReal {
            s.ours = there
            states[id] = s
            if abs(now.width - size.width) > 0.5 || abs(now.height - size.height) > 0.5 { w.setFrame(there, display: true) } else if now.origin != there.origin { w.setFrameOrigin(there.origin) }
            if s.isScaled { s.isScaled = false; Scale.reset(w, at: p) }
        } else {
            if abs(now.width - size.width) > 0.5 || abs(now.height - size.height) > 0.5 {
                s.ours = CGRect(x: now.minX, y: now.maxY - size.height, width: size.width, height: size.height)
                states[id] = s
                w.setFrame(s.ours, display: true)
            }
            let before = Scale.works
            s.isScaled = Scale.set(w, at: p, zoom: zoom)
            if before == nil { link?.send(.ready(id: UInt32(id), scales: s.isScaled), to: .shell) }
        }
        // Small, it's something to pick up and move, and Tessera does that. At its real size you use it.
        if w.ignoresMouseEvents == isReal { w.ignoresMouseEvents = !isReal }
        let a: CGFloat = isReal || s.isScaled ? 1 : 0
        if w.alphaValue != a { w.alphaValue = a }
    }

    /// What's behind a see-through window is drawn by macOS, and it may keep an old picture of it instead of looking again. Behind
    /// the infinite desktop's windows is a wallpaper that moves, so that would be seen. A change nobody can see makes it look again.
    private func keepFresh(_ id: Int, _ w: LiveWindow, _ visible: Bool) {
        guard visible, w.seesThrough else { fresh.removeValue(forKey: id)?.stop(); return }
        guard fresh[id] == nil, let v = w.contentView else { return }
        fresh[id] = Refresher(v) { [weak self, weak w] turn in
            guard let self, let w, let s = self.states[id], s.isScaled else { return }
            Scale.touch(w, at: s.at, zoom: s.zoom, turn)
        }
    }

    private func moved(_ id: Int) {
        guard var s = states[id], !s.isScaled, let w = find(id), w.alphaValue > 0 else { return }
        let f = w.frame, o = s.ours
        guard abs(f.minX - o.minX) > 1 || abs(f.minY - o.minY) > 1 || abs(f.width - o.width) > 1 || abs(f.height - o.height) > 1 else { return }
        s.movedAt = ProcessInfo.processInfo.systemUptime
        s.ours = f
        states[id] = s
        link?.send(.moved(id: UInt32(id), to: flip(f)), to: .shell)
    }

    private func free(_ id: Int, _ home: CGRect?) {
        fresh.removeValue(forKey: id)?.stop()
        guard let s = states.removeValue(forKey: id) else { return }
        if states.isEmpty { watch?.invalidate(); watch = nil }
        guard let w = find(id) else { return }
        w.onMoved = {}
        if let home { w.setFrame(flip(home), display: true) }
        if s.isScaled { let f = flip(w.frame); Scale.reset(w, at: f.origin) }
        w.alphaValue = 1
        w.ignoresMouseEvents = false
        w.level = s.level
        w.isLive = false
        _ = w.setFrameAutosaveName(s.name)
    }

    /// Tessera may be gone without a word.
    private func check() { for (id, s) in states where kill(s.pid, 0) != 0 || find(id) == nil { free(id, nil) } }
}

/// A window that on the infinite desktop may also be partly outside the screen.
public final class LiveWindow: NSWindow {
    var isLive = false
    /// Whether anything behind it can be seen.
    public var seesThrough = true
    public internal(set) var onMoved: () -> Void = {}
    public override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { isLive ? frameRect : super.constrainFrameRect(frameRect, to: screen) }
}

/// Draws a whole window smaller or bigger without the window knowing. macOS does the same for its own effects, but has
/// no public name for it. If it ever stops working, Tessera shows a picture instead while the zoom isn't 100%.
@MainActor
private enum Scale {
    private typealias Connection = @convention(c) () -> Int32
    private typealias SetTransform = @convention(c) (Int32, UInt32, CGAffineTransform) -> Int32
    private typealias GetTransform = @convention(c) (Int32, UInt32, UnsafeMutablePointer<CGAffineTransform>) -> Int32
    private static func symbol<T>(_ name: String, as type: T.Type) -> T? {
        guard let p = dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) else { return nil }
        return unsafeBitCast(p, to: type)
    }
    private static let connection = symbol("CGSMainConnectionID", as: Connection.self), setter = symbol("CGSSetWindowTransform", as: SetTransform.self), getter = symbol("CGSGetWindowTransform", as: GetTransform.self)
    /// nil until it was tried.
    private(set) static var works: Bool?

    /// It goes from the display to the window, so everything in it is the other way round.
    private static func apply(_ w: NSWindow, _ t: CGAffineTransform) -> Bool {
        guard let connection, let setter, w.windowNumber > 0 else { return false }
        return setter(connection(), UInt32(w.windowNumber), t) == 0
    }

    static func set(_ w: NSWindow, at p: CGPoint, zoom: CGFloat) -> Bool {
        let t = CGAffineTransform(a: 1 / zoom, b: 0, c: 0, d: 1 / zoom, tx: -p.x / zoom, ty: -p.y / zoom)
        guard works != false, apply(w, t) else { works = false; return false }
        if works == nil {
            var now = CGAffineTransform.identity
            // Only believed when macOS says the same.
            works = getter.map { get in connection.map { get($0(), UInt32(w.windowNumber), &now) == 0 } } == true && abs(now.a - t.a) < 0.001 && abs(now.tx - t.tx) < 1
            if works == false { reset(w, at: p) }
        }
        return works == true
    }

    /// The same place again, a ten thousandth of a point aside.
    static func touch(_ w: NSWindow, at p: CGPoint, zoom: CGFloat, _ turn: Bool) {
        _ = apply(w, CGAffineTransform(a: 1 / zoom, b: 0, c: 0, d: 1 / zoom, tx: -p.x / zoom + (turn ? 0.0001 : 0), ty: -p.y / zoom))
    }

    static func reset(_ w: NSWindow, at p: CGPoint) { _ = apply(w, CGAffineTransform(a: 1, b: 0, c: 0, d: 1, tx: -p.x, ty: -p.y)) }
}

/// Changes a whole window a little on every frame, far too little to be seen.
@MainActor
public final class Refresher: NSObject {
    private let layer = CALayer(), then: (Bool) -> Void
    private var link: CADisplayLink?, turn = false

    public init(_ v: NSView, _ then: @escaping (Bool) -> Void) {
        self.then = then
        super.init()
        v.wantsLayer = true
        layer.frame = v.bounds
        layer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        layer.zPosition = -1
        layer.actions = ["backgroundColor": NSNull(), "bounds": NSNull(), "position": NSNull()]
        v.layer?.insertSublayer(layer, at: 0)
        let l = v.displayLink(target: self, selector: #selector(tick(_:)))
        // As often as videos change. More would only cost battery.
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        l.add(to: .main, forMode: .common)
        link = l
    }
    public func stop() {
        link?.invalidate()
        link = nil
        layer.removeFromSuperlayer()
    }
    @objc private func tick(_ l: CADisplayLink) {
        turn.toggle()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.backgroundColor = CGColor(red: 0, green: 0, blue: 0, alpha: turn ? 0.004 : 0.008)
        CATransaction.commit()
        then(turn)
    }
}
