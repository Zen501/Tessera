import AppKit
import CoreGraphics
import TesseraCore

enum PointerEvent: Sendable {
    case began(MouseAction, CGPoint)
    case moved(CGPoint)
    case ended(CGPoint)
    /// A normal click or drag finished, so a window may have been moved by its title bar.
    case released(CGPoint)
    case hover(CGPoint)
    /// The left button is down and moving, outside a Tessera drag.
    case dragging(CGPoint)
    /// On the infinite desktop: the view should move this far.
    case pan(CGFloat, CGFloat)
}

/// Sees keys and mouse before any app does. It runs on its own thread: if the main thread were ever
/// slow, typing in other apps must not slow down with it.
final class InputTap: @unchecked Sendable {
    struct Key: Hashable { var code: UInt16; var modifiers: Modifiers }
    struct Table {
        var keys: [Key: (action: Action, repeats: Bool)] = [:]
        var mouse: [MouseBind] = []
        var scroll: [ScrollBind] = []
        /// The Command keys that do something when tapped alone, and what.
        var tapKeys: Set<UInt16> = []
        var tapAction = Action.startMenu
        var hover = false
        var infinite = false
        init() {}
        init(_ c: Config, startKeys: Set<UInt16>?) {
            for b in c.binds { keys[Key(code: b.keyCode, modifiers: b.modifiers)] = (b.action, b.repeats) }
            mouse = c.mouseBinds; scroll = c.scrollBinds
            // NewDock has its own choice of key; the config's only counts when the taskbar is off.
            tapKeys = startKeys ?? (c.bool("input:tap_command") ? [55, 54] : [])
            hover = c.bool("input:follow_mouse")
            infinite = c.bool("desktop:infinite")
        }
    }

    private let lock = NSLock()
    private var table = Table()
    private var paused = false
    /// Something fills the screen: no taps, mouse or scroll shortcuts. In a game most keys are left alone too.
    private var covered = false, inGame = false
    private let onAction: @MainActor (Action) -> Void
    private let onPointer: @MainActor (PointerEvent) -> Void

    // Only touched on the tap's thread.
    private var port: CFMachPort?
    private var heldKeys: Set<UInt16> = []
    private var dragButton: Int?
    private var commandDownAt: TimeInterval?
    private var lastScroll: TimeInterval = 0
    private var lastSwitch: TimeInterval = 0
    private var scrollTotal: Double = 0
    private var lastHover: TimeInterval = 0

    // Guarded by `lock`: the newest drag position not yet handled on the main thread.
    private var pendingMove: CGPoint?
    private var pendingPan: CGPoint?

    init(onAction: @escaping @MainActor (Action) -> Void, onPointer: @escaping @MainActor (PointerEvent) -> Void) {
        self.onAction = onAction
        self.onPointer = onPointer
    }

    func update(_ t: Table) { lock.withLock { table = t } }
    func setPaused(_ p: Bool) { lock.withLock { paused = p } }
    func setCovered(_ c: Bool, game: Bool) { lock.withLock { covered = c; inGame = game } }

