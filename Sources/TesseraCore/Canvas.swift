#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

/// The infinite desktop. Windows keep their places relative to each other, and the view moves over them.
/// `floatFrame` is always where a window is as seen from the current view, so it can be far outside the screen.
public extension World {
    /// What macOS can show of a window that hangs over an edge, or nil when it's out of sight.
    /// A title bar can't go above the top of the screen, so a window leaving that way waits at the top first.
    func onScreen(_ f: CGRect, _ m: Monitor) -> CGRect? {
        let top = m.usable.minY
        if f.maxY < top + 120 || f.minY > m.frame.maxY - 30 { return nil }
        if f.maxX < m.frame.minX + 40 || f.minX > m.frame.maxX - 40 { return nil }
        // Half a window would show up on the display next to this one.
        if monitors.count > 1, !m.frame.contains(CGPoint(x: f.midX, y: min(max(f.midY, m.frame.minY), m.frame.maxY - 1))) { return nil }
        return CGRect(x: f.minX, y: max(f.minY, top), width: f.width, height: f.height).rounded()
    }

    private func monitor(of ws: Workspace) -> Monitor? { monitors.first { $0.id == ws.monitor } }

    /// Moves the view over a workspace. Positive x goes to the right.
    func pan(_ ws: Workspace, dx: CGFloat, dy: CGFloat) {
        guard settings.infinite, ws.fullscreen == nil, dx != 0 || dy != 0 else { return }
        ws.camera = CGPoint(x: ws.camera.x + dx, y: ws.camera.y + dy)
        shift(ws.windows, dx: -dx, dy: -dy)
    }

    /// Back to where the desktop began.
    func goHome(_ ws: Workspace) { pan(ws, dx: -ws.camera.x, dy: -ws.camera.y) }

    /// Moves the view just enough to see a whole window. Returns how far it went.
    @discardableResult
    func bringIntoView(_ id: WindowID) -> CGPoint {
        guard settings.infinite, let w = windows[id], let ws = workspaces[w.workspace], let m = monitor(of: ws) else { return .zero }
        let area = m.usable.shrunk(by: max(settings.gapsOut, 8)), f = w.floatFrame
        let goal = f.clamped(into: area), d = CGPoint(x: f.minX - goal.minX, y: f.minY - goal.minY)
        pan(ws, dx: d.x, dy: d.y)
        return d
    }

    /// The first place next to the focused window where nothing lies yet.
    internal func freeSpot(for f: CGRect, on ws: Workspace) -> CGRect {
        guard let m = monitor(of: ws) else { return f }
        let gap = max(settings.gapsIn * 2, 10)
        let others = ws.windows.compactMap { windows[$0]?.floatFrame }
        func free(_ r: CGRect) -> Bool { !others.contains { $0.insetBy(dx: -gap / 2, dy: -gap / 2).intersects(r) } }
        var spot = f.clamped(into: m.usable.shrunk(by: max(settings.gapsOut, 8)))
        if free(spot) { return spot }
        if let near = ws.history.compactMap({ self.windows[$0]?.floatFrame }).first { spot.origin = CGPoint(x: near.maxX + gap, y: near.minY) }
        // Every step goes past at least one window, so this can't take more steps than there are windows.
        for _ in others {
            guard let hit = others.filter({ $0.insetBy(dx: -gap / 2, dy: -gap / 2).intersects(spot) }).map(\.maxX).max() else { break }
            spot.origin.x = hit + gap
        }
        return spot
    }

    /// Everything on a workspace as fractions of the screen, for the little map. The screen itself is 0...1.
    func map(of ws: Workspace) -> [(id: WindowID, rect: CGRect)] {
        guard let a = monitor(of: ws)?.usable, a.width > 0, a.height > 0 else { return [] }
        return frames(of: ws).sorted { $0.key < $1.key }.map { id, f in
            (id, CGRect(x: (f.minX - a.minX) / a.width, y: (f.minY - a.minY) / a.height, width: f.width / a.width, height: f.height / a.height))
        }
    }
}
