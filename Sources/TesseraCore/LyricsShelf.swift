import Foundation

/// Lyrics that were found once stay on this Mac, so the next time they're there at once, also without internet.
public struct LyricsShelf: Sendable {
    /// Words you added yourself. Not a cache: they stay until you remove them, and they win over found ones.
    public static let own = LyricsShelf(folder: NSHomeDirectory() + "/Library/Application Support/Tessera/lyrics", limit: .max)
    public let folder: String, limit: Int
    public init(folder: String = NSHomeDirectory() + "/Library/Caches/dev.tessera.shell/lyrics", limit: Int = 300) { self.folder = folder; self.limit = limit }

    private struct Sheet: Codable { var song: String, lyrics: Lyrics }

    /// A name for the file that's the same every time and has no odd characters in it.
    static func name(_ song: String) -> String {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for b in song.utf8 { h = (h ^ UInt64(b)) &* 0x100_0000_01b3 }
        return String(h, radix: 16) + ".json"
    }

    public func get(_ song: String) -> Lyrics? {
        let path = folder + "/" + Self.name(song)
        guard let data = FileManager.default.contents(atPath: path), let s = try? JSONDecoder().decode(Sheet.self, from: data), s.song == song else { return nil }
        // Songs you still play are the last to go.
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: path)
        return s.lyrics
    }

    @discardableResult
    public func keep(_ lyrics: Lyrics, for song: String) -> Bool {
        let files = FileManager.default
        try? files.createDirectory(atPath: folder, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(Sheet(song: song, lyrics: lyrics)), (try? data.write(to: URL(fileURLWithPath: folder + "/" + Self.name(song)), options: .atomic)) != nil else { return false }
        let all = ((try? files.contentsOfDirectory(atPath: folder)) ?? []).filter { $0.hasSuffix(".json") }
        guard all.count > limit else { return true }
        // The new one stays, even if all of them were touched in the same moment.
        let old = all.filter { $0 != Self.name(song) }.map { ($0, (try? files.attributesOfItem(atPath: folder + "/" + $0))?[.modificationDate] as? Date ?? .distantPast) }.sorted { $0.1 < $1.1 }
        for (f, _) in old.prefix(all.count - limit) { try? files.removeItem(atPath: folder + "/" + f) }
        return true
    }

    public func remove(_ song: String) { try? FileManager.default.removeItem(atPath: folder + "/" + Self.name(song)) }
    public var count: Int { ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).filter { $0.hasSuffix(".json") }.count }
}
