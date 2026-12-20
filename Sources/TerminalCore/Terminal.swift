import Foundation

/// A terminal's memory: the screen, what scrolled off it, the cursor and the modes programs switch on.
/// It knows nothing about windows or fonts. Feed it bytes; read lines back.
public final class Terminal: ParserTarget {
    public private(set) var columns: Int
    public private(set) var rows: Int
    /// Lines that scrolled off the top, oldest first.
    public private(set) var history: [TermLine] = []
    public private(set) var screen: [TermLine]
    public var historyLimit: Int { didSet { trimHistory() } }
    /// How many lines were ever dropped from `history`, so positions can be kept stable.
    public private(set) var dropped = 0

    public struct Cursor: Equatable, Sendable {
        public var x = 0, y = 0
        var style = CellStyle()
        /// The last column was just written; the next character goes on a new line.
        var pending = false
        var graphics = [false, false]
        var charset = 0
    }
    public private(set) var cursor = Cursor()
    private var saved = Cursor()
    private var savedOther = Cursor()

    public enum CursorShape: Sendable { case block, underline, beam }
    public enum MouseMode: Sendable { case off, press, drag, all }
    public private(set) var cursorVisible = true
    /// nil until a program picks one.
    public private(set) var cursorShape: CursorShape?
    public private(set) var cursorBlinks: Bool?
    public private(set) var applicationCursorKeys = false
    public private(set) var applicationKeypad = false
    public private(set) var bracketedPaste = false
    public private(set) var reportsFocus = false
    public private(set) var mouseMode = MouseMode.off
    public private(set) var mouseSGR = false
    public private(set) var alternateScroll = true
    public private(set) var isAlternate = false
    public private(set) var title = ""
    public private(set) var directory: String?
    public private(set) var isSynchronizing = false
    /// Colours a program changed. Index 256, 257 and 258 are foreground, background and cursor.
    public private(set) var palette: [Int: Int] = [:]

    private var autowrap = true, originMode = false, insertMode = false, reverseScreen = false, newlineMode = false
    public var isReversed: Bool { reverseScreen }
    private var top = 0, bottom: Int
    private var tabs: Set<Int> = []
    private var other: [TermLine] = []
    private var parser = Parser()
    private var clusters: [String] = []
    private var clusterIDs: [String: UInt32] = [:]
    private var lastPrinted: Unicode.Scalar?
    private var clock = 1

    /// The size of a character, for the size of pictures.
    public var cellSize = (width: 8.0, height: 17.0)
    public private(set) var images: [Int: TermImage] = [:]
    /// The tallest picture so far: how far above the screen one can start and still be seen.
    public private(set) var tallest = 0
    var named: [Int: Int] = [:]
    var pendingImage: (options: [String: String], data: [UInt8])?
    private var lastImage = 0

    /// Bytes to send back to the program.
    public var reply: ([UInt8]) -> Void = { _ in }
    public var onBell: () -> Void = {}
    public var onTitle: (String) -> Void = { _ in }
    /// A program wants to put text on the clipboard. Reading it is never answered: any text file you `cat` could steal it.
    public var onCopy: (String) -> Void = { _ in }
    /// What to answer when a program asks for a colour (same indexes as `palette`).
    public var colorLookup: (Int) -> Int? = { _ in nil }

    public init(columns: Int, rows: Int, historyLimit: Int = 10_000) {
        self.columns = max(columns, 2)
        self.rows = max(rows, 1)
        self.historyLimit = historyLimit
        bottom = max(rows, 1) - 1
        screen = (0..<max(rows, 1)).map { _ in TermLine(max(columns, 2)) }
        resetTabs()
    }

    public func feed(_ bytes: [UInt8]) { parser.feed(bytes, to: self) }
    public func feed(_ text: String) { feed(Array(text.utf8)) }

    /// The characters in a cell.
    public func text(of c: TermCell) -> String {
        text(of: c.code)
    }
    public func text(of code: UInt32) -> String {
        if code == 0 { return "" }
        if code & 0x8000_0000 != 0 { return clusters[Int(code & 0x7FFF_FFFF)] }
        return Unicode.Scalar(code).map { String(Character($0)) } ?? " "
    }

    // MARK: Lines

