#if canImport(CoreGraphics)
import CoreGraphics
#endif
import XCTest
@testable import TesseraCore

final class BoardTests: XCTestCase {
    private let size = CGSize(width: 1600, height: 1000)
    private func close(_ a: CGPoint, _ b: CGPoint, _ line: UInt = #line) { XCTAssertEqual(a.x, b.x, accuracy: 1e-6, line: line); XCTAssertEqual(a.y, b.y, accuracy: 1e-6, line: line) }

    func testZoomKeepsThePlaceUnderThePointer() {
        var v = BoardView(camera: CGPoint(x: 300, y: -40), size: size)
        let p = CGPoint(x: 1234, y: 87), held = v.under(p)
        for z in [0.9, 0.5, 0.2, 0.01, 0.7, 1, 1.8, 9] as [CGFloat] {
            v = v.zoomed(to: z, holding: p)
            close(v.under(p), held)
            XCTAssertTrue((BoardView.farthest...BoardView.nearest).contains(v.zoom))
        }
        let back = v.zoomed(to: 1, holding: p)
        close(back.camera, CGPoint(x: 300, y: -40))
    }

    func testSeenAndUnderAgree() {
        let v = BoardView(zoom: 0.4, camera: CGPoint(x: -700, y: 220), size: size), r = CGRect(x: 90, y: 60, width: 600, height: 400), s = v.seen(r)
        close(v.under(CGPoint(x: s.minX, y: s.minY)), CGPoint(x: 90, y: 60)); close(v.under(CGPoint(x: s.maxX, y: s.maxY)), CGPoint(x: 690, y: 460))
        XCTAssertEqual(BoardView(size: size).seen(r), r)
        // The same on a layer that counts from the bottom.
        let o = v.layerOffset, bottom = size.height - r.maxY
        XCTAssertEqual(r.minX * v.zoom + o.x, s.minX, accuracy: 1e-6)
        XCTAssertEqual(bottom * v.zoom + o.y, size.height - s.maxY, accuracy: 1e-6)
    }

    func testFittingShowsEverything() {
        let v = BoardView(size: size), all = [CGRect(x: -3000, y: 0, width: 800, height: 600), CGRect(x: 2000, y: 900, width: 900, height: 700)], f = v.fitting(all)
        for r in all { XCTAssertTrue(CGRect(origin: .zero, size: size).contains(f.seen(r))) }
        XCTAssertEqual(v.fitting([CGRect(x: 0, y: 0, width: 10, height: 10)]).zoom, 1)
        XCTAssertEqual(v.fitting([]), v)
        let t = v.toward(f, 1)
        XCTAssertEqual(t.zoom, f.zoom, accuracy: 1e-9); close(t.camera, f.camera); XCTAssertEqual(v.toward(f, 0), v)
    }

    func testCards() {
        let w = World()
        w.configure(World.Settings(Config("desktop {\n infinite = true\n}")), rules: [])
        w.setMonitors([Monitor(id: 7, frame: CGRect(x: 100, y: 0, width: 1600, height: 1000), usable: CGRect(x: 100, y: 0, width: 1600, height: 1000))])
        let infos = (1...3).map { WindowInfo(id: WindowID($0), pid: Int32($0), app: "App \($0)", bundleID: "x", title: "", frame: CGRect(x: 200 * $0, y: 100, width: 500, height: 300), tileable: true) }
        w.sync(present: infos) { _ in .closed }
        w.didFocus(2)
        let before = w.board(on: 7)
        XCTAssertEqual(before.last?.id, 2); XCTAssertEqual(before.first { $0.id == 1 }?.frame.minX, 100); XCTAssertEqual(before.last?.title, "App 2")
        w.pan(on: 7, dx: 5000, dy: -20)
        XCTAssertEqual(w.board(on: 7), before, "looking elsewhere moves nothing on the board")
        close(w.camera(on: 7), CGPoint(x: 5000, y: -20))
        w.carry(1, dx: 40, dy: 5)
        XCTAssertEqual(w.board(on: 7).first { $0.id == 1 }?.frame.minX, 140)
        XCTAssertEqual(w.board(on: 9), [])
    }

    func testEdges() {
        let r = CGRect(x: 100, y: 100, width: 400, height: 300)
        func e(_ x: CGFloat, _ y: CGFloat) -> BoardEdges { .near(CGPoint(x: x, y: y), of: r) }
        XCTAssertEqual(e(300, 250), []); XCTAssertEqual(e(80, 250), []); XCTAssertEqual(e(96, 250), .left); XCTAssertEqual(e(498, 250), .right)
        XCTAssertEqual(e(300, 103), .top); XCTAssertEqual(e(300, 404), .bottom); XCTAssertEqual(e(497, 397), [.right, .bottom]); XCTAssertEqual(e(115, 101), [.left, .top])
        XCTAssertEqual(BoardEdges.near(CGPoint(x: 10, y: 8), of: CGRect(x: 0, y: 0, width: 20, height: 16)), [], "a tiny window can still be picked up")
        let least = CGSize(width: 200, height: 120)
        XCTAssertEqual(BoardEdges.right.pull(r, 50, 99, least: least), CGRect(x: 100, y: 100, width: 450, height: 300))
        XCTAssertEqual(([.left, .top] as BoardEdges).pull(r, 50, -20, least: least), CGRect(x: 150, y: 80, width: 350, height: 320))
        XCTAssertEqual(BoardEdges.left.pull(r, 900, 0, least: least), CGRect(x: 300, y: 100, width: 200, height: 300), "the other edge stays")
        XCTAssertEqual(BoardEdges.top.resized(r, to: CGSize(width: 400, height: 100)), CGRect(x: 100, y: 300, width: 400, height: 100))
    }
}
