import Foundation

/// Words you add to a song yourself, and when each line is sung. Tap along and every line gets its time.
public struct LyricsDraft: Equatable, Sendable {
    public struct Row: Equatable, Sendable, Identifiable {
        public var id: Int, text: String, time: Double?
        /// Between two verses. Nobody sings it, so it needs no time.
        public var isBreak: Bool { text.isEmpty }
    }
    public private(set) var rows: [Row] = []
    /// The line that gets the next time.
    public private(set) var next = 0

    public init() {}
    /// Plain words, or lines that start with their times like `[01:02.50]`.
    public init(_ text: String) { set(text) }
    public init(_ lyrics: Lyrics) { rows = lyrics.lines.enumerated().map { Row(id: $0.offset, text: $0.element.text, time: lyrics.isTimed ? $0.element.time : nil) }; toFirstOpen() }

    public var words: String { rows.map(\.text).joined(separator: "\n") }
    public var isEmpty: Bool { !rows.contains { !$0.isBreak } }
    /// How many lines have their time, and how many need one.
    public var done: Int { rows.filter { !$0.isBreak && $0.time != nil }.count }
    public var all: Int { rows.filter { !$0.isBreak }.count }

    /// Other words. Lines that are still there keep their times.
    public mutating func set(_ text: String) {
        var new: [Row] = []
        for raw in text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").components(separatedBy: "\n").prefix(2000) {
            var rest = Substring(raw.trimmingCharacters(in: .whitespaces)), times: [Double] = [], isNote = false
            while rest.first == "[", let end = rest.firstIndex(of: "]") {
                let inside = String(rest[rest.index(after: rest.startIndex)..<end])
                guard let t = Self.seconds(inside), inside.contains(":") else {
                    // `[ar:Somebody]` and the like are about the file, not words.
                    if inside.range(of: "^(ar|ti|al|by|offset|length|re|ve|au|la|tool):", options: [.regularExpression, .caseInsensitive]) != nil { isNote = true }
                    break
                }
                times.append(t)
                rest = rest[rest.index(after: end)...].drop { $0 == " " }
            }
            if isNote { continue }
            let line = String(String(rest).trimmingCharacters(in: .whitespaces).prefix(400))
            if times.isEmpty { new.append(Row(id: 0, text: line, time: nil)) } else { new += times.map { Row(id: 0, text: line, time: $0) } }
        }
        while new.first?.isBreak == true { new.removeFirst() }
        while new.last?.isBreak == true { new.removeLast() }
        // One line with several times stands for all of them, so the order comes from the times.
        if new.allSatisfy({ $0.time != nil }) { new = new.enumerated().sorted { ($0.element.time!, $0.offset) < ($1.element.time!, $1.offset) }.map(\.element) }
        // Everything that wasn't touched is still the same line.
        var gone = Set<Int>(), added = Set<Int>()
        for change in new.map(\.text).difference(from: rows.map(\.text)) {
            switch change {
            case .remove(let i, _, _): gone.insert(i)
            case .insert(let i, _, _): added.insert(i)
            }
        }
        for (i, j) in zip(new.indices.filter { !added.contains($0) }, rows.indices.filter { !gone.contains($0) }) where new[i].time == nil { new[i].time = rows[j].time }
        for i in new.indices { new[i].id = i }
        rows = new
        toFirstOpen()
    }

    private mutating func toFirstOpen() { next = rows.firstIndex { !$0.isBreak && $0.time == nil } ?? rows.count }

    /// "This line starts now", and on to the one after it.
    public mutating func stamp(_ time: Double) {
        guard rows.indices.contains(next) else { return }
        rows[next].time = max((time * 100).rounded() / 100, 0)
        next += 1
        while next < rows.count, rows[next].isBreak { next += 1 }
    }
    /// The last one was wrong: back to it, without a time.
    public mutating func back() {
        guard let i = rows[..<min(next, rows.count)].lastIndex(where: { !$0.isBreak }) else { return }
        rows[i].time = nil
        next = i
    }
    public mutating func pick(_ i: Int) { if rows.indices.contains(i), !rows[i].isBreak { next = i } }
    public mutating func set(_ time: Double?, at i: Int) { if rows.indices.contains(i) { rows[i].time = time.map { max(($0 * 100).rounded() / 100, 0) } } }
    public mutating func clearTimes() { for i in rows.indices { rows[i].time = nil }; toFirstOpen() }

    /// Ready for the song. A few lines without a time get one between their neighbours; without any, it's just words.
    public func lyrics() -> Lyrics {
        guard done > 0 else { return Lyrics(plain: words) }
        var sung = rows.filter { !$0.isBreak || $0.time != nil }
        let known = sung.indices.filter { sung[$0].time != nil }
        for i in sung.indices where sung[i].time == nil {
            let a = known.last { $0 < i }, b = known.first { $0 > i }
            switch (a, b) {
            case (let a?, let b?): sung[i].time = sung[a].time! + (sung[b].time! - sung[a].time!) * Double(i - a) / Double(b - a)
            case (let a?, nil): sung[i].time = sung[a].time! + Double(i - a) * 3
            case (nil, let b?): sung[i].time = max(sung[b].time! - Double(b - i) * 3, 0)
            default: break
            }
        }
        return Lyrics(timed: sung.map { "[" + Self.stamp($0.time ?? 0) + "] " + $0.text }.joined(separator: "\n"))
    }

    /// 62.5 → "1:02.50"
    public static func stamp(_ t: Double) -> String {
        let c = Int((max(t, 0) * 100).rounded())
        return "\(c / 6000):" + String(format: "%02d.%02d", c / 100 % 60, c % 100)
    }
    /// "1:02.5", "62.5" or "1:02" → 62.5
    public static func seconds(_ text: String) -> Double? {
        let p = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".").split(separator: ":", omittingEmptySubsequences: false)
        guard (1...2).contains(p.count), p.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isASCII && ($0.isNumber || $0 == ".") } }) else { return nil }
        let n = p.compactMap { Double($0) }
        guard n.count == p.count, n.last! < (n.count == 2 ? 60 : 36000), n.first! < 36000 else { return nil }
        return n.count == 2 ? n[0] * 60 + n[1] : n[0]
    }
}

public enum MacName {
    /// "MacBook Pro (14-inch, Nov 2023)" → "MacBook Pro". The size and the date stay out of it.
    public static func short(_ full: String) -> String {
        String(full.prefix { $0 != "(" }).trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\0")))
    }
    public static func system(_ version: String) -> String {
        let names = ["14": "Sonoma", "15": "Sequoia", "26": "Tahoe"]
        return (names[String(version.prefix { $0 != "." })].map { $0 + " " } ?? "") + version
    }
    /// "MacBookPro16,1" → "MacBook Pro". Newer ones are only called "Mac15,6".
    public static func from(model: String) -> String {
        var out = ""
        for c in model.prefix(while: { !$0.isNumber }) {
            if c.isUppercase, let last = out.last, last.isLowercase, out != "Mac", out != "i" { out += " " }
            out.append(c)
        }
        return out.isEmpty ? "Mac" : out.replacingOccurrences(of: "Macmini", with: "Mac mini").replacingOccurrences(of: "MacPro", with: "Mac Pro")
    }
    /// Whether the drawing has a keyboard or a stand.
    public static func isLaptop(_ name: String) -> Bool { !["imac", "mini", "studio", "mac pro"].contains { name.lowercased().contains($0) } }
}