    private func touch(_ y: Int) { clock += 1; screen[y].stamp = clock }
    private func touchAll() { for y in screen.indices { touch(y) } }
    private func freshLine() -> TermLine { clock += 1; var l = TermLine(columns, cursor.style); l.stamp = clock; return l }
    private func resetTabs() { tabs = Set(stride(from: 0, to: 1000, by: 8)) }

    private func trimHistory() {
        // In batches, since removing from the front moves everything else.
        guard history.count > historyLimit + (historyLimit > 0 ? 500 : 0) else { return }
        let extra = history.count - historyLimit
        history.removeFirst(extra)
        dropped += extra
    }

    private func scrollUp(_ n: Int, from t: Int? = nil) {
        let t = t ?? top
        for _ in 0..<min(n, bottom - t + 1) {
            let old = screen.remove(at: t)
            if t == 0, top == 0, !isAlternate, historyLimit > 0 { history.append(old) }
            screen.insert(freshLine(), at: bottom)
        }
        trimHistory()
    }

    private func scrollDown(_ n: Int, from t: Int? = nil) {
        let t = t ?? top
        for _ in 0..<min(n, bottom - t + 1) {
            screen.remove(at: bottom)
            screen.insert(freshLine(), at: t)
        }
    }

    private func lineFeed() {
        cursor.pending = false
        if cursor.y == bottom { scrollUp(1) } else if cursor.y < rows - 1 { cursor.y += 1 }
    }

    /// Half of a wide character can't stand on its own.
    private func splitWide(_ y: Int, _ x: Int) {
        guard x > 0, x < columns, screen[y].cells[x].width == 0 else { return }
        screen[y].cells[x - 1].code = 32; screen[y].cells[x - 1].width = 1
        screen[y].cells[x].code = 32; screen[y].cells[x].width = 1
    }

    private func erase(_ y: Int, _ range: Range<Int>) {
        let r = range.clamped(to: 0..<columns)
        guard !r.isEmpty else { return }
        splitWide(y, r.lowerBound)
        splitWide(y, r.upperBound)
        let blank = TermCell.blank(cursor.style)
        for x in r { screen[y].cells[x] = blank }
        if !screen[y].images.isEmpty { screen[y].images.removeAll { r.contains($0.x) } }
        if r.upperBound == columns { screen[y].wrapped = false }
        touch(y)
    }

    // MARK: Text

    func ascii(_ bytes: ArraySlice<UInt8>) {
        if insertMode || cursor.graphics[cursor.charset] { for b in bytes { text(Unicode.Scalar(b)) }; return }
        var i = bytes.startIndex
        while i < bytes.endIndex {
            if cursor.pending { wrap() }
            let n = min(columns - cursor.x, bytes.endIndex - i), y = cursor.y, x = cursor.x
            splitWide(y, x)
            splitWide(y, x + n)
            var cell = TermCell()
            cell.style = cursor.style
            screen[y].cells.withUnsafeMutableBufferPointer { cells in
                for k in 0..<n { cell.code = UInt32(bytes[i + k]); cells[x + k] = cell }
            }
            touch(y)
            i += n
            advance(n)
        }
        lastPrinted = bytes.last.map { Unicode.Scalar($0) }
    }

    private func advance(_ n: Int) {
        if cursor.x + n >= columns { cursor.x = columns - 1; cursor.pending = autowrap } else { cursor.x += n }
    }

    private func wrap() {
        screen[cursor.y].wrapped = true
        cursor.x = 0
        lineFeed()
    }

    private static let lineDrawing: [UInt32: Unicode.Scalar] = {
        let from = Array("`afgjklmnopqrstuvwxyz{|}~".unicodeScalars), to = Array("◆▒°±┘┐┌└┼⎺⎻─⎼⎽├┤┴┬│≤≥π≠£·".unicodeScalars)
        return Dictionary(uniqueKeysWithValues: zip(from.map(\.value), to))
    }()

