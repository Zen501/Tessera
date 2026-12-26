#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

public struct WindowInfo: Equatable, Sendable {
    public var id: WindowID
    public var pid: Int32
    public var app: String
    public var bundleID: String
    public var title: String
    public var frame: CGRect
    /// False for dialogs, palettes and fixed-size windows, which float.
    public var tileable: Bool

    public init(id: WindowID, pid: Int32, app: String, bundleID: String, title: String, frame: CGRect, tileable: Bool) {
        self.id = id; self.pid = pid; self.app = app; self.bundleID = bundleID
        self.title = title; self.frame = frame; self.tileable = tileable
    }
}

public struct Window: Sendable {
    public var info: WindowInfo
    public var floating: Bool
    public var floatFrame: CGRect
    public var workspace: Int
    /// It was a tile before the desktop became infinite, and will be one again afterwards.
    public var wasTiled = false
}

public struct Monitor: Equatable, Sendable {
    public var id: UInt32
    public var frame: CGRect
    /// What's left after the menu bar, our bar and our taskbar.
    public var usable: CGRect
    /// What a full-screen window gets: the whole display, below the notch if there is one.
    public var cover: CGRect
    public var workspace: Int = 0
    public var previousWorkspace: Int?
    public var showsSpecial = false

    public init(id: UInt32, frame: CGRect, usable: CGRect, cover: CGRect? = nil) {
        self.id = id; self.frame = frame; self.usable = usable; self.cover = cover ?? frame
    }

    /// A window this big hides everything, the bars included.
    public func isCovered(by r: CGRect) -> Bool {
        r.minX <= cover.minX + 1 && r.maxX >= cover.maxX - 1 && r.minY <= cover.minY + 1 && r.maxY >= cover.maxY - 1
    }
}

public final class Workspace {
    public let id: Int
    public internal(set) var monitor: UInt32
    public internal(set) var layout: Tiling
    public internal(set) var layoutName: String
    public internal(set) var floating: [WindowID] = []
    public internal(set) var fullscreen: (id: WindowID, keepBar: Bool)? { didSet { if fullscreen?.id != oldValue?.id { coversItself = false } } }
    /// The window covered the display on its own, as games do, so it's left alone until it stops.
    public internal(set) var coversItself = false
    /// Most recent first.
    public internal(set) var history: [WindowID] = []
    /// How far the view has moved from where the infinite desktop started.
    public internal(set) var camera = CGPoint.zero

    init(id: Int, monitor: UInt32, layoutName: String, masterRatio: CGFloat) {
        self.id = id; self.monitor = monitor; self.layoutName = layoutName
        layout = layoutName == "master" ? MasterLayout(masterRatio: masterRatio) : DwindleLayout()
    }

    public var windows: [WindowID] { layout.windows + floating }
}

public struct Placement: Equatable {
    public var visible: [WindowID: CGRect] = [:]
    public var hidden: Set<WindowID> = []
    /// Windows that have to sit above the tiles, bottom to top.
    public var above: [WindowID] = []
}

/// Why a window we knew about is no longer on screen.
public enum Disappearance: Sendable {
    /// The window no longer exists.
    case closed
    /// Minimised, hidden, behind another native tab, or on another Space. It may come back.
    case parked
}

/// The whole window-manager state, with no knowledge of macOS.
/// The app feeds it what it sees, calls actions, then applies `placement()`.
public final class World {
    public static let specialID = -99

    public struct Settings: Equatable {
        public var gapsIn: CGFloat = 5, gapsOut: CGFloat = 10, border: CGFloat = 2
        public var layout = "dwindle", masterRatio: CGFloat = 0.55
        /// Loose windows can't be pushed under the bars.
        public var protectBars = true
        /// Full screen means the whole display, with nothing else showing.
        public var fullscreenHidesBars = true
        /// No tiles and no edges: windows lie on an endless desktop, and the screen moves over it.
        public var infinite = false
        public init() {}
        public init(_ c: Config) {
            gapsIn = c.number("general:gaps_in"); gapsOut = c.number("general:gaps_out")
            border = c.number("general:border_size"); layout = c.text("general:layout")
            masterRatio = c.number("master:mfact")
            protectBars = c.bool("desktop:protect_bars")
            fullscreenHidesBars = c.bool("desktop:fullscreen_hides_bars")
            infinite = c.bool("desktop:infinite")
        }
    }

