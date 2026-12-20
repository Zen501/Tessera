import XCTest
@testable import TesseraCore

final class SpectrumTests: XCTestCase {
    private func tone(_ hz: Double, _ loud: Double = 0.4) -> [Float] { (0..<Spectrum.size).map { Float(loud * sin(2 * .pi * hz * Double($0) / 48_000)) } }

    func testATonePeaksInItsPlace() {
        let s = Spectrum(bars: 40), m = s.transform(tone(48_000 / 2048 * 64)), top = m.indices.max { m[$0] < m[$1] }!
        XCTAssertEqual(top, 64); XCTAssertEqual(m[64], 0.4, accuracy: 0.02)
        var places: [Int] = []
        for hz in [80.0, 440, 3000, 9000] {
            var s = Spectrum(bars: 40)
            for _ in 0..<30 { s.update(tone(hz), rate: 48_000, seconds: 1.0 / 60) }
            places.append(s.bars.indices.max { s.bars[$0] < s.bars[$1] }!)
            XCTAssertTrue(s.bars.allSatisfy { (0...1.001).contains($0) })
        }
        XCTAssertEqual(places, places.sorted()); XCTAssertEqual(Set(places).count, 4)
    }

    func testFallsToSilence() {
        var s = Spectrum(bars: 20)
        for _ in 0..<20 { s.update(tone(500), rate: 48_000, seconds: 1.0 / 60) }
        XCTAssertFalse(s.isSilent)
        for _ in 0..<90 { s.update([], rate: 48_000, seconds: 1.0 / 60) }
        XCTAssertTrue(s.isSilent)
    }
}
