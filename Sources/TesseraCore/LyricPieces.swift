import Foundation

/// A few words that are shown together, big, while they're sung.
public struct LyricPiece: Equatable, Sendable, Identifiable {
    public struct Word: Equatable, Sendable { public var text: String, start: Double }
    public var id: Int, line: Int
    public var start: Double, end: Double
    public var words: [Word]
    public var text: String { words.map(\.text).joined(separator: " ") }

    /// The word being sung, or nil before the first one.
    public func word(at time: Double) -> Int? { words.lastIndex { $0.start <= time } }
}

public enum LyricPieces {
    /// Cuts lines into pieces of at most `most` words, 0 for whole lines.
    ///
    /// Songs only say when a line starts. How the words lie in it is worked out: long words take longer than short
    /// ones, and nobody sings slower than a certain speed just because the next line is far away.
    public static func cut(_ lyrics: Lyrics, words most: Int, speed: Double = 1) -> [LyricPiece] {
        guard lyrics.isTimed else { return [] }
        var out: [LyricPiece] = []
        for (i, line) in lyrics.lines.enumerated() {
            let texts = line.words.isEmpty ? line.text.split(whereSeparator: \.isWhitespace).map(String.init) : line.words.map(\.text)
            guard !texts.isEmpty else { continue }
            let next = i + 1 < lyrics.lines.count ? lyrics.lines[i + 1].time : line.time + 8
            let room = max(next - line.time, 0.1), weights = texts.map(weight), all = weights.reduce(0, +)
            let sung = min(room * 0.94, max(all * 0.062 / max(speed, 0.1), 0.35))
            var words: [LyricPiece.Word] = [], at = line.time
            for (k, t) in texts.enumerated() {
                words.append(.init(text: t, start: line.words.isEmpty ? at : line.words[k].time))
                at += sung * weights[k] / all
            }
            // The last words stay a moment, and then make room for the music.
            let done = line.words.isEmpty ? line.time + sung : (words.last?.start ?? line.time) + 0.6
            let end = min(next, done + 2.2), groups = group(texts, most)
            var k = 0
            for (n, size) in groups.enumerated() {
                let part = Array(words[k..<(k + size)])
                k += size
                out.append(LyricPiece(id: out.count, line: i, start: n == 0 ? line.time : part[0].start, end: n == groups.count - 1 ? max(end, part[0].start + 0.05) : words[k].start, words: part))
            }
        }
        return out
    }

    /// When the next line starts, for a press on "it's being sung now".
    public static func nextLine(after time: Double, in pieces: [LyricPiece]) -> Double? {
        let now = pieces.last { $0.start <= time }?.line ?? -1
        return pieces.first { $0.line > now }?.start
    }

    /// The piece on show at a time. nil while there's only music.
    public static func index(at time: Double, in pieces: [LyricPiece]) -> Int? {
        var low = 0, high = pieces.count
        while low < high { let mid = (low + high) / 2; if pieces[mid].start <= time { low = mid + 1 } else { high = mid } }
        guard low > 0, time < pieces[low - 1].end else { return nil }
        return low - 1
    }

    /// Roughly how long a word takes: its letters and the breath after it.
    static func weight(_ word: String) -> Double {
        let letters = Double(word.filter { $0.isLetter || $0.isNumber }.count)
        return max(letters, 1) + 1.4 + (ends(word) ? 1.6 : 0)
    }

    private static func ends(_ word: String) -> Bool { word.last.map { ",.;:!?…،؛؟".contains($0) } ?? false }

    /// How many words go together. A comma ends a piece, and one last short word isn't left alone.
    static func group(_ words: [String], _ most: Int) -> [Int] {
        guard most > 0, words.count > 1 else { return [words.count] }
        var out: [Int] = [], now = 0, letters = 0
        for (i, w) in words.enumerated() {
            if now > 0, letters + w.count > 9 * most + 4 { out.append(now); now = 0; letters = 0 }
            now += 1
            letters += w.count + 1
            if now == most || (ends(w) && i < words.count - 1) { out.append(now); now = 0; letters = 0 }
        }
        if now > 0 { out.append(now) }
        if most > 1, out.count > 1, out.last == 1, let before = out.dropLast().last, before < most + 1, words[words.count - 1].count <= 3, !ends(words[words.count - 2]) { out.removeLast(); out[out.count - 1] += 1 }
        return out
    }
}

/// Puts words into lines so that they're as big as the window allows. No word is ever broken in two.
public enum LyricFit {
    public struct Layout: Equatable, Sendable { public var size: Double, rows: [Range<Int>] }

    /// `widths` are for letters of size 1, and so are `space` and `height`, the height of a line.
    public static func fit(widths: [Double], space: Double, height: Double, width: Double, tall: Double, most: Double) -> Layout {
        guard !widths.isEmpty, width > 0, tall > 0 else { return Layout(size: 0, rows: []) }
        var best = Layout(size: 0, rows: [])
        for n in 1...min(widths.count, 6) {
            // The narrowest that still takes n rows.
            var low = widths.max() ?? 0, high = widths.reduce(0, +) + space * Double(widths.count - 1)
            for _ in 0..<24 { let mid = (low + high) / 2; if rows(widths, space, mid).count <= n { high = mid } else { low = mid } }
            let r = rows(widths, space, high), size = min(width / max(high, 0.001), tall / (height * Double(r.count)), most)
            if size > best.size * 1.02 { best = Layout(size: size, rows: r) }
        }
        return best
    }

    private static func rows(_ widths: [Double], _ space: Double, _ limit: Double) -> [Range<Int>] {
        var out: [Range<Int>] = [], first = 0, now = 0.0
        for (i, w) in widths.enumerated() {
            let next = i == first ? w : now + space + w
            if i > first, next > limit + 1e-6 { out.append(first..<i); first = i; now = w } else { now = next }
        }
        out.append(first..<widths.count)
        return out
    }
}
