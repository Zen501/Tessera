import AppKit
import ApplicationServices
import CoreGraphics
import TesseraCore

/// Connects the model in TesseraCore to the real windows: scans them, feeds the model, applies its answer.
@MainActor
final class WindowManager {
    let world = World()
    private let mover = Mover()
    private let border = BorderOverlay()

    private var proxies: [pid_t: AppProxy] = [:]
    private var handles: [WindowID: (proxy: AppProxy, element: AXUIElement)] = [:]
    private var lastSnapshots: [pid_t: AppProxy.Snapshot] = [:]

    /// Where we asked each visible window to be, and where it ended up.
    private var targets: [WindowID: CGRect] = [:]
    private var settled: [WindowID: CGRect] = [:]
    private var parkedOffscreen: Set<WindowID> = []
    private var corrections: [WindowID: Int] = [:]
    /// Frames from before Tessera touched anything, put back on exit.
    private var originals: [WindowID: CGRect] = [:]

    private var homeSpaces: [UInt32: UInt64] = [:]
    private(set) var isAway = false
    private(set) var isPaused = false
    private var started = false

    private var scanRunning = false, scanWanted = false
    private var lastSystemFocus: WindowID?
    private var bordered: WindowID?
    private var ignoreFocusUntil: TimeInterval = 0
    private var releasedAt: CGPoint?

    private struct Drag { var id: WindowID; var action: MouseAction; var last: CGPoint; var frame: CGRect; var horizontal: Direction; var vertical: Direction }
    private var drag: Drag?

    private let preview = SnapPreview()
    private var edgeResizing = true
    private var protects = true
    private var nativeFullScreen = true
    /// Displays where some app fills everything, a full-screen Space of its own included, and which app.
    private(set) var covering: [UInt32: pid_t] = [:]
    /// Workspaces slide along the bar: up and down with a side bar, left and right otherwise.
    private var slidesDown = true
    /// Tiles whose app insisted on a size that doesn't fit, already nudged back on screen.
    private var squeezed: [WindowID: CGRect] = [:]
    private var leftFullScreen: [WindowID: TimeInterval] = [:]
    private var fillWhenBack: Set<WindowID> = []

    /// The infinite desktop moved: to where, and whether it should glide there.
    var onCamera: ((CGPoint, Bool) -> Void)?
    private var camera = CGPoint.zero
    private var panning: CGPoint?
    private var pans = 0
    /// A window came or went, with its place in AppKit's coordinates.
    var onOpened: ((CGRect) -> Void)?, onClosed: ((CGRect) -> Void)?
    private var firstScan = true
    private let coast = DisplayTicker()
    private var speed = CGPoint.zero, lastPan = 0.0
    private var glides = true, edgeScrolls = true

    /// The infinite desktop shows pictures. The real windows stay where they are, and nothing asks them to move.
    private(set) var showsBoard = false
    /// The model behind the pictures changed.
    var onBoard: (() -> Void)?
    /// How far away the board is seen from.
    var boardZoom: () -> CGFloat = { 1 }
    private var calmUntil: TimeInterval = 0
    /// These windows go where the board says by themselves.
    var liveIDs: () -> Set<WindowID> = { [] }
    /// Pulled to another size: by which edges, and until when the old size may still come in.
    private var shaped: [WindowID: (edges: BoardEdges, until: TimeInterval)] = [:]
    /// A window took its new size.
    var onShaped: () -> Void = {}

    /// Anything the bar, taskbar or widgets show may have changed.
    var onChange: (() -> Void)?

    // MARK: Lifecycle

    func configure(_ c: Config, theme: Theme) {
        let wasBoard = showsBoard, seen = wasBoard ? [:] : world.placement().visible
        showsBoard = c.bool("desktop:infinite") && c.text("infinite:click") == "enter" && c.bool("desktop:enabled")
        world.configure(World.Settings(c), rules: c.rules)
        if showsBoard, !wasBoard {
            coast.stop()
            // Some windows are a little bigger than their tile. The pictures have to lie exactly on them.
            for id in seen.keys { if let r = settled[id], !mover.isMoving(id) { world.setFloatFrame(id, r) } }
        }
        // Coming back, the pictures do the flying and the windows are there already when they land.
        if wasBoard, !showsBoard { calmUntil = ProcessInfo.processInfo.systemUptime + 0.5 }
        let seconds = Double(c.number("animations:duration")) / 1000
        mover.style = c.bool("animations:enabled") && seconds > 0 ? SpringStyle(named: c.text("animations:style"), duration: seconds) : nil
        preview.style(color: theme.accentA, radius: c.number("decoration:rounding"))
        edgeResizing = c.bool("general:resize_on_border")
        border.style(c, theme: theme)
        protects = c.bool("desktop:protect_bars")
        nativeFullScreen = c.bool("desktop:native_fullscreen")
        glides = c.bool("infinite:glide") && c.bool("animations:enabled")
        edgeScrolls = c.bool("infinite:edge_scroll")
        slidesDown = c.text("bar:style") == "frame" && c.text("bar:position") != "top"
        if started { targets = [:]; apply() }
    }

