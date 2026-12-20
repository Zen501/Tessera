import XCTest
@testable import TerminalCore

private func make(_ c: Int = 20, _ r: Int = 5, _ text: String = "") -> Terminal { let t = Terminal(columns: c, rows: r); t.feed(text); return t }
private extension Terminal {
    func row(_ y: Int) -> String { text(from: Position(line: screenStart + y, column: 0), to: Position(line: screenStart + y, column: columns - 1)) }
    var everything: String { text(from: Position(line: firstLine, column: 0), to: Position(line: endLine - 1, column: columns - 1)) }
}

final class TerminalTests: XCTestCase {
    func testStylesAndColours() {
        let t = make(20, 2, "\u{1B}[1;38;5;200;48;2;1;2;3mA\u{1B}[0;4:3;58:2::9:8:7mB\u{1B}[38:5:7mC\u{1B}[mD")
        let c = t.screen[0].cells
        XCTAssertEqual(c[0].style.fg, .palette(200)); XCTAssertEqual(c[0].style.bg.hex, 0x010203); XCTAssertEqual(c[0].style.flags, .bold)
        XCTAssertEqual(c[1].style.flags, .curly); XCTAssertEqual(c[1].style.line.hex, 0x090807)
        XCTAssertEqual(c[2].style.fg.index, 7); XCTAssertEqual(c[3].style, CellStyle())
    }

    func testWideAndCombined() {
        let t = make(6, 3, "ab漢字e\u{301}x")
        XCTAssertEqual(t.row(0), "ab漢字"); XCTAssertEqual(t.row(1), "e\u{301}x"); XCTAssertEqual(t.cursor.y, 1)
        // Overwriting half of a wide character removes the other half.
        t.feed("\u{1B}[1;4HZ"); XCTAssertEqual(t.text(of: t.screen[0].cells[2]), " "); XCTAssertEqual(t.screen[0].cells[2].width, 1)
        XCTAssertEqual(make(10, 2, "سلام").row(0), "سلام")
    }

    func testInsertMode() { XCTAssertEqual(make(8, 1, "abc\r\u{1B}[4hXY\u{1B}[4lZ").row(0), "XYZbc") }
    func testLineDrawing() { XCTAssertEqual(make(8, 1, "\u{1B}(0lqk\u{1B}(Bq").row(0), "┌─┐q") }

    func testHistoryAndAlternate() {
        let t = make(10, 3)
        for i in 0..<10 { t.feed("line \(i)\r\n") }
        XCTAssertEqual(t.history.count, 8); XCTAssertEqual(t.row(0), "line 8")
        t.feed("\u{1B}[?1049h\u{1B}[HFULL\r\n\r\n\r\n\r\n\r\n"); XCTAssertTrue(t.isAlternate); XCTAssertEqual(t.history.count, 8)
        t.feed("\u{1B}[?1049l"); XCTAssertEqual(t.row(0), "line 8"); XCTAssertEqual(t.cursor.y, 2)
        t.historyLimit = 5
        for i in 0..<2000 { t.feed("\(i)\r\n") }
        XCTAssertLessThanOrEqual(t.history.count, 505); XCTAssertEqual(t.line(t.screenStart)?.cells[0], t.screen[0].cells[0])
    }

    func testReplies() {
        let t = make(80, 24); var out = ""
        t.reply = { out += String(decoding: $0, as: UTF8.self) }
        t.colorLookup = { $0 == 257 ? 0x102030 : nil }
        t.feed("\u{1B}[c\u{1B}[5;7H\u{1B}[6n\u{1B}]11;?\u{7}\u{1B}[?2026$p\u{1B}[?2004h\u{1B}[?2004$p")
        XCTAssertEqual(out, "\u{1B}[?62;22c\u{1B}[5;7R\u{1B}]11;rgb:1010/2020/3030\u{1B}\\\u{1B}[?2026;2$y\u{1B}[?2004;1$y")
        // The clipboard can be written, never read.
        out = ""; var copied = ""
        t.onCopy = { copied = $0 }
        t.feed("\u{1B}]52;c;aGk=\u{7}\u{1B}]52;c;?\u{7}"); XCTAssertEqual(copied, "hi"); XCTAssertEqual(out, "")
    }

