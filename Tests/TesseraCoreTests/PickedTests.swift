import XCTest
@testable import TesseraCore

final class PickedTests: XCTestCase {
    func testList() {
        let all = ["memory", "cpu", "gpu", "disk"]
        XCTAssertEqual(Picked.list("cpu, Memory , cpu, moon", all: all), ["cpu", "memory"])
        XCTAssertEqual(Picked.list("none", all: all), [])
        XCTAssertEqual(Picked.text([]), "none")
        XCTAssertEqual(Picked.toggle("gpu", in: ["cpu"]), ["cpu", "gpu"])
        XCTAssertEqual(Picked.toggle("cpu", in: ["cpu"]), [])
        XCTAssertEqual(Picked.change("cpu", to: "disk", in: ["memory", "cpu"]), ["memory", "disk"])
        XCTAssertEqual(Picked.change("cpu", to: "memory", in: ["memory", "cpu"]), ["cpu", "memory"])
        XCTAssertEqual(Picked.move("gpu", by: -1, in: ["cpu", "gpu"]), ["gpu", "cpu"])
        XCTAssertEqual(Picked.move("gpu", by: 5, in: ["gpu", "cpu", "disk"]), ["cpu", "disk", "gpu"])
    }
    func testDefaultsAreKnown() {
        let c = Config("")
        XCTAssertEqual(TypedShape.list(c.text("lock:symbols")), [.dot, .heart, .star, .flower, .diamond])
        XCTAssertEqual(c.text("lock:typed"), "symbols")
        XCTAssertEqual(TypedShape.list("none"), [.dot])
    }
    func testShapes() {
        for s in TypedShape.allCases {
            let o = s.outline
            XCTAssertEqual(o.count, TypedShape.count)
            for p in o { XCTAssertTrue(p.x.isFinite && p.y.isFinite && abs(p.x) < 1.2 && abs(p.y) < 1.2, "\(s) \(p)") }
            XCTAssertGreaterThan(o.map(\.x).max()! - o.map(\.x).min()!, 1.3, "\(s)")
            // Left and right are alike, so nothing leans.
            XCTAssertEqual(o.map(\.x).max()!, -o.map(\.x).min()!, accuracy: 0.03, "\(s)")
        }
        let half = TypedShape.star.outline(from: .dot, part: 0)
        XCTAssertEqual(half[7].x, TypedShape.dot.outline[7].x, accuracy: 0.0001)
    }
}
