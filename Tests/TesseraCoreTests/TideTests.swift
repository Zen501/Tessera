import XCTest
@testable import TesseraCore

final class TideTests: XCTestCase {
    private func run(_ goal: Double, seconds: Double = 6, step: Double = 1.0 / 60) -> Tide {
        var t = Tide()
        for _ in 0..<Int(seconds / step) { t.advance(step, to: goal, activity: goal) }
        return t
    }

    func testBusierMeansHigherAndFaster() {
        let calm = run(0.1), busy = run(0.9)
        XCTAssertEqual(calm.level, 0.1, accuracy: 0.01); XCTAssertEqual(busy.level, 0.9, accuracy: 0.01)
        XCTAssertGreaterThan(busy.phase, calm.phase * 2)
        func height(_ t: Tide) -> Double { let h = stride(from: 0, through: 1, by: 0.01).map { t.surface(at: $0) }; return h.max()! - h.min()! }
        XCTAssertGreaterThan(height(busy), height(calm) * 2)
    }

    func testSameAtAnyFrameRateAndNeverOutside() {
        XCTAssertEqual(run(0.6, step: 1.0 / 120).level, run(0.6, step: 1.0 / 24).level, accuracy: 0.01)
        for t in [run(0), run(1), run(5), run(-2)] { for back in [true, false] { for x in stride(from: 0, through: 1, by: 0.02) { XCTAssertTrue((0...1).contains(t.surface(at: x, back: back))) } } }
        XCTAssertEqual(run(0).surface(at: 0.3), 0)
    }
}