    func text(_ scalar: Unicode.Scalar) {
        var u = scalar
        if cursor.graphics[cursor.charset], let drawn = Self.lineDrawing[u.value] { u = drawn }
        let w = CharWidth.of(u)
        if w == 0 { combine(u); return }
        if cursor.pending { wrap() }
        if w == 2, cursor.x == columns - 1 {
            // No room for both halves.
            guard autowrap else { return }
            erase(cursor.y, cursor.x..<columns)
            screen[cursor.y].cells[columns - 1].code = 0
            wrap()
        }
        let y = cursor.y, x = cursor.x
        if insertMode { insertCells(w) }
        splitWide(y, x)
        splitWide(y, x + w)
        var cell = TermCell()
        cell.code = u.value; cell.width = UInt8(w); cell.style = cursor.style
        screen[y].cells[x] = cell
        if w == 2 { cell.code = 32; cell.width = 0; screen[y].cells[x + 1] = cell }
        touch(y)
        advance(w)
        lastPrinted = u
    }

    /// Accents, vowel marks and emoji modifiers join the character before them.
    private func combine(_ u: Unicode.Scalar) {
        guard u.value >= 0x300 else { return }
        var x = cursor.pending ? cursor.x : cursor.x - 1
        guard x >= 0 else { return }
        let y = cursor.y
        if screen[y].cells[x].width == 0, x > 0 { x -= 1 }
        var s = text(of: screen[y].cells[x])
        guard s.unicodeScalars.count < 12 else { return }
        s.unicodeScalars.append(u)
        let id: UInt32
        if let known = clusterIDs[s] { id = known } else {
            id = UInt32(clusters.count)
            clusters.append(s)
            clusterIDs[s] = id
        }
        screen[y].cells[x].code = 0x8000_0000 | id
        touch(y)
    }

    func control(_ b: UInt8) {
        switch b {
        case 7: onBell()
        case 8: if cursor.x > 0 { cursor.x -= 1 }; cursor.pending = false
        case 9: tab(1)
        case 10, 11, 12: lineFeed(); if newlineMode { cursor.x = 0 }
        case 13: cursor.x = 0; cursor.pending = false
        case 14: cursor.charset = 1
        case 15: cursor.charset = 0
        default: break
        }
    }

    private func tab(_ n: Int) {
        guard !cursor.pending else { return }
        for _ in 0..<min(n, columns) { repeat { cursor.x += 1 } while cursor.x < columns - 1 && !tabs.contains(cursor.x); cursor.x = min(cursor.x, columns - 1) }
    }

    // MARK: Escape sequences

    func escape(_ final: UInt8, _ middle: [UInt8]) {
        if let m = middle.first {
            if m == 0x28 || m == 0x29 { cursor.graphics[m == 0x28 ? 0 : 1] = final == 0x30 }
            if m == 0x23, final == 0x38 { alignmentTest() }
            return
        }
        switch final {
        case 0x37: saved = cursor
        case 0x38: restoreCursor()
        case 0x44: lineFeed()
        case 0x45: cursor.x = 0; lineFeed()
        case 0x48: tabs.insert(cursor.x)
        case 0x4D: cursor.pending = false; if cursor.y == top { scrollDown(1) } else if cursor.y > 0 { cursor.y -= 1 }
        case 0x63: reset()
        case 0x3D: applicationKeypad = true
        case 0x3E: applicationKeypad = false
        default: break
        }
    }

    private func alignmentTest() {
        top = 0; bottom = rows - 1
        for y in 0..<rows { for x in 0..<columns { screen[y].cells[x] = TermCell(); screen[y].cells[x].code = 0x45 }; touch(y) }
        cursor.x = 0; cursor.y = 0; cursor.pending = false
    }

    private func restoreCursor() {
        cursor = saved
        cursor.x = min(cursor.x, columns - 1)
        cursor.y = min(cursor.y, rows - 1)
    }

    public func reset() {
        if isAlternate { screen = other; other = []; isAlternate = false }
        cursor = Cursor(); saved = Cursor(); savedOther = Cursor()
        autowrap = true; originMode = false; insertMode = false; newlineMode = false; reverseScreen = false
        cursorVisible = true; cursorShape = nil; cursorBlinks = nil
        applicationCursorKeys = false; applicationKeypad = false; bracketedPaste = false; reportsFocus = false
        mouseMode = .off; mouseSGR = false; isSynchronizing = false; palette = [:]
        top = 0; bottom = rows - 1
        resetTabs()
        for y in 0..<rows { erase(y, 0..<columns) }
    }

    /// Clears what scrolled away, keeps the screen.
    public func clearHistory() { dropped += history.count; history = [] }

    private func place(_ x: Int, _ y: Int) {
        let low = originMode ? top : 0, high = originMode ? bottom : rows - 1
        cursor.x = min(max(x, 0), columns - 1)
        cursor.y = min(max(y + low, low), high)
        cursor.pending = false
    }

