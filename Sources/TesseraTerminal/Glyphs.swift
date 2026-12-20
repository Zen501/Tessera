import AppKit
import CoreGraphics
import CoreText
import Foundation
import TerminalCore

extension CGColor {
    static func hex(_ c: Int, _ alpha: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat(c >> 16 & 255) / 255, green: CGFloat(c >> 8 & 255) / 255, blue: CGFloat(c & 255) / 255, alpha: alpha)
    }
}

extension NSColor {
    static func hex(_ c: Int, _ alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat(c >> 16 & 255) / 255, green: CGFloat(c >> 8 & 255) / 255, blue: CGFloat(c & 255) / 255, alpha: alpha)
    }
}

/// The four faces of the terminal's font and the size of a cell.
@MainActor
final class FontSet {
    let faces: [NSFont]
    let cell: CGSize
    /// From the top of the cell down to the line letters stand on.
    let baseline: CGFloat
    let scale: CGFloat
    var pixel: CGFloat { 1 / scale }

    init(_ c: TerminalConfig, size: CGFloat, scale: CGFloat) {
        self.scale = scale
        let manager = NSFontManager.shared
        func find(_ name: String, bold: Bool, italic: Bool) -> NSFont? {
            guard !name.isEmpty, name != "monospace", name != "auto" else { return nil }
            var traits: NSFontTraitMask = []
            if bold { traits.insert(.boldFontMask) }
            if italic { traits.insert(.italicFontMask) }
            // kitty accepts a family or the full name of one face.
            if let f = manager.font(withFamily: name, traits: traits, weight: bold ? 9 : 5, size: size) { return f }
            return NSFont(name: name, size: size) ?? NSFont(name: name.replacingOccurrences(of: " ", with: "-"), size: size)
        }
        let family = c.text("font_family")
        let regular = find(family, bold: false, italic: false) ?? NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
        func face(bold: Bool, italic: Bool) -> NSFont {
            if bold, !italic, let f = find(c.text("bold_font"), bold: true, italic: false) { return f }
            if italic, !bold, let f = find(c.text("italic_font"), bold: false, italic: true) { return f }
            var f = find(family, bold: bold, italic: italic) ?? NSFont.monospacedSystemFont(ofSize: size, weight: bold ? .bold : .regular)
            if italic, !manager.traits(of: f).contains(.italicFontMask) {
                f = manager.convert(f, toHaveTrait: .italicFontMask)
                // A font without an italic gets its letters slanted.
                if !manager.traits(of: f).contains(.italicFontMask) {
                    var slant = CGAffineTransform(a: 1, b: 0, c: 0.2, d: 1, tx: 0, ty: 0)
                    f = CTFontCreateCopyWithAttributes(f as CTFont, size, &slant, nil) as NSFont
                }
            }
            return f
        }
        // Prompt icons come from a Nerd Font. If one is installed, use it for whatever the chosen font lacks.
        let symbols = Self.iconFamily.map { NSFontDescriptor(fontAttributes: [.family: $0]) }
        faces = [regular, face(bold: true, italic: false), face(bold: false, italic: true), face(bold: true, italic: true)].map { f in
            guard let symbols else { return f }
            return NSFont(descriptor: f.fontDescriptor.addingAttributes([.cascadeList: [symbols]]), size: size) ?? f
        }

        let ct = regular as CTFont
        var character: UniChar = 77, glyph = CGGlyph(0), advance = CGSize.zero
        CTFontGetGlyphsForCharacters(ct, &character, &glyph, 1)
        CTFontGetAdvancesForGlyphs(ct, .horizontal, &glyph, &advance, 1)
        func up(_ v: CGFloat) -> CGFloat { (v * scale).rounded(.up) / scale }
        let ascent = CTFontGetAscent(ct), natural = ascent + CTFontGetDescent(ct) + CTFontGetLeading(ct)
        let height = up(natural * CGFloat(c.number("line_height")))
        cell = CGSize(width: max((advance.width * scale).rounded() / scale, 2), height: max(height, 4))
        baseline = ((ascent + (height - natural) / 2) * scale).rounded() / scale
    }

