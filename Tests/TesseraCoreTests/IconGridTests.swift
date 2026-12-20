import XCTest
@testable import TesseraCore

final class IconGridTests: XCTestCase {
    typealias Cell = IconGrid.Cell
    func testStylesStartInTheirOwnCorner() {
        let area = CGRect(x: 50, y: 30, width: 800, height: 600)
        func first(_ f: IconGrid.Flow) -> [CGRect] { let g = IconGrid(area: area, size: CGSize(width: 80, height: 100), flow: f), c = g.arrange(["a", "b"], saved: [:]); return [g.frame(c["a"]!), g.frame(c["b"]!)] }
        XCTAssertEqual(first(.downFromLeft).map(\.origin), [CGPoint(x: 50, y: 30), CGPoint(x: 50, y: 130)])
        XCTAssertEqual(first(.downFromRight).map(\.origin), [CGPoint(x: 770, y: 30), CGPoint(x: 770, y: 130)])
        XCTAssertEqual(first(.acrossFromLeft).map(\.origin), [CGPoint(x: 50, y: 30), CGPoint(x: 130, y: 30)])
        for f in [IconGrid.Flow.downFromLeft, .downFromRight] { let g = IconGrid(area: area, size: CGSize(width: 80, height: 100), flow: f); XCTAssertEqual(g.cell(at: g.frame(Cell(3, 2)).center), Cell(3, 2)) }
    }

    func testNeverOverlaps() {
        for _ in 0..<400 {
            let area = CGRect(x: 0, y: 0, width: CGFloat.random(in: 100...900), height: .random(in: 100...700))
            let g = IconGrid(area: area, size: CGSize(width: 80, height: 90), flow: [.downFromLeft, .downFromRight, .acrossFromLeft].randomElement()!, blocked: Bool.random() ? [CGRect(x: 100, y: 0, width: 150, height: 120)] : [])
            let ids = (0..<Int.random(in: 1...40)).map { "i\($0)" }
            let saved = Dictionary(uniqueKeysWithValues: ids.shuffled().prefix(10).map { ($0, Cell(.random(in: -1...12), .random(in: -1...9))) })
            var cells = g.arrange(ids, saved: saved); let count = cells.count
            for _ in 0..<10 {
                XCTAssertEqual(Set(cells.values).count, cells.count)
                for c in cells.values { XCTAssertTrue(area.insetBy(dx: -1, dy: -1).contains(g.frame(c)) || g.columns == 1 || g.rows == 1); XCTAssertFalse(g.blocked.contains { $0.insetBy(dx: 2, dy: 2).intersects(g.frame(c)) }) }
                let some = Set(cells.keys.shuffled().prefix(.random(in: 0...6)))
                cells = g.move(some, in: cells, from: Cell(.random(in: 0...9), .random(in: 0...6)), to: Cell(.random(in: 0...9), .random(in: 0...6)))
                XCTAssertEqual(cells.count, count)
            }
        }
    }

    func testDropOnAnotherIconTakesTheNearestPlace() {
        let g = IconGrid(area: CGRect(x: 0, y: 0, width: 400, height: 400), size: CGSize(width: 100, height: 100), flow: .downFromLeft)
        let out = g.move(["a"], in: ["a": Cell(0, 0), "b": Cell(2, 2)], from: Cell(0, 0), to: Cell(2, 2))
        XCTAssertEqual(out["b"], Cell(2, 2)); XCTAssertTrue([Cell(1, 2), Cell(2, 1), Cell(3, 2), Cell(2, 3)].contains(out["a"]!))
    }
}
