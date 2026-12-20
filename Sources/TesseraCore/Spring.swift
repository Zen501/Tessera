#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

/// How windows move. A spring keeps its speed when the target changes halfway, so quick
/// changes flow into each other instead of stopping and starting.
public struct SpringStyle: Equatable, Sendable {
    public var frequency: Double
    /// 1 stops without overshooting; lower values bounce.
    public var damping: Double

    public init(frequency: Double, damping: Double) { self.frequency = frequency; self.damping = damping }

    /// `duration` is roughly how long a move takes to look finished.
    public init(named name: String, duration: Double) {
        let d = max(duration, 0.03)
        switch name {
        case "bouncy": self.init(frequency: 7.5 / d, damping: 0.68)
        case "snappy": self.init(frequency: 10 / d, damping: 1)
        default: self.init(frequency: 6.6 / d, damping: 1)
        }
    }
}

public struct RectSpring: Sendable {
    public private(set) var rect: CGRect
    public var target: CGRect
    private var velocity = SIMD4<Double>(repeating: 0)

    public init(from: CGRect, to: CGRect) { rect = from; target = to }

    private static func vector(_ r: CGRect) -> SIMD4<Double> {
        SIMD4(Double(r.origin.x), Double(r.origin.y), Double(r.size.width), Double(r.size.height))
    }

    /// Moves time forward. Returns true once it has arrived, exactly on target.
    public mutating func advance(_ seconds: Double, _ style: SpringStyle) -> Bool {
        let goal = Self.vector(target)
        var x = Self.vector(rect)
        // Small steps keep it stable after a hiccup; a long stall shouldn't replay in slow motion.
        var left = min(max(seconds, 0), 0.1)
        let w = style.frequency
        while left > 0 {
            let dt = min(left, 1.0 / 960)
            velocity += ((goal - x) * (w * w) - velocity * (2 * style.damping * w)) * dt
            x += velocity * dt
            left -= dt
        }
        let off = goal - x
        let still = (0..<4).allSatisfy { abs(off[$0]) < 0.5 && abs(velocity[$0]) < 30 }
        if still { rect = target; velocity = .init(repeating: 0); return true }
        rect = CGRect(x: x[0], y: x[1], width: max(x[2], 1), height: max(x[3], 1))
        return false
    }
}
