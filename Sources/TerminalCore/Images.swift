import Foundation

/// A picture a program sent, as it arrived: PNG, JPEG, GIF and so on, or bare pixels.
public struct TermImage: Equatable, Sendable {
    public let id: Int
    public let data: Data
    /// For bare pixels: width, height and bytes per pixel (3 or 4).
    public let raw: [Int]?
}

/// Where a picture sits. It belongs to the line its top is on, so it scrolls along with the text.
public struct ImagePlace: Equatable, Sendable {
    public let image: Int
    public let x: Int, columns: Int, rows: Int
}

public enum ImageHeader {
    /// Width and height in pixels, read from the first bytes of a PNG, GIF, JPEG, BMP or WebP.
    public static func size(_ d: Data) -> (width: Int, height: Int)? {
        let b = [UInt8](d.prefix(1 << 18))
        guard b.count > 26 else { return nil }
        func big(_ i: Int, _ n: Int) -> Int { b[i..<i + n].reduce(0) { $0 << 8 | Int($1) } }
        func little(_ i: Int, _ n: Int) -> Int { b[i..<i + n].reversed().reduce(0) { $0 << 8 | Int($1) } }
        func sane(_ w: Int, _ h: Int) -> (Int, Int)? { (1...30_000).contains(w) && (1...30_000).contains(h) ? (w, h) : nil }
        if b.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return sane(big(16, 4), big(20, 4)) }
        if b.starts(with: [0x47, 0x49, 0x46, 0x38]) { return sane(little(6, 2), little(8, 2)) }
        if b.starts(with: [0x42, 0x4D]) { return sane(little(18, 4), little(22, 4)) }
        if b.starts(with: [0x52, 0x49, 0x46, 0x46]), b.count > 30, b[8..<12].elementsEqual([0x57, 0x45, 0x42, 0x50]) {
            if b[15] == 0x58 { return sane(little(24, 3) + 1, little(27, 3) + 1) }
            if b[15] == 0x4C { let v = little(21, 4); return sane(v & 0x3FFF + 1, v >> 14 & 0x3FFF + 1) }
            return sane(little(26, 2) & 0x3FFF, little(28, 2) & 0x3FFF)
        }
        if b.starts(with: [0xFF, 0xD8]) {
            var i = 2
            while i + 9 < b.count, b[i] == 0xFF {
                let m = b[i + 1]
                if m == 0xFF { i += 1; continue }
                if (0xC0...0xCF).contains(m), m != 0xC4, m != 0xC8, m != 0xCC { return sane(big(i + 7, 2), big(i + 5, 2)) }
                i += 2 + big(i + 2, 2)
            }
        }
        return nil
    }
}

/// The two ways programs send pictures: iTerm2's `OSC 1337 File` and kitty's graphics commands, both only with the
/// picture itself inside. kitty can also name a file to read. That's refused: printing a text file must never open another one.
extension Terminal {
    func inlineFile(_ bytes: [UInt8]) {
        guard let colon = bytes.firstIndex(of: 0x3A) else { return }
        var o: [String: String] = [:]
        for part in String(decoding: bytes[10..<max(colon, 10)], as: UTF8.self).split(separator: ";") {
            let f = part.split(separator: "=", maxSplits: 1).map(String.init)
            if f.count == 2 { o[f[0]] = f[1] }
        }
        guard o["inline"] == "1", let data = Data(base64Encoded: Data(bytes[(colon + 1)...]), options: .ignoreUnknownCharacters), let size = ImageHeader.size(data) else { return }
        func cells(_ v: String?, _ cell: Double, _ all: Int) -> Int? {
            guard let v, v != "auto" else { return nil }
            if v.hasSuffix("px") { return Double(v.dropLast(2)).map { Int(min(max($0 / cell, 1), 1000).rounded(.up)) } }
            if v.hasSuffix("%") { return Double(v.dropLast()).map { Int(min(max($0, 1), 100) / 100 * Double(all)) } }
            return Int(v).map { min(max($0, 1), 1000) }
        }
        show(store(data, raw: nil), size, columns: cells(o["width"], cellSize.width, columns), rows: cells(o["height"], cellSize.height, rows), moves: o["doNotMoveCursor"] != "1")
    }