    public private(set) var settings = Settings()
    public private(set) var rules: [WindowRule] = []
    public private(set) var monitors: [Monitor] = []
    public private(set) var windows: [WindowID: Window] = [:]
    public private(set) var workspaces: [Int: Workspace] = [:]
    public private(set) var focusedMonitor: UInt32 = 0
    private var remembered: [WindowID: (workspace: Int, floating: Bool)] = [:]
    /// The windows that were open before Tessera keep their places.
    private var hasSynced = false

    public init() {}

    // MARK: Configuration

    public func configure(_ new: Settings, rules: [WindowRule]) {
        let old = settings
        settings = new
        self.rules = rules
        for ws in workspaces.values {
            if old.layout != new.layout { setLayout(new.layout, on: ws) }
            if old.masterRatio != new.masterRatio { (ws.layout as? MasterLayout)?.masterRatio = new.masterRatio }
            if old.infinite != new.infinite, !monitors.isEmpty { if new.infinite { spread(ws) } else { gather(ws) } }
        }
    }

    private func setLayout(_ name: String, on ws: Workspace) {
        guard ws.layoutName != name else { return }
        let order = ws.layout.windows
        ws.layout = name == "master" ? MasterLayout(masterRatio: settings.masterRatio) : DwindleLayout()
        ws.layoutName = name
        let area = tileArea(of: ws)
        for id in order { ws.layout.insert(id, near: ws.layout.windows.last, side: nil, in: area) }
    }

    // MARK: Monitors

