import Foundation

/// The words of a song with the time each line starts, from lrclib.net, which needs no account.
public struct Lyrics: Equatable, Sendable, Codable {
    public struct Word: Equatable, Sendable, Codable { public var time: Double, text: String }
    public struct Line: Equatable, Sendable, Identifiable, Codable {
        public var id: Int, time: Double, text: String
        /// Some songs also say when every word is sung.
        public var words: [Word] = []
    }
    public var lines: [Line] = []
    /// false: only the words are known, not when they're sung.
    public var isTimed = false
    public var isInstrumental = false

    /// `[mm:ss.xx] words`, the usual format. One line can have several times.
    public init(timed text: String) {
        var found: [(Double, String)] = []
        for raw in text.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n") {
            var rest = Substring(raw), times: [Double] = []
            while rest.first == "[", let end = rest.firstIndex(of: "]") {
                let parts = rest[rest.index(after: rest.startIndex)..<end].split(separator: ":")
                guard parts.count == 2, let m = Double(parts[0]), let s = Double(parts[1]), m >= 0, s >= 0 else { break }
                times.append(m * 60 + s)
                rest = rest[rest.index(after: end)...]
            }
            let words = rest.trimmingCharacters(in: .whitespaces)
            found += times.map { ($0, words) }
        }
        lines = found.enumerated().sorted { ($0.element.0, $0.offset) < ($1.element.0, $1.offset) }.enumerated().map { i, e in
            let words = Self.words(e.element.1)
            return Line(id: i, time: e.element.0, text: words.isEmpty ? e.element.1 : words.map(\.text).joined(separator: " "), words: words)
        }
        isTimed = !lines.isEmpty
    }

    /// `<mm:ss.xx> word <mm:ss.xx> word`
    private static func words(_ text: String) -> [Word] {
        guard text.contains("<") else { return [] }
        var out: [Word] = []
        for part in text.components(separatedBy: "<").dropFirst() {
            let f = part.components(separatedBy: ">"), t = f[0].split(separator: ":")
            guard f.count == 2, t.count == 2, let m = Double(t[0]), let s = Double(t[1]) else { return [] }
            let word = f[1].trimmingCharacters(in: .whitespaces)
            if !word.isEmpty { out.append(Word(time: m * 60 + s, text: word)) }
        }
        return out
    }

    public init(plain text: String) {
        lines = text.components(separatedBy: "\n").enumerated().map { Line(id: $0.offset, time: 0, text: $0.element.trimmingCharacters(in: .whitespaces)) }
        while lines.last?.text.isEmpty == true { lines.removeLast() }
    }

    /// The line being sung, or nil before the first one.
    public func line(at time: Double) -> Int? {
        guard isTimed, let next = lines.firstIndex(where: { $0.time > time }) else { return isTimed ? lines.indices.last : nil }
        return next > 0 ? next - 1 : nil
    }

    // MARK: Where they can come from

    /// Places that play songs, not just videos. Elsewhere there's nothing sensible to look up.
    public static func supports(source: String) -> Bool {
        let s = source.lowercased()
        return ["spotify", "soundcloud", "music", "deezer", "tidal", "anghami"].contains { s.contains($0) }
    }

    /// Titles come with extras that no list of songs has.
    public static func clean(title: String, artist: String) -> (title: String, artist: String) {
        var t = title, a = artist
        let extras = #"\s*[\(\[][^\)\]]*(official|video|audio|lyric|visuali|remaster|prod|free|feat|ft\.|hd|hq|explicit)[^\)\]]*[\)\]]"#
        t = t.replacingOccurrences(of: extras, with: "", options: [.regularExpression, .caseInsensitive])
        t = t.replacingOccurrences(of: #"\s+(feat\.?|ft\.?)\s.*$"#, with: "", options: [.regularExpression, .caseInsensitive])
        // On SoundCloud the uploader is often not the singer, whose name is in the title.
        if let r = t.range(of: " - ") {
            let first = t[..<r.lowerBound].trimmingCharacters(in: .whitespaces), second = t[r.upperBound...].trimmingCharacters(in: .whitespaces)
            if second.range(of: #"^(\d{4} )?remaster"#, options: [.regularExpression, .caseInsensitive]) != nil { t = first }
            else if !first.isEmpty, !second.isEmpty { if second.caseInsensitiveCompare(a) == .orderedSame { t = first } else { a = first; t = second } }
        }
        return (t.trimmingCharacters(in: .whitespaces), a.trimmingCharacters(in: .whitespaces))
    }

    public static func searchURL(title: String, artist: String) -> URL? {
        guard !title.isEmpty else { return nil }
        var c = URLComponents(string: "https://lrclib.net/api/search")
        c?.queryItems = [URLQueryItem(name: "track_name", value: title)] + (artist.isEmpty ? [] : [URLQueryItem(name: "artist_name", value: artist)])
        return c?.url
    }

    /// The best hit: with times if there is one, and closest to the length of what's playing.
    public static func best(from data: Data, seconds: Double?) -> Lyrics? {
        struct Hit: Decodable { var duration: Double?, instrumental: Bool?, plainLyrics: String?, syncedLyrics: String? }
        guard let all = try? JSONDecoder().decode([Hit].self, from: data) else { return nil }
        func off(_ h: Hit) -> Double { seconds.flatMap { s in h.duration.map { abs($0 - s) } } ?? 0 }
        // A version of another length is sung at other times.
        let near = all.filter { off($0) <= 12 }.sorted { off($0) < off($1) }
        if let t = near.first(where: { !($0.syncedLyrics ?? "").isEmpty })?.syncedLyrics { let l = Lyrics(timed: t); if l.isTimed { return l } }
        if let p = (near + all).first(where: { !($0.plainLyrics ?? "").isEmpty })?.plainLyrics { return Lyrics(plain: p) }
        if near.contains(where: { $0.instrumental == true }) { var l = Lyrics(plain: ""); l.isInstrumental = true; return l }
        return nil
    }
}