    func testTitleHasNoControlCharacters() {
        let t = make(); t.feed("\u{1B}]2;a\u{8}b\u{1B}\\"); XCTAssertEqual(t.title, "ab")
        t.feed("\u{1B}]7;file://mac/Users/sam/My%20Folder\u{7}"); XCTAssertEqual(t.directory, "/Users/sam/My Folder")
    }

    /// Making the window narrow and wide again must give every line back.
    func testReflowRoundTrip() {
        for _ in 0..<200 {
            let t = make(40, 10)
            var lines: [String] = []
            for _ in 0..<Int.random(in: 1...30) {
                lines.append((0..<Int.random(in: 0...90)).map { _ in ["a", "b", " c", "漢", "é", "ع", "🙂"].randomElement()! }.joined().trimmingCharacters(in: .whitespaces))
                t.feed(lines.last! + "\r\n")
            }
            t.feed("prompt> ")
            for _ in 0..<6 {
                t.resize(columns: .random(in: 2...100), rows: .random(in: 1...40))
                XCTAssertTrue((0..<t.rows).contains(t.cursor.y)); XCTAssertTrue((0..<t.columns).contains(t.cursor.x))
                XCTAssertEqual(t.screen.count, t.rows); XCTAssertTrue(t.screen.allSatisfy { $0.cells.count == t.columns })
            }
            t.resize(columns: 120, rows: 20)
            let got = t.everything.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            if Array(got.prefix(lines.count)) != lines { XCTFail("lines changed"); return }
            t.feed("typed"); XCTAssertTrue(t.everything.contains("prompt> typed"))
        }
    }

    /// Garbage, in any amount and at any size, must not crash or break the grid.
    func testRandomBytes() {
        var g = SystemRandomNumberGenerator()
        let pieces: [[UInt8]] = ["\u{1B}[", "\u{1B}]", "\u{1B}P", "?1049h", "?1049l", "?6h", "99999", ";", ":", "m", "H", "J", "L", "M", "P", "@", "r", "S", "T", "X", "漢", "\u{301}", "\r\n", "\u{1B}M", "\u{1B}c", "b", "?47h", "?47l", "4h", "\t"].map { Array($0.utf8) }
        for _ in 0..<150 {
            let t = make(.random(in: 2...30), .random(in: 1...12)); t.historyLimit = [0, 3, 100].randomElement()!
            for _ in 0..<80 {
                var b: [UInt8] = []
                for _ in 0..<20 { b += Bool.random() ? pieces.randomElement(using: &g)! : [UInt8.random(in: 0...255)] }
                t.feed(b)
                if Int.random(in: 0..<6) == 0 { t.resize(columns: .random(in: 1...40), rows: .random(in: 1...15)) }
                XCTAssertEqual(t.screen.count, t.rows); XCTAssertTrue(t.screen.allSatisfy { $0.cells.count == t.columns })
                XCTAssertTrue((0..<t.rows).contains(t.cursor.y) && (0..<t.columns).contains(t.cursor.x))
            }
            _ = t.everything; _ = t.search("a"); _ = t.word(at: Position(line: t.screenStart, column: 0))
        }
    }

    func testSelectionSearchAndLinks() {
        let t = make(20, 6, "see (https://example.com/a_b?x=1), ok\r\nHello world hello\r\n")
        XCTAssertEqual(t.text(from: Position(line: 0, column: 0), to: Position(line: 2, column: 4)), "see (https://example.com/a_b?x=1), ok\nHello")
        XCTAssertEqual(t.link(at: Position(line: 1, column: 2))?.url, "https://example.com/a_b?x=1"); XCTAssertNil(t.link(at: Position(line: 0, column: 1)))
        XCTAssertEqual(t.search("hello").count, 2); XCTAssertEqual(t.search("Hello").count, 1); XCTAssertEqual(t.search("example.com").count, 1)
        let w = t.word(at: Position(line: 2, column: 7))!; XCTAssertEqual(t.text(from: w.0, to: w.1), "world")
    }

    func testSpeed() {
        let t = make(200, 60), chunk = Array(String(repeating: "\u{1B}[32mcompiling\u{1B}[0m some/long/path/to/a/file.swift with options and things\r\n", count: 1000).utf8)
        let start = Date()
        for _ in 0..<40 { t.feed(chunk) }
        print("speed", Double(chunk.count * 40) / 1e6 / Date().timeIntervalSince(start), "MB/s (debug build)")
    }
}