    private static let iconFamily: String? = {
        let all = NSFontManager.shared.availableFontFamilies
        return all.first { $0 == "Symbols Nerd Font Mono" } ?? all.first { $0.hasSuffix("Nerd Font Mono") } ?? all.first { $0.contains("Nerd Font") }
    }()
}

/// Which colour a cell ends up with.
struct Inks {
    var scheme: Scheme
    var palette: [Int: Int] = [:]
    var reversed = false

    var background: Int { palette[257] ?? scheme.background }
    var foreground: Int { palette[256] ?? scheme.foreground }
    var cursor: Int { palette[258] ?? scheme.cursor }

    private func resolve(_ c: TermColor) -> Int? {
        if let n = c.index { return palette[n] ?? scheme.color(n) }
        return c.hex
    }

    /// No background means the window shows through.
    func of(_ s: CellStyle) -> (text: Int, back: Int?) {
        var text = resolve(s.fg) ?? foreground, back = resolve(s.bg)
        if s.flags.contains(.inverse) != reversed { (text, back) = (back ?? background, text) }
        if s.flags.contains(.dim) { text = Scheme.mix(text, back ?? background, 0.45) }
        return (text, back)
    }
    func line(_ s: CellStyle) -> Int { resolve(s.line) ?? of(s).text }
}

/// Draws one line of text into a picture.
@MainActor
struct RowPainter {
    let fonts: FontSet
    let inks: Inks

    /// Room above and below for letters that reach outside their cell.
    var overhang: CGFloat { (fonts.cell.height * 0.2 * fonts.scale).rounded(.up) / fonts.scale }

