import XCTest
@testable import TerminalCore

final class PartsTests: XCTestCase {
    /// Neighbouring line characters must meet: whatever touches the right edge of one cell touches the left edge of the next.
    func testLinesMeetAtEdges() {
        let size = CGSize(width: 8, height: 17)
        func touching(_ c: UInt32, right: Bool) -> [CGRect] {
            BoxDrawing.parts(c, size, pixel: 0.5).compactMap { if case .fill(let r, _) = $0, right ? abs(r.maxX - 8) < 0.01 : r.minX == 0 { return r } else { return nil } }
        }
        for (a, b) in [(0x2500, 0x2510), (0x250C, 0x2500), (0x2550, 0x2557), (0x2554, 0x2550), (0x2501, 0x253F), (0x251C, 0x2524)] as [(UInt32, UInt32)] {
            let x = touching(a, right: true).map { [$0.minY, $0.maxY] }, y = touching(b, right: false).map { [$0.minY, $0.maxY] }
            XCTAssertFalse(x.isEmpty); XCTAssertEqual(Set(x), Set(y), String(a, radix: 16))
        }
        for c in UInt32(0x2500)...0x259F {
            let p = BoxDrawing.parts(c, size, pixel: 0.5); XCTAssertFalse(p.isEmpty, String(c, radix: 16))
            for case .fill(let r, _) in p { XCTAssertTrue(r.width > 0 && r.height > 0 && CGRect(origin: .zero, size: size).insetBy(dx: -0.01, dy: -0.01).contains(r), String(c, radix: 16) + " \(r)") }
        }
    }

    func testSplits() {
        var s = Splits(1); let area = CGRect(x: 0, y: 0, width: 1002, height: 602)
        s.add(2, beside: 1, sideBySide: true); s.add(3, beside: 2, sideBySide: false)
        var f = s.frames(in: area, gap: 2)
        XCTAssertEqual(f[1], CGRect(x: 0, y: 0, width: 500, height: 602)); XCTAssertEqual(f[3], CGRect(x: 502, y: 302, width: 500, height: 300))
        XCTAssertEqual(s.neighbor(of: 3, .left), 1); XCTAssertEqual(s.neighbor(of: 3, .up), 2); XCTAssertNil(s.neighbor(of: 1, .left))
        s.grow(3, sideBySide: true, by: 0.1); f = s.frames(in: area, gap: 2); XCTAssertEqual(f[1]!.width, 400, accuracy: 1)
        let d = s.dividers(in: area, gap: 2).first { !$0.sideBySide }!
        s.drag(d, to: CGPoint(x: 0, y: 150)); XCTAssertEqual(s.frames(in: area, gap: 2)[2]!.height, 150, accuracy: 2)
        XCTAssertEqual(s.remove(2), 3); XCTAssertEqual(s.panes, [1, 3]); XCTAssertEqual(s.frames(in: area, gap: 2)[3]!.height, 602)
        s.remove(1); s.remove(3); XCTAssertTrue(s.panes.isEmpty)
    }

    func testCursorArrives() {
        var m = CursorMotion(CGRect(x: 0, y: 0, width: 8, height: 16))
        m.move(to: CGRect(x: 400, y: 160, width: 8, height: 16), trail: 3)
        m.advance(1 / 60); XCTAssertGreaterThan(m.corners[2].x - m.corners[0].x, 8)   // stretched
        var frames = 1; while m.advance(1 / 60) { frames += 1 }
        XCTAssertLessThan(frames, 30); XCTAssertEqual(m.corners[0], CGPoint(x: 400, y: 160))
    }

    func testSchemesAreReadable() {
        let extra = [Scheme(background: 0x0D1720, foreground: 0xE3EEF3, accent: 0x2FC6F0), Scheme(background: 0xF4F1EA, foreground: 0x26241F, accent: 0x1F6FD6), Scheme(background: 0x2A2A2A, foreground: 0xFFFFFF, accent: 0x888888)]
        for s in Scheme.named.map(\.scheme) + extra {
            XCTAssertGreaterThan(Scheme.contrast(s.foreground, s.background), 7)
            for i in Array(1...6) + Array(9...14) { XCTAssertGreaterThanOrEqual(Scheme.contrast(s.ansi[i], s.background), 4.4, "\(i)") }
            XCTAssertEqual(Scheme(TerminalConfig(s.conf), base: Scheme.named[0].scheme), s)
        }
    }
}

final class GreetingTests: XCTestCase {
    func testNeverWraps() {
        for columns in [24, 40, 52, 80, 200] {
            let t = Terminal(columns: columns, rows: 40)
            t.feed(Greeting.text(title: "z@a-rather-long-computer-name.local", facts: [("macOS", "26.7"), ("Chip", String(repeating: "long ", count: 30)), ("Shell", "fish\u{1B}[2J")], note: nil, columns: columns))
            XCTAssertTrue(t.screen.allSatisfy { !$0.wrapped }); XCTAssertGreaterThan(t.cursor.y, 4)
        }
    }
}
