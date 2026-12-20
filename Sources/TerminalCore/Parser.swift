import Foundation

/// What the parser recognises. `Terminal` carries it out.
protocol ParserTarget: AnyObject {
    func text(_ scalar: Unicode.Scalar)
    /// Plain ASCII in bulk, by far the most common case.
    func ascii(_ bytes: ArraySlice<UInt8>)
    func control(_ byte: UInt8)
    func escape(_ final: UInt8, _ intermediates: [UInt8])
    func csi(_ final: UInt8, _ params: Params, _ prefix: UInt8?, _ intermediates: [UInt8])
    func osc(_ text: [UInt8])
    func dcs(_ text: [UInt8])
    func apc(_ text: [UInt8])
}

/// CSI parameters. `4:3` style sub-parameters stay attached to the number they follow.
struct Params {
    var values: [[Int]] = []
    var count: Int { values.count }
    /// Missing and zero both mean "use the default", as terminals have always done.
    func at(_ i: Int, _ fallback: Int = 1) -> Int { i < values.count && (values[i].first ?? -1) > 0 ? values[i][0] : fallback }
    func raw(_ i: Int) -> Int { i < values.count ? max(values[i].first ?? 0, 0) : 0 }
}

/// The state machine every VT-style terminal shares, after Paul Williams' description of the DEC VT500 parser.
struct Parser {
    private enum State { case ground, escape, escapeMiddle, csi, csiIgnore, osc, oscEscape, dcs, dcsEscape, apc, apcEscape, skip, skipEscape }
    private var state = State.ground
    private var params = Params()
    private var current: [Int] = []
    private var number = -1
    private var prefix: UInt8?
    private var middle: [UInt8] = []
    private var buffer: [UInt8] = []
    private var need = 0, partial: UInt32 = 0, least: UInt32 = 0
    private static let limit = 1 << 20
    /// Pictures arrive in one piece, and those are bigger than anything else.
    private static let pictures = 64 << 20, picture = Array("1337;File=".utf8)
    private var room = limit

    mutating func feed(_ bytes: [UInt8], to t: ParserTarget) {
        var i = 0
        let n = bytes.count
        while i < n {
            let b = bytes[i]
            if state == .ground, need == 0, b >= 0x20, b < 0x7F {
                var j = i + 1
                while j < n, bytes[j] >= 0x20, bytes[j] < 0x7F { j += 1 }
                t.ascii(bytes[i..<j])
                i = j
                continue
            }
            if state == .osc || state == .apc, b >= 0x20, buffer.count >= Self.picture.count {
                // Long strings are copied in one go.
                var j = i + 1
                while j < n, bytes[j] >= 0x20 { j += 1 }
                buffer += bytes[i..<min(j, i + max(room - buffer.count, 0))]
                i = j
                continue
            }
            step(b, t)
            i += 1
        }
    }

    private mutating func begin(_ s: State) {
        state = s
        params = Params(); current = []; number = -1; prefix = nil; middle = []
        buffer = []
        room = Self.limit
    }

    private mutating func endNumber() { current.append(number); number = -1 }
    private mutating func endParam() { endNumber(); if params.values.count < 32 { params.values.append(current) }; current = [] }

    private mutating func step(_ b: UInt8, _ t: ParserTarget) {
        // CAN and SUB cancel whatever is going on; ESC starts over, except inside strings, where it may end them.
        if b == 0x18 || b == 0x1A { state = .ground; need = 0; return }
        switch state {
        case .ground: ground(b, t)
        case .escape:
            switch b {
            case 0x1B: begin(.escape)
            case 0x5B: begin(.csi)
            case 0x5D: begin(.osc)
            case 0x50: begin(.dcs)
            case 0x5F: begin(.apc)
            case 0x58, 0x5E: begin(.skip)
            case 0x20...0x2F: middle.append(b); state = .escapeMiddle
            case 0x30...0x7E: state = .ground; t.escape(b, [])
            case 0..<0x20: t.control(b)
            default: state = .ground
            }
        case .escapeMiddle:
            switch b {
            case 0x1B: begin(.escape)
            case 0x20...0x2F: if middle.count < 4 { middle.append(b) }
            case 0x30...0x7E: state = .ground; t.escape(b, middle)
            case 0..<0x20: t.control(b)
            default: state = .ground
            }
        case .csi:
            switch b {
            case 0x1B: begin(.escape)
            case 0x30...0x39:
                if !middle.isEmpty { state = .csiIgnore; return }
                number = min(max(number, 0) * 10 + Int(b - 0x30), 99_999)
            case 0x3A: endNumber()
            case 0x3B: endParam()
            case 0x3C...0x3F: if params.values.isEmpty, current.isEmpty, number < 0, prefix == nil { prefix = b } else { state = .csiIgnore }
            case 0x20...0x2F: if middle.count < 4 { middle.append(b) }
            case 0x40...0x7E:
                if number >= 0 || !current.isEmpty || !params.values.isEmpty { endParam() }
                state = .ground
                t.csi(b, params, prefix, middle)
            case 0..<0x20: t.control(b)
            default: break
            }
        case .csiIgnore:
            if b == 0x1B { begin(.escape) } else if (0x40...0x7E).contains(b) { state = .ground } else if b < 0x20 { t.control(b) }
        case .osc, .dcs, .apc:
            if b == 0x07, state == .osc { state = .ground; t.osc(buffer) }
            else if b == 0x1B { state = state == .osc ? .oscEscape : state == .apc ? .apcEscape : .dcsEscape }
            else if buffer.count < room {
                buffer.append(b)
                if buffer.count == Self.picture.count, state == .osc, buffer == Self.picture { room = Self.pictures }
            }
        case .oscEscape, .dcsEscape, .apcEscape:
            let from = state, text = buffer
            if b == 0x5C { state = .ground } else { begin(.escape) }
            if from == .oscEscape { t.osc(text) } else if from == .apcEscape { t.apc(text) } else { t.dcs(text) }
            if b != 0x5C { step(b, t) }
        case .skip: if b == 0x1B { state = .skipEscape } else if b == 0x07 { state = .ground }
        case .skipEscape: if b == 0x5C { state = .ground } else { begin(.escape); step(b, t) }
        }
    }

    private mutating func ground(_ b: UInt8, _ t: ParserTarget) {
        if need > 0 {
            if b & 0xC0 == 0x80 {
                partial = partial << 6 | UInt32(b & 0x3F)
                need -= 1
                if need == 0 { t.text(partial >= least ? Unicode.Scalar(partial) ?? "\u{FFFD}" : "\u{FFFD}") }
                return
            }
            need = 0
            t.text("\u{FFFD}")
        }
        switch b {
        case 0x1B: begin(.escape)
        case 0..<0x20: t.control(b)
        case 0x20..<0x7F: t.text(Unicode.Scalar(b))
        case 0x7F: break
        case 0xC2...0xDF: need = 1; partial = UInt32(b & 0x1F); least = 0x80
        case 0xE0...0xEF: need = 2; partial = UInt32(b & 0x0F); least = 0x800
        case 0xF0...0xF4: need = 3; partial = UInt32(b & 0x07); least = 0x10000
        default: t.text("\u{FFFD}")
        }
    }
}
