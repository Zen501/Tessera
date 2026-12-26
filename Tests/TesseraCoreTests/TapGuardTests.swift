@testable import TesseraCore
import XCTest

final class TapGuardTests: XCTestCase {
    private func step(_ g: inout TapGuard, _ now: Double, trusted: Bool = true, refused: Bool = false, silence: Double = 0, on: Bool = true) -> TapGuard.Step {
        g.step(now: now, isTrusted: trusted, isRefused: refused, silence: silence, isListening: on)
    }

    func testLetsGoWithoutThePermission() {
        var g = TapGuard()
        XCTAssertEqual(step(&g, 1), .nothing)
        XCTAssertEqual(step(&g, 2, trusted: false), .leave)
        XCTAssertEqual(step(&g, 2, trusted: false, on: false), .leave, "never comes back in while it isn't allowed")
        // One question that's turned down can be a hiccup, two in a row can't. Meanwhile it doesn't push its way back in.
        g = TapGuard()
        XCTAssertEqual(step(&g, 1, refused: true, on: false), .nothing)
        XCTAssertEqual(step(&g, 2, refused: true, on: false), .leave)
        g = TapGuard()
        XCTAssertEqual(step(&g, 1, refused: true), .nothing); XCTAssertEqual(step(&g, 2), .nothing); XCTAssertEqual(step(&g, 3, refused: true), .nothing)
    }

    func testRestsWhileTesseraHangs() {
        var g = TapGuard()
        XCTAssertEqual(step(&g, 1, silence: 2), .nothing)
        XCTAssertEqual(step(&g, 2, silence: 3), .rest)
        for t in 3..<200 { XCTAssertEqual(step(&g, Double(t), silence: Double(t), on: false), .nothing) }
        XCTAssertEqual(step(&g, 200, on: false), .resume, "back as soon as it answers")
        XCTAssertEqual(step(&g, 201), .nothing)
        XCTAssertFalse(g.isResting)
    }

    func testTakesABreakWhenCutOffAgainAndAgain() {
        var g = TapGuard()
        XCTAssertEqual(step(&g, 0, on: false), .resume)
        XCTAssertEqual(step(&g, 1, on: false), .resume)
        XCTAssertEqual(step(&g, 2, on: false), .nothing)
        XCTAssertTrue(g.isOnBreak(30))
        for t in 3..<62 { XCTAssertEqual(step(&g, Double(t), on: false), .nothing) }
        XCTAssertEqual(step(&g, 62, on: false), .resume)
        // Now and then is nothing to worry about.
        g = TapGuard()
        for t in stride(from: 0.0, to: 1000, by: 40) { XCTAssertEqual(step(&g, t, on: false), .resume) }
    }
}
