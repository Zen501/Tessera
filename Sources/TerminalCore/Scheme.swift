import Foundation

/// The terminal's colours.
public struct Scheme: Equatable, Sendable {
    public var background: Int, foreground: Int, cursor: Int, selection: Int
    /// The 16 named colours. The rest of the 256 are fixed.
    public var ansi: [Int]

    /// Makes a full set that suits a background, a text colour and an accent, with every colour readable on that background.
    public init(background: Int, foreground: Int, accent: Int, second: Int? = nil) {
        self.background = background; self.foreground = foreground
        cursor = accent; selection = accent
        let light = Self.luminance(background) > 0.4, hue = Self.hsl(accent).h, strength = max(0.35, min(Self.hsl(accent).s, 0.8))
        func tone(_ h: Double, _ lift: Double) -> Int {
            // Lean a little towards the accent, so the set belongs together, but not so far that red stops being red.
            var toward = hue - h
            if toward > 180 { toward -= 360 } else if toward < -180 { toward += 360 }
            let turned = h + max(-14, min(14, toward * 0.2)), s = strength * (light ? 1 : 0.9)
            var l = light ? 0.40 - lift : 0.68 + lift
            for _ in 0..<40 {
                if Self.contrast(Self.rgb(h: turned, s: s, l: l), background) >= 4.5 { break }
                l += light ? -0.015 : 0.015
            }
            return Self.rgb(h: turned, s: s, l: min(max(l, 0), 1))
        }
        let hues: [Double] = [2, 135, 44, 215, 305, 185]
        let black = Self.mix(background, foreground, light ? 0.75 : 0.16), gray = Self.mix(background, foreground, 0.5)
        let white = Self.mix(background, foreground, light ? 0.22 : 0.85), bright = light ? Self.mix(background, 0xFFFFFF, 0.5) : Self.mix(foreground, 0xFFFFFF, 0.5)
        ansi = [black] + hues.map { tone($0, 0) } + [white, gray] + hues.map { tone($0, 0.08) } + [bright]
    }

    public static let named: [(name: String, scheme: Scheme)] = [
        ("night", Scheme(background: 0x11131C, foreground: 0xD9DEF0, accent: 0x8AA4FF)),
        ("forest", Scheme(background: 0x101813, foreground: 0xDCE8DC, accent: 0x7FCF96)),
        ("dusk", Scheme(background: 0x1B121A, foreground: 0xF0DFEA, accent: 0xF29AC2)),
        ("sand", Scheme(background: 0xF6F1E7, foreground: 0x2D2A24, accent: 0xB4552D)),
    ]

    /// The colours terminals have always had, for anyone who wants nothing fancy.
    public static let plain: Scheme = {
        var s = Scheme(background: 0x000000, foreground: 0xDDDDDD, accent: 0xCCCCCC)
        s.ansi = [0x000000, 0xCC0403, 0x19CB00, 0xCECB00, 0x0D73CC, 0xCB1ED1, 0x0DCDCD, 0xDDDDDD,
                  0x767676, 0xF2201F, 0x23FD00, 0xFFFD00, 0x1A8FFF, 0xFD28FF, 0x14FFFF, 0xFFFFFF]
        return s
    }()

    /// kitty's file format, so kitty can use it too.
    public var conf: String {
        func h(_ c: Int) -> String { "#" + String(repeating: "0", count: max(0, 6 - String(c, radix: 16).count)) + String(c, radix: 16) }
        return (["foreground \(h(foreground))", "background \(h(background))", "cursor \(h(cursor))", "selection_background \(h(selection))"]
            + ansi.enumerated().map { "color\($0) \(h($1))" }).joined(separator: "\n") + "\n"
    }

    /// The colours a config asks for, over `base`.
    public init(_ c: TerminalConfig, base: Scheme) {
        self = base
        if let v = c.color("background") { background = v }
        if let v = c.color("foreground") { foreground = v }
        if let v = c.color("cursor") { cursor = v }
        if let v = c.color("selection_background") { selection = v }
        for (i, v) in c.palette where i < 16 { ansi[i] = v }
    }

    /// Any of the 256 colours.
    public func color(_ n: Int) -> Int {
        if n < 16 { return ansi[n] }
        if n < 232 {
            func level(_ v: Int) -> Int { v == 0 ? 0 : 55 + v * 40 }
            let i = n - 16
            return level(i / 36) << 16 | level(i / 6 % 6) << 8 | level(i % 6)
        }
        let g = 8 + (n - 232) * 10
        return g << 16 | g << 8 | g
    }

    public static func mix(_ a: Int, _ b: Int, _ t: Double) -> Int {
        [16, 8, 0].reduce(0) { out, s in
            let x = Double(a >> s & 255), y = Double(b >> s & 255)
            return out | Int((x + (y - x) * t).rounded()) << s
        }
    }

    public static func luminance(_ c: Int) -> Double {
        func part(_ s: Int) -> Double { let v = Double(c >> s & 255) / 255; return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * part(16) + 0.7152 * part(8) + 0.0722 * part(0)
    }
    public static func contrast(_ a: Int, _ b: Int) -> Double {
        let x = luminance(a), y = luminance(b)
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    static func hsl(_ c: Int) -> (h: Double, s: Double, l: Double) {
        let r = Double(c >> 16 & 255) / 255, g = Double(c >> 8 & 255) / 255, b = Double(c & 255) / 255
        let hi = max(r, g, b), lo = min(r, g, b), d = hi - lo, l = (hi + lo) / 2
        guard d > 0.0001 else { return (0, 0, l) }
        let h = hi == r ? (g - b) / d + (g < b ? 6 : 0) : hi == g ? (b - r) / d + 2 : (r - g) / d + 4
        return (h * 60, d / (1 - abs(2 * l - 1)), l)
    }
    static func rgb(h: Double, s: Double, l: Double) -> Int {
        let c = (1 - abs(2 * l - 1)) * s, x0 = (h.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) / 60
        let x = c * (1 - abs(x0.truncatingRemainder(dividingBy: 2) - 1)), m = l - c / 2
        let (r, g, b) = [(c, x, 0.0), (x, c, 0), (0, c, x), (0, x, c), (x, 0, c), (c, 0, x)][min(Int(x0), 5)]
        func v(_ t: Double) -> Int { Int((min(max(t + m, 0), 1) * 255).rounded()) }
        return v(r) << 16 | v(g) << 8 | v(b)
    }
}