    private func insertCells(_ n: Int) {
        let y = cursor.y, x = cursor.x, n = min(n, columns - x)
        splitWide(y, x)
        screen[y].cells.insert(contentsOf: Array(repeating: .blank(cursor.style), count: n), at: x)
        splitWide(y, columns)
        screen[y].cells.removeLast(n)
        if let last = screen[y].cells.last, last.width == 2 { screen[y].cells[columns - 1] = .blank(cursor.style) }
        touch(y)
    }

    private func deleteCells(_ n: Int) {
        let y = cursor.y, x = cursor.x, n = min(n, columns - x)
        splitWide(y, x)
        splitWide(y, x + n)
        screen[y].cells.removeSubrange(x..<x + n)
        screen[y].cells.append(contentsOf: Array(repeating: .blank(cursor.style), count: n))
        touch(y)
    }

    func csi(_ final: UInt8, _ p: Params, _ prefix: UInt8?, _ middle: [UInt8]) {
        if let prefix { privateCSI(final, p, prefix, middle); return }
        if let m = middle.first {
            if m == 0x20, final == 0x71 { setCursorShape(p.raw(0)) }
            if m == 0x21, final == 0x70 { softReset() }
            return
        }
        let n = p.at(0)
        switch final {
        case 0x40: cursor.pending = false; insertCells(n)
        case 0x41: let low = cursor.y >= top ? top : 0; cursor.y = max(cursor.y - n, low); cursor.pending = false
        case 0x42, 0x65: let high = cursor.y <= bottom ? bottom : rows - 1; cursor.y = min(cursor.y + n, high); cursor.pending = false
        case 0x43, 0x61: cursor.x = min(cursor.x + n, columns - 1); cursor.pending = false
        case 0x44: cursor.x = max(cursor.x - n, 0); cursor.pending = false
        case 0x45: let high = cursor.y <= bottom ? bottom : rows - 1; cursor.y = min(cursor.y + n, high); cursor.x = 0; cursor.pending = false
        case 0x46: let low = cursor.y >= top ? top : 0; cursor.y = max(cursor.y - n, low); cursor.x = 0; cursor.pending = false
        case 0x47, 0x60: cursor.x = min(n - 1, columns - 1); cursor.pending = false
        case 0x48, 0x66: place(p.at(1) - 1, n - 1)
        case 0x49: tab(n)
        case 0x4A:
            cursor.pending = false
            switch p.raw(0) {
            case 0: erase(cursor.y, cursor.x..<columns); for y in (cursor.y + 1)..<max(rows, cursor.y + 1) { erase(y, 0..<columns) }
            case 1: for y in 0..<cursor.y { erase(y, 0..<columns) }; erase(cursor.y, 0..<cursor.x + 1)
            case 2: for y in 0..<rows { erase(y, 0..<columns) }
            case 3: clearHistory()
            default: break
            }
        case 0x4B:
            cursor.pending = false
            switch p.raw(0) {
            case 0: erase(cursor.y, cursor.x..<columns)
            case 1: erase(cursor.y, 0..<cursor.x + 1)
            case 2: erase(cursor.y, 0..<columns)
            default: break
            }
        case 0x4C: if (top...bottom).contains(cursor.y) { scrollDown(n, from: cursor.y); cursor.pending = false }
        case 0x4D: if (top...bottom).contains(cursor.y) { scrollUpKeeping(n, from: cursor.y); cursor.pending = false }
        case 0x50: cursor.pending = false; deleteCells(n)
        case 0x53: scrollUp(n)
        case 0x54: if p.count <= 1 { scrollDown(n) }
        case 0x58: cursor.pending = false; erase(cursor.y, cursor.x..<min(cursor.x + n, columns))
        case 0x5A: for _ in 0..<min(n, columns) { repeat { cursor.x -= 1 } while cursor.x > 0 && !tabs.contains(cursor.x); cursor.x = max(cursor.x, 0) }; cursor.pending = false
        case 0x62: if let u = lastPrinted { for _ in 0..<min(n, columns * rows) { text(u) } }
        case 0x63: if p.raw(0) == 0 { send("\u{1B}[?62;22c") }
        case 0x64: cursor.y = min((originMode ? top : 0) + n - 1, originMode ? bottom : rows - 1); cursor.pending = false
        case 0x67: if p.raw(0) == 0 { tabs.remove(cursor.x) } else if p.raw(0) == 3 { tabs = [] }
        case 0x68, 0x6C: for i in 0..<p.count { if p.raw(i) == 4 { insertMode = final == 0x68 } else if p.raw(i) == 20 { newlineMode = final == 0x68 } }
        case 0x6D: setStyle(p)
        case 0x6E:
            if p.raw(0) == 5 { send("\u{1B}[0n") }
            if p.raw(0) == 6 { send("\u{1B}[\(cursor.y - (originMode ? top : 0) + 1);\(cursor.x + 1)R") }
        case 0x72:
            let t = p.at(0) - 1, b = min(p.at(1, rows), rows) - 1
            if t < b { top = t; bottom = b; place(0, 0) }
        case 0x73: saved = cursor
        case 0x75: restoreCursor()
        case 0x74: if p.raw(0) == 18 { send("\u{1B}[8;\(rows);\(columns)t") }
        default: break
        }
    }