final class InputTests: XCTestCase {
    private func s(_ b: [UInt8]?) -> String? { b.map { String(decoding: $0, as: UTF8.self) } }
    func testKeys() {
        XCTAssertEqual(s(InputEncoder.key(.up, [], applicationCursor: false)), "\u{1B}[A"); XCTAssertEqual(s(InputEncoder.key(.up, [], applicationCursor: true)), "\u{1B}OA")
        XCTAssertEqual(s(InputEncoder.key(.right, [.control], applicationCursor: true)), "\u{1B}[1;5C"); XCTAssertEqual(s(InputEncoder.key(.delete, [.shift], applicationCursor: false)), "\u{1B}[3;2~")
        XCTAssertEqual(InputEncoder.character("c", [.control]), [3]); XCTAssertEqual(InputEncoder.character("f", [.option]), [27, 102]); XCTAssertEqual(InputEncoder.character(" ", [.control]), [0])
    }
    func testPasteCantPressKeys() {
        XCTAssertEqual(s(InputEncoder.paste("a\r\nb\u{1B}[201~c\u{3}", bracketed: true)), "\u{1B}[200~a\rb[201~c\u{1B}[201~")
    }
    func testMouse() {
        XCTAssertNil(InputEncoder.mouse(.press(0), x: 1, y: 1, [], mode: .off, sgr: true)); XCTAssertNil(InputEncoder.mouse(.move(0), x: 1, y: 1, [], mode: .press, sgr: true))
        XCTAssertEqual(s(InputEncoder.mouse(.release(0), x: 4, y: 9, [.control], mode: .press, sgr: true)), "\u{1B}[<16;5;10m")
        XCTAssertEqual(InputEncoder.mouse(.wheel(up: true), x: 0, y: 0, [], mode: .press, sgr: false), [27, 91, 77, 96, 33, 33])
    }
}

final class ConfigTests: XCTestCase {
    func testKittyFileWorks() {
        let c = TerminalConfig("""
        # vim:fileencoding=utf-8
        font_family      JetBrainsMono Nerd Font
        font_size 12.5
        cursor_blink_interval 0.5 ease-in-out
        background_opacity 0.8
        some_kitty_option whatever
        color1 #cc0403
        foreground nope
        include colors.conf
        kitty_mod ctrl+alt
        map kitty_mod+e new_tab
        map cmd+t no_op
        map cmd+plus change_font_size all +2.0
        map f1 send_text all hi\\x20there\\n
        env EDITOR=nvim
        """, include: { $0 == "colors.conf" ? "background #101010\ncolor1 #ff0000" : nil })
        XCTAssertEqual(c.problems, ["foreground: 'nope' isn't a color"])
        XCTAssertEqual(c.text("font_family"), "JetBrainsMono Nerd Font"); XCTAssertEqual(c.number("font_size"), 12.5); XCTAssertEqual(c.number("cursor_blink_interval"), 0.5)
        XCTAssertEqual(c.color("background"), 0x101010); XCTAssertEqual(c.palette[1], 0xFF0000)
        XCTAssertEqual(c.maps[.init([.control, .option], "e")], "new_tab"); XCTAssertNil(c.maps[.init(.command, "t")])
        XCTAssertEqual(c.maps[.init(.command, "+")], "change_font_size all +2.0"); XCTAssertEqual(unescape(c.maps[.init([], "f1")]!), "send_text all hi there\n")
        XCTAssertEqual(c.environment["EDITOR"], "nvim"); XCTAssertEqual(c.maps[.init(.command, "d")], "split_right")
    }
    func testDefaultsAreValid() {
        for (k, o) in TerminalConfig.options where !o.value.isEmpty { XCTAssertEqual(TerminalConfig("\(k) \(o.value)").problems, [], k) }
        for (k, _) in TerminalConfig.defaultMaps { XCTAssertNotNil(TerminalConfig.Chord(k), k) }
        XCTAssertEqual(TerminalConfig(defaultTerminalConfig).problems, [])
    }
    func testWriter() {
        let src = "font_size 11\n# note\ninclude ~/.config/kitty/kitty.conf\n"
        let out = TerminalConfig.set("font_size", to: "15", in: src)
        XCTAssertEqual(TerminalConfig(out, include: { _ in "font_size 9" }).number("font_size"), 15); XCTAssertTrue(out.contains("# note"))
        XCTAssertEqual(TerminalConfig.set("font_size", to: "16", in: out).components(separatedBy: "font_size").count, 2)
    }
}
