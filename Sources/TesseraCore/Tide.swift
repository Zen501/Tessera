import Foundation

/// Water in a glass. It rises to `level`, and the busier things are, the faster and higher the waves go.
public struct Tide: Equatable, Sendable {
    public private(set) var level: Double
    /// Where the waves are. Adds up over time, so a change of speed never makes them jump.
    public private(set) var phase = 0.0
    /// How high the waves are, 0...1.
    public private(set) var swell = 0.0

    public init(level: Double = 0) { self.level = min(max(level, 0), 1) }

    /// `goal` is how full it should be and `activity` how lively, both 0...1.
    public mutating func advance(_ seconds: Double, to goal: Double, activity: Double) {
        let dt = min(max(seconds, 0), 0.25), full = min(max(goal, 0), 1), busy = min(max(activity, 0), 1)
        // Eases in at the same speed whatever the frame rate.
        let part = 1 - exp(-dt * 1.8)
        level += (full - level) * part
        swell += (busy - swell) * part
        phase = (phase + dt * (0.7 + swell * 6.3)).truncatingRemainder(dividingBy: 2 * .pi * 1000)
    }

    /// The height of the surface at `x` (0...1 across the glass), as a part of the glass. `back` is the wave behind.
    public func surface(at x: Double, back: Bool = false) -> Double {
        let high = 0.012 + swell * 0.06, turn = x * 2 * .pi
        let wave = back ? sin(turn * 1.3 - phase * 0.8 + 2) : sin(turn * 1.1 + phase) * 0.75 + sin(turn * 2.3 + phase * 1.4) * 0.25
        // An empty glass stays empty and a full one doesn't spill.
        return min(max(level + wave * high * min(level * 8, 1), 0), 1)
    }
}
