import Foundation

/// A song or video you saved. The file is Tessera's own copy.
public struct Track: Codable, Equatable, Sendable, Identifiable {
    public var id: String, title: String, artist: String
    /// Names inside the music folder.
    public var file: String, cover: String?
    public var isVideo: Bool, seconds: Double, added: Date
    public init(id: String = UUID().uuidString, title: String, artist: String = "", file: String, cover: String? = nil, isVideo: Bool = false, seconds: Double = 0, added: Date = Date()) {
        self.id = id; self.title = title; self.artist = artist; self.file = file; self.cover = cover; self.isVideo = isVideo; self.seconds = seconds; self.added = added
    }
}

public struct MusicLibrary: Codable, Equatable, Sendable {
    public enum Repeat: String, Codable, Sendable, CaseIterable { case none, all, one }
    /// Newest first.
    public private(set) var tracks: [Track] = []
    public var shuffles = false
    public var repeats = Repeat.none
    public var volume = 0.8
    public init() {}

    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        tracks = (try? c.decode([Track].self, forKey: .tracks)) ?? []
        shuffles = (try? c.decode(Bool.self, forKey: .shuffles)) ?? false
        repeats = (try? c.decode(Repeat.self, forKey: .repeats)) ?? .none
        volume = min(max((try? c.decode(Double.self, forKey: .volume)) ?? 0.8, 0), 1)
        // A file name must never lead out of the folder, even if somebody changed the list by hand.
        tracks.removeAll { !Self.isSafe($0.file) }
        for i in tracks.indices { if let v = tracks[i].cover, !Self.isSafe(v) { tracks[i].cover = nil } }
    }

    static func isSafe(_ name: String) -> Bool { !name.isEmpty && !name.contains("/") && !name.hasPrefix(".") && !name.contains("\0") }

    public subscript(_ id: String?) -> Track? { tracks.first { $0.id == id } }
    public mutating func add(_ t: Track) { if Self.isSafe(t.file), self[t.id] == nil { tracks.insert(t, at: 0) } }
    @discardableResult
    public mutating func remove(_ id: String) -> Track? { tracks.firstIndex { $0.id == id }.map { tracks.remove(at: $0) } }

    /// An empty name keeps the old one; an artist may be empty.
    public mutating func rename(_ id: String, title: String, artist: String) {
        guard let i = tracks.firstIndex(where: { $0.id == id }) else { return }
        let t = Self.tidy(title)
        if !t.isEmpty { tracks[i].title = t }
        tracks[i].artist = Self.tidy(artist)
    }
    public mutating func setCover(_ id: String, _ name: String?) {
        guard let i = tracks.firstIndex(where: { $0.id == id }), name.map(Self.isSafe) ?? true else { return }
        tracks[i].cover = name
    }
    private static func tidy(_ s: String) -> String { String(s.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(200)) }

    public func found(_ words: String) -> [Track] {
        let w = words.lowercased().split(whereSeparator: \.isWhitespace)
        guard !w.isEmpty else { return tracks }
        return tracks.filter { t in let all = (t.title + " " + t.artist).lowercased(); return w.allSatisfy { all.contains($0) } }
    }

    /// What comes after this one. `ended`: the song is over by itself, so "repeat one" counts.
    public func after(_ id: String?, by step: Int = 1, ended: Bool = false, random: (Int) -> Int = { Int.random(in: 0..<$0) }) -> Track? {
        guard !tracks.isEmpty else { return nil }
        guard let i = tracks.firstIndex(where: { $0.id == id }) else { return tracks[0] }
        if ended, repeats == .one { return tracks[i] }
        if shuffles, step > 0, tracks.count > 1 {
            let n = random(tracks.count - 1)
            return tracks[n < i ? n : n + 1]
        }
        let n = i + step
        if tracks.indices.contains(n) { return tracks[n] }
        // The end of the list: stops there, unless it goes round. The buttons always go round.
        return ended && repeats == .none ? nil : tracks[(n % tracks.count + tracks.count) % tracks.count]
    }

    // MARK: Files

    public static let sounds = ["mp3", "m4a", "aac", "wav", "aif", "aiff", "flac"], videos = ["mp4", "m4v", "mov"]
    public static func takes(_ name: String) -> Bool { (sounds + videos).contains((name as NSString).pathExtension.lowercased()) }

    /// "Somebody - Something [x7Yb-2kQz_1].mp3" → Something, Somebody
    public static func guess(_ file: String) -> (title: String, artist: String) {
        var s = (file as NSString).deletingPathExtension.replacingOccurrences(of: "_", with: " ")
        if let r = s.range(of: #"\s*[\[(][A-Za-z0-9 -]{11}[\])]$"#, options: .regularExpression), !s[r].dropFirst().contains(where: { $0 == " " }) || s[r].contains("-") { s.removeSubrange(r) }
        if let r = s.range(of: #"^\d{1,3}[ .)-]+(?=\D)"#, options: .regularExpression) { s.removeSubrange(r) }
        for line in [" - ", " – ", " — "] {
            if let r = s.range(of: line) { return (tidy(String(s[r.upperBound...])), tidy(String(s[..<r.lowerBound]))) }
        }
        return (tidy(s), "")
    }

    /// 3:07, or 1:02:09
    public static func clock(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        let s = Int(min(seconds, 359_999)), two = { (n: Int) in n < 10 ? "0\(n)" : "\(n)" }
        return s >= 3600 ? "\(s / 3600):\(two(s / 60 % 60)):\(two(s % 60))" : "\(s / 60):\(two(s % 60))"
    }
}

/// Writes the name, artist and cover into an mp3, the way every player reads them (ID3 2.3).
public enum ID3 {
    public static func tagged(_ mp3: Data, title: String, artist: String, cover: Data?) -> Data {
        let d = Data(mp3), old = head(d)
        var body = d.dropFirst(old.length)
        // The old short tag at the end would still say the old name.
        if body.count > 128, Array(body.suffix(128).prefix(3)) == Array("TAG".utf8) { body = body.dropLast(128) }
        var frames = Data()
        frames.append(text("TIT2", title))
        if !artist.isEmpty { frames.append(text("TPE1", artist)) }
        if let cover, let kind = kind(cover) {
            var f = Data([0]) + Data(kind.utf8)
            f.append(contentsOf: [0, 3, 0])
            f.append(cover)
            frames.append(frame("APIC", f))
        }
        // The album, the year and the like stay.
        for (id, data) in old.frames where !["TIT2", "TPE1", "APIC"].contains(id) { frames.append(frame(id, data)) }
        var out = Data("ID3".utf8)
        out.append(contentsOf: [3, 0, 0])
        let n = frames.count
        out.append(contentsOf: [UInt8(n >> 21 & 127), UInt8(n >> 14 & 127), UInt8(n >> 7 & 127), UInt8(n & 127)])
        return out + frames + body
    }

    public static func kind(_ picture: Data) -> String? {
        let b = Array(picture.prefix(4))
        if b.starts(with: [0xFF, 0xD8, 0xFF]) { return "image/jpeg" }
        return b == [0x89, 0x50, 0x4E, 0x47] ? "image/png" : nil
    }

    /// How long the tag at the start is, and what's in it if it's written the simple way.
    static func head(_ d: Data) -> (length: Int, frames: [(String, Data)]) {
        let b = Array(d.prefix(10))
        guard b.count == 10, b.starts(with: Array("ID3".utf8)), b[6...9].allSatisfy({ $0 < 128 }) else { return (0, []) }
        let size = b[6...9].reduce(0) { $0 << 7 | Int($1) }, length = min(10 + size + (b[5] & 0x10 != 0 ? 10 : 0), d.count)
        guard b[3] == 3, b[5] == 0 else { return (length, []) }
        var frames: [(String, Data)] = [], at = 10
        let all = [UInt8](d.prefix(length))
        while at + 10 <= length {
            let name = all[at..<at + 4], n = all[at + 4..<at + 8].reduce(0) { $0 << 8 | Int($1) }
            guard name.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) }), n > 0, at + 10 + n <= length else { break }
            // Packed or locked ones are left out rather than copied wrong.
            if all[at + 9] == 0 { frames.append((String(decoding: name, as: UTF8.self), Data(all[at + 10..<at + 10 + n]))) }
            at += 10 + n
        }
        return (length, frames)
    }

    private static func frame(_ id: String, _ data: Data) -> Data {
        let n = data.count
        return Data(id.utf8) + Data([UInt8(n >> 24 & 255), UInt8(n >> 16 & 255), UInt8(n >> 8 & 255), UInt8(n & 255), 0, 0]) + data
    }
    private static func text(_ id: String, _ s: String) -> Data {
        var d = Data([1, 0xFF, 0xFE])
        for u in s.utf16 { d.append(UInt8(u & 255)); d.append(UInt8(u >> 8)) }
        return frame(id, d)
    }
}

/// What a command printed, without the codes that color a terminal.
public enum PlainOutput {
    public static func text(_ s: String, lines: Int = 40, width: Int = 200) -> String {
        var out = s.replacingOccurrences(of: "\u{1B}\\][^\u{07}\u{1B}]*(\u{07}|\u{1B}\\\\)", with: "", options: .regularExpression)
        out = out.replacingOccurrences(of: "\u{1B}\\[[0-?]*[ -/]*[@-~]", with: "", options: .regularExpression)
        out = out.replacingOccurrences(of: "\u{1B}[@-_]?", with: "", options: .regularExpression).replacingOccurrences(of: "\r\n", with: "\n")
        out = String(String.UnicodeScalarView(out.unicodeScalars.filter { $0 == "\n" || $0 == "\t" || $0.value >= 32 && $0.value != 127 }))
        var all = out.components(separatedBy: "\n").prefix(lines).map { String($0.replacingOccurrences(of: "\t", with: "    ").prefix(width)) }
        while all.last?.allSatisfy(\.isWhitespace) == true { all.removeLast() }
        while all.first?.allSatisfy(\.isWhitespace) == true { all.removeFirst() }
        return all.joined(separator: "\n")
    }
}
