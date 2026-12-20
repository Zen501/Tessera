import Foundation

/// A colour scheme made from a picture: dark surfaces tinted with its main colour and two soft accents.
public struct Palette: Equatable, Sendable {
    /// 0xRRGGBB
    public var base, surface, text, dim, accentA, accentB: Int

    /// `pixels` is RGBA, 8 bits each. A small version of the picture (about 48 x 48) is plenty.
    public init(pixels: [UInt8]) {
        var bins = [Double](repeating: 0, count: 36)
        var i = 0
        while i + 3 < pixels.count {
            let (h, s, l) = Self.hsl(Double(pixels[i]) / 255, Double(pixels[i + 1]) / 255, Double(pixels[i + 2]) / 255)
            // Near-black and near-white pixels have a hue on paper only.
            bins[Int(h * 36) % 36] += s * s * max(0, 1 - abs(l - 0.5) * 2)
            i += 4
        }
        let smooth = bins.indices.map { bins[($0 + 35) % 36] + bins[$0] * 2 + bins[($0 + 1) % 36] }
        let best = smooth.indices.max { smooth[$0] < smooth[$1] } ?? 21
        let count = Double(max(pixels.count / 4, 1))
        // A grey picture gets a calm blue-grey scheme instead of a random loud one.
        let colorful = smooth[best] / count > 0.004
        func apart(_ b: Int) -> Int { min(abs(b - best), 36 - abs(b - best)) }
        let second = smooth.indices.filter { apart($0) >= 4 }.max { smooth[$0] < smooth[$1] } ?? best
        let h = colorful ? (Double(best) + 0.5) / 36 : 0.6
        let hasSecond = colorful && smooth[second] > smooth[best] * 0.12
        let h2 = hasSecond ? (Double(second) + 0.5) / 36 : (h + 0.14).truncatingRemainder(dividingBy: 1)
        let k = colorful ? 1.0 : 0.35
        base = Self.hex(h, 0.24 * k, 0.085)
        surface = Self.hex(h, 0.20 * k, 0.165)
        text = Self.hex(h, 0.30 * k, 0.92)
        dim = Self.hex(h, 0.14 * k, 0.70)
        accentA = Self.hex(h, 0.78 * k, 0.77)
        accentB = Self.hex(h2, 0.70 * k, 0.76)
    }

    /// From colours you picked. The rest follows from them, and text always stays readable.
    public init(background: Int, accent: Int, second: Int) {
        func parts(_ c: Int) -> (Double, Double, Double) { Self.hsl(Double(c >> 16 & 255) / 255, Double(c >> 8 & 255) / 255, Double(c & 255) / 255) }
        let (h, s, l) = parts(background), light = Self.isLight(background), tint = min(s, 0.3)
        base = background & 0xFFFFFF
        surface = Self.hex(h, min(s, 0.6), light ? max(l - 0.07, 0) : min(l + 0.08, 1))
        text = Self.hex(h, tint, light ? 0.11 : 0.94)
        dim = Self.hex(h, tint * 0.6, light ? 0.36 : 0.74)
        accentA = accent & 0xFFFFFF
        accentB = second & 0xFFFFFF
    }

    /// Whether dark text reads better on it than light text.
    public static func isLight(_ c: Int) -> Bool {
        func linear(_ v: Int) -> Double { let x = Double(v & 255) / 255; return x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(c >> 16) + 0.7152 * linear(c >> 8) + 0.0722 * linear(c) > 0.18
    }

    static func hsl(_ r: Double, _ g: Double, _ b: Double) -> (Double, Double, Double) {
        let hi = max(r, g, b), lo = min(r, g, b), d = hi - lo, l = (hi + lo) / 2
        guard d > 0.0001 else { return (0, 0, l) }
        let s = d / (1 - abs(2 * l - 1))
        var h = hi == r ? (g - b) / d : hi == g ? (b - r) / d + 2 : (r - g) / d + 4
        if h < 0 { h += 6 }
        return (min(h / 6, 0.9999), min(s, 1), l)
    }

    static func hex(_ h: Double, _ s: Double, _ l: Double) -> Int {
        func channel(_ n: Double) -> Int {
            let k = (n + h * 12).truncatingRemainder(dividingBy: 12)
            let v = l - s * min(l, 1 - l) * max(-1, min(k - 3, 9 - k, 1))
            return Int((min(max(v, 0), 1) * 255).rounded())
        }
        return channel(0) << 16 | channel(8) << 8 | channel(4)
    }
}

/// Parses "#7C5CFF, #33ccff" for options that take colours. Bad entries are left out.
public func parseColors(_ text: String) -> [Int] {
    text.split(separator: ",").compactMap { part in
        let hex = part.trimmingCharacters(in: CharacterSet(charactersIn: "# \t"))
        return hex.count == 6 ? Int(hex, radix: 16) : nil
    }
}