    public func setMonitors(_ new: [Monitor]) {
        guard !new.isEmpty else { return }
        let old = Dictionary(monitors.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        monitors = new.map { m in
            var m = m
            m.workspace = old[m.id]?.workspace ?? 0
            m.previousWorkspace = old[m.id]?.previousWorkspace
            m.showsSpecial = old[m.id]?.showsSpecial ?? false
            return m
        }
        // Workspaces from an unplugged display move to the first one.
        for ws in workspaces.values where !monitors.contains(where: { $0.id == ws.monitor }) { ws.monitor = monitors[0].id }
        for i in monitors.indices where monitors[i].workspace == 0 {
            let taken = Set(monitors.map(\.workspace)).union(workspaces.values.filter { !$0.windows.isEmpty }.map(\.id))
            let free = (1...99).first { !taken.contains($0) } ?? 99
            monitors[i].workspace = free
            workspace(free).monitor = monitors[i].id
        }
        if !monitors.contains(where: { $0.id == focusedMonitor }) { focusedMonitor = monitors[0].id }
        // A special workspace can only be open on one display.
        if let open = monitors.firstIndex(where: \.showsSpecial) {
            for i in monitors.indices where i != open { monitors[i].showsSpecial = false }
        }
    }

    private func monitorIndex(_ id: UInt32) -> Int { monitors.firstIndex { $0.id == id } ?? 0 }
    private var focusedIndex: Int { monitorIndex(focusedMonitor) }
    public func monitor(containing p: CGPoint) -> Monitor? {
        monitors.first { $0.frame.contains(p) } ?? monitors.min {
            hypot($0.frame.midX - p.x, $0.frame.midY - p.y) < hypot($1.frame.midX - p.x, $1.frame.midY - p.y)
        }
    }

    /// Creates the workspace on the focused display if it doesn't exist yet.
    @discardableResult
    private func workspace(_ id: Int) -> Workspace {
        if let ws = workspaces[id] { return ws }
        let ws = Workspace(id: id, monitor: focusedMonitor, layoutName: settings.layout, masterRatio: settings.masterRatio)
        workspaces[id] = ws
        return ws
    }

    public func isVisible(_ ws: Workspace) -> Bool {
        guard let m = monitors.first(where: { $0.id == ws.monitor }) else { return false }
        return m.workspace == ws.id || (ws.id == Self.specialID && m.showsSpecial)
    }

    /// The workspace keyboard actions apply to.
    public var activeWorkspace: Workspace? {
        guard !monitors.isEmpty else { return nil }
        let m = monitors[focusedIndex]
        return workspace(m.showsSpecial ? Self.specialID : m.workspace)
    }

    public var focused: WindowID? {
        guard let ws = activeWorkspace else { return nil }
        return ws.history.first { windows[$0]?.workspace == ws.id } ?? ws.windows.last
    }

    // MARK: Windows coming and going

    /// Compares what's on screen now with what we knew. `why` is asked about each window that's gone.
    public func sync(present: [WindowInfo], why: (WindowID) -> Disappearance) {
        guard !monitors.isEmpty else { return }
        let ids = Set(present.map(\.id))
        let gone = windows.keys.filter { !ids.contains($0) }.sorted()
        let reasons = Dictionary(uniqueKeysWithValues: gone.map { ($0, why($0)) })

        var arrivals = present.filter { windows[$0.id] == nil }
        for id in gone {
            guard let old = windows[id] else { continue }
            // Switching a native tab swaps one window for another in the same place: keep the tile.
            if !old.floating || old.wasTiled, remembered[id] == nil,
               let i = arrivals.firstIndex(where: {
                   $0.pid == old.info.pid && $0.tileable && remembered[$0.id] == nil && $0.frame.isClose(to: old.info.frame, tolerance: 4)
               }) {
                let new = arrivals.remove(at: i)
                replace(id, with: new)
                remembered[id] = reasons[id] == .closed ? nil : (old.workspace, false)
                continue
            }
            remove(id, remember: reasons[id] != .closed)
        }
        for info in present {
            windows[info.id]?.info.title = info.title
            windows[info.id]?.info.frame = info.frame
        }
        for info in arrivals { add(info, settled: hasSynced) }
        hasSynced = true
    }

    private func add(_ info: WindowInfo, settled: Bool) {
        let matching = rules.filter { $0.matches(bundleID: info.bundleID, app: info.app, title: info.title) }.map(\.effect)
        guard !matching.contains(.ignore) else { return }
        let memory = remembered.removeValue(forKey: info.id)
        var floating = !info.tileable, target: Int?, frame = info.frame
        for effect in matching {
            switch effect {
            case .float: floating = true
            case .tile: floating = false
            case .workspace(let n): target = n
            case .size(let w, let h): frame.size = CGSize(width: w, height: h)
            case .center, .ignore: break
            }
        }
        if let memory { floating = memory.floating; target = memory.workspace }

        let home = monitor(containing: info.frame.center) ?? monitors[focusedIndex]
        // New windows open where you're looking, unless they clearly appeared on another display.
        let here = home.id == focusedMonitor ? activeWorkspace! : workspace(home.workspace)
        let ws = target.map(workspace) ?? here
        if matching.contains(.center) {
            frame.origin = CGPoint(x: home.usable.midX - frame.width / 2, y: home.usable.midY - frame.height / 2)
        }
        let tiled = settings.infinite && !floating
        if tiled, settled, memory == nil { frame = freeSpot(for: frame, on: ws) }
        windows[info.id] = Window(info: info, floating: floating || tiled, floatFrame: frame, workspace: ws.id, wasTiled: tiled)
        attach(info.id, to: ws)
        if tiled, settled, isVisible(ws) { bringIntoView(info.id) }
        if ws.fullscreen != nil, ws.fullscreen?.id != info.id, !floating { ws.fullscreen = nil }
    }

    private func attach(_ id: WindowID, to ws: Workspace, near: WindowID? = nil, side: Direction? = nil) {
        guard var w = windows[id] else { return }
        w.workspace = ws.id
        if w.floating {
            if !ws.floating.contains(id) { ws.floating.append(id) }
            if !settings.infinite, let m = monitors.first(where: { $0.id == ws.monitor }), settings.protectBars || !m.frame.contains(w.floatFrame.center) {
                w.floatFrame = w.floatFrame.clamped(into: m.usable)
            }
        } else {
            let anchor = near ?? ws.history.first { ws.layout.windows.contains($0) }
            ws.layout.insert(id, near: anchor, side: side, in: tileArea(of: ws))
        }
        windows[id] = w
        ws.history.removeAll { $0 == id }
        ws.history.insert(id, at: 0)
    }

    private func detach(_ id: WindowID) {
        guard let w = windows[id], let ws = workspaces[w.workspace] else { return }
        ws.layout.remove(id)
        ws.floating.removeAll { $0 == id }
        ws.history.removeAll { $0 == id }
        if ws.fullscreen?.id == id { ws.fullscreen = nil }
    }

    private func remove(_ id: WindowID, remember: Bool) {
        guard let w = windows[id] else { return }
        detach(id)
        windows[id] = nil
        remembered[id] = remember ? (w.workspace, w.floating && !w.wasTiled) : nil
    }

    private func replace(_ old: WindowID, with info: WindowInfo) {
        guard var w = windows.removeValue(forKey: old), let ws = workspaces[w.workspace] else { return }
        w.info = info
        windows[info.id] = w
        ws.layout.replace(old, with: info.id)
        ws.history = ws.history.map { $0 == old ? info.id : $0 }
        if let f = ws.fullscreen, f.id == old { ws.fullscreen = (info.id, f.keepBar) }
    }

    // MARK: Geometry

    private func monitor(of ws: Workspace) -> Monitor { monitors[monitorIndex(ws.monitor)] }

    /// The tiling area, before each tile is inset by half a gap.
    func tileArea(of ws: Workspace) -> CGRect {
        var r = monitor(of: ws).usable.shrunk(by: max(settings.gapsOut - settings.gapsIn, 0))
        if ws.id == Self.specialID { r = r.insetBy(dx: r.width * 0.08, dy: r.height * 0.08) }
        return r
    }

    /// Where a workspace's windows go when it's shown, full screen aside.
    public func frames(of ws: Workspace) -> [WindowID: CGRect] {
        let inset = settings.gapsIn + settings.border
        var out = ws.layout.tiles(in: tileArea(of: ws)).mapValues { $0.shrunk(by: inset).rounded() }
        for id in ws.floating { out[id] = windows[id]?.floatFrame.rounded() }
        return out
    }

    public func placement() -> Placement {
        var out = Placement()
        for ws in workspaces.values {
            guard isVisible(ws) else { out.hidden.formUnion(ws.windows); continue }
            let m = monitor(of: ws)
            if settings.infinite {
                for (id, f) in frames(of: ws) { if let r = onScreen(f, m) { out.visible[id] = r } else { out.hidden.insert(id) } }
                if let f = ws.fullscreen { out.hidden.remove(f.id) }
            } else { out.visible.merge(frames(of: ws)) { _, new in new } }
            if let f = ws.fullscreen { out.visible[f.id] = covers(ws) ? m.cover : m.usable }
        }
        // Bottom to top: floats, then the special workspace, then whatever is full screen.
        let visible = workspaces.values.filter(isVisible).sorted { ($0.id == Self.specialID ? 1 : 0, $0.id) < ($1.id == Self.specialID ? 1 : 0, $1.id) }
        for ws in visible {
            if ws.id == Self.specialID { out.above += ws.layout.windows }
            out.above += ws.history.reversed().filter { ws.floating.contains($0) && out.visible[$0] != nil }
            if let f = ws.fullscreen { out.above.removeAll { $0 == f.id }; out.above.append(f.id) }
        }
        return out
    }

    /// Displays currently covered edge to edge, where the bar should get out of the way.
    public var coveredMonitors: Set<UInt32> { Set(workspaces.values.filter { isVisible($0) && covers($0) }.map(\.monitor)) }

    private func covers(_ ws: Workspace) -> Bool {
        guard let f = ws.fullscreen else { return false }
        return !f.keepBar && (settings.fullscreenHidesBars || ws.coversItself)
    }

    /// The window filled its display without being asked to. Nobody should move it.
    public func coversItself(_ id: WindowID) -> Bool {
        guard let w = windows[id], let ws = workspaces[w.workspace] else { return false }
        return ws.coversItself && ws.fullscreen?.id == id
    }

    /// Call with the real frame of a visible window that isn't being moved. A window that fills the display by itself
    /// counts as full screen, so it isn't pushed back into its tile. Returns true if something changed.
    @discardableResult
    public func noticeSize(_ id: WindowID, _ frame: CGRect) -> Bool {
        guard let w = windows[id], let ws = workspaces[w.workspace], isVisible(ws) else { return false }
        let covered = monitor(of: ws).isCovered(by: frame)
        if covered, ws.fullscreen?.id != id {
            ws.fullscreen = (id, false)
            ws.coversItself = true
            return true
        }
        if !covered, ws.coversItself, ws.fullscreen?.id == id {
            ws.fullscreen = nil
            if w.floating { setFloatFrame(id, frame) }
            return true
        }
        return false
    }

    // MARK: Focus

    /// Call when macOS reports a newly focused window. Returns true if a workspace had to be brought up.
    @discardableResult
    public func didFocus(_ id: WindowID) -> Bool {
        guard let w = windows[id], let ws = workspaces[w.workspace] else { return false }
        ws.history.removeAll { $0 == id }
        ws.history.insert(id, at: 0)
        let changed = !isVisible(ws)
        if changed { show(ws) } else { focusedMonitor = ws.monitor }
        if ws.id != Self.specialID, !changed, monitors[focusedIndex].showsSpecial { monitors[focusedIndex].showsSpecial = false; return true }
        return changed
    }

    private func show(_ ws: Workspace) {
        focusedMonitor = ws.monitor
        let i = focusedIndex
        if ws.id == Self.specialID { monitors[i].showsSpecial = true; return }
        monitors[i].showsSpecial = false
        guard monitors[i].workspace != ws.id else { return }
        monitors[i].previousWorkspace = monitors[i].workspace
        monitors[i].workspace = ws.id
        // Forget empty workspaces so they don't stay tied to a display.
        for (id, other) in workspaces where other.windows.isEmpty && !isVisible(other) { workspaces[id] = nil }
    }

    private func resolve(_ t: WorkspaceTarget) -> Int? {
        guard !monitors.isEmpty else { return nil }
        let m = monitors[focusedIndex]
        switch t {
        case .id(let n): return n
        case .previous: return m.previousWorkspace
        case .special: return Self.specialID
        case .relative(let step):
            // Existing workspaces on this display, plus one empty one at the end.
            var ids = workspaces.values.filter { $0.monitor == m.id && $0.id > 0 && (!$0.windows.isEmpty || $0.id == m.workspace) }.map(\.id).sorted()
            if !(workspaces[m.workspace]?.windows.isEmpty ?? true), let free = ((ids.last ?? 0) + 1...100).first(where: { workspaces[$0] == nil }), free < 100 {
                ids.append(free)
            }
            guard let i = ids.firstIndex(of: m.workspace) else { return nil }
            return ids[((i + step) % ids.count + ids.count) % ids.count]
        }
    }

    /// Goes to an empty workspace so the desktop is free, and back again.
    public func toggleShowDesktop() {
        guard let ws = activeWorkspace else { return }
        if ws.windows.isEmpty { go(to: .previous); return }
        let shown = Set(monitors.map(\.workspace))
        if let free = (1...99).first(where: { n in !shown.contains(n) && (workspaces[n].map { $0.windows.isEmpty && $0.monitor == focusedMonitor } ?? true) }) { go(to: .id(free)) }
    }

    public func go(to target: WorkspaceTarget) {
        if target == .special { toggleSpecial(); return }
        guard let id = resolve(target) else { return }
        show(workspace(id))
    }

    public func toggleSpecial() {
        guard !monitors.isEmpty else { return }
        let i = focusedIndex
        if monitors[i].showsSpecial { monitors[i].showsSpecial = false; return }
        for j in monitors.indices { monitors[j].showsSpecial = false }
        workspace(Self.specialID).monitor = monitors[i].id
        monitors[i].showsSpecial = true
    }

    public func moveFocus(_ d: Direction) -> WindowID? {
        guard let ws = activeWorkspace else { return nil }
        var frames = placement().visible
        // On an infinite desktop, the next window may be out of sight.
        if settings.infinite { frames.merge(self.frames(of: ws)) { _, new in new } }
        guard let current = focused, let origin = frames[current] else { return focusMonitor(d) }
        let pool = ws.id == Self.specialID ? ws.windows : workspaces.values.filter { isVisible($0) && $0.id != Self.specialID }.flatMap(\.windows)
        let candidates = pool.sorted().filter { $0 != current }.compactMap { id in frames[id].map { (id: id, frame: $0) } }
        if let next = neighbor(of: origin, in: d, among: candidates) { didFocus(next); return next }
        return focusMonitor(d)
    }

    private func adjacentMonitor(_ d: Direction) -> Int? {
        guard !monitors.isEmpty else { return nil }
        let pool = monitors.enumerated().filter { $0.element.id != focusedMonitor }.map { (id: WindowID($0.offset), frame: $0.element.frame) }
        return neighbor(of: monitors[focusedIndex].frame, in: d, among: pool).map(Int.init)
    }

    @discardableResult
    public func focusMonitor(_ d: Direction) -> WindowID? {
        guard let i = adjacentMonitor(d) else { return focused }
        focusedMonitor = monitors[i].id
        return focused
    }

    public func cycle(_ step: Int) -> WindowID? {
        guard let ws = activeWorkspace, let current = focused else { return nil }
        let all = ws.windows
        guard let i = all.firstIndex(of: current) else { return nil }
        let next = all[((i + step) % all.count + all.count) % all.count]
        didFocus(next)
        return next
    }

    // MARK: Changing windows

    public func moveFocused(_ d: Direction) {
        guard let id = focused, let w = windows[id], let ws = workspaces[w.workspace] else { return }
        if settings.infinite {
            let step: CGFloat = 120
            windows[id]?.floatFrame = w.floatFrame.offsetBy(dx: d.isHorizontal ? (d.isForward ? step : -step) : 0, dy: d.isHorizontal ? 0 : (d.isForward ? step : -step))
            bringIntoView(id)
            return
        }
        if w.floating {
            let a = monitor(of: ws).usable.shrunk(by: settings.gapsOut)
            switch d {
            case .left: windows[id]?.floatFrame.origin.x = a.minX
            case .right: windows[id]?.floatFrame.origin.x = a.maxX - w.floatFrame.width
            case .up: windows[id]?.floatFrame.origin.y = a.minY
            case .down: windows[id]?.floatFrame.origin.y = a.maxY - w.floatFrame.height
            }
            return
        }
        let tiles = ws.layout.tiles(in: tileArea(of: ws))
        guard let origin = tiles[id] else { return }
        let others = ws.layout.windows.filter { $0 != id }.map { (id: $0, frame: tiles[$0]!) }
        if let other = neighbor(of: origin, in: d, among: others) { ws.layout.swap(id, other) }
        else if let i = adjacentMonitor(d) {
            let dest = workspace(monitors[i].workspace)
            detach(id)
            attach(id, to: dest)
            focusedMonitor = monitors[i].id
        }
    }

    public func swapNext() {
        guard let ws = activeWorkspace, let id = focused else { return }
        let all = ws.layout.windows
        guard all.count > 1, let i = all.firstIndex(of: id) else { return }
        ws.layout.swap(id, all[(i + 1) % all.count])
    }

    public func move(_ id: WindowID, to target: WorkspaceTarget, follow: Bool) {
        guard let w = windows[id], let n = resolve(target), n != w.workspace else { return }
        if n == Self.specialID, workspaces[n] == nil { workspace(n).monitor = focusedMonitor }
        let dest = workspace(n)
        detach(id)
        attach(id, to: dest)
        if follow { show(dest) }
    }

    /// Brings a window from wherever it is to the workspace you're looking at. Returns false if it was there already.
    @discardableResult
    public func bringHere(_ id: WindowID) -> Bool {
        guard let w = windows[id], let ws = workspaces[w.workspace], let here = activeWorkspace, !isVisible(ws) else { return false }
        detach(id)
        if settings.infinite, w.wasTiled { let spot = freeSpot(for: w.floatFrame.clamped(into: monitor(of: here).usable), on: here); windows[id]?.floatFrame = spot }
        attach(id, to: here)
        if !w.floating || w.wasTiled, here.fullscreen != nil { here.fullscreen = nil }
        bringIntoView(id)
        return true
    }

    public func toggleFloating(_ id: WindowID) {
        guard !settings.infinite, let w = windows[id], let ws = workspaces[w.workspace] else { return }
        let current = ws.layout.tiles(in: tileArea(of: ws))[id]
        detach(id)
        windows[id]?.floating.toggle()
        if !w.floating, let current {
            // Coming out of the grid: keep its place but make it smaller, so it's clear it's loose.
            windows[id]?.floatFrame = current.insetBy(dx: current.width * 0.12, dy: current.height * 0.12)
        }
        attach(id, to: ws)
    }

    public func toggleFullscreen(_ id: WindowID, keepBar: Bool) {
        guard let w = windows[id], let ws = workspaces[w.workspace] else { return }
        if let f = ws.fullscreen, f.id == id, f.keepBar == keepBar { ws.fullscreen = nil } else { ws.fullscreen = (id, keepBar) }
    }

    public func center(_ id: WindowID) {
        guard let w = windows[id], w.floating, let ws = workspaces[w.workspace] else { return }
        let a = monitor(of: ws).usable
        windows[id]?.floatFrame.origin = CGPoint(x: a.midX - w.floatFrame.width / 2, y: a.midY - w.floatFrame.height / 2)
    }

    public func resizeFocused(dx: CGFloat, dy: CGFloat) {
        guard let id = focused, let w = windows[id], let ws = workspaces[w.workspace] else { return }
        if w.floating {
            windows[id]?.floatFrame.size = CGSize(width: max(w.floatFrame.width + dx, 120), height: max(w.floatFrame.height + dy, 80))
        } else {
            ws.layout.grow(id, dx: dx, dy: dy, in: tileArea(of: ws))
        }
    }

    /// Mouse resize: moves the edges nearest to where the drag started.
    public func dragEdges(of id: WindowID, horizontal: Direction, vertical: Direction, dx: CGFloat, dy: CGFloat) {
        guard let w = windows[id], let ws = workspaces[w.workspace] else { return }
        guard w.floating else {
            let a = tileArea(of: ws)
            if dx != 0 { ws.layout.moveEdge(horizontal, of: id, by: dx, in: a) }
            if dy != 0 { ws.layout.moveEdge(vertical, of: id, by: dy, in: a) }
            return
        }
        var f = w.floatFrame
        if horizontal == .left { let d = min(dx, f.width - 120); f.origin.x += d; f.size.width -= d } else { f.size.width = max(f.width + dx, 120) }
        if vertical == .up { let d = min(dy, f.height - 80); f.origin.y += d; f.size.height -= d } else { f.size.height = max(f.height + dy, 80) }
        windows[id]?.floatFrame = f
    }

    public func setFloatFrame(_ id: WindowID, _ frame: CGRect) {
        guard let w = windows[id], w.floating else { return }
        var frame = frame
        if !settings.infinite, settings.protectBars, let m = monitor(containing: frame.center), !m.isCovered(by: frame) { frame = frame.clamped(into: m.usable) }
        windows[id]?.floatFrame = frame
        // Dragged onto another display: it now belongs to the workspace shown there.
        if let ws = workspaces[w.workspace], ws.id != Self.specialID, let m = monitors.first(where: { $0.frame.contains(frame.center) }) ?? (settings.infinite ? nil : monitor(containing: frame.center)), m.id != ws.monitor {
            let dest = workspace(m.workspace)
            detach(id)
            attach(id, to: dest)
            focusedMonitor = m.id
        }
    }

    // MARK: The infinite desktop

    func reframe(_ id: WindowID, _ frame: CGRect) { windows[id]?.floatFrame = frame }

    func shift(_ ids: [WindowID], dx: CGFloat, dy: CGFloat) {
        for id in ids { if let f = windows[id]?.floatFrame { windows[id]?.floatFrame = f.offsetBy(dx: dx, dy: dy) } }
    }

    /// Tiles come loose, exactly where they are.
    private func spread(_ ws: Workspace) {
        let now = frames(of: ws)
        for id in ws.layout.windows {
            let f = now[id] ?? windows[id]?.info.frame ?? .zero
            windows[id]?.floatFrame = f
            windows[id]?.floating = true
            windows[id]?.wasTiled = true
            ws.layout.remove(id)
            ws.floating.append(id)
        }
    }

    /// Everything comes back to one screen, tiles in the order they were lying in.
    private func gather(_ ws: Workspace) {
        ws.camera = .zero
        let m = monitor(of: ws), area = tileArea(of: ws)
        let all = ws.floating.sorted { a, b in
            let x = windows[a]?.floatFrame ?? .zero, y = windows[b]?.floatFrame ?? .zero
            return (x.minX, x.minY, CGFloat(a)) < (y.minX, y.minY, CGFloat(b))
        }
        for id in all {
            guard let w = windows[id] else { continue }
            guard w.wasTiled else { windows[id]?.floatFrame = w.floatFrame.clamped(into: m.usable); continue }
            ws.floating.removeAll { $0 == id }
            windows[id]?.floating = false
            windows[id]?.wasTiled = false
            ws.layout.insert(id, near: ws.layout.windows.last, side: nil, in: area)
        }
    }

    // MARK: Splitting with the mouse

    /// What dropping a tile at a point would do. Aim at a side of a window to split it, at its middle to
    /// swap places, or at the very edge of the screen to take that whole side.
    private func plan(_ id: WindowID, at p: CGPoint) -> (workspace: Workspace, layout: Tiling)? {
        guard let w = windows[id], !w.floating, let m = monitor(containing: p) else { return nil }
        let ws = workspace(m.showsSpecial ? Self.specialID : m.workspace)
        let area = tileArea(of: ws), tiles = ws.layout.tiles(in: area), layout = ws.layout.copy()
        let others = tiles.filter { $0.key != id }

        let reach: CGFloat = 30
        let edges: [(Direction, CGFloat)] = [(.left, p.x - area.minX), (.right, area.maxX - p.x), (.up, p.y - area.minY), (.down, area.maxY - p.y)]
        if others.count > 1 || (others.count == 1 && tiles[id] == nil), let (side, distance) = edges.min(by: { $0.1 < $1.1 }), distance < reach {
            layout.remove(id)
            layout.insertAtEdge(id, side: side)
            return (ws, layout)
        }
        if tiles[id]?.contains(p) == true { return nil }
        guard let (under, r) = others.first(where: { $0.value.contains(p) }) else {
            if tiles[id] != nil { return nil }
            layout.insert(id, near: nil, side: nil, in: area)
            return (ws, layout)
        }
        let fx = (p.x - r.midX) / max(r.width, 1), fy = (p.y - r.midY) / max(r.height, 1)
        if abs(fx) < 0.17, abs(fy) < 0.17, tiles[id] != nil {
            layout.swap(id, under)
            return (ws, layout)
        }
        let side: Direction = abs(fx) > abs(fy) ? (fx < 0 ? .left : .right) : (fy < 0 ? .up : .down)
        layout.remove(id)
        layout.insert(id, near: under, side: side, in: area)
        return (ws, layout)
    }

    /// Where the window would land, for showing while it's being dragged. Changes nothing.
    public func dropPreview(_ id: WindowID, at p: CGPoint) -> CGRect? {
        guard let (ws, layout) = plan(id, at: p) else { return nil }
        return layout.tiles(in: tileArea(of: ws))[id]?.shrunk(by: settings.gapsIn).rounded()
    }

    public func drop(_ id: WindowID, at p: CGPoint) {
        guard let (ws, layout) = plan(id, at: p) else { return }
        detach(id)
        ws.layout = layout
        windows[id]?.workspace = ws.id
        ws.history.removeAll { $0 == id }
        ws.history.insert(id, at: 0)
        focusedMonitor = ws.monitor
    }

    /// The divider under the pointer. At a crossing it moves both ways at once.
    public struct Divider: Equatable, Sendable {
        /// The windows whose right and bottom edges are being moved.
        public var leftOf: WindowID?
        public var above: WindowID?
        public var workspace: Int
        /// The gap itself, for highlighting.
        public var frame: CGRect
    }

    public func divider(at p: CGPoint) -> Divider? {
        guard let m = monitor(containing: p) else { return nil }
        guard let ws = workspaces[m.showsSpecial ? Self.specialID : m.workspace], ws.fullscreen == nil else { return nil }
        let area = tileArea(of: ws), reach = settings.gapsIn + settings.border + 3
        var out = Divider(workspace: ws.id, frame: .null)
        for (id, t) in ws.layout.tiles(in: area).sorted(by: { $0.key < $1.key }) {
            if out.leftOf == nil, abs(p.x - t.maxX) <= reach, p.y >= t.minY - reach, p.y <= t.maxY + reach, ws.layout.moveEdge(.right, of: id, by: 0, in: area) {
                out.leftOf = id
                out.frame = out.frame.union(CGRect(x: t.maxX - settings.gapsIn, y: t.minY + settings.gapsIn, width: settings.gapsIn * 2, height: t.height - settings.gapsIn * 2))
            }
            if out.above == nil, abs(p.y - t.maxY) <= reach, p.x >= t.minX - reach, p.x <= t.maxX + reach, ws.layout.moveEdge(.down, of: id, by: 0, in: area) {
                out.above = id
                out.frame = out.frame.union(CGRect(x: t.minX + settings.gapsIn, y: t.maxY - settings.gapsIn, width: t.width - settings.gapsIn * 2, height: settings.gapsIn * 2))
            }
        }
        return out.leftOf == nil && out.above == nil ? nil : out
    }

    /// Puts a divider under the pointer. Working from the position, not the distance moved, means it
    /// can't drift away from the pointer after hitting a limit.
    public func moveDivider(_ d: Divider, to p: CGPoint) {
        guard let ws = workspaces[d.workspace] else { return }
        let area = tileArea(of: ws)
        if let id = d.leftOf, let t = ws.layout.tiles(in: area)[id] { ws.layout.moveEdge(.right, of: id, by: p.x - t.maxX, in: area) }
        if let id = d.above, let t = ws.layout.tiles(in: area)[id] { ws.layout.moveEdge(.down, of: id, by: p.y - t.maxY, in: area) }
    }

    public func toggleSplit() { if let ws = activeWorkspace, let id = focused { ws.layout.toggleSplit(id) } }
    public func equalize() { activeWorkspace?.layout.equalize() }
    public func switchLayout(_ name: String?) {
        guard let ws = activeWorkspace else { return }
        setLayout(name ?? (ws.layoutName == "dwindle" ? "master" : "dwindle"), on: ws)
    }
}