    func start(monitors: [Monitor]) {
        coast.onTick = { [weak self] in self?.drift($0) }
        mover.onFrame = { [weak self] id, rect in
            self?.border.expect(id, rect)
        }
        mover.onSettled = { [weak self] id, rect in
            guard let self else { return }
            if self.showsBoard { self.tookSize(id, rect); return }
            guard self.targets[id] != nil else { return }
            self.settled[id] = self.keepOffBars(id, rect)
            self.border.expect(id, rect)
        }
        AppProxy.onEvent = { [weak self] in self?.scan() }
        AppProxy.onMotion = { [weak self] in self?.border.poke() }

        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
                     NSWorkspace.didActivateApplicationNotification, NSWorkspace.didHideApplicationNotification,
                     NSWorkspace.didUnhideApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification] {
            onNotification(center, name) { [weak self] in self?.scan() }
        }
        world.setMonitors(monitors)
        adoptSpaces()
        started = true
        scan()
        // Catches whatever apps forget to announce.
        every(1.5) { [weak self] in self?.scan() }
    }

    func setMonitors(_ monitors: [Monitor]) {
        guard started, monitors != world.monitors.map({ Monitor(id: $0.id, frame: $0.frame, usable: $0.usable, cover: $0.cover) }) else { return }
        world.setMonitors(monitors)
        for m in monitors where homeSpaces[m.id] == nil { homeSpaces[m.id] = Private.space(of: m.id) }
        homeSpaces = homeSpaces.filter { id, _ in monitors.contains { $0.id == id } }
        targets = [:]
        parkedOffscreen = []
        apply()
    }

    func setPaused(_ p: Bool) {
        isPaused = p
        if p { border.hide(); bordered = nil } else { targets = [:]; scan() }
        onChange?()
    }

    private func adoptSpaces() {
        homeSpaces = [:]
        for m in world.monitors { homeSpaces[m.id] = Private.space(of: m.id) }
    }

    /// Starts managing the Space the user is on now instead of the one Tessera started on.
    func useCurrentSpace() {
        restoreWindows(wait: false)
        adoptSpaces()
        isAway = false
        targets = [:]; parkedOffscreen = []; settled = [:]
        scan()
    }

    /// Puts every window back where it was before Tessera started. Nothing may stay hidden in a corner.
    @discardableResult
    func restoreWindows(wait: Bool) -> DispatchGroup {
        let group = DispatchGroup()
        for (id, h) in handles {
            guard let original = originals[id] else { continue }
            let area = world.monitor(containing: original.center)?.usable ?? world.monitors.first?.usable ?? original
            var frame = original
            // After a crash the "original" spot can be the hiding corner itself.
            if area.intersection(original).width < 80 || area.intersection(original).height < 80 {
                frame.size = CGSize(width: min(original.width, area.width), height: min(original.height, area.height))
                frame = frame.clamped(into: area)
            }
            mover.forget(id)
            let element = UncheckedBox(h.element), proxy = h.proxy, target = frame
            group.enter()
            proxy.queue.async { _ = proxy.place(element.value, at: target, step: .settle); group.leave() }
        }
        if wait { _ = group.wait(timeout: .now() + 3) }
        return group
    }

    /// The same without waiting here: `then` runs once the windows are back, or after three seconds.
    func stop(then: @escaping @Sendable () -> Void) {
        started = false
        border.hide()
        preview.show(nil)
        let back = restoreWindows(wait: false)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            _ = back.wait(timeout: .now() + 3)
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated { self?.proxies.values.forEach { $0.stop() } }
                then()
            }
        }
    }

    func stop() {
        started = false
        border.hide()
        preview.show(nil)
        restoreWindows(wait: true)
        proxies.values.forEach { $0.stop() }
    }

    // MARK: Scanning

    /// Lists windows front to back. `all` includes ones that aren't on screen.
    /// On the infinite desktop the windows of Tessera's own terminal lie higher than normal ones, so they're let in by `own`.
    private nonisolated static func windowList(all: Bool, own: Set<pid_t> = []) -> [(id: WindowID, frame: CGRect)] {
        let options: CGWindowListOption = all ? [.optionAll, .excludeDesktopElements] : [.optionOnScreenOnly, .excludeDesktopElements]
        let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] ?? []
        return list.compactMap { w in
            guard (w["kCGWindowLayer"] as? NSNumber)?.intValue == 0 || (w["kCGWindowOwnerPID"] as? NSNumber).map({ own.contains($0.int32Value) }) == true, let n = w["kCGWindowNumber"] as? NSNumber,
                  let b = w["kCGWindowBounds"] as? NSDictionary, let r = CGRect(dictionaryRepresentation: b as CFDictionary) else { return nil }
            return (n.uint32Value, r)
        }
    }

    /// Looks at the front window of each display.
    private func findCovering() -> [UInt32: pid_t] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        var out: [UInt32: pid_t] = [:], done: Set<UInt32> = []
        for w in list {
            guard (w["kCGWindowLayer"] as? NSNumber)?.intValue == 0, let pid = (w["kCGWindowOwnerPID"] as? NSNumber)?.int32Value, pid != getpid(),
                  ((w["kCGWindowAlpha"] as? NSNumber)?.doubleValue ?? 1) > 0.05,
                  let b = w["kCGWindowBounds"] as? NSDictionary, let r = CGRect(dictionaryRepresentation: b as CFDictionary) else { continue }
            for m in world.monitors where !done.contains(m.id) {
                let part = r.intersection(m.frame)
                // Small things and the pixel of a hidden window don't count as being in front.
                guard !part.isNull, part.width > 200, part.height > 150 else { continue }
                done.insert(m.id)
                if m.isCovered(by: r) { out[m.id] = pid }
            }
        }
        return out
    }

    private var ownPids: Set<pid_t> { Set(proxies.values.filter { AppController.ownIDs.contains($0.bundleID) }.map(\.pid)) }

    private func updateCovering() {
        let now = findCovering()
        if now != covering { covering = now; onChange?() }
    }

    func scan() {
        guard started, !isPaused else { return }
        if scanRunning { scanWanted = true; return }
        scanRunning = true

        let running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && !$0.isTerminated && $0.processIdentifier > 0 && $0.processIdentifier != getpid() }
        let pids = Set(running.map(\.processIdentifier))
        for (pid, p) in proxies where !pids.contains(pid) { p.stop(); proxies[pid] = nil; lastSnapshots[pid] = nil }
        for app in running where proxies[app.processIdentifier] == nil { proxies[app.processIdentifier] = AppProxy(app) }
        let hiddenApps = Set(running.filter(\.isHidden).map(\.processIdentifier))

        let collector = Collector(), group = DispatchGroup()
        let onScreen = Dictionary(Self.windowList(all: false, own: ownPids).map { ($0.id, $0.frame) }, uniquingKeysWith: { a, _ in a })
        for proxy in proxies.values where !hiddenApps.contains(proxy.pid) {
            group.enter()
            proxy.queue.async { collector.add(proxy.pid, proxy.snapshot(onScreen: onScreen)); group.leave() }
        }
        let expected = Set(proxies.keys).subtracting(hiddenApps)
        // A stuck app shouldn't hold up the rest, so this waits off the main thread and not for long.
        DispatchQueue.global(qos: .userInteractive).async {
            _ = group.wait(timeout: .now() + 0.8)
            let results = collector.finish()
            DispatchQueue.main.async { MainActor.assumeIsolated { self.finishScan(results, expected: expected) } }
        }
    }

    private final class Collector: @unchecked Sendable {
        private let lock = NSLock()
        private var results: [pid_t: AppProxy.Snapshot] = [:]
        func add(_ pid: pid_t, _ s: AppProxy.Snapshot?) { lock.withLock { if let s { results[pid] = s } } }
        func finish() -> [pid_t: AppProxy.Snapshot] { lock.withLock { results } }
    }

    private func finishScan(_ results: [pid_t: AppProxy.Snapshot], expected: Set<pid_t>) {
        scanRunning = false
        defer { if scanWanted { scanWanted = false; scan() } }
        guard started, !isPaused else { return }

        if !nativeFullScreen { replaceFullScreen(results) }
        updateCovering()
        let away = homeSpaces.contains { id, space in Private.space(of: id).map { $0 != space } ?? false }
        if away != isAway {
            isAway = away
            if away { border.hide(); bordered = nil }
            onChange?()
        }
        // On another Space everything we manage looks closed. Touch nothing until the user is back.
        guard !away else { return }

        var seen: [SeenWindow] = []
        for pid in expected.sorted() {
            if let fresh = results[pid] { lastSnapshots[pid] = fresh }
            seen += lastSnapshots[pid]?.windows ?? []
        }
        for w in seen {
            if let p = proxies[w.info.pid] { handles[w.info.id] = (p, w.element) }
            if originals[w.info.id] == nil { originals[w.info.id] = w.info.frame }
        }

        let existing = Set(Self.windowList(all: true, own: ownPids).map(\.id))
        let before = Set(world.windows.keys), places = world.placement().visible
        world.sync(present: seen.map(\.info)) { existing.contains($0) ? .parked : .closed }
        let now = Set(world.windows.keys)
        for id in before.subtracting(now) {
            if !existing.contains(id), let place = places[id] { onClosed?(flipped(place)) }
            drop(id, gone: !existing.contains(id))
        }
        if !firstScan {
            let there = world.placement().visible
            for id in now.subtracting(before) { if let place = there[id] { onOpened?(flipped(place)) } }
        }
        firstScan = false
        // When a window closes, macOS activates some other app, maybe one on a hidden workspace. Don't follow it.
        if !before.subtracting(now).isEmpty { ignoreFocusUntil = ProcessInfo.processInfo.systemUptime + 0.4 }

        for id in fillWhenBack where world.windows[id] != nil {
            fillWhenBack.remove(id)
            world.didFocus(id)
            if world.workspaces[world.windows[id]!.workspace]?.fullscreen?.id != id { world.toggleFullscreen(id, keepBar: true) }
        }
        noticeOutsideChanges(seen)
        noticeSystemFocus()
        if !before.subtracting(now).isEmpty, let f = world.focused, f != lastSystemFocus { focus(f) }
        apply()
    }

    /// The green button would give the app a Space of its own, without the bar and the dock. Bring it back
    /// and fill the area between them instead.
    private func replaceFullScreen(_ results: [pid_t: AppProxy.Snapshot]) {
        let now = ProcessInfo.processInfo.systemUptime
        for (pid, snapshot) in results {
            for w in snapshot.fullScreen where now - (leftFullScreen[w.info.id] ?? 0) > 4 {
                guard let proxy = proxies[pid] else { continue }
                leftFullScreen[w.info.id] = now
                fillWhenBack.insert(w.info.id)
                let element = UncheckedBox(w.element)
                proxy.queue.async { AX.set(element.value, "AXFullScreen", kCFBooleanFalse) }
            }
        }
    }

    /// Some apps refuse to get as small as their tile. If that pushes one under the dock or off screen, move it
    /// back inside; overlapping a neighbour is the lesser evil.
    private func keepOffBars(_ id: WindowID, _ actual: CGRect) -> CGRect {
        guard protects, !world.settings.infinite, drag == nil, let target = targets[id], squeezed[id] != target, let h = handles[id],
              let m = world.monitor(containing: target.center) else { return actual }
        let inside = actual.clamped(into: m.usable)
        guard abs(inside.minX - actual.minX) > 2 || abs(inside.minY - actual.minY) > 2 else { return actual }
        squeezed[id] = target
        mover.move(id, h.proxy, h.element, from: actual, to: inside, animated: true)
        return inside
    }

    private func drop(_ id: WindowID, gone: Bool) {
        targets[id] = nil; settled[id] = nil; corrections[id] = nil; squeezed[id] = nil
        // A minimised window that was in the hiding corner has to come back on screen when restored.
        parkedOffscreen.remove(id)
        mover.forget(id)
        if gone { handles[id] = nil; originals[id] = nil }
        if bordered == id { bordered = nil; border.hide() }
    }

    /// The user dragged a title bar or edge, or an app moved itself.
    private func noticeOutsideChanges(_ seen: [SeenWindow]) {
        let released = releasedAt
        releasedAt = nil
        if showsBoard {
            let live = liveIDs(), now = ProcessInfo.processInfo.systemUptime
            for w in seen where !live.contains(w.info.id) && now > shaped[w.info.id]?.until ?? 0 && !parkedOffscreen.contains(w.info.id) && !mover.isMoving(w.info.id) {
                let id = w.info.id, actual = w.info.frame
                settled[id] = actual
                guard !world.coversItself(id), let f = world.windows[id]?.floatFrame, abs(f.width - actual.width) > 2 || abs(f.height - actual.height) > 2 else { continue }
                world.setFloatFrame(id, CGRect(origin: f.origin, size: actual.size))
            }
            return
        }
        guard drag == nil, NSEvent.pressedMouseButtons & 1 == 0 else { releasedAt = released; return }
        for w in seen {
            let id = w.info.id, actual = w.info.frame
            if !mover.isMoving(id), !parkedOffscreen.contains(id), world.noticeSize(id, actual) {
                settled[id] = actual
                targets[id] = nil
                continue
            }
            if world.coversItself(id) { settled[id] = actual; continue }
            guard let known = settled[id], !mover.isMoving(id), !parkedOffscreen.contains(id),
                  let window = world.windows[id], !actual.isClose(to: known, tolerance: 4) else { continue }
            settled[id] = actual
            if window.floating { world.setFloatFrame(id, actual); targets[id] = nil; continue }
            if let released {
                if abs(actual.width - known.width) < 5, abs(actual.height - known.height) < 5 {
                    world.drop(id, at: released)
                } else if edgeResizing {
                    let left = actual.minX - known.minX, right = actual.maxX - known.maxX
                    let top = actual.minY - known.minY, bottom = actual.maxY - known.maxY
                    world.dragEdges(of: id, horizontal: abs(left) > abs(right) ? .left : .right, vertical: abs(top) > abs(bottom) ? .up : .down,
                                    dx: abs(left) > abs(right) ? left : right, dy: abs(top) > abs(bottom) ? top : bottom)
                }
                targets[id] = nil
                corrections[id] = nil
            } else if corrections[id, default: 0] < 2 {
                // Put it back, but never get into an endless argument with the app.
                corrections[id, default: 0] += 1
                targets[id] = nil
            }
        }
    }

    private func noticeSystemFocus() {
        guard let front = NSWorkspace.shared.frontmostApplication, let id = lastSnapshots[front.processIdentifier]?.focused else { return }
        guard id != lastSystemFocus else { return }
        lastSystemFocus = id
        guard let w = world.windows[id] else { return }
        let hidden = world.workspaces[w.workspace].map { !world.isVisible($0) } ?? false
        if hidden, ProcessInfo.processInfo.systemUptime < ignoreFocusUntil { lastSystemFocus = nil; return }
        world.didFocus(id)
        // Chosen with ⌘Tab or in a dock: the view goes to it, unless enough of it shows already.
        if world.settings.infinite, NSEvent.pressedMouseButtons == 0, let m = world.monitors.first(where: { $0.id == world.workspaces[w.workspace]?.monitor }) {
            let away = showsBoard ? max(1 / boardZoom(), 1) - 1 : 0
            let f = w.floatFrame, part = f.intersection(m.usable.insetBy(dx: -m.usable.width * away / 2, dy: -m.usable.height * away / 2))
            if part.isNull || part.width * part.height < f.width * f.height * 0.5 { world.bringIntoView(id) }
        }
    }

    // MARK: Applying

    /// macOS won't let a window leave the screen entirely, so hidden ones keep a single pixel in a corner.
    private func corner(for frame: CGRect) -> CGPoint {
        let m = world.monitor(containing: frame.center) ?? world.monitors[0]
        let right = CGRect(x: m.frame.maxX, y: m.frame.maxY - 20, width: 40, height: 10)
        // If another display is to the right, the window would show up there: use the left corner.
        if world.monitors.contains(where: { $0.frame.intersects(right) }) {
            return CGPoint(x: m.frame.minX - frame.width + 1, y: m.frame.maxY - 1)
        }
        return CGPoint(x: m.frame.maxX - 1, y: m.frame.maxY - 1)
    }

    private func apply(animated: Bool = true, raise: Bool = false, live: Bool = false, slide: CGVector? = nil) {
        guard started, !isPaused, !isAway, !world.monitors.isEmpty else { return }
        if showsBoard, world.coveredMonitors.isEmpty {
            if bordered != nil { bordered = nil; border.hide() }
            noteCamera(glides: animated && !live)
            onBoard?()
            onChange?()
            return
        }
        let animated = animated && ProcessInfo.processInfo.systemUptime > calmUntil
        let p = world.placement()

        let onTheirOwn = liveIDs()
        for (id, rect) in p.visible where !onTheirOwn.contains(id) {
            guard let h = handles[id] else { continue }
            let wasHidden = parkedOffscreen.remove(id) != nil
            if targets[id] == rect, !wasHidden { continue }
            if !wasHidden, world.coversItself(id) { targets[id] = rect; continue }
            if let t = targets[id], t != rect { corrections[id] = nil }
            targets[id] = rect
            if drag?.id == id, drag?.action == .move { continue }
            if live { settled[id] = rect; mover.nudge(id, h.proxy, h.element, to: rect); continue }
            // Windows coming back from a hidden workspace slide the last bit into place.
            let from = wasHidden ? slide.map { rect.offsetBy(dx: $0.dx, dy: $0.dy) } : settled[id] ?? world.windows[id]?.info.frame
            mover.move(id, h.proxy, h.element, from: from, to: rect, animated: animated && (!wasHidden || slide != nil))
        }
        for id in p.hidden where !parkedOffscreen.contains(id) {
            guard let h = handles[id] else { continue }
            var frame = settled[id] ?? world.windows[id]?.info.frame ?? CGRect(x: 0, y: 0, width: 800, height: 600)
            frame.origin = corner(for: frame)
            parkedOffscreen.insert(id)
            targets[id] = nil
            mover.move(id, h.proxy, h.element, from: nil, to: frame, animated: false)
            settled[id] = nil
        }
        if raise {
            for id in p.above { if let h = handles[id] { raiseOnly(h) } }
        }
        updateBorder(p)
        noteCamera(glides: animated && !live)
        // While something follows the pointer, names and lists stay the same.
        if !live { onChange?() }
    }

    private func noteCamera(glides: Bool) {
        let now = world.monitors.first.flatMap { world.workspaces[$0.workspace]?.camera } ?? .zero
        if now != camera { camera = now; onCamera?(now, glides) }
    }

    // MARK: The board

    /// Looks somewhere else on the board. Only the view moves.
    func lookOnBoard(_ monitor: UInt32, dx: CGFloat, dy: CGFloat) {
        guard showsBoard else { return }
        world.pan(on: monitor, dx: dx, dy: dy)
        noteCamera(glides: false)
    }
    func carryOnBoard(_ id: WindowID, dx: CGFloat, dy: CGFloat) { if showsBoard { world.carry(id, dx: dx, dy: dy) } }
    /// `f` is where the picture is now, from the top left of its display and before the view moved.
    func shapeOnBoard(_ id: WindowID, _ f: CGRect, _ edges: BoardEdges, isDone: Bool) {
        guard showsBoard, let w = world.windows[id], let ws = world.workspaces[w.workspace], let m = world.monitors.first(where: { $0.id == ws.monitor }) else { return }
        world.shape(id, f.offsetBy(dx: m.frame.minX - ws.camera.x, dy: m.frame.minY - ws.camera.y))
        guard isDone, !liveIDs().contains(id), let h = handles[id] else { return }
        shaped[id] = (edges, ProcessInfo.processInfo.systemUptime + 1.5)
        mover.move(id, h.proxy, h.element, from: nil, to: CGRect(origin: (settled[id] ?? w.info.frame).origin, size: f.size), animated: false)
    }

    /// Some apps don't get as small or as big as you'd like. Then the picture follows them.
    private func tookSize(_ id: WindowID, _ actual: CGRect) {
        if !parkedOffscreen.contains(id) { settled[id] = actual }
        guard let s = shaped.removeValue(forKey: id), let f = world.windows[id]?.floatFrame else { return }
        if abs(f.width - actual.width) > 2 || abs(f.height - actual.height) > 2 { world.shape(id, s.edges.resized(f, to: actual.size)) }
        onBoard?()
        onShaped()
    }

    /// One of the real windows was moved by hand, from the top left of the main display.
    func movedOnBoard(_ id: WindowID, _ r: CGRect) {
        guard showsBoard else { return }
        world.shape(id, r)
        onBoard?()
    }

    /// The real windows are normal ones again, and go where they belong like all others.
    func landed() { if !showsBoard { targets = [:]; apply(animated: false) } }
    func liftOnBoard(_ id: WindowID) { if showsBoard { world.didFocus(id) } }

    // MARK: The infinite desktop

    /// Follows the fingers, so without any animation of its own.
    func pan(dx: CGFloat, dy: CGFloat) {
        guard started, !isPaused, !isAway, world.settings.infinite, let ws = world.activeWorkspace else { return }
        world.pan(ws, dx: dx, dy: dy)
        apply(live: true)
        pans += 1
        let mine = pans
        // Frames may have been skipped on the way, so everything is put exactly right at the end.
        after(0.2) { [weak self] in
            guard let self, mine == self.pans, self.panning == nil else { return }
            self.targets = [:]
            self.apply(animated: false)
        }
    }

    /// After letting go, the desktop runs on and slows down. Near an edge, a window you're carrying pulls it along.
    private func drift(_ seconds: Double) {
        if let d = drag, d.action == .move, edgeScrolls, let m = world.monitor(containing: d.last) {
            func pull(_ p: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
                let reach: CGFloat = 42
                return p < low + reach ? -(low + reach - p) / reach : p > high - reach ? (p - high + reach) / reach : 0
            }
            let x = pull(d.last.x, m.frame.minX, m.frame.maxX), y = pull(d.last.y, m.frame.minY, m.frame.maxY)
            guard x != 0 || y != 0, let ws = world.activeWorkspace else { return }
            let step = CGPoint(x: x * 900 * CGFloat(seconds), y: y * 900 * CGFloat(seconds))
            world.pan(ws, dx: step.x, dy: step.y)
            // The one in your hand stays in your hand.
            world.setFloatFrame(d.id, d.frame)
            apply(live: true)
            return
        }
        guard panning == nil, hypot(speed.x, speed.y) > 12 else { speed = .zero; if drag == nil { coast.stop() }; return }
        pan(dx: speed.x * CGFloat(seconds), dy: speed.y * CGFloat(seconds))
        let slower = CGFloat(exp(-seconds * 4.2))
        speed = CGPoint(x: speed.x * slower, y: speed.y * slower)
    }

    /// Glides there.
    private func fly(_ d: CGPoint) { apply(slide: CGVector(dx: d.x, dy: d.y)) }

    func fly(dx: CGFloat, dy: CGFloat) {
        guard started, !isPaused, !isAway, let ws = world.activeWorkspace else { return }
        world.pan(ws, dx: dx, dy: dy)
        fly(CGPoint(x: dx, y: dy))
    }

    func flyHome() {
        guard let c = world.activeWorkspace?.camera else { return }
        fly(dx: -c.x, dy: -c.y)
    }

    /// Focuses a window and goes to it.
    private func visit(_ id: WindowID) {
        focus(id)
        fly(world.bringIntoView(id))
    }

    private func updateBorder(_ p: Placement) {
        // Not around a window whose picture is still on its way.
        if ProcessInfo.processInfo.systemUptime < calmUntil {
            bordered = nil
            border.hide()
            after(0.55) { [weak self] in
                guard let self, self.started, !self.isPaused, !self.isAway, !self.showsBoard, self.bordered == nil else { return }
                self.updateBorder(self.world.placement())
            }
            return
        }
        guard let id = world.focused, let rect = p.visible[id], let w = world.windows[id],
              world.workspaces[w.workspace]?.fullscreen?.id != id else { bordered = nil; border.hide(); return }
        bordered = id
        border.focus(id, expected: rect)
    }

    private func raiseOnly(_ h: (proxy: AppProxy, element: AXUIElement)) {
        let element = UncheckedBox(h.element)
        h.proxy.queue.async { AXUIElementPerformAction(element.value, "AXRaise" as CFString) }
    }

    func focus(_ id: WindowID) {
        guard let h = handles[id] else { return }
        world.didFocus(id)
        lastSystemFocus = id
        ignoreFocusUntil = ProcessInfo.processInfo.systemUptime + 0.25
        let element = UncheckedBox(h.element), app = UncheckedBox(h.proxy.element)
        h.proxy.queue.async {
            AX.set(element.value, "AXMain", kCFBooleanTrue)
            AXUIElementPerformAction(element.value, "AXRaise" as CFString)
            AX.set(app.value, "AXFrontmost", kCFBooleanTrue)
        }
    }

    /// After a workspace change: focus what's there, or nothing at all on an empty one.
    private func settleFocus() {
        ignoreFocusUntil = ProcessInfo.processInfo.systemUptime + 0.4
        if let f = world.focused { focus(f) } else {
            // Otherwise keys would keep going to an app nobody can see.
            lastSystemFocus = nil
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    // MARK: Actions

    /// Handles window actions. Returns false for ones that belong to the rest of the shell.
    func perform(_ action: Action) -> Bool {
        let active = started && !isPaused && !isAway
        switch action {
        case .moveFocus(let d): if active, let id = world.moveFocus(d) { visit(id) }
        case .focusMonitor(let d): if active { world.focusMonitor(d); settleFocus(); apply() }
        case .cycleNext(let n): if active, let id = world.cycle(n) { visit(id) }
        case .moveWindow(let d): if active { world.moveFocused(d); apply() }
        case .swapNext: if active { world.swapNext(); apply() }
        case .workspace(let t):
            guard active else { return true }
            let before = currentWorkspace
            world.go(to: t)
            settleFocus()
            apply(raise: true, slide: slide(from: before))
        case .showDesktop:
            guard active else { return true }
            let before = currentWorkspace
            world.toggleShowDesktop()
            settleFocus()
            apply(raise: true, slide: slide(from: before))
        case .toggleSpecial: if active { world.toggleSpecial(); settleFocus(); apply(raise: true, slide: CGVector(dx: 0, dy: -90)) }
        case .moveToWorkspace(let t, let follow):
            guard active, let id = world.focused else { return true }
            let before = currentWorkspace
            world.move(id, to: t, follow: follow)
            settleFocus()
            apply(raise: true, slide: follow ? slide(from: before) : nil)
        case .toggleFloating: if active, let id = world.focused { world.toggleFloating(id); apply(); if world.windows[id]?.floating == true { focus(id) } }
        case .fullscreen(let keep):
            guard active, let id = world.focused else { return true }
            world.toggleFullscreen(id, keepBar: keep)
            focus(id)
            apply()
            // Once the window has arrived, so the bars come and go with it.
            after(0.35) { [weak self] in self?.updateCovering() }
        case .centerWindow: if active, let id = world.focused { world.center(id); apply() }
        case .resizeActive(let x, let y): if active { world.resizeFocused(dx: x, dy: y); apply() }
        case .toggleSplit: if active { world.toggleSplit(); apply() }
        case .equalize: if active { world.equalize(); apply() }
        case .setLayout(let name): if active { world.switchLayout(name); apply() }
        case .pan(let x, let y): if active { fly(dx: x, dy: y) }
        case .home: if active { flyHome() }
        case .killActive: if active, let id = world.focused { close(id) }
        default: return false
        }
        return true
    }

    private var currentWorkspace: Int { world.monitors.first { $0.id == world.focusedMonitor }?.workspace ?? 0 }

    private func slide(from before: Int) -> CGVector? {
        let now = currentWorkspace
        guard now != before else { return nil }
        let distance: CGFloat = now > before ? 160 : -160
        return slidesDown ? CGVector(dx: 0, dy: distance) : CGVector(dx: distance, dy: 0)
    }

    func close(_ id: WindowID) {
        guard let h = handles[id] else { return }
        let element = UncheckedBox(h.element), pid = h.proxy.pid
        h.proxy.queue.async {
            if let button = AX.element(element.value, "AXCloseButton") { AXUIElementPerformAction(button, "AXPress" as CFString); return }
            // Windows without a title bar usually still close with ⌘W.
            for down in [true, false] {
                guard let key = CGEvent(keyboardEventSource: nil, virtualKey: 13, keyDown: down) else { return }
                key.flags = .maskCommand
                key.postToPid(pid)
            }
        }
    }

    func move(_ id: WindowID, toWorkspace n: Int) {
        world.move(id, to: .id(n), follow: false)
        settleFocus()
        apply()
    }

    /// Every window of an app, on whatever workspace.
    func closeAll(_ pid: pid_t) { for w in world.windows.values where w.info.pid == pid { close(w.info.id) } }

    /// Brings a window to the workspace you're on instead of going to its own.
    func bringHere(_ id: WindowID) {
        guard started, !isPaused, !isAway, world.bringHere(id) else { reveal(id); return }
        focus(id)
        apply(raise: true, slide: CGVector(dx: 0, dy: 120))
    }

    func place(_ id: WindowID, at f: CGRect) { world.setFloatFrame(id, f); targets[id] = nil; apply() }

    /// Brings a window to the user, switching workspace if needed.
    func reveal(_ id: WindowID) {
        let before = currentWorkspace
        world.didFocus(id)
        focus(id)
        let d = world.bringIntoView(id)
        apply(raise: true, slide: slide(from: before) ?? CGVector(dx: d.x, dy: d.y))
    }

    // MARK: Mouse

    /// Dragging a tile by its own title bar: show where it would land, like dragging with the main key does.
    private func titleBarDrag(_ p: CGPoint) {
        border.poke()
        guard drag == nil, let id = world.focused, world.windows[id]?.floating == false, let known = settled[id], !mover.isMoving(id),
              let actual = Self.windowList(all: false).first(where: { $0.id == id })?.frame else { return }
        let moved = abs(actual.minX - known.minX) > 8 || abs(actual.minY - known.minY) > 8
        guard moved, abs(actual.width - known.width) < 5, abs(actual.height - known.height) < 5 else { return }
        preview.show(world.dropPreview(id, at: p))
    }

    func divider(at p: CGPoint) -> World.Divider? { started && !isPaused && !isAway ? world.divider(at: p) : nil }

    func moveDivider(_ d: World.Divider, to p: CGPoint) {
        world.moveDivider(d, to: p)
        apply(live: true)
    }

    /// Settles every tile exactly, since frames may have been skipped while dragging.
    func endDivider() {
        targets = [:]
        apply(animated: false)
    }

    /// Where a window is now, for anything drawn on top of it.
    func frame(of id: WindowID) -> CGRect? { settled[id] ?? targets[id] ?? world.placement().visible[id] }

    func window(at p: CGPoint) -> WindowID? {
        let placement = world.placement()
        if let id = placement.above.reversed().first(where: { placement.visible[$0]?.contains(p) == true }) { return id }
        return placement.visible.first { $0.value.contains(p) && !placement.above.contains($0.key) }?.key
    }

    func pointer(_ event: PointerEvent) {
        guard started, !isPaused, !isAway else { drag = nil; panning = nil; return }
        switch event {
        case .began(let action, let p):
            guard let id = window(at: p), let frame = settled[id] ?? targets[id] else {
                // Holding on to the desktop itself moves the view.
                if world.settings.infinite { panning = p; speed = .zero; lastPan = ProcessInfo.processInfo.systemUptime }
                return
            }
            focus(id)
            drag = Drag(id: id, action: action, last: p, frame: frame,
                        horizontal: p.x < frame.midX ? .left : .right, vertical: p.y < frame.midY ? .up : .down)
            apply()
            if world.settings.infinite, action == .move { coast.start() }
        case .grabbed(let p):
            guard world.settings.infinite, drag == nil else { return }
            panning = p
            speed = .zero
            lastPan = ProcessInfo.processInfo.systemUptime
        case .pan(let x, let y): speed = .zero; pan(dx: x, dy: y)
        case .moved(let p):
            if let from = panning {
                let now = ProcessInfo.processInfo.systemUptime, dt = CGFloat(max(now - lastPan, 1.0 / 240)), d = CGPoint(x: from.x - p.x, y: from.y - p.y)
                lastPan = now
                speed = CGPoint(x: speed.x * 0.6 + d.x / dt * 0.4, y: speed.y * 0.6 + d.y / dt * 0.4)
                panning = p
                pan(dx: d.x, dy: d.y)
                return
            }
            guard var d = drag, let h = handles[d.id], let w = world.windows[d.id] else { return }
            let dx = p.x - d.last.x, dy = p.y - d.last.y
            d.last = p
            switch d.action {
            case .move:
                d.frame = d.frame.offsetBy(dx: dx, dy: dy)
                drag = d
                if w.floating {
                    world.setFloatFrame(d.id, d.frame)
                    // Stops at the bars. `drag` keeps following the pointer, so it lets go as soon as you move back.
                    let held = world.windows[d.id]?.floatFrame ?? d.frame
                    targets[d.id] = held
                    settled[d.id] = held
                    mover.nudge(d.id, h.proxy, h.element, to: held)
                    return
                }
                settled[d.id] = d.frame
                mover.nudge(d.id, h.proxy, h.element, to: d.frame)
                if !w.floating { preview.show(world.dropPreview(d.id, at: p)) }
            case .resize:
                drag = d
                world.dragEdges(of: d.id, horizontal: d.horizontal, vertical: d.vertical, dx: dx, dy: dy)
                apply(live: true)
            }
        case .ended(let p):
            if panning != nil {
                panning = nil
                // Held still before letting go: it stays where it is.
                if !glides || ProcessInfo.processInfo.systemUptime - lastPan > 0.08 { speed = .zero }
                pan(dx: 0, dy: 0)
                if speed != .zero { coast.start() }
                return
            }
            guard let d = drag else { return }
            drag = nil
            preview.show(nil)
            if d.action == .move, world.windows[d.id]?.floating == false { world.drop(d.id, at: p) }
            targets = [:]
            apply()
        case .dragging(let p):
            titleBarDrag(p)
        case .released(let p):
            preview.show(nil)
            releasedAt = p
            // Give the app a moment to finish its own drag before looking at the result.
            after(0.06) { [weak self] in self?.scan() }
        case .hover(let p):
            guard drag == nil, NSEvent.pressedMouseButtons == 0, let id = window(at: p), id != world.focused else { return }
            focus(id)
            apply()
        }
    }
}
