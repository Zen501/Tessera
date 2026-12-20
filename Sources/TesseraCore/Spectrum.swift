import Foundation

/// Turns sound into bars, the way cava does: low notes on the left, high ones on the right. Bars jump up and fall back slowly.
public struct Spectrum: Sendable {
    public static let size = 2048
    public private(set) var bars: [Double]
    private var fall: [Double]
    /// The loudest moment lately, so quiet music fills the bars as well.
    private var peak = 0.02
    private let window: [Double], cosines: [Double], sines: [Double], order: [Int]

    public init(bars: Int) {
        let n = Self.size, count = max(bars, 1)
        self.bars = Array(repeating: 0, count: count)
        fall = Array(repeating: 0, count: count)
        let turn: Double = 2 * Double.pi
        window = (0..<n).map { (i: Int) -> Double in 0.5 - 0.5 * cos(turn * Double(i) / Double(n - 1)) }
        cosines = (0..<n / 2).map { (i: Int) -> Double in cos(turn * Double(i) / Double(n)) }
        sines = (0..<n / 2).map { (i: Int) -> Double in -sin(turn * Double(i) / Double(n)) }
        let bits = n.trailingZeroBitCount
        order = (0..<n).map { i in (0..<bits).reduce(0) { $0 << 1 | (i >> $1 & 1) } }
    }

    /// Magnitudes of the first half of the frequencies.
    func transform(_ samples: [Float]) -> [Double] {
        let n = Self.size
        var re = [Double](repeating: 0, count: n), im = re
        for i in 0..<min(samples.count, n) { re[order[i]] = Double(samples[i]) * window[i] }
        var half = 1
        while half < n {
            let step = n / (half * 2)
            for start in stride(from: 0, to: n, by: half * 2) {
                for k in 0..<half {
                    let a = start + k, b = a + half, c = cosines[k * step], s = sines[k * step]
                    let x = re[b] * c - im[b] * s, y = re[b] * s + im[b] * c
                    re[b] = re[a] - x; im[b] = im[a] - y
                    re[a] += x; im[a] += y
                }
            }
            half *= 2
        }
        let scale: Double = 4 / Double(n)
        var out = [Double](repeating: 0, count: n / 2)
        for i in out.indices {
            let power: Double = re[i] * re[i] + im[i] * im[i]
            out[i] = power.squareRoot() * scale
        }
        return out
    }

    /// `samples` are the newest `size` samples, or fewer when nothing plays. Call it once per picture.
    public mutating func update(_ samples: [Float], rate: Double, seconds dt: Double) {
        let count = bars.count
        var goal = [Double](repeating: 0, count: count)
        if samples.count >= Self.size, samples.contains(where: { abs($0) > 0.0004 }) {
            let m = transform(samples), width = rate / Double(Self.size), low = 45.0, high = min(14_000, rate / 2)
            for i in 0..<count {
                let span: Double = high / low
                let from: Double = low * pow(span, Double(i) / Double(count))
                let to: Double = low * pow(span, Double(i + 1) / Double(count))
                let a = min(max(Int(from / width), 1), m.count - 1), b = min(max(Int((to / width).rounded(.up)), a + 1), m.count)
                // High notes carry less energy, so they get some help.
                let help: Double = 0.6 + 2.4 * Double(i) / Double(count)
                goal[i] = (m[a..<b].max() ?? 0) * help
            }
            let loudest = goal.max() ?? 0
            peak = max(loudest, peak * exp(-dt / 4), 0.02)
            for i in 0..<count { goal[i] = pow(min(goal[i] / peak, 1), 0.62) }
            // Neighbours pull each other up a little.
            let sharp = goal
            for i in 0..<count {
                let left = i > 0 ? sharp[i - 1] : 0, right = i + 1 < count ? sharp[i + 1] : 0
                goal[i] = max(sharp[i], 0.55 * max(left, right))
            }
        }
        for i in 0..<count {
            if goal[i] >= bars[i] { bars[i] += (goal[i] - bars[i]) * (1 - exp(-dt * 34)); fall[i] = 0 } else {
                fall[i] += dt * 5.2
                bars[i] = max(bars[i] - fall[i] * dt, goal[i], 0)
            }
        }
    }
    public var isSilent: Bool { bars.allSatisfy { $0 < 0.004 } }
}
