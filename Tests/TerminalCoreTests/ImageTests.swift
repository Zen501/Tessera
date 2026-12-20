import XCTest
@testable import TerminalCore

final class ImageTests: XCTestCase {
    /// The smallest start of a PNG and a GIF that says how big it is.
    private func png(_ w: Int, _ h: Int) -> Data {
        Data([0x89, 0x50, 0x4E, 0x47, 13, 10, 26, 10, 0, 0, 0, 13, 0x49, 0x48, 0x44, 0x52, 0, 0, UInt8(w >> 8), UInt8(w & 255), 0, 0, UInt8(h >> 8), UInt8(h & 255), 8, 6, 0, 0, 0])
    }
    private func gif(_ w: Int, _ h: Int) -> Data { Data([0x47, 0x49, 0x46, 0x38, 0x39, 0x61, UInt8(w & 255), UInt8(w >> 8), UInt8(h & 255), UInt8(h >> 8)] + [UInt8](repeating: 0, count: 30)) }
    private func terminal(_ columns: Int = 80, _ rows: Int = 24) -> Terminal { let t = Terminal(columns: columns, rows: rows, historyLimit: 100); t.cellSize = (10, 20); return t }

    func testSizes() {
        XCTAssertEqual(ImageHeader.size(png(640, 300))?.width, 640); XCTAssertEqual(ImageHeader.size(gif(300, 200))?.height, 200)
        XCTAssertNil(ImageHeader.size(Data("hello there, this is not a picture".utf8))); XCTAssertNil(ImageHeader.size(Data()))
        let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0, 0, 4, 0, 0, 0xFF, 0xC0, 0, 17, 8, 1, 44, 2, 88] + [UInt8](repeating: 0, count: 20))
        XCTAssertEqual(ImageHeader.size(jpeg)?.width, 600); XCTAssertEqual(ImageHeader.size(jpeg)?.height, 300)
    }

    func testInlineFile() {
        let t = terminal()
        t.feed("ab\u{1B}]1337;File=inline=1;width=10:\(gif(400, 400).base64EncodedString())\u{07}x")
        XCTAssertEqual(t.screen[0].images, [ImagePlace(image: 1, x: 2, columns: 10, rows: 5)])
        XCTAssertEqual(t.images[1]?.data, gif(400, 400)); XCTAssertEqual(t.cursor.y, 4); XCTAssertEqual(t.cursor.x, 13)
        // Without inline=1 it would be a download. Nothing is shown or saved.
        t.feed("\u{1B}]1337;File=name=eA==:\(gif(9, 9).base64EncodedString())\u{07}")
        XCTAssertEqual(t.images.count, 1)
    }

    func testKittyInPartsAndAnswers() {
        let t = terminal()
        var said = ""
        t.reply = { said += String(decoding: $0, as: UTF8.self) }
        let text = png(200, 200).base64EncodedString(), half = text.index(text.startIndex, offsetBy: 20)
        t.feed("\u{1B}_Ga=T,f=100,i=7,c=4,m=1;\(text[..<half])\u{1B}\\\u{1B}_Gm=0;\(text[half...])\u{1B}\\")
        XCTAssertEqual(t.screen[0].images, [ImagePlace(image: 1, x: 0, columns: 4, rows: 2)]); XCTAssertEqual(said, "\u{1B}_Gi=7;OK\u{1B}\\")
        // A file on disk is never opened for a program.
        said = ""
        t.feed("\u{1B}_Ga=T,f=100,t=f,i=8;\(Data("/etc/passwd".utf8).base64EncodedString())\u{1B}\\")
        XCTAssertTrue(said.contains("EINVAL")); XCTAssertEqual(t.images.count, 1)
        t.feed("\u{1B}_Ga=d\u{1B}\\")
        XCTAssertTrue(t.screen.allSatisfy(\.images.isEmpty))
        t.feed("\u{1B}_Ga=T,f=24,s=2,v=2;\(Data(count: 12).base64EncodedString())\u{1B}\\")
        XCTAssertEqual(t.images[2]?.raw, [2, 2, 3])
        t.feed("\u{1B}_Ga=T,f=32,s=999,v=999;AAAA\u{1B}\\")
        XCTAssertEqual(t.images.count, 2)
    }

    func testPicturesFollowTheirLine() {
        let t = terminal(40, 10)
        t.feed("top\r\n\u{1B}]1337;File=inline=1;width=8;doNotMoveCursor=1:\(png(100, 100).base64EncodedString())\u{07}")
        XCTAssertEqual(t.cursor.y, 1)
        for i in 0..<14 { t.feed("\r\nline \(i)") }
        let line = t.history.firstIndex { !$0.images.isEmpty }
        XCTAssertEqual(line, 1)
        t.resize(columns: 30, rows: 12)
        XCTAssertEqual((t.history + t.screen).filter { !$0.images.isEmpty }.count, 1)
        t.feed("\u{1B}[2J\u{1B}[3J")
        XCTAssertTrue((t.history + t.screen).allSatisfy(\.images.isEmpty))
    }

    func testBigPictureAndGarbage() {
        let t = terminal()
        var big = gif(800, 600)
        big.append(Data(repeating: 7, count: 3 << 20))
        t.feed("\u{1B}]1337;File=inline=1;width=20:\(big.base64EncodedString())\u{07}ok")
        XCTAssertEqual(t.images[1]?.data.count, big.count)
        for s in ["\u{1B}]1337;File=\u{07}", "\u{1B}]1337;File=inline=1:!!!\u{07}", "\u{1B}_G\u{1B}\\", "\u{1B}_Ga=p,i=99\u{1B}\\", "\u{1B}_Ga=T;\u{1B}\\", "\u{1B}_X\u{1B}\\"] { t.feed(s) }
        XCTAssertEqual(t.images.count, 1)
        t.feed("Z")
        XCTAssertEqual(t.text(of: t.screen[t.cursor.y].cells[t.cursor.x - 1]), "Z")
    }

    func testGreetingWithAPicture() {
        for language in [Greeting.Picture.Language.iterm, .kitty] {
            for columns in [100, 44, 20] {
                let t = terminal(columns, 30)
                t.feed(Greeting.text(title: "me@mac", facts: [("os", "macOS"), ("memory", "8 GB")], columns: columns, picture: .init(data: png(300, 300), language: language), cell: (10, 20)))
                let all = t.history + t.screen, row = all.firstIndex { !$0.images.isEmpty }
                XCTAssertNotNil(row)
                guard let row, let p = all[row].images.first else { continue }
                XCTAssertLessThanOrEqual(p.x + p.columns, columns)
                let text = all.map { l in l.cells.map { t.text(of: $0) }.joined() }, title = text.firstIndex { $0.contains("me@mac") }!
                // Beside it: the text starts to the right of the picture. On top: below it.
                if title == row { XCTAssertGreaterThan(text[title].distance(from: text[title].startIndex, to: text[title].range(of: "me@mac")!.lowerBound), p.x + p.columns) } else { XCTAssertGreaterThanOrEqual(title, row + p.rows) }
            }
        }
    }
}
