import Foundation

public struct KeyMods: OptionSet, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let shift = KeyMods(rawValue: 1), option = KeyMods(rawValue: 2), control = KeyMods(rawValue: 4), command = KeyMods(rawValue: 8)
}

public enum SpecialKey: String, Sendable, CaseIterable {
    case up, down, left, right, home, end, pageUp = "page_up", pageDown = "page_down", insert, delete, backspace, enter, tab, escape
    case f1, f2, f3, f4, f5, f6, f7, f8, f9, f10, f11, f12
}

/// Turns keys and mouse events into the bytes programs expect (xterm's conventions).
public enum InputEncoder {
    public static func key(_ k: SpecialKey, _ mods: KeyMods, applicationCursor: Bool) -> [UInt8] {
        let m = 1 + mods.intersection([.shift, .option, .control]).rawValue
        func cursor(_ c: String) -> String { m > 1 ? "\u{1B}[1;\(m)\(c)" : (applicationCursor ? "\u{1B}O" : "\u{1B}[") + c }
        func tilde(_ n: Int) -> String { m > 1 ? "\u{1B}[\(n);\(m)~" : "\u{1B}[\(n)~" }
        func early(_ c: String) -> String { m > 1 ? "\u{1B}[1;\(m)\(c)" : "\u{1B}O" + c }
        let s: String
        switch k {
        case .up: s = cursor("A")
        case .down: s = cursor("B")
        case .right: s = cursor("C")
        case .left: s = cursor("D")
        case .home: s = cursor("H")
        case .end: s = cursor("F")
        case .insert: s = tilde(2)
        case .delete: s = tilde(3)
        case .pageUp: s = tilde(5)
        case .pageDown: s = tilde(6)
        case .backspace: s = (mods.contains(.option) ? "\u{1B}" : "") + (mods.contains(.control) ? "\u{08}" : "\u{7F}")
        case .enter: s = mods.contains(.option) ? "\u{1B}\r" : "\r"
        case .tab: s = mods.contains(.shift) ? "\u{1B}[Z" : "\t"
        case .escape: s = mods.contains(.option) ? "\u{1B}\u{1B}" : "\u{1B}"
        case .f1: s = early("P")
        case .f2: s = early("Q")
        case .f3: s = early("R")
        case .f4: s = early("S")
        case .f5: s = tilde(15)
        case .f6: s = tilde(17)
        case .f7: s = tilde(18)
        case .f8: s = tilde(19)
        case .f9: s = tilde(20)
        case .f10: s = tilde(21)
        case .f11: s = tilde(23)
        case .f12: s = tilde(24)
        }
        return Array(s.utf8)
    }

    /// Control and Option with a normal key. `base` is the key without modifiers, on a Latin layout.
    public static func character(_ base: Character, _ mods: KeyMods) -> [UInt8]? {
        var out: [UInt8] = []
        if mods.contains(.control) {
            guard let a = Character(base.lowercased()).asciiValue else { return nil }
            switch a {
            case 0x61...0x7A: out = [a - 0x60]
            case 0x20, 0x32, 0x40: out = [0]
            case 0x5B, 0x33: out = [0x1B]
            case 0x5C, 0x34: out = [0x1C]
            case 0x5D, 0x35: out = [0x1D]
            case 0x5E, 0x36: out = [0x1E]
            case 0x5F, 0x2F, 0x2D, 0x37: out = [0x1F]
            case 0x38: out = [0x7F]
            default: return nil
            }
        } else { out = Array(String(base).utf8) }
        return mods.contains(.option) ? [0x1B] + out : out
    }

    /// Text on its way in. Control characters are removed, so pasted text can't press keys.
    public static func paste(_ text: String, bracketed: Bool) -> [UInt8] {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n")
        var clean = String.UnicodeScalarView()
        for u in lines.unicodeScalars where u.value >= 32 && u.value != 127 && !(0x80..<0xA0).contains(u.value) || u == "\n" || u == "\t" || u == "\r" {
            clean.append(u == "\n" ? "\r" : u)
        }
        let body = Array(String(clean).utf8)
        return bracketed ? Array("\u{1B}[200~".utf8) + body + Array("\u{1B}[201~".utf8) : body
    }

    public enum MouseEvent: Sendable { case press(Int), release(Int), move(Int?), wheel(up: Bool) }

    /// Column and row count from 0. Returns nil when the program didn't ask for this event.
    public static func mouse(_ e: MouseEvent, x: Int, y: Int, _ mods: KeyMods, mode: Terminal.MouseMode, sgr: Bool) -> [UInt8]? {
        guard mode != .off else { return nil }
        var code: Int, up = false
        switch e {
        case .press(let b): code = b
        case .release(let b): code = b; up = true
        case .move(let b):
            if b == nil ? mode != .all : mode == .press { return nil }
            code = (b ?? 3) + 32
        case .wheel(let u): code = u ? 64 : 65
        }
        if mods.contains(.shift) { code += 4 }
        if mods.contains(.option) { code += 8 }
        if mods.contains(.control) { code += 16 }
        if sgr { return Array("\u{1B}[<\(code);\(x + 1);\(y + 1)\(up ? "m" : "M")".utf8) }
        guard x < 223, y < 223 else { return nil }
        if up { code = code & ~3 | 3 }
        return [0x1B, 0x5B, 0x4D, UInt8(32 + code), UInt8(33 + x), UInt8(33 + y)]
    }
}

