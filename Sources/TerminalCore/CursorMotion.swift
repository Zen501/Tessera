#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

/// The cursor on its way somewhere. Each corner travels by itself: the ones in front quickly, the ones at the
/// back slower, so it stretches out and leaves a trail.
public struct CursorMotion: Sendable {
    /// Top left, top right, bottom right, bottom left.
    public private(set) var corners: [CGPoint]
    private var target: [CGPoint]
    private var speed = [0.06, 0.06, 0.06, 0.06]
    public private(set) var isMoving = false

    public init(_ r: CGRect = .zero) { corners = Self.points(r); target = corners }

    private static func points(_ r: CGRect) -> [CGPoint] {
        [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)]
    }

    public mutating func jump(to r: CGRect) { corners = Self.points(r); target = corners; isMoving = false }

    /// The text under it scrolled; keep the same place on screen relative to that text.
    public mutating func shift(_ dy: CGFloat) {
        for i in 0..<4 { corners[i].y += dy; target[i].y += dy }
    }

    /// `trail` is how many times longer the back takes than the front. 1 moves it as one piece.
    public mutating func move(to r: CGRect, trail: Double) {
        let new = Self.points(r)
        guard new != target else { return }
        target = new
        isMoving = true
        let from = CGPoint(x: (corners[0].x + corners[2].x) / 2, y: (corners[0].y + corners[2].y) / 2)
        let dx = r.midX - from.x, dy = r.midY - from.y, length = max((dx * dx + dy * dy).squareRoot(), 0.001)
        // How far in front each corner is, seen in the direction of travel.
        let ahead = new.map { (($0.x - r.midX) * dx + ($0.y - r.midY) * dy) / length }
        let low = ahead.min() ?? 0, high = ahead.max() ?? 0
        let front = 0.085
        speed = ahead.map { a in
            let back = high - low < 0.01 ? 0 : Double((high - a) / (high - low))
            return front * (1 + (max(trail, 1) - 1) * back)
        }
    }

    /// Returns true while it's still on its way.
    @discardableResult
    public mutating func advance(_ seconds: Double) -> Bool {
        guard isMoving else { return false }
        isMoving = false
        for i in 0..<4 {
            let k = CGFloat(1 - exp2(-10 * min(max(seconds, 0), 0.1) / speed[i]))
            corners[i].x += (target[i].x - corners[i].x) * k
            corners[i].y += (target[i].y - corners[i].y) * k
            if abs(target[i].x - corners[i].x) > 0.1 || abs(target[i].y - corners[i].y) > 0.1 { isMoving = true }
        }
        if !isMoving { corners = target }
        return isMoving
    }
}
