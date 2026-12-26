#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

/// How you look at the infinite desktop: from where, and from how far away.
///
/// Places on the board count from the top left of the display, as they were before the view ever moved.
public struct BoardView: Equatable, Sendable {
    public static let nearest: CGFloat = 2, farthest: CGFloat = 0.12

    /// 1 is as big as things really are.
    public var zoom: CGFloat
    /// How far the view has moved, in the board's own points.
    public var camera: CGPoint
    public var size: CGSize

    public init(zoom: CGFloat = 1, camera: CGPoint = .zero, size: CGSize) { self.zoom = zoom; self.camera = camera; self.size = size }

    public static func limited(_ z: CGFloat) -> CGFloat { min(max(z, farthest), nearest) }

    /// A place on the board as it's seen on the display.
    public func seen(_ r: CGRect) -> CGRect {
        CGRect(x: size.width / 2 + (r.minX - camera.x - size.width / 2) * zoom, y: size.height / 2 + (r.minY - camera.y - size.height / 2) * zoom, width: r.width * zoom, height: r.height * zoom)
    }

    /// What lies on the board under a point of the display.
    public func under(_ p: CGPoint) -> CGPoint {
        CGPoint(x: camera.x + size.width / 2 + (p.x - size.width / 2) / zoom, y: camera.y + size.height / 2 + (p.y - size.height / 2) / zoom)
    }

    /// Closer or further away, while whatever is under `p` stays there.
    public func zoomed(to z: CGFloat, holding p: CGPoint) -> BoardView {
        var out = self
        out.zoom = Self.limited(z)
        let was = under(p), now = out.under(p)
        out.camera = CGPoint(x: camera.x + was.x - now.x, y: camera.y + was.y - now.y)
        return out
    }

    /// Everything at once, never bigger than it really is.
    public func fitting(_ all: [CGRect], fill: CGFloat = 0.84) -> BoardView {
        guard let first = all.first else { return BoardView(size: size) }
        let r = all.dropFirst().reduce(first) { $0.union($1) }
        let z = Self.limited(min(size.width * fill / max(r.width, 1), size.height * fill / max(r.height, 1), 1))
        return BoardView(zoom: z, camera: CGPoint(x: r.midX - size.width / 2, y: r.midY - size.height / 2), size: size)
    }

    /// On the way to another view, `t` from 0 to 1. Getting closer goes by factors, or the last bit would rush past.
    public func toward(_ b: BoardView, _ t: CGFloat) -> BoardView {
        BoardView(zoom: zoom * CGFloat(pow(Double(b.zoom / zoom), Double(t))), camera: CGPoint(x: camera.x + (b.camera.x - camera.x) * t, y: camera.y + (b.camera.y - camera.y) * t), size: size)
    }

    /// Real size, with this in the middle.
    public func close(to r: CGRect) -> BoardView { BoardView(zoom: 1, camera: CGPoint(x: r.midX - size.width / 2, y: r.midY - size.height / 2), size: size) }

    /// For a layer that counts from the bottom left and holds the whole board: scale by `zoom`, then move by this.
    public var layerOffset: CGPoint {
        CGPoint(x: size.width / 2 * (1 - zoom) - camera.x * zoom, y: size.height / 2 * (1 - zoom) + camera.y * zoom)
    }
}

/// One window on the board.
public struct BoardCard: Equatable, Sendable {
    public var id: WindowID, pid: Int32, title: String, bundleID = ""
    /// On the board, so it doesn't change while the view moves.
    public var frame: CGRect
}

public extension World {
    /// The windows of the workspace on a display, from the bottom one to the top one.
    func board(on monitor: UInt32) -> [BoardCard] {
        guard let m = monitors.first(where: { $0.id == monitor }), let ws = workspaces[m.workspace] else { return [] }
        let order = Dictionary(ws.history.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { a, _ in a })
        return ws.floating.compactMap { id in
            // Not rounded, or the windows would tremble against each other while the view moves.
            windows[id].map { BoardCard(id: id, pid: $0.info.pid, title: $0.info.title.isEmpty ? $0.info.app : $0.info.title, bundleID: $0.info.bundleID, frame: $0.floatFrame.offsetBy(dx: ws.camera.x - m.frame.minX, dy: ws.camera.y - m.frame.minY)) }
        }
        .sorted { (order[$0.id] ?? Int.max, $0.id) > (order[$1.id] ?? Int.max, $1.id) }
    }

    /// Moves the view on one display.
    func pan(on monitor: UInt32, dx: CGFloat, dy: CGFloat) {
        guard let m = monitors.first(where: { $0.id == monitor }), let ws = workspaces[m.workspace] else { return }
        pan(ws, dx: dx, dy: dy)
    }

    func camera(on monitor: UInt32) -> CGPoint { monitors.first { $0.id == monitor }.flatMap { workspaces[$0.workspace]?.camera } ?? .zero }

    /// Gives a window another place and size, seen as it is now. It stays on its own display.
    func shape(_ id: WindowID, _ frame: CGRect) {
        guard let w = windows[id], w.floating, frame.width > 1, frame.height > 1 else { return }
        reframe(id, frame)
    }

    /// Carries a window over the board. However far that is, it stays on its own display.
    func carry(_ id: WindowID, dx: CGFloat, dy: CGFloat) { if windows[id]?.floating == true { shift([id], dx: dx, dy: dy) } }
}

/// Which edges of a window are being pulled.
public struct BoardEdges: OptionSet, Sendable, Hashable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let left = Self(rawValue: 1), right = Self(rawValue: 2), top = Self(rawValue: 4), bottom = Self(rawValue: 8)

    /// The edges near `p`, with both of them at a corner. Everything as it's seen on the display.
    public static func near(_ p: CGPoint, of r: CGRect) -> BoardEdges {
        // Small windows need a middle too, to be picked up by.
        let out: CGFloat = 7, x = min(8, r.width * 0.16), y = min(8, r.height * 0.16), corner = min(20, min(r.width, r.height) * 0.22)
        guard r.insetBy(dx: -out, dy: -out).contains(p) else { return [] }
        var e: BoardEdges = []
        if p.x < r.minX + x { e.insert(.left) } else if p.x > r.maxX - x { e.insert(.right) }
        if p.y < r.minY + y { e.insert(.top) } else if p.y > r.maxY - y { e.insert(.bottom) }
        guard !e.isEmpty else { return [] }
        if e.isDisjoint(with: [.left, .right]) { if p.x < r.minX + corner { e.insert(.left) } else if p.x > r.maxX - corner { e.insert(.right) } }
        if e.isDisjoint(with: [.top, .bottom]) { if p.y < r.minY + corner { e.insert(.top) } else if p.y > r.maxY - corner { e.insert(.bottom) } }
        return e
    }

    /// Pulls these edges; the others stay where they are.
    public func pull(_ f: CGRect, _ dx: CGFloat, _ dy: CGFloat, least: CGSize) -> CGRect {
        var w = f.width, h = f.height
        if contains(.left) { w = max(f.width - dx, least.width) } else if contains(.right) { w = max(f.width + dx, least.width) }
        if contains(.top) { h = max(f.height - dy, least.height) } else if contains(.bottom) { h = max(f.height + dy, least.height) }
        return resized(f, to: CGSize(width: w, height: h))
    }

    /// Another size, with the edges that weren't pulled staying put.
    public func resized(_ f: CGRect, to s: CGSize) -> CGRect {
        CGRect(x: contains(.left) ? f.maxX - s.width : f.minX, y: contains(.top) ? f.maxY - s.height : f.minY, width: s.width, height: s.height)
    }
}