    /// Deleting lines must not put them in the history, even at the top of the screen.
    private func scrollUpKeeping(_ n: Int, from t: Int) {
        for _ in 0..<min(n, bottom - t + 1) { screen.remove(at: t); screen.insert(freshLine(), at: bottom) }
    }

    private func softReset() {
        cursorVisible = true; originMode = false; insertMode = false; autowrap = true; applicationCursorKeys = false; applicationKeypad = false
        top = 0; bottom = rows - 1; cursor.style = CellStyle(); cursor.graphics = [false, false]; cursor.charset = 0; saved = Cursor()
    }

    private func setCursorShape(_ n: Int) {
        guard n > 0 else { cursorShape = nil; cursorBlinks = nil; return }
        cursorShape = n <= 2 ? .block : n <= 4 ? .underline : .beam
        cursorBlinks = n % 2 == 1
    }

    private func privateCSI(_ final: UInt8, _ p: Params, _ prefix: UInt8, _ middle: [UInt8]) {
        if prefix == 0x3E {
            if final == 0x63 { send("\u{1B}[>1;400;0c") }
            if final == 0x71 { send("\u{1B}P>|Tessera Terminal 0.7\u{1B}\\") }
            return
        }
        guard prefix == 0x3F else { return }
        if middle == [0x24], final == 0x70 { send("\u{1B}[?\(p.raw(0));\(modeState(p.raw(0)))$y"); return }
        switch final {
        case 0x68, 0x6C: for i in 0..<p.count { setMode(p.raw(i), final == 0x68) }
        case 0x4A: csi(final, p, nil, [])
        case 0x4B: csi(final, p, nil, [])
        case 0x6E: if p.raw(0) == 6 { send("\u{1B}[?\(cursor.y + 1);\(cursor.x + 1)R") }
        default: break
        }
    }

    private func modeState(_ n: Int) -> Int {
        let on: Bool
        switch n {
        case 1: on = applicationCursorKeys
        case 6: on = originMode
        case 7: on = autowrap
        case 25: on = cursorVisible
        case 1000: on = mouseMode == .press
        case 1002: on = mouseMode == .drag
        case 1003: on = mouseMode == .all
        case 1004: on = reportsFocus
        case 1006: on = mouseSGR
        case 1007: on = alternateScroll
        case 1049, 47, 1047: on = isAlternate
        case 2004: on = bracketedPaste
        case 2026: on = isSynchronizing
        default: return 0
        }
        return on ? 1 : 2
    }

    private func setMode(_ n: Int, _ on: Bool) {
        switch n {
        case 1: applicationCursorKeys = on
        case 5: if reverseScreen != on { reverseScreen = on; touchAll() }
        case 6: originMode = on; place(0, 0)
        case 7: autowrap = on; if !on { cursor.pending = false }
        case 12: cursorBlinks = on
        case 25: cursorVisible = on
        case 1000: mouseMode = on ? .press : .off
        case 1002: mouseMode = on ? .drag : .off
        case 1003: mouseMode = on ? .all : .off
        case 1004: reportsFocus = on
        case 1006: mouseSGR = on
        case 1007: alternateScroll = on
        case 47, 1047: useAlternate(on, clear: n == 1047 && !on)
        case 1048: if on { saved = cursor } else { restoreCursor() }
        case 1049:
            if on { saved = cursor; useAlternate(true, clear: true) } else { useAlternate(false, clear: false); restoreCursor() }
        case 2004: bracketedPaste = on
        case 2026: isSynchronizing = on
        default: break
        }
    }

