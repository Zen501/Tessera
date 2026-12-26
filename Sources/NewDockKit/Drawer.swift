import AppKit
import SwiftUI

/// Motion shared by everything that belongs to the screen frame. These are springs: interrupted halfway they carry on
/// with the speed they had, like water does, instead of starting over.
public enum FrameMotion {
    public static let open = Animation.spring(response: 0.55, dampingFraction: 0.74)
    /// The width of a drawer follows its depth a moment later and swings a little more.
    public static let spread = Animation.spring(response: 0.68, dampingFraction: 0.62)
    public static let close = Animation.spring(response: 0.38, dampingFraction: 0.96)
    public static let move = Animation.spring(response: 0.46, dampingFraction: 0.82)
    public static let closeTime = 0.42
}

public enum DrawerEdge: Sendable { case bottom, top, left, right }

/// A panel growing out of a screen edge: round corners at the far side, and curves at the near side
/// that melt into the edge. The body is inset by `fillet` along the edge to leave room for them.
/// It comes out like a drop: `depth` is how far, `spread` how wide, and the front bulges while the two differ.
public struct DrawerShape: Shape {
    public var edge: DrawerEdge
    public var radius: CGFloat
    public var fillet: CGFloat
    /// How far it continues behind the edge, so nothing shows when it overshoots.
    public var tail: CGFloat
    /// 0 is inside the edge, 1 is open.
    public var depth: CGFloat = 1, spread: CGFloat = 1
    /// For cutting off what's inside: does so only until the drawer is open.
    public var loose = false

    public var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(depth, spread) }
        set { depth = newValue.first; spread = newValue.second }
    }

    public init(edge: DrawerEdge, radius: CGFloat = 25, fillet: CGFloat = 22, tail: CGFloat = 80, depth: CGFloat = 1, spread: CGFloat = 1, loose: Bool = false) {
        self.loose = loose
        self.edge = edge; self.radius = radius; self.fillet = fillet; self.tail = tail; self.depth = depth; self.spread = spread
    }

    public func path(in r: CGRect) -> Path {
        if loose, depth > 0.985, spread > 0.97 { return Path(r.insetBy(dx: -80, dy: -80)) }
        let flat = edge == .left || edge == .right
        let full = flat ? r.height : r.width, whole = flat ? r.width : r.height
        let length = full * min(max(0.4 + 0.6 * spread, 0.1), 1), depth = max(whole * self.depth, 0.5), start = (full - length) / 2
        let f = max(min(fillet, length / 4, depth / 2), 0.1), c = max(min(radius, (length - 2 * f) / 2, depth - f), 0.1), k: CGFloat = 0.5523
        let bulge = min(max(self.depth - spread, -0.08), 0.35) * min(whole, 180) * 0.4
        // u runs along the edge, v away from it.
        func p(_ along: CGFloat, _ v: CGFloat) -> CGPoint {
            let u = along + start
            switch edge {
            case .bottom: return CGPoint(x: r.minX + u, y: r.maxY - v)
            case .top: return CGPoint(x: r.minX + u, y: r.minY + v)
            case .left: return CGPoint(x: r.minX + v, y: r.minY + u)
            case .right: return CGPoint(x: r.maxX - v, y: r.minY + u)
            }
        }
        var path = Path()
        path.move(to: p(0, -tail))
        path.addLine(to: p(0, 0))
        path.addCurve(to: p(f, f), control1: p(f * k, 0), control2: p(f, f * (1 - k)))
        path.addLine(to: p(f, depth - c))
        path.addCurve(to: p(f + c, depth), control1: p(f, depth - c * (1 - k)), control2: p(f + c * (1 - k), depth))
        path.addCurve(to: p(length - f - c, depth), control1: p(f + c + (length - 2 * f - 2 * c) * 0.3, depth + bulge), control2: p(length - f - c - (length - 2 * f - 2 * c) * 0.3, depth + bulge))
        path.addCurve(to: p(length - f, depth - c), control1: p(length - f - c * (1 - k), depth), control2: p(length - f, depth - c * (1 - k)))
        path.addLine(to: p(length - f, f))
        path.addCurve(to: p(length, 0), control1: p(length - f, f * (1 - k)), control2: p(length - f * k, 0))
        path.addLine(to: p(length, -tail))
        path.closeSubpath()
        return path
    }
}

/// Cuts off whatever sticks out past the edge a drawer comes from.
struct EdgeClip: Shape {
    var edge: DrawerEdge
    var margin: CGFloat

    func path(in r: CGRect) -> Path {
        var r = r
        switch edge {
        case .bottom: r.size.height -= margin
        case .top: r.origin.y += margin; r.size.height -= margin
        case .left: r.origin.x += margin; r.size.width -= margin
        case .right: r.size.width -= margin
        }
        return Path(r)
    }
}