    func kittyGraphics(_ bytes: [UInt8]) {
        let cut = bytes.firstIndex(of: 0x3B) ?? bytes.endIndex
        var o: [String: String] = [:]
        for part in String(decoding: bytes[1..<max(cut, 1)], as: UTF8.self).split(separator: ",") {
            let f = part.split(separator: "=", maxSplits: 1).map(String.init)
            if f.count == 2 { o[f[0]] = f[1] }
        }
        let payload = cut < bytes.endIndex ? bytes[(cut + 1)...] : []
        // Later parts of a picture only carry "m".
        if var p = pendingImage {
            p.data += payload
            pendingImage = nil
            if o["m"] == "1", p.data.count < 64 << 20 { pendingImage = p; return }
            o = p.options
            finishKitty(o, p.data)
            return
        }
        if o["m"] == "1" { pendingImage = (o, Array(payload)); return }
        finishKitty(o, Array(payload))
    }

    private func finishKitty(_ o: [String: String], _ payload: [UInt8]) {
        let id = o["i"].flatMap { Int($0) }, quiet = Int(o["q"] ?? "") ?? 0
        func answer(_ text: String) { if let id, quiet == 0 || (quiet == 1 && text != "OK") { sendGraphics("i=\(id);\(text)") } }
        func number(_ k: String) -> Int? { o[k].flatMap { Int($0) }.flatMap { $0 > 0 ? min($0, 30_000) : nil } }
        let action = o["a"] ?? "t"
        if action == "d" { removeImages(named: ["i", "I"].contains(o["d"] ?? "a") ? id : nil); return }
        if action == "p" {
            guard let id, let known = named[id], let image = images[known] else { answer("ENOENT:no such picture"); return }
            show(known, pixels(image) ?? (1, 1), columns: number("c"), rows: number("r"), moves: o["C"] != "1")
            answer("OK")
            return
        }
        guard (o["t"] ?? "d") == "d" else { answer("EINVAL:only pictures sent directly"); return }
        guard o["o"] == nil, let data = Data(base64Encoded: Data(payload), options: .ignoreUnknownCharacters) else { answer("EINVAL:can't read this"); return }
        var raw: [Int]?, size: (width: Int, height: Int)?
        switch o["f"] ?? "32" {
        case "100": size = ImageHeader.size(data)
        case let f where f == "24" || f == "32":
            let bytes = f == "24" ? 3 : 4
            if let w = number("s"), let h = number("v"), data.count >= w * h * bytes { raw = [w, h, bytes]; size = (w, h) }
        default: break
        }
        guard let size else { answer("EINVAL:can't read this"); return }
        // Only asking whether this would work.
        if action == "q" { answer("OK"); return }
        let new = store(data, raw: raw)
        if let id { named[id] = new }
        if action == "T" { show(new, size, columns: number("c"), rows: number("r"), moves: o["C"] != "1") }
        answer("OK")
    }

    private func pixels(_ i: TermImage) -> (width: Int, height: Int)? { i.raw.map { ($0[0], $0[1]) } ?? ImageHeader.size(i.data) }

    /// Puts a picture at the cursor. What isn't given follows from its own proportions, and it never gets wider than the window.
    private func show(_ image: Int, _ size: (width: Int, height: Int), columns c: Int?, rows r: Int?, moves: Bool) {
        let shape = Double(size.width) / Double(size.height) * cellSize.height / cellSize.width   // in cells
        var w = Double(c ?? 0), h = Double(r ?? 0)
        if c == nil, r == nil { w = max(Double(size.width) / cellSize.width / 2, 1); h = w / shape } else if c == nil { w = h * shape } else if r == nil { h = w / shape }
        let room = Double(columns - cursor.x)
        if w > room { h *= room / w; w = room }
        if h > 400 { w *= 400 / h; h = 400 }
        put(ImagePlace(image: image, x: cursor.x, columns: max(Int(w.rounded()), 1), rows: max(Int(h.rounded()), 1)), moves: moves)
    }
}
