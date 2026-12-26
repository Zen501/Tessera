import XCTest
@testable import TesseraCore

final class LyricsDraftTests: XCTestCase {
    private let song = "one lamp is on\nthe other sleeps\n\na boat of paper\nsails the sink"

    func testTappingAlong() {
        var d = LyricsDraft(song)
        XCTAssertEqual([d.all, d.done, d.next], [4, 0, 0])
        d.stamp(1.234); d.stamp(3)
        XCTAssertEqual(d.next, 3, "nobody sings the empty line"); XCTAssertEqual(d.rows[0].time, 1.23)
        d.stamp(9); d.back()
        XCTAssertEqual(d.next, 3); XCTAssertNil(d.rows[3].time)
        d.stamp(8); d.stamp(11); d.stamp(99)
        XCTAssertEqual(d.done, 4); XCTAssertEqual(d.next, 5)
        let l = d.lyrics()
        XCTAssertTrue(l.isTimed); XCTAssertEqual(l.lines.map(\.time), [1.23, 3, 8, 11]); XCTAssertEqual(l.lines.last?.text, "sails the sink")
        d.back(); XCTAssertEqual(d.next, 4)
        d.pick(2); XCTAssertEqual(d.next, 4, "a break can't be picked"); d.pick(1); XCTAssertEqual(d.next, 1)
        d.clearTimes(); XCTAssertEqual(d.done, 0); XCTAssertFalse(d.lyrics().isTimed); d.back(); XCTAssertEqual(d.next, 0)
        var e = LyricsDraft(); e.stamp(1); e.back(); e.set(1, at: 4); XCTAssertTrue(e.isEmpty)
    }

    func testOtherWordsKeepTheTimes() {
        var d = LyricsDraft(song)
        for t in [1.0, 2, 3, 4] { d.stamp(t) }
        d.set("one lamp is on\nthe other wakes\n\na boat of paper\nsails the sink")
        XCTAssertEqual(d.rows.map(\.time), [1, nil, nil, 3, 4]); XCTAssertEqual(d.next, 1)
        XCTAssertEqual(d.lyrics().lines.map(\.time), [1, 2, 3, 4], "in the middle of its neighbours")
        d.set("one lamp is on\none lamp is on\nthe other wakes\n\na boat of paper\nsails the sink")
        XCTAssertEqual(d.rows.compactMap(\.time), [1, 3, 4], "a line more in the middle moves nothing")
        var f = LyricsDraft(Lyrics(timed: "[00:01.00] tin roof\n[00:04.00]\n[00:09.00] rain")); f.set(f.words)
        XCTAssertEqual(f.lyrics().lines.map(\.time), [1, 4, 9], "where nobody sings stays known")
        d = LyricsDraft(); d.set("la\nla\nla"); d.stamp(1); d.stamp(2); d.stamp(3); d.set("la\nla\nla\nla")
        XCTAssertEqual(d.rows.map(\.time), [1, 2, 3, nil])
    }

    func testReadsLinesWithTimes() {
        let d = LyricsDraft("[ar:Nobody]\n[00:12.50] a boat\r\n[00:05.00][00:20.10]sails\n[Chorus] x")
        XCTAssertEqual(d.rows.map(\.text), ["a boat", "sails", "sails", "[Chorus] x"])
        let e = LyricsDraft("[00:12.50] a boat\n[00:05.00][00:20.10] sails")
        XCTAssertEqual(e.rows.map(\.time), [5, 12.5, 20.1])
        XCTAssertEqual(LyricsDraft(e.lyrics()), e)
        XCTAssertEqual(LyricsDraft("\n\n x \n\n").rows.map(\.text), ["x"])
    }

    func testMissingTimes() {
        var d = LyricsDraft("a\nb\nc\nd"); d.pick(1); d.stamp(10)
        XCTAssertEqual(d.lyrics().lines.map(\.time), [7, 10, 13, 16])
        d.set(1, at: 1); XCTAssertEqual(d.lyrics().lines.first?.time, 0)
    }

    func testTimesAsText() {
        XCTAssertEqual(LyricsDraft.stamp(62.5), "1:02.50"); XCTAssertEqual(LyricsDraft.stamp(59.999), "1:00.00"); XCTAssertEqual(LyricsDraft.stamp(-3), "0:00.00")
        XCTAssertEqual(LyricsDraft.seconds("1:02.5"), 62.5); XCTAssertEqual(LyricsDraft.seconds(" 62,5 "), 62.5); XCTAssertEqual(LyricsDraft.seconds("1:02"), 62)
        for s in ["", "x", "1:75", "1:2:3", "-4", "1e9", "nan", ":3", "1..2"] { XCTAssertNil(LyricsDraft.seconds(s), s) }
    }

    func testOwnWordsStay() throws {
        let folder = NSTemporaryDirectory() + "own-" + UUID().uuidString, shelf = LyricsShelf(folder: folder, limit: .max)
        defer { try? FileManager.default.removeItem(atPath: folder) }
        XCTAssertEqual(shelf.count, 0)
        var d = LyricsDraft(song); d.stamp(2)
        XCTAssertTrue(shelf.keep(d.lyrics(), for: "a|b")); XCTAssertTrue(shelf.keep(d.lyrics(), for: "a|c")); XCTAssertEqual(shelf.count, 2)
        XCTAssertEqual(shelf.get("a|b"), d.lyrics())
        shelf.remove("a|b"); XCTAssertNil(shelf.get("a|b")); XCTAssertEqual(shelf.count, 1)
        XCTAssertFalse(LyricsShelf.own.folder.contains("Caches"))
        XCTAssertFalse(LyricsShelf(folder: "/dev/null/x").keep(d.lyrics(), for: "x"))
    }

    func testMacNames() {
        XCTAssertEqual(["MacBookPro16,1", "MacBookAir10,1", "Macmini9,1", "MacPro7,1", "iMacPro1,1", "iMac20,1", "Mac15,6", ""].map(MacName.from), ["MacBook Pro", "MacBook Air", "Mac mini", "Mac Pro", "iMac Pro", "iMac", "Mac", "Mac"])
        XCTAssertEqual(MacName.short("MacBook Pro (14-inch, Nov 2023)\0"), "MacBook Pro"); XCTAssertEqual(MacName.short("Mac mini"), "Mac mini")
        XCTAssertEqual(MacName.system("26.7"), "Tahoe 26.7"); XCTAssertEqual(MacName.system("99.1"), "99.1")
        XCTAssertTrue(MacName.isLaptop("MacBook Air")); XCTAssertFalse(MacName.isLaptop("Mac Studio"))
    }
}
