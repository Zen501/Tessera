import XCTest
@testable import TesseraCore

final class StringsTests: XCTestCase {
    override func tearDown() { Strings.use("en") }

    func testLanguages() {
        XCTAssertFalse(Strings.use("auto", system: ["fr-FR", "en-GB"])); XCTAssertEqual(L("Settings"), "Settings")
        XCTAssertTrue(Strings.use("auto", system: ["fr-FR", "ar-SA", "en"])); XCTAssertEqual(Strings.code, "ar"); XCTAssertTrue(Strings.isRightToLeft)
        XCTAssertEqual(L("Settings"), "الإعدادات"); XCTAssertEqual(L("Workspace %@", "3"), "مساحة العمل 3"); XCTAssertEqual(L("not in any table"), "not in any table")
    }

    func testTablesAreComplete() {
        for l in Strings.languages where l.code != "en" {
            XCTAssertGreaterThan(l.table.count, 350)
            for (english, other) in l.table {
                XCTAssertFalse(other.isEmpty, english)
                XCTAssertEqual(english.components(separatedBy: "%@").count, other.components(separatedBy: "%@").count, english)
            }
        }
    }
}