    private static let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    func paint(_ line: TermLine, _ terminal: Terminal) -> CGImage? {
        let cell = fonts.cell, scale = fonts.scale, over = overhang
        let size = CGSize(width: cell.width * CGFloat(line.cells.count), height: cell.height + over * 2)
        guard let ctx = CGContext(data: nil, width: Int((size.width * scale).rounded()), height: Int((size.height * scale).rounded()), bitsPerComponent: 8, bytesPerRow: 0,
                                  space: Self.space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        ctx.setAllowsFontSubpixelPositioning(true)
        ctx.setShouldSubpixelPositionFonts(false)
        ctx.setShouldSmoothFonts(false)

        let cells = line.cells, top = size.height - over
        /// From a top-left origin to the picture's bottom-left one.
        func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect { CGRect(x: x, y: top - y - h, width: w, height: h) }

        var x = 0
        while x < cells.count {
            let back = inks.of(cells[x].style).back, start = x
            while x < cells.count, inks.of(cells[x].style).back == back { x += 1 }
            if let back {
                ctx.setFillColor(.hex(back))
                ctx.fill(rect(CGFloat(start) * cell.width, 0, CGFloat(x - start) * cell.width, cell.height))
            }
        }

        x = 0
        while x < cells.count {
            let style = cells[x].style, start = x
            var run: [(text: String, column: Int, width: Int)] = []
            let ink = CGColor.hex(inks.of(style).text)
            func flush() { if !run.isEmpty { draw(run, style, ink, ctx, top, cells); run = [] } }
            while x < cells.count, cells[x].style == style {
                let c = cells[x]
                defer { x += 1 }
                if c.width == 0 { continue }
                if BoxDrawing.covers(c.code) {
                    flush()
                    if !style.flags.contains(.hidden) { shape(c.code, CGFloat(x) * cell.width, ink, ctx, top) }
                } else if Self.isRightToLeft(c.code, terminal) {
                    flush()
                    // Words keep their letters joined, so the whole phrase is drawn at once.
                    var end = x + 1, look = x + 1
                    while look < cells.count, cells[look].style == style {
                        if Self.isRightToLeft(cells[look].code, terminal) { end = look + 1 } else if cells[look].code != 32 { break }
                        look += 1
                    }
                    if !style.flags.contains(.hidden) { phrase(cells[x..<end].map(terminal.text(of:)).joined(), x, end - x, style, ink, ctx, top) }
                    x = end - 1
                } else { run.append((terminal.text(of: c), x, Int(c.width))) }
            }
            flush()
            decorate(style, CGFloat(start) * cell.width, CGFloat(x - start) * cell.width, ctx, rect)
        }
        return ctx.makeImage()
    }

    private static func isRightToLeft(_ code: UInt32, _ t: Terminal) -> Bool {
        // Letters with marks on them live in the terminal's table; the letter comes first.
        let c = code & 0x8000_0000 == 0 ? code : t.text(of: code).unicodeScalars.first?.value ?? 0
        return (0x0590...0x08FF).contains(c) || (0xFB1D...0xFDFF).contains(c) || (0xFE70...0xFEFC).contains(c)
    }

    private func font(_ s: CellStyle) -> NSFont { fonts.faces[(s.flags.contains(.bold) ? 1 : 0) + (s.flags.contains(.italic) ? 2 : 0)] }

    private func draw(_ run: [(text: String, column: Int, width: Int)], _ style: CellStyle, _ ink: CGColor, _ ctx: CGContext, _ top: CGFloat, _ cells: [TermCell]) {
        guard !style.flags.contains(.hidden), run.contains(where: { $0.text != " " && !$0.text.isEmpty }) else { return }
        let cell = fonts.cell
        var text = "", owner: [Int] = []
        for (i, r) in run.enumerated() { text += r.text; owner += Array(repeating: i, count: r.text.utf16.count) }
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font(style)]) as CFAttributedString)
        ctx.setFillColor(ink)
        ctx.textMatrix = .identity
        let y = top - fonts.baseline, main = CTFontGetAdvanceOf(font(style))

        for piece in (CTLineGetGlyphRuns(line) as? [CTRun]) ?? [] {
            let n = CTRunGetGlyphCount(piece), all = CFRange(location: 0, length: 0)
            guard n > 0 else { continue }
            var glyphs = [CGGlyph](repeating: 0, count: n), places = [CGPoint](repeating: .zero, count: n)
            var advances = [CGSize](repeating: .zero, count: n), indices = [CFIndex](repeating: 0, count: n)
            CTRunGetGlyphs(piece, all, &glyphs); CTRunGetPositions(piece, all, &places)
            CTRunGetAdvances(piece, all, &advances); CTRunGetStringIndices(piece, all, &indices)
            guard let value = (CTRunGetAttributes(piece) as NSDictionary)[kCTFontAttributeName as String] else { continue }
            let face = value as! CTFont

            // Every glyph goes exactly on its own cell, whatever width the font thinks it has.
            var i = 0, batch: [CGGlyph] = [], at: [CGPoint] = []
            while i < n {
                let who = owner[min(max(indices[i], 0), owner.count - 1)], r = run[who]
                var j = i + 1, width = advances[i].width
                while j < n, owner[min(max(indices[j], 0), owner.count - 1)] == who { width += advances[j].width; j += 1 }
                let room = CGFloat(r.width) * cell.width
                var x = CGFloat(r.column) * cell.width
                let foreign = abs(width - main) > 0.6 || r.width > 1
                let nextIsEmpty = r.column + r.width >= cells.count || cells[r.column + r.width].isBlank
                if foreign, width > room * 1.05, !(nextIsEmpty && width < room + cell.width) {
                    // Too wide for its cell: make it fit.
                    let k = room / width
                    ctx.saveGState()
                    ctx.translateBy(x: x, y: y + cell.height * (1 - k) * 0.25)
                    ctx.scaleBy(x: k, y: k)
                    let g = Array(glyphs[i..<j]), p = places[i..<j].map { CGPoint(x: $0.x - places[i].x, y: $0.y) }
                    CTFontDrawGlyphs(face, g, p, g.count, ctx)
                    ctx.restoreGState()
                } else {
                    if foreign, width < room { x += (room - width) / 2 }
                    for k in i..<j {
                        batch.append(glyphs[k])
                        at.append(CGPoint(x: x + places[k].x - places[i].x, y: y + places[k].y))
                    }
                }
                i = j
            }
            if !batch.isEmpty { CTFontDrawGlyphs(face, batch, at, batch.count, ctx) }
        }
    }

    private func CTFontGetAdvanceOf(_ f: NSFont) -> CGFloat {
        var c: UniChar = 77, g = CGGlyph(0), a = CGSize.zero
        CTFontGetGlyphsForCharacters(f as CTFont, &c, &g, 1)
        CTFontGetAdvancesForGlyphs(f as CTFont, .horizontal, &g, &a, 1)
        return a.width
    }

    private func phrase(_ text: String, _ column: Int, _ columns: Int, _ style: CellStyle, _ ink: CGColor, _ ctx: CGContext, _ top: CGFloat) {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font(style), .foregroundColor: NSColor(cgColor: ink) ?? .white]) as CFAttributedString)
        let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)), room = CGFloat(columns) * fonts.cell.width
        guard width > 0 else { return }
        let k = min(1, room / width)
        ctx.saveGState()
        ctx.textMatrix = .identity
        ctx.translateBy(x: CGFloat(column) * fonts.cell.width + (room - width * k) / 2, y: top - fonts.baseline)
        ctx.scaleBy(x: k, y: 1)
        ctx.textPosition = .zero
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }

    private func shape(_ code: UInt32, _ x: CGFloat, _ ink: CGColor, _ ctx: CGContext, _ top: CGFloat) {
        ctx.setFillColor(ink)
        ctx.setStrokeColor(ink)
        func p(_ q: CGPoint) -> CGPoint { CGPoint(x: x + q.x, y: top - q.y) }
        for part in BoxDrawing.parts(code, fonts.cell, pixel: fonts.pixel) {
            switch part {
            case .fill(let r, let alpha):
                ctx.setAlpha(alpha)
                ctx.fill(CGRect(x: x + r.minX, y: top - r.maxY, width: r.width, height: r.height))
                ctx.setAlpha(1)
            case .polygon(let q):
                ctx.addLines(between: q.map(p))
                ctx.fillPath()
            case .line(let q, let w):
                ctx.setLineWidth(w)
                ctx.addLines(between: q.map(p))
                ctx.strokePath()
            case .curve(let a, let c, let b, let w):
                ctx.setLineWidth(w)
                ctx.move(to: p(a))
                ctx.addQuadCurve(to: p(b), control: p(c))
                ctx.strokePath()
            }
        }
    }

    private func decorate(_ s: CellStyle, _ x: CGFloat, _ w: CGFloat, _ ctx: CGContext, _ rect: (CGFloat, CGFloat, CGFloat, CGFloat) -> CGRect) {
        let marks = s.flags.intersection([.underline, .doubleUnderline, .curly, .strike])
        guard !marks.isEmpty else { return }
        let px = fonts.pixel, t = max(px, (fonts.cell.height / 18 * fonts.scale).rounded() / fonts.scale), y = min(fonts.baseline + t * 1.5, fonts.cell.height - t)
        ctx.setFillColor(.hex(inks.line(s)))
        if marks.contains(.underline) || marks.contains(.doubleUnderline) { ctx.fill(rect(x, y, w, t)) }
        if marks.contains(.doubleUnderline) { ctx.fill(rect(x, y - t * 2, w, t)) }
        if marks.contains(.curly) {
            ctx.setStrokeColor(.hex(inks.line(s)))
            ctx.setLineWidth(t)
            let middle = rect(x, y - t, w, t * 2).midY, wave = fonts.cell.width / 2
            ctx.saveGState()
            ctx.clip(to: rect(x, y - t * 3, w, t * 6))
            ctx.move(to: CGPoint(x: x, y: middle))
            var at = x, up = true
            while at < x + w {
                ctx.addQuadCurve(to: CGPoint(x: at + wave, y: middle), control: CGPoint(x: at + wave / 2, y: middle + (up ? t * 2.4 : -t * 2.4)))
                at += wave
                up.toggle()
            }
            ctx.strokePath()
            ctx.restoreGState()
        }
        if marks.contains(.strike) {
            ctx.setFillColor(.hex(inks.of(s).text))
            ctx.fill(rect(x, fonts.baseline * 0.68, w, t))
        }
    }
}
