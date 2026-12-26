#if canImport(CoreGraphics)
import CoreGraphics
#endif
import XCTest
@testable import TesseraCore

final class LiveLinkTests: XCTestCase {
    func testMessagesSurviveTheTrip() {
        let all: [LiveMessage] = [.place(id: 7, pid: 42, at: CGPoint(x: -120.25, y: 33), size: CGSize(width: 900, height: 560.5), zoom: 0.8, visible: true), .free(id: 7, home: nil),
                                  .free(id: 8, home: CGRect(x: 1, y: 2, width: 3, height: 4)), .ready(id: 1, scales: false), .moved(id: 3, to: CGRect(x: 5, y: -6, width: 70, height: 80))]
        for m in all { XCTAssertEqual(LiveMessage(m.text), m) }
        for bad in ["", "place", "place 1", "place 1 2 3 4 5 6 nan 1", "place 1 2 0 0 10 10 0 1", "place 1 2 0 0 -5 10 1 1", "free x", "free 1 2", "rm -rf 1", "ready 1 1 1", "moved 1 a b c d"] { XCTAssertNil(LiveMessage(bad), bad) }
    }

    func testOnlyTheNewestPlaceCounts() {
        func p(_ id: UInt32, _ x: CGFloat) -> LiveMessage { .place(id: id, pid: 1, at: CGPoint(x: x, y: 0), size: CGSize(width: 9, height: 9), zoom: 1, visible: true) }
        XCTAssertEqual(LiveMessage.latest([p(1, 1), p(1, 2), p(2, 5), .free(id: 1, home: nil), p(1, 3), p(1, 4)]), [p(1, 2), p(2, 5), .free(id: 1, home: nil), p(1, 4)])
    }

    func testTheTwoEndsHearEachOther() {
        let folder = NSTemporaryDirectory() + "live\(getpid())"
        defer { try? FileManager.default.removeItem(atPath: folder) }
        let heard = expectation(description: "both"); heard.expectedFulfillmentCount = 2
        let queue = DispatchQueue(label: "live")
        let shell = LiveLink(.shell, folder: folder, queue: queue) { if $0 == [.ready(id: 4, scales: true)] { heard.fulfill() } }
        XCTAssertEqual(shell?.send(.free(id: 1, home: nil), to: .terminal), false, "nobody there yet")
        let terminal = LiveLink(.terminal, folder: folder, queue: queue) { if $0.last == .free(id: 9, home: nil) { heard.fulfill() } }
        XCTAssertEqual(shell?.send(.free(id: 9, home: nil), to: .terminal), true)
        XCTAssertEqual(terminal?.send(.ready(id: 4, scales: true), to: .shell), true)
        XCTAssertEqual(shell?.send(.free(id: 9, home: nil), to: .browser), false)
        wait(for: [heard], timeout: 5)
    }
}
