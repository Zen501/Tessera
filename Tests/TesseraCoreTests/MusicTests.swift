import XCTest
@testable import TesseraCore

final class MusicTests: XCTestCase {
    private func library(_ n: Int) -> MusicLibrary {
        var l = MusicLibrary()
        for i in (0..<n).reversed() { l.add(Track(id: "\(i)", title: "Song \(i)", artist: i == 1 ? "Paper Lamps" : "", file: "\(i).mp3")) }
        return l
    }

    func testListKeepsItsRules() throws {
        var l = library(3)
        XCTAssertEqual(l.tracks.map(\.id), ["0", "1", "2"], "the newest first")
        l.rename("1", title: "  Night \n boat ", artist: " Someone "); XCTAssertEqual(l["1"]?.title, "Night boat"); XCTAssertEqual(l["1"]?.artist, "Someone")
        l.rename("1", title: "  ", artist: ""); XCTAssertEqual(l["1"]?.title, "Night boat"); XCTAssertEqual(l["1"]?.artist, "")
        l.setCover("1", "c.png"); XCTAssertEqual(l["1"]?.cover, "c.png"); l.setCover("1", "../x"); XCTAssertEqual(l["1"]?.cover, "c.png"); l.setCover("1", nil); XCTAssertNil(l["1"]?.cover)
        l.add(Track(id: "0", title: "x", file: "y.mp3")); l.add(Track(title: "x", file: "../y.mp3")); XCTAssertEqual(l.tracks.count, 3)
        XCTAssertEqual(l.found("BOAT night").map(\.id), ["1"]); XCTAssertEqual(l.found(" ").count, 3); XCTAssertEqual(l.found("zzz"), [])
        XCTAssertEqual(l.remove("1")?.id, "1"); XCTAssertNil(l.remove("1"))
        XCTAssertEqual(try JSONDecoder().decode(MusicLibrary.self, from: JSONEncoder().encode(l)), l)
        let bad = "{\"tracks\":[{\"id\":\"a\",\"title\":\"t\",\"artist\":\"\",\"file\":\"../../etc\",\"isVideo\":false,\"seconds\":1,\"added\":1}],\"volume\":9}"
        let b = try JSONDecoder().decode(MusicLibrary.self, from: Data(bad.utf8)); XCTAssertEqual(b.tracks, []); XCTAssertEqual(b.volume, 1)
    }

    func testWhatComesNext() {
        var l = library(3)
        XCTAssertEqual(l.after("0")?.id, "1"); XCTAssertEqual(l.after("2")?.id, "0", "the button goes round"); XCTAssertEqual(l.after("0", by: -1)?.id, "2")
        XCTAssertNil(l.after("2", ended: true), "but the list stops at its end"); XCTAssertEqual(l.after(nil)?.id, "0"); XCTAssertNil(MusicLibrary().after(nil))
        l.repeats = .all; XCTAssertEqual(l.after("2", ended: true)?.id, "0")
        l.repeats = .one; XCTAssertEqual(l.after("1", ended: true)?.id, "1"); XCTAssertEqual(l.after("1")?.id, "2")
        l.repeats = .none; l.shuffles = true
        XCTAssertEqual((0..<2).map { n in l.after("1", random: { _ in n })?.id }, ["0", "2"], "never the same one again")
        XCTAssertEqual(library(1).after("0")?.id, "0")
    }

    func testNamesFromFiles() {
        func g(_ s: String) -> [String] { let r = MusicLibrary.guess(s); return [r.title, r.artist] }
        XCTAssertEqual(g("Paper Lamps - Night boat.mp3"), ["Night boat", "Paper Lamps"])
        XCTAssertEqual(g("Night boat [x7Yb-2kQz11].mp4"), ["Night boat", ""])
        XCTAssertEqual(g("03. Night_boat.mp3"), ["Night boat", ""]); XCTAssertEqual(g("1999.mp3"), ["1999", ""])
        XCTAssertEqual(g("Night boat (Live).mp3"), ["Night boat (Live)", ""])
        XCTAssertTrue(MusicLibrary.takes("a.MP4")); XCTAssertFalse(MusicLibrary.takes("a.command")); XCTAssertFalse(MusicLibrary.takes("mp3"))
        XCTAssertEqual([0, 7, 187, 3729, .nan].map(MusicLibrary.clock), ["0:00", "0:07", "3:07", "1:02:09", "0:00"])
    }

    func testTagInTheFile() {
        let sound = Data([0xFF, 0xFB, 0x90, 0x00] + (0..<400).map { UInt8($0 & 127) }), png = Data([0x89, 0x50, 0x4E, 0x47, 1, 2, 3])
        let one = ID3.tagged(sound, title: "قارب الليل", artist: "Paper", cover: png), h = ID3.head(one)
        XCTAssertEqual(one.suffix(sound.count), sound, "the sound itself isn't touched"); XCTAssertEqual(h.length, one.count - sound.count)
        XCTAssertEqual(h.frames.map(\.0), ["TIT2", "TPE1", "APIC"])
        XCTAssertEqual(String(data: h.frames[0].1.dropFirst(), encoding: .utf16), "قارب الليل"); XCTAssertEqual(h.frames[2].1.suffix(7), png)
        // Another name: the old one is gone, everything else stays.
        var album = one; let year = Data("TYER".utf8) + Data([0, 0, 0, 5, 0, 0, 0]) + Data("2026".utf8)
        album.replaceSubrange(10..<10, with: year)
        let n = h.length - 10 + year.count; album.replaceSubrange(6..<10, with: [0, 0, UInt8(n >> 7), UInt8(n & 127)])
        let two = ID3.tagged(album + Data("TAG".utf8) + Data(repeating: 65, count: 125), title: "B", artist: "", cover: nil)
        XCTAssertEqual(ID3.head(two).frames.map(\.0), ["TIT2", "TYER"]); XCTAssertEqual(two.suffix(sound.count), sound)
        // A broken tag must not crash it.
        for d in [Data(), Data("ID3".utf8), Data("ID3".utf8) + Data([3, 0, 0, 127, 127, 127, 127, 1])] { XCTAssertGreaterThan(ID3.tagged(d, title: "x", artist: "", cover: Data([1])).count, 10) }
    }

    func testOutputOfACommand() {
        XCTAssertEqual(PlainOutput.text("\n\u{1B}[1;32mhi\u{1B}[0m\tyou\r\n\u{1B}]0;title\u{07}ok\n\n"), "hi    you\nok")
        XCTAssertEqual(PlainOutput.text((0..<99).map(String.init).joined(separator: "\n"), lines: 3), "0\n1\n2"); XCTAssertEqual(PlainOutput.text("\u{1B}"), "")
    }

    func testNewStyleOptions() {
        let c = Config("side {\n position = right\n see_through = 40\n}\ndashboard {\n edge = bottom\n}\nmusic {\n blur = 10\n}\nbind = ALT, X, togglesidemenu")
        XCTAssertEqual(c.problems, []); XCTAssertEqual(c.text("side:position"), "right"); XCTAssertEqual(c.text("dashboard:edge"), "bottom"); XCTAssertEqual(c.number("music:blur"), 10)
        XCTAssertFalse(c.bool("side:enabled")); XCTAssertEqual(c.binds.map(\.action), [.toggleSideMenu])
    }
}
