@testable import TesseraCore
import XCTest

final class LyricPiecesTests: XCTestCase {
    private func pieces(_ t: String, _ n: Int) -> [LyricPiece] { LyricPieces.cut(Lyrics(timed: t), words: n) }

    func testCutsLines() {
        let t = "[00:10.00] one lamp is out, the other stays on\n[00:14.00]\n[00:30.00] again"
        XCTAssertEqual(pieces(t, 2).map(\.text), ["one lamp", "is out,", "the other", "stays on", "again"])
        XCTAssertEqual(pieces(t, 1).count, 9)
        XCTAssertEqual(pieces(t, 0).map(\.text), ["one lamp is out, the other stays on", "again"])
        XCTAssertEqual(pieces(t, 3).map(\.text), ["one lamp is", "out,", "the other stays on", "again"])
        XCTAssertEqual(LyricPieces.cut(Lyrics(plain: "no times"), words: 2), [])
    }

    func testTimesFollowEachOther() {
        for n in 0...4 {
            for t in ["[00:10.00] a quick little line with quite a few words in it\n[00:10.60] next one", "[00:01.00] slow words\n[01:00.00] later", "[00:05.00] x\n[00:05.00] y"] {
                let all = pieces(t, n)
                for (a, b) in zip(all, all.dropFirst()) { XCTAssertLessThanOrEqual(a.start, b.start); XCTAssertLessThanOrEqual(a.end, max(b.start, a.start + 0.06) + 1e-9) }
                for p in all { XCTAssertGreaterThan(p.end, p.start); XCTAssertEqual(p.words.map(\.start), p.words.map(\.start).sorted()) }
            }
        }
    }

    func testFindsThePiece() {
        let all = pieces("[00:10.00] slow words\n[01:00.00] later", 1)
        XCTAssertNil(LyricPieces.index(at: 9, in: all))
        XCTAssertEqual(LyricPieces.index(at: 10, in: all), 0)
        XCTAssertEqual(LyricPieces.index(at: 10.8, in: all), 1)
        XCTAssertNil(LyricPieces.index(at: 30, in: all), "only music in between")
        XCTAssertEqual(LyricPieces.nextLine(after: 11, in: all), 60); XCTAssertEqual(LyricPieces.nextLine(after: 2, in: all), 10); XCTAssertNil(LyricPieces.nextLine(after: 61, in: all))
        let fast = LyricPieces.cut(Lyrics(timed: "[00:10.00] slow words\n[01:00.00] later"), words: 1, speed: 2)
        XCTAssertLessThan(fast[1].start, all[1].start); XCTAssertEqual(fast[2].start, 60)
        XCTAssertEqual(LyricPieces.index(at: 60.2, in: all), 2)
        XCTAssertNil(LyricPieces.index(at: 1, in: []))
        let whole = pieces("[00:10.00] slow words here\n[00:20.00] later", 0)[0]
        XCTAssertNil(whole.word(at: 9)); XCTAssertEqual(whole.word(at: 10), 0); XCTAssertEqual(whole.word(at: 15), 2)
    }

    func testWordTimesFromTheSong() {
        let l = Lyrics(timed: "[00:10.00] <00:10.00> slow <00:12.50> words <00:13.00>\n[00:20.00] plain")
        XCTAssertEqual(l.lines[0].text, "slow words")
        XCTAssertEqual(l.lines[0].words.map(\.time), [10, 12.5])
        XCTAssertEqual(LyricPieces.cut(l, words: 1).map(\.start), [10, 12.5, 20])
        XCTAssertEqual(l.lines[1].words.count, 0)
    }

    func testWordsFillTheWindow() {
        func f(_ w: [Double], _ x: Double, _ y: Double, most: Double = 999) -> LyricFit.Layout { LyricFit.fit(widths: w, space: 0.5, height: 1, width: x, tall: y, most: most) }
        XCTAssertEqual(f([2, 2], 450, 50).rows, [0..<2], "wide and flat: one row")
        XCTAssertEqual(f([2, 2], 100, 300).rows, [0..<1, 1..<2], "narrow and tall: two")
        XCTAssertEqual(f([4], 100, 300).size, 25, accuracy: 0.01)
        XCTAssertEqual(f([1], 500, 500, most: 60).size, 60)
        XCTAssertEqual(f([], 10, 10).rows, []); XCTAssertEqual(f([1], 0, 10).size, 0)
        for x in stride(from: 40.0, to: 900, by: 60) {
            let w = [3.0, 1, 4, 1, 5, 9, 2, 6], l = f(w, x, 200)
            XCTAssertEqual(l.rows.flatMap { Array($0) }, Array(0..<8))
            XCTAssertLessThanOrEqual(l.size * Double(l.rows.count), 200.01)
            for r in l.rows { XCTAssertLessThanOrEqual((w[r].reduce(0, +) + 0.5 * Double(r.count - 1)) * l.size, x + 0.1) }
        }
    }

    func testShelf() {
        let folder = NSTemporaryDirectory() + "shelf\(getpid())", shelf = LyricsShelf(folder: folder, limit: 2)
        defer { try? FileManager.default.removeItem(atPath: folder) }
        let l = Lyrics(timed: "[00:01.00] a little line\n[00:02.50] <00:02.50> and <00:03.00> more")
        XCTAssertNil(shelf.get("me|one"))
        shelf.keep(l, for: "me|one"); shelf.keep(Lyrics(plain: "x"), for: "../../odd / name")
        XCTAssertEqual(shelf.get("me|one"), l); XCTAssertEqual(shelf.get("../../odd / name")?.lines.first?.text, "x")
        shelf.keep(l, for: "three")
        XCTAssertEqual((try? FileManager.default.contentsOfDirectory(atPath: folder))?.count, 2)
        XCTAssertNotNil(shelf.get("three"))
    }
}
