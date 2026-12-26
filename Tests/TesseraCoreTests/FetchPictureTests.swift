import XCTest
@testable import TesseraCore

final class FetchPictureTests: XCTestCase {
    func testEveryChipHasItsOwn() {
        XCTAssertEqual(FetchPicture.chip("Apple M3 Pro").name, "chip-m3-pro"); XCTAssertEqual(FetchPicture.chip("Apple M5").name, "chip-m5")
        XCTAssertEqual(FetchPicture.chip("Intel(R) Core(TM) i7-9750H CPU @ 2.60GHz").name, "chip-intel-core-i7-9750h-2-60ghz"); XCTAssertEqual(FetchPicture.chip("../..").name, "chip-mine")
    }

    func testKeepReplaceRemove() throws {
        let root = NSTemporaryDirectory() + "fetch-\(UUID().uuidString)", fm = FileManager.default
        defer { try? fm.removeItem(atPath: root) }
        try fm.createDirectory(atPath: root, withIntermediateDirectories: true)
        for n in ["a.gif", "b.png", "c.txt"] { try n.write(toFile: root + "/" + n, atomically: true, encoding: .utf8) }
        let home = root + "/home"
        XCTAssertNil(FetchPicture.current(in: home))
        XCTAssertTrue(try FetchPicture.keep(root + "/a.gif", in: home).hasSuffix("fetch-picture.gif"))
        try FetchPicture.keep(root + "/b.png", in: home)
        XCTAssertEqual(FetchPicture.current(in: home), home + "/fetch-picture.png"); XCTAssertEqual(try fm.contentsOfDirectory(atPath: home).count, 1)
        // Keeping the one that's already kept must not lose it.
        try FetchPicture.keep(home + "/fetch-picture.png", in: home)
        XCTAssertNotNil(FetchPicture.current(in: home))
        XCTAssertThrowsError(try FetchPicture.keep(root + "/c.txt", in: home)); XCTAssertThrowsError(try FetchPicture.keep(root + "/none.png", in: home))
        FetchPicture.remove(in: home)
        XCTAssertNil(FetchPicture.current(in: home)); XCTAssertTrue(fm.fileExists(atPath: root + "/a.gif"))
    }
}