    /// Returns false if macOS refused, which means Accessibility permission is missing.
    func start() -> Bool {
        let types: [CGEventType] = [.keyDown, .keyUp, .flagsChanged, .leftMouseDown, .leftMouseUp, .leftMouseDragged,
                                    .rightMouseDown, .rightMouseUp, .rightMouseDragged, .mouseMoved, .scrollWheel]
        let mask = types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << CGEventMask($1.rawValue)) }
        let callback: CGEventTapCallBack = { _, type, event, context in
            guard let context else { return Unmanaged.passUnretained(event) }
            let tap = Unmanaged<InputTap>.fromOpaque(context).takeUnretainedValue()
            return tap.handle(type, event) ? nil : Unmanaged.passUnretained(event)
        }
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                           eventsOfInterest: mask, callback: callback,
                                           userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        self.port = port
        let box = UncheckedBox(port)
        let thread = Thread {
            let source = CFMachPortCreateRunLoopSource(nil, box.value, 0)
            CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
            CGEvent.tapEnable(tap: box.value, enable: true)
            CFRunLoopRun()
        }
        thread.name = "Tessera input"
        thread.qualityOfService = .userInteractive
        thread.start()
        return true
    }

    private func send(_ a: Action) { let f = onAction; DispatchQueue.main.async { MainActor.assumeIsolated { f(a) } } }
    private func send(_ p: PointerEvent) { let f = onPointer; DispatchQueue.main.async { MainActor.assumeIsolated { f(p) } } }

    /// Adds up until the main thread has time, so a fast swipe can't queue up.
    private func pan(_ e: CGEvent, sideways: Bool) {
        let fine = e.getIntegerValueField(.scrollWheelEventIsContinuous) != 0
        var x = fine ? e.getDoubleValueField(.scrollWheelEventPointDeltaAxis2) : e.getDoubleValueField(.scrollWheelEventDeltaAxis2) * 60
        var y = fine ? e.getDoubleValueField(.scrollWheelEventPointDeltaAxis1) : e.getDoubleValueField(.scrollWheelEventDeltaAxis1) * 60
        if sideways, !fine, x == 0 { swap(&x, &y) }
        let first = lock.withLock { () -> Bool in
            defer { pendingPan = CGPoint(x: (pendingPan?.x ?? 0) - x, y: (pendingPan?.y ?? 0) - y) }
            return pendingPan == nil
        }
        guard first else { return }
        let f = onPointer
        DispatchQueue.main.async { [self] in
            let sum = lock.withLock { () -> CGPoint? in defer { pendingPan = nil }; return pendingPan }
            if let sum { MainActor.assumeIsolated { f(.pan(sum.x, sum.y)) } }
        }
    }

    private static func modifiers(_ f: CGEventFlags) -> Modifiers {
        var m: Modifiers = []
        if f.contains(.maskShift) { m.insert(.shift) }
        if f.contains(.maskControl) { m.insert(.control) }
        if f.contains(.maskAlternate) { m.insert(.option) }
        if f.contains(.maskCommand) { m.insert(.command) }
        return m
    }

    /// Returns true to swallow the event.
    private func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let port { CGEvent.tapEnable(tap: port, enable: true) }
            return false
        }
        let (table, paused, covered, inGame) = lock.withLock { (self.table, self.paused, self.covered, self.inGame) }
        let mods = Self.modifiers(event.flags)
        let now = ProcessInfo.processInfo.systemUptime

        switch type {
        case .keyDown:
            commandDownAt = nil
            let code = UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode))
            guard !paused, let bind = table.keys[Key(code: code, modifiers: mods)], !inGame || bind.action.worksInGames else { return false }
            let repeated = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
            heldKeys.insert(code)
            if !repeated || bind.repeats { send(bind.action) }
            return true
        case .keyUp:
            return heldKeys.remove(UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode))) != nil
        case .flagsChanged:
            let code = UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode))
            if mods == .command, commandDownAt == nil, !covered, table.tapKeys.contains(code) { commandDownAt = now }
            else {
                if mods.isEmpty, let t = commandDownAt, now - t < 0.35, !paused { send(table.tapAction) }
                commandDownAt = nil
            }
            return false
        case .leftMouseDown, .rightMouseDown:
            commandDownAt = nil
            let button = type == .leftMouseDown ? 0 : 1
            guard !paused, !covered, dragButton == nil, let bind = table.mouse.first(where: { $0.modifiers == mods && $0.button == button }) else { return false }
            dragButton = button
            send(.began(bind.action, event.location))
            return true
        case .leftMouseDragged, .rightMouseDragged:
            guard dragButton != nil else {
                if type == .leftMouseDragged, !paused, now - lastHover > 0.04 { lastHover = now; send(.dragging(event.location)) }
                return false
            }
            let p = event.location
            let first = lock.withLock { () -> Bool in defer { pendingMove = p }; return pendingMove == nil }
            if first {
                let f = onPointer
                DispatchQueue.main.async { [self] in
                    let latest = lock.withLock { () -> CGPoint? in defer { pendingMove = nil }; return pendingMove }
                    if let latest { MainActor.assumeIsolated { f(.moved(latest)) } }
                }
            }
            // The pointer itself still moves when a drag is swallowed.
            return true
        case .leftMouseUp, .rightMouseUp:
            if dragButton == (type == .leftMouseUp ? 0 : 1) {
                dragButton = nil
                send(.ended(event.location))
                return true
            }
            if type == .leftMouseUp { send(.released(event.location)) }
            return false
        case .mouseMoved:
            if table.hover, !paused, !covered, now - lastHover > 0.05 { lastHover = now; send(.hover(event.location)) }
            return false
        case .scrollWheel:
            commandDownAt = nil
            if table.infinite, !paused, !covered, !mods.isEmpty, table.scroll.contains(where: { $0.modifiers == mods || $0.modifiers.union(.shift) == mods }) {
                pan(event, sideways: mods.contains(.shift))
                return true
            }
            guard !paused, !covered, !mods.isEmpty, table.scroll.contains(where: { $0.modifiers == mods }) else { return false }
            if now - lastScroll > 0.4 { scrollTotal = 0 }
            let continuous = event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0
            scrollTotal += continuous ? event.getDoubleValueField(.scrollWheelEventPointDeltaAxis1) / 40
                                      : event.getDoubleValueField(.scrollWheelEventDeltaAxis1)
            // One workspace per swipe on a trackpad, one per notch on a wheel.
            if abs(scrollTotal) >= 1, now - lastSwitch > (continuous ? 0.35 : 0.05) {
                lastSwitch = now
                let down = scrollTotal < 0
                scrollTotal = 0
                if let b = table.scroll.first(where: { $0.modifiers == mods && $0.down == down }) { send(b.action) }
            }
            lastScroll = now
            return true
        default:
            return false
        }
    }
}
