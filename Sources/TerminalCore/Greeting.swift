import Foundation

/// The summary at the top of a new window, and what `tesserafetch` prints.
public enum Greeting {
    /// A picture next to the facts, ready to be sent to a terminal.
    public struct Picture: Sendable {
        public enum Language: Sendable { case iterm, kitty }
        public var data: Data
        public var language: Language
        public init(data: Data, language: Language = .iterm) { self.data = data; self.language = language }

        func sequence(columns: Int, rows: Int) -> String {
            let text = data.base64EncodedString()
            guard language == .kitty else { return "\u{1B}]1337;File=inline=1;size=\(data.count);width=\(columns);height=\(rows);preserveAspectRatio=1;doNotMoveCursor=1:\(text)\u{07}" }
            var out = "", rest = text[...], first = true
            while !rest.isEmpty {
                let part = rest.prefix(4096)
                rest = rest.dropFirst(4096)
                out += "\u{1B}_G" + (first ? "a=T,f=100,q=2,C=1,c=\(columns),r=\(rows)," : "") + "m=\(rest.isEmpty ? 0 : 1);\(part)\u{1B}\\"
                first = false
            }
            return out
        }
    }

    private static let art: [[(String, Int)]] = [
        [("▄▄▄▄▄▄▄▄", 4), ("▄▄▄▄", 5)],
        [("████████", 4), ("████", 5)],
        [("████████", 4), ("▀▀▀▀", 5)],
        [("████████", 4), ("▄▄▄▄", 6)],
        [("▀▀▀▀▀▀▀▀", 4), ("████", 6)],
        [("▄▄▄▄", 2), ("▄▄▄", 3), ("████", 6)],
        [("████", 2), ("███", 3), ("████", 6)],
        [("▀▀▀▀", 2), ("▀▀▀", 3), ("▀▀▀▀", 6)],
    ]

    public static func text(title: String, facts: [(name: String, value: String)], note: String? = nil, columns: Int, picture: Picture? = nil, rows wanted: Int? = nil, cell: (width: Double, height: Double) = (8, 17)) -> String {
        let reset = "\u{1B}[0m", facts = facts.filter { !$0.value.isEmpty }
        func clean(_ s: String) -> String { String(String.UnicodeScalarView(s.unicodeScalars.filter { $0.value >= 32 && !(0x7F..<0xA0).contains($0.value) })) }
        let names = (facts.map(\.name.count).max() ?? 0) + 2

        // The picture is as tall as the text beside it, unless that makes it too wide.
        var left = columns >= 52 ? 13 : 0, tall = art.count, shows = false
        if let picture, let size = ImageHeader.size(picture.data) {
            let shape = Double(size.width) / Double(size.height) * cell.height / cell.width, most = Double(max(columns - names - 24, min(columns - 2, 30)))
            var h = Double(min(max(wanted ?? max(facts.count + 4, 10), 3), 60)), w = h * shape
            if w > most { h *= most / w; w = most }
            left = max(Int(w.rounded()), 2)
            tall = max(Int(h.rounded()), 1)
            shows = true
        }
        // No room for both side by side: the picture goes on top.
        let beside = left > 0 && columns - left - 5 - names >= 12, room = columns - (beside ? left + 5 : 2) - names

        var side = ["\u{1B}[1;34m" + String(clean(title).prefix(max(room + names, 1))) + reset]
        side += facts.map { f in
            let value = clean(f.value), short = value.count > room ? String(value.prefix(max(room - 1, 1))) + "…" : value
            return "\u{1B}[35m" + f.name.padding(toLength: names, withPad: " ", startingAt: 0) + reset + short
        }
        side += ["", (1...6).map { "\u{1B}[3\($0)m● " }.joined() + reset]

        var out = "\r\n"
        let height = max(side.count, beside ? tall : 0)
        if shows, let picture {
            // Makes room first. A picture can't be put on lines that don't exist yet.
            let need = beside ? height : tall
            out += String(repeating: "\n", count: need) + "\u{1B}[\(need)A\r " + picture.sequence(columns: left, rows: tall) + "\r"
            if !beside { out += "\u{1B}[\(tall)B" }
        }
        for i in 0..<height {
            if beside, shows { out += "\u{1B}[\(left + 4)C" }
            else if beside { out += " " + (i < art.count ? art[i].map { "\u{1B}[3\($0.1)m\($0.0)" }.joined(separator: " ") + reset : String(repeating: " ", count: 13)) + "   " }
            else { out += " " }
            out += (i < side.count ? side[i] : "") + "\r\n"
        }
        if let note { out += "\r\n \u{1B}[33m" + clean(note) + reset + "\r\n" }
        return out + "\r\n"
    }
}
