import XCTest
@testable import TesseraCore

final class DinoGameTests: XCTestCase {
    private let frame = 1.0 / 60

    func testWaitsUntilTheFirstJump() {
        var g = DinoGame()
        g.advance(1)
        XCTAssertEqual(g.phase, .ready)
        XCTAssertEqual(g.distance, 0)
        g.jump()
        XCTAssertEqual(g.phase, .running)
        XCTAssertEqual(g.takeSounds(), [.jump])
        XCTAssertEqual(g.takeSounds(), [])
    }

    func testStandingStillLosesAndKeepsTheBestScore() {
        var g = DinoGame(best: 3)
        g.jump()
        for _ in 0..<3000 where g.phase == .running { g.advance(frame) }
        XCTAssertEqual(g.phase, .over)
        XCTAssertGreaterThan(g.time, 3)
        XCTAssertEqual(g.best, max(3, g.score))
        let best = g.best
        // A key pressed at the moment of the crash doesn't start over right away.
        g.jump()
        XCTAssertEqual(g.phase, .over)
        for _ in 0..<50 { g.advance(frame) }
        g.jump()
        XCTAssertEqual(g.phase, .running)
        XCTAssertEqual(g.score, 0)
        XCTAssertEqual(g.speed, 6)
        XCTAssertEqual(g.best, best)
    }

    private func jump(_ act: (inout DinoGame, Int) -> Void) -> (peak: Double, frames: Int) {
        var g = DinoGame(), top = 0.0, n = 0
        g.jump()
        while g.y > 0, n < 200 { act(&g, n); g.advance(frame); top = max(top, g.y); n += 1 }
        return (top, n)
    }

    func testJumps() {
        let long = jump { _, _ in }, short = jump { g, i in if i == 2 { g.letGo() }; if i > 2 { g.letGo() } }, dive = jump { g, i in if i == 8 { g.down(true) } }
        XCTAssertEqual(long.peak, 84, accuracy: 3)
        XCTAssertLessThan(short.peak, long.peak - 15)
        XCTAssertGreaterThan(short.peak, 40)
        XCTAssertLessThan(dive.frames, long.frames - 8)
    }

    func testDownInTheAirDucksAfterLanding() {
        var g = DinoGame()
        g.jump()
        g.advance(frame)
        g.down(true)
        XCTAssertFalse(g.ducks)
        for _ in 0..<40 { g.advance(frame) }
        XCTAssertTrue(g.ducks)
        // Ducked, it doesn't jump.
        g.jump()
        XCTAssertEqual(g.y, 0)
        g.down(false)
        XCTAssertFalse(g.ducks)
    }

    func testAHiccupDoesntSkipAhead() {
        var g = DinoGame()
        g.jump()
        g.advance(30)
        XCTAssertLessThan(g.distance, 20)
    }

    func testBeepIsASoundFile() {
        let d = Beep.wav([(440, 0.05), (880, 0.05)])
        XCTAssertEqual(String(decoding: d.prefix(4), as: UTF8.self), "RIFF")
        XCTAssertEqual(d.count, 44 + 2 * 2 * Int(0.05 * 22050))
    }

    /// Somebody who sees what's coming can get past anything, far into the night.
    func testItCanAlwaysBeWon() {
        for seed in 1...6 as ClosedRange<UInt64> {
            var g = DinoGame(seed: seed), sawNight = false, birds = 0
            g.jump()
            for i in 0..<(60 * 75) where g.phase == .running {
                if i % 3 == 0, g.y == 0 {
                    let near = g.obstacles.contains { $0.x < 330 && $0.x + $0.width > 40 }
                    // Tries out what would happen, longest survivor first.
                    let plans: [(duck: Bool, jump: Bool)] = near ? [(false, false), (true, false), (false, true)] : [(false, false)]
                    var chosen = plans[0], longest = -1
                    for p in plans where longest < 75 {
                        var t = g, n = 0
                        t.down(p.duck)
                        if p.jump { t.jump() }
                        while n < 75, t.phase == .running {
                            if n > 0, n % 3 == 0, !p.duck || n > 24, t.y == 0 {
                                t.down(false)
                                if let o = t.obstacles.first(where: { $0.x + $0.width > 60 }), o.x - 90 < t.speed * 8, o.lift < 40 { t.jump() }
                            }
                            t.advance(frame); n += 1
                        }
                        if n > longest { longest = n; chosen = p }
                    }
                    g.down(chosen.duck)
                    if chosen.jump { g.jump() }
                }
                g.advance(frame)
                if g.night > 0.9 { sawNight = true }
                birds = max(birds, g.obstacles.filter { $0.kind == .bird }.count)
            }
            XCTAssertEqual(g.phase, .running, "seed \(seed), score \(g.score), speed \(g.speed), \(g.obstacles.first.map { "\($0)" } ?? "")")
            XCTAssertTrue(sawNight, "seed \(seed), score \(g.score)")
            XCTAssertGreaterThan(birds, 0)
        }
    }
}