    private func useAlternate(_ on: Bool, clear: Bool) {
        guard on != isAlternate else { return }
        if on {
            other = screen
            screen = (0..<rows).map { _ in freshLine() }
            swap(&saved, &savedOther)
        } else {
            screen = other
            other = []
            swap(&saved, &savedOther)
        }
        isAlternate = on
        cursor.pending = false
        touchAll()
    }

    private func setStyle(_ p: Params) {
        guard p.count > 0 else { cursor.style = CellStyle(); return }
        var i = 0
        func color(_ v: [Int]) -> TermColor? {
            // 38:2::r:g:b or 38:2:r:g:b or 38:5:n, all in one parameter
            if v.count > 2 {
                if v[1] == 5 { return .palette(max(v[2], 0)) }
                if v[1] == 2 { let c = v.suffix(3).map { max($0, 0) }; return v.count >= 5 ? .rgb(c[0], c[1], c[2]) : nil }
                return nil
            }
            // 38;5;n or 38;2;r;g;b, spread over several
            if p.raw(i + 1) == 5, i + 2 < p.count { i += 2; return .palette(p.raw(i)) }
            if p.raw(i + 1) == 2, i + 4 < p.count { i += 4; return .rgb(p.raw(i - 2), p.raw(i - 1), p.raw(i)) }
            i = p.count
            return nil
        }
        let underlines: CellStyle.Flags = [.underline, .doubleUnderline, .curly]
        while i < p.count {
            let v = p.values[i], n = max(v.first ?? 0, 0)
            switch n {
            case 0: cursor.style = CellStyle()
            case 1: cursor.style.flags.insert(.bold)
            case 2: cursor.style.flags.insert(.dim)
            case 3: cursor.style.flags.insert(.italic)
            case 4:
                cursor.style.flags.subtract(underlines)
                switch v.count > 1 ? v[1] : 1 {
                case 0: break
                case 2: cursor.style.flags.insert(.doubleUnderline)
                case 3: cursor.style.flags.insert(.curly)
                default: cursor.style.flags.insert(.underline)
                }
            case 5, 6: cursor.style.flags.insert(.blink)
            case 7: cursor.style.flags.insert(.inverse)
            case 8: cursor.style.flags.insert(.hidden)
            case 9: cursor.style.flags.insert(.strike)
            case 21: cursor.style.flags.subtract(underlines); cursor.style.flags.insert(.doubleUnderline)
            case 22: cursor.style.flags.subtract([.bold, .dim])
            case 23: cursor.style.flags.remove(.italic)
            case 24: cursor.style.flags.subtract(underlines)
            case 25: cursor.style.flags.remove(.blink)
            case 27: cursor.style.flags.remove(.inverse)
            case 28: cursor.style.flags.remove(.hidden)
            case 29: cursor.style.flags.remove(.strike)
            case 30...37: cursor.style.fg = .palette(n - 30)
            case 38: if let c = color(v) { cursor.style.fg = c }
            case 39: cursor.style.fg = .normal
            case 40...47: cursor.style.bg = .palette(n - 40)
            case 48: if let c = color(v) { cursor.style.bg = c }
            case 49: cursor.style.bg = .normal
            case 58: if let c = color(v) { cursor.style.line = c }
            case 59: cursor.style.line = .normal
            case 90...97: cursor.style.fg = .palette(n - 82)
            case 100...107: cursor.style.bg = .palette(n - 92)
            default: break
            }
            i += 1
        }
    }

    private func send(_ s: String) { reply(Array(s.utf8)) }

    // MARK: Pictures

    func apc(_ text: [UInt8]) { if text.first == 0x47 { kittyGraphics(text) } }
    func sendGraphics(_ s: String) { send("\u{1B}_G\(s)\u{1B}\\") }

    func store(_ data: Data, raw: [Int]?) -> Int {
        lastImage += 1
        images[lastImage] = TermImage(id: lastImage, data: data, raw: raw)
        // Old ones make way: a program could go on sending them forever.
        var total = images.values.reduce(0) { $0 + $1.data.count }
        for id in images.keys.sorted() where total > 192 << 20 && id != lastImage { total -= images.removeValue(forKey: id)?.data.count ?? 0 }
        return lastImage
    }

