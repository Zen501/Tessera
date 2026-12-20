import Foundation

/// A colour as programs ask for it. Packed, because a screen holds thousands.
public struct TermColor: Equatable, Hashable, Sendable {
    /// 0 = default, 0x01_0000nn = palette entry, 0x02_rrggbb = exact colour.
    public let raw: UInt32
    private init(raw: UInt32) { self.raw = raw }
    public static let normal = TermColor(raw: 0)
    public static func palette(_ n: Int) -> TermColor { TermColor(raw: 0x0100_0000 | UInt32(n & 255)) }
    public static func rgb(_ r: Int, _ g: Int, _ b: Int) -> TermColor {
        TermColor(raw: 0x0200_0000 | UInt32(r & 255) << 16 | UInt32(g & 255) << 8 | UInt32(b & 255))
    }
    public var index: Int? { raw >> 24 == 1 ? Int(raw & 255) : nil }
    public var hex: Int? { raw >> 24 == 2 ? Int(raw & 0xFFFFFF) : nil }
}

public struct CellStyle: Equatable, Hashable, Sendable {
    public struct Flags: OptionSet, Hashable, Sendable {
        public let rawValue: UInt16
        public init(rawValue: UInt16) { self.rawValue = rawValue }
        public static let bold = Flags(rawValue: 1), dim = Flags(rawValue: 2), italic = Flags(rawValue: 4)
        public static let underline = Flags(rawValue: 8), blink = Flags(rawValue: 16), inverse = Flags(rawValue: 32)
        public static let hidden = Flags(rawValue: 64), strike = Flags(rawValue: 128)
        public static let doubleUnderline = Flags(rawValue: 256), curly = Flags(rawValue: 512)
    }
    public var fg = TermColor.normal, bg = TermColor.normal, line = TermColor.normal
    public var flags: Flags = []
    public init() {}
}

public struct TermCell: Equatable, Sendable {
    /// A Unicode scalar, or with the top bit set an index into the terminal's table of combined characters.
    public internal(set) var code: UInt32 = 32
    /// 2 for wide characters, whose second cell has width 0.
    public internal(set) var width: UInt8 = 1
    public internal(set) var style = CellStyle()

    static func blank(_ style: CellStyle) -> TermCell {
        var c = TermCell()
        c.style.bg = style.bg   // erasing paints the current background
        return c
    }
    /// Left over at the end of a line when a wide character didn't fit. It isn't text.
    static let filler: TermCell = { var c = TermCell(); c.code = 0; return c }()
    public var isBlank: Bool { (code == 32 || code == 0) && style.bg == .normal && style.flags.isDisjoint(with: [.underline, .inverse, .strike, .doubleUnderline, .curly]) }
}

public struct TermLine: Equatable, Sendable {
    public internal(set) var cells: [TermCell]
    /// The text continues on the next line.
    public internal(set) var wrapped = false
    /// Changes whenever the line does, so a drawn line can be reused.
    public internal(set) var stamp = 0
    /// Pictures whose top is on this line.
    public internal(set) var images: [ImagePlace] = []

    init(_ columns: Int, _ style: CellStyle = CellStyle()) { cells = Array(repeating: .blank(style), count: columns) }
    /// One character of it, without its colours or decoration.
    public func plain(at x: Int) -> TermLine {
        var l = self
        var c = cells[x]
        let keep = c.style.flags.intersection([.bold, .italic])
        c.style = CellStyle()
        c.style.flags = keep
        l.cells = c.width == 2 ? [c, { var r = TermCell(); r.width = 0; return r }()] : [c]
        return l
    }
    /// Cells up to the last one with something in it.
    public var used: Int { max((cells.lastIndex { !$0.isBlank } ?? -1) + 1, images.isEmpty ? 0 : 1) }
}

/// How many cells a character takes.
public enum CharWidth {
    private static let wide: [ClosedRange<UInt32>] = [
        0x1100...0x115F, 0x231A...0x231B, 0x2329...0x232A, 0x23E9...0x23EC, 0x23F0...0x23F0, 0x23F3...0x23F3, 0x25FD...0x25FE,
        0x2614...0x2615, 0x2648...0x2653, 0x267F...0x267F, 0x2693...0x2693, 0x26A1...0x26A1, 0x26AA...0x26AB, 0x26BD...0x26BE,
        0x26C4...0x26C5, 0x26CE...0x26CE, 0x26D4...0x26D4, 0x26EA...0x26EA, 0x26F2...0x26F3, 0x26F5...0x26F5, 0x26FA...0x26FA,
        0x26FD...0x26FD, 0x2705...0x2705, 0x270A...0x270B, 0x2728...0x2728, 0x274C...0x274C, 0x274E...0x274E, 0x2753...0x2755,
        0x2757...0x2757, 0x2795...0x2797, 0x27B0...0x27B0, 0x27BF...0x27BF, 0x2B1B...0x2B1C, 0x2B50...0x2B50, 0x2B55...0x2B55,
        0x2E80...0x303E, 0x3041...0x33FF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xA000...0xA4CF, 0xA960...0xA97F, 0xAC00...0xD7A3,
        0xF900...0xFAFF, 0xFE10...0xFE19, 0xFE30...0xFE6F, 0xFF00...0xFF60, 0xFFE0...0xFFE6, 0x16FE0...0x18AFF, 0x1B000...0x1B2FF,
        0x1F004...0x1F004, 0x1F0CF...0x1F0CF, 0x1F18E...0x1F18E, 0x1F191...0x1F19A, 0x1F200...0x1F320, 0x1F32D...0x1F335,
        0x1F337...0x1F37C, 0x1F37E...0x1F393, 0x1F3A0...0x1F3CA, 0x1F3CF...0x1F3D3, 0x1F3E0...0x1F3F0, 0x1F3F4...0x1F3F4,
        0x1F3F8...0x1F43E, 0x1F440...0x1F440, 0x1F442...0x1F4FC, 0x1F4FF...0x1F53D, 0x1F54B...0x1F54E, 0x1F550...0x1F567,
        0x1F57A...0x1F57A, 0x1F595...0x1F596, 0x1F5A4...0x1F5A4, 0x1F5FB...0x1F64F, 0x1F680...0x1F6C5, 0x1F6CC...0x1F6CC,
        0x1F6D0...0x1F6D2, 0x1F6D5...0x1F6D7, 0x1F6DC...0x1F6DF, 0x1F6EB...0x1F6EC, 0x1F6F4...0x1F6FC, 0x1F7E0...0x1F7EB,
        0x1F7F0...0x1F7F0, 0x1F90C...0x1F93A, 0x1F93C...0x1F945, 0x1F947...0x1F9FF, 0x1FA70...0x1FAFF, 0x20000...0x3FFFD,
    ]

    public static func of(_ u: Unicode.Scalar) -> Int {
        let v = u.value
        if v < 0x300 { return v == 0xAD ? 1 : v < 32 || (0x7F..<0xA0).contains(v) ? 0 : 1 }
        switch u.properties.generalCategory {
        case .nonspacingMark, .enclosingMark: return 0
        case .format: return v == 0x00AD || (0x0600...0x0605).contains(v) || v == 0x06DD ? 1 : 0
        default: break
        }
        if (0x1160...0x11FF).contains(v) { return 0 }
        guard v >= 0x1100 else { return 1 }
        var lo = 0, hi = wide.count - 1
        while lo <= hi {
            let mid = (lo + hi) / 2
            if v < wide[mid].lowerBound { hi = mid - 1 } else if v > wide[mid].upperBound { lo = mid + 1 } else { return 2 }
        }
        return 1
    }
}