/// A place in the whole buffer. `line` counts from the very first line ever printed, so it stays right while text scrolls.
public struct Position: Comparable, Hashable, Sendable {
    public var line: Int, column: Int
    public init(line: Int, column: Int) { self.line = line; self.column = column }
    public static func < (a: Position, b: Position) -> Bool { (a.line, a.column) < (b.line, b.column) }
}

public extension Terminal {
    /// Number of the first line still available, and one past the last.
    var firstLine: Int { dropped }
    var endLine: Int { dropped + history.count + rows }
    /// Number of the top line of the screen.
    var screenStart: Int { dropped + history.count }

    func line(_ n: Int) -> TermLine? {
        let i = n - dropped
        if i < 0 { return nil }
        if i < history.count { return history[i] }
        return i - history.count < screen.count ? screen[i - history.count] : nil
    }

    /// Text from `a` up to and including `b`.
    func text(from a: Position, to b: Position) -> String {
        let (a, b) = a <= b ? (a, b) : (b, a)
        var out = ""
        for n in max(a.line, firstLine)...max(min(b.line, endLine - 1), max(a.line, firstLine)) {
            guard let l = line(n) else { continue }
            let from = n == a.line ? a.column : 0
            let to = min(n == b.line ? b.column + 1 : l.cells.count, l.wrapped ? l.cells.count : l.used)
            if from < to { for c in l.cells[from..<to] where c.width > 0 { out += text(of: c) } }
            if n < b.line, !l.wrapped { out += "\n" }
        }
        return out
    }

    /// The line `n` belongs to, with wrapped pieces joined, and where each character sits.
    func logicalLine(_ n: Int) -> (text: [Character], places: [Position]) {
        var start = n
        while let before = line(start - 1), before.wrapped, n - start < 200 { start -= 1 }
        var text: [Character] = [], places: [Position] = [], at = start
        while let l = line(at) {
            for (x, c) in l.cells.enumerated() where c.width > 0 {
                text.append(self.text(of: c).first ?? " ")
                places.append(Position(line: at, column: x))
            }
            if !l.wrapped || at - start > 400 { break }
            at += 1
        }
        return (text, places)
    }

    /// The word, path or link around a position, as a double-click selects it.
    func word(at p: Position) -> (Position, Position)? {
        let (text, places) = logicalLine(p.line)
        guard let i = places.lastIndex(where: { $0 <= p }) else { return nil }
        func part(_ c: Character) -> Bool { c.isLetter || c.isNumber || "_-./~:@%+#?&=$".contains(c) }
        guard part(text[i]) else { return (places[i], places[i]) }
        var a = i, b = i
        while a > 0, part(text[a - 1]) { a -= 1 }
        while b + 1 < text.count, part(text[b + 1]) { b += 1 }
        return (places[a], places[b])
    }

    private static let link = try! NSRegularExpression(pattern: #"\b(?:https?|ftp|file)://[^\s<>"'`{}|\\^]+"#)

    /// The web address under a position.
    func link(at p: Position) -> (url: String, from: Position, to: Position)? {
        let (text, places) = logicalLine(p.line)
        guard let i = places.lastIndex(where: { $0 <= p }) else { return nil }
        let s = String(text)
        for m in Self.link.matches(in: s, range: NSRange(s.startIndex..., in: s)) {
            guard let r = Range(m.range, in: s) else { continue }
            var found = Array(s[r])
            // Punctuation after a link belongs to the sentence, and so does a bracket that wasn't opened in it.
            while let last = found.last, ".,;:!?".contains(last) || (last == ")" && !found.contains("(")) || (last == "]" && !found.contains("[")) { found.removeLast() }
            let a = s.distance(from: s.startIndex, to: r.lowerBound), b = a + found.count - 1
            if b < places.count, (a...b).contains(i) { return (String(found), places[a], places[b]) }
        }
        return nil
    }

    /// Every match, oldest first. Ignores case unless the query has a capital in it.
    func search(_ query: String, limit: Int = 2000) -> [(Position, Position)] {
        guard !query.isEmpty else { return [] }
        let exact = query.contains { $0.isUppercase }, q = Array(exact ? query : query.lowercased())
        var out: [(Position, Position)] = [], n = firstLine
        while n < endLine, out.count < limit {
            let (raw, places) = logicalLine(n)
            let text = exact ? raw : raw.map { Character($0.lowercased().first.map(String.init) ?? " ") }
            var i = 0
            while i + q.count <= text.count {
                if text[i] == q[0], text[i..<i + q.count].elementsEqual(q) { out.append((places[i], places[i + q.count - 1])); i += q.count } else { i += 1 }
            }
            n = (places.last?.line ?? n) + 1
        }
        return out
    }
}