    func put(_ p: ImagePlace, moves: Bool) {
        screen[cursor.y].images.append(p)
        touch(cursor.y)
        tallest = max(tallest, p.rows)
        guard moves else { return }
        let x = cursor.x
        for _ in 1..<max(p.rows, 1) { lineFeed() }
        cursor.x = min(x + p.columns, columns - 1)
    }

    /// nil takes all of them off the screen.
    func removeImages(named id: Int?) {
        let image = id.flatMap { named[$0] }
        if id != nil, image == nil { return }
        for y in screen.indices where !screen[y].images.isEmpty { screen[y].images.removeAll { image == nil || $0.image == image }; touch(y) }
    }

    // MARK: Operating system commands

    func dcs(_ text: [UInt8]) {
        // XTGETTCAP: "not known" is a proper answer, silence makes some programs wait.
        if text.starts(with: [0x2B, 0x71]) { send("\u{1B}P0+r\u{1B}\\") }
    }

    func osc(_ bytes: [UInt8]) {
        if bytes.starts(with: Array("1337;File=".utf8)) { inlineFile(bytes); return }
        let parts = String(decoding: bytes, as: UTF8.self).split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false)
        guard let code = parts.first.flatMap({ Int($0) }) else { return }
        let arg = parts.count > 1 ? String(parts[1]) : ""
        switch code {
        case 0, 2:
            title = String(arg.unicodeScalars.filter { $0.value >= 32 && $0.value != 127 }.prefix(300).map(Character.init))
            onTitle(title)
        case 7: directory = URL(string: arg).flatMap { $0.isFileURL ? $0.path : nil } ?? directory
        case 4:
            let f = arg.split(separator: ";", omittingEmptySubsequences: false).map(String.init)
            var i = 0
            while i + 1 < f.count { if let n = Int(f[i]), (0...255).contains(n) { colorCommand("4;\(n)", n, f[i + 1]) }; i += 2 }
        case 10, 11, 12: colorCommand("\(code)", 246 + code, arg)
        case 104:
            if arg.isEmpty { palette = palette.filter { $0.key > 255 } } else { for n in arg.split(separator: ";").compactMap({ Int($0) }) { palette[n] = nil } }
            touchAll()
        case 110, 111, 112: palette[146 + code] = nil; touchAll()
        case 52:
            let f = arg.split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false)
            if f.count == 2, f[1] != "?", let d = Data(base64Encoded: String(f[1])) { onCopy(String(decoding: d, as: UTF8.self)) }
        default: break
        }
    }

    private func colorCommand(_ name: String, _ index: Int, _ value: String) {
        if value == "?" {
            guard let c = palette[index] ?? colorLookup(index) else { return }
            func part(_ v: Int) -> String { let h = String(v & 255, radix: 16); let t = h.count < 2 ? "0" + h : h; return t + t }
            send("\u{1B}]\(name);rgb:\(part(c >> 16))/\(part(c >> 8))/\(part(c))\u{1B}\\")
        } else if let c = Self.parseColor(value) { palette[index] = c; touchAll() }
    }

    /// "#rrggbb", "#rgb" or X11's "rgb:rr/gg/bb" with one to four digits each.
    public static func parseColor(_ s: String) -> Int? {
        if s.hasPrefix("#") {
            let h = s.dropFirst()
            if h.count == 6 { return Int(h, radix: 16) }
            if h.count == 3, let v = Int(h, radix: 16) { return (v >> 8 & 15) * 17 << 16 | (v >> 4 & 15) * 17 << 8 | (v & 15) * 17 }
            return nil
        }
        guard s.hasPrefix("rgb:") else { return nil }
        let p = s.dropFirst(4).split(separator: "/").map { part -> Int? in
            guard (1...4).contains(part.count), let v = Int(part, radix: 16) else { return nil }
            return v * 255 / ((1 << (4 * part.count)) - 1)
        }
        guard p.count == 3, let r = p[0], let g = p[1], let b = p[2] else { return nil }
        return r << 16 | g << 8 | b
    }

    // MARK: Resizing

    /// Changes the size. Long lines on the main screen are laid out again instead of being cut off.
    public func resize(columns newColumns: Int, rows newRows: Int) {
        let c = max(newColumns, 2), r = max(newRows, 1)
        guard c != columns || r != rows else { return }
        if isAlternate {
            // Full-screen programs redraw themselves; only the main screen underneath needs care.
            let alt = cursor
            swap(&screen, &other)
            cursor = savedOther
            reflow(c, r)
            savedOther = cursor
            swap(&screen, &other)
            cursor = alt
            for y in screen.indices { fit(&screen[y], c) }
            while screen.count > r { if cursor.y > 0, cursor.y >= r { screen.removeFirst(); cursor.y -= 1 } else { screen.removeLast() } }
            while screen.count < r { screen.append(TermLine(c)) }
        } else {
            reflow(c, r)
        }
        columns = c; rows = r
        top = 0; bottom = r - 1
        cursor.x = min(cursor.x, c - 1); cursor.y = min(max(cursor.y, 0), r - 1)
        if cursor.x < c - 1 { cursor.pending = false }
        saved.x = min(saved.x, c - 1); saved.y = min(saved.y, r - 1)
        touchAll()
        trimHistory()
    }

    private func fit(_ l: inout TermLine, _ c: Int) {
        if l.cells.count > c {
            if l.cells[c].width == 0 { l.cells[c - 1] = TermCell() }
            l.cells.removeLast(l.cells.count - c)
            l.wrapped = false
        } else if l.cells.count < c { l.cells += Array(repeating: TermCell(), count: c - l.cells.count) }
    }

    private func reflow(_ c: Int, _ r: Int) {
        let width = screen.first?.cells.count ?? columns
        let last = max(screen.lastIndex { $0.used > 0 } ?? 0, cursor.y)
        let kept = Array(screen[0...min(last, screen.count - 1)])
        guard c != width else {
            // Only the height changed: lines move between the screen and the history.
            var all = history + kept
            let y = history.count + cursor.y
            split(&all, cursorAt: y, c, r)
            return
        }
        var out: [TermLine] = [], cursorLine = 0, cursorX = cursor.x, pending = false
        var logical: [TermCell] = [], mark: Int?, pictures: [ImagePlace] = []
        func flush() {
            // The cursor keeps its own column, even past the end of the text.
            if let m = mark, m > logical.count { logical += Array(repeating: TermCell(), count: m - logical.count) }
            var i = 0, placed = false
            repeat {
                var line = TermLine(c), n = 0
                while n < c, i + n < logical.count {
                    if logical[i + n].width == 2, n == c - 1 { line.cells[n] = .filler; break }
                    line.cells[n] = logical[i + n]
                    n += 1
                }
                if let m = mark, !placed, m >= i, m < i + max(n, 1) || i + n >= logical.count {
                    placed = true
                    cursorLine = out.count
                    cursorX = min(m - i, c - 1)
                    pending = m - i >= c
                }
                i += n
                line.wrapped = i < logical.count
                clock += 1
                line.stamp = clock
                line.images = pictures.filter { $0.x < c }
                pictures = []
                out.append(line)
                if n == 0 { break }
            } while i < logical.count
            logical = []
            mark = nil
        }
        let all = history + kept, here = history.count + cursor.y
        for (n, l) in all.enumerated() {
            pictures += l.images
            if n == here { mark = logical.count + cursor.x + (cursor.pending ? 1 : 0) }
            if l.wrapped, n < all.count - 1 { logical += l.cells.last?.code == 0 ? l.cells.dropLast() : l.cells[...] }
            else { logical += l.cells[0..<l.used]; flush() }
        }
        if !logical.isEmpty || mark != nil { flush() }
        cursor.x = cursorX
        cursor.pending = pending
        split(&out, cursorAt: cursorLine, c, r)
    }

    /// Divides lines between history and a screen of `r` lines, keeping the cursor visible.
    private func split(_ all: inout [TermLine], cursorAt line: Int, _ c: Int, _ r: Int) {
        let start = max(all.count - r, 0), first = min(start, line)
        history = Array(all[0..<first])
        var s = Array(all[first..<min(first + r, all.count)])
        while s.count < r { s.append(TermLine(c)) }
        screen = s
        cursor.y = line - first
        if historyLimit == 0 { dropped += history.count; history = [] }
    }
}
