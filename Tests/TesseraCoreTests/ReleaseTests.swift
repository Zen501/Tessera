import XCTest
@testable import TesseraCore

final class ReleaseTests: XCTestCase {
    func testVersions() {
        func v(_ s: String) -> Version { Version(s)! }
        XCTAssertLessThan(v("0.9.0"), v("v0.10")); XCTAssertEqual(v("v1.2"), v("1.2.0")); XCTAssertLessThan(v("1.0.0-beta.2"), v("1.0.0-beta.10"))
        XCTAssertLessThan(v("1.0.0-beta"), v("1.0.0")); XCTAssertGreaterThan(v("1.0.1-beta"), v("1.0.0")); XCTAssertEqual(v("v0.9.0").description, "0.9.0")
        for bad in ["", "latest", "1..2", "1.2.3.4.5", "-1.0", "1.0-", "1.0-a/b", "1.x"] { XCTAssertNil(Version(bad), bad) }
    }

    private func release(_ url: String, digest: String = "sha256:" + String(repeating: "ab", count: 32), name: String = "Tessera-0.9.1.zip", draft: Bool = false) -> Release? {
        Release(data: Data(#"{"tag_name":"v0.9.1","body":"One\r\nTwo","draft":\#(draft),"assets":[{"name":"\#(name)","size":100,"browser_download_url":"\#(url)","digest":"\#(digest)"}]}"#.utf8), repository: "Zen501/Tessera")
    }

    func testOnlyTrustsTheProjectsOwnDownload() {
        let good = "https://github.com/Zen501/Tessera/releases/download/v0.9.1/Tessera-0.9.1.zip"
        XCTAssertEqual(release(good)?.download?.sha256.count, 64)
        XCTAssertEqual(release(good)?.notes, "One\nTwo")
        for bad in ["http://github.com/Zen501/Tessera/releases/download/v0.9.1/Tessera-0.9.1.zip", "https://github.com.evil.com/Zen501/Tessera/releases/download/v0.9.1/Tessera-0.9.1.zip",
                    "https://github.com/Other/Tessera/releases/download/v0.9.1/Tessera-0.9.1.zip", "https://github.com/Zen501/Tessera/releases/download/../../../x/Tessera-0.9.1.zip", "https://evil@evil.com/Zen501/Tessera/releases/download/x"] {
            XCTAssertNotNil(release(bad)); XCTAssertNil(release(bad)?.download, bad)
        }
        XCTAssertNil(release(good, digest: "")?.download); XCTAssertNil(release(good, digest: "md5:abc")?.download); XCTAssertNil(release(good, name: "Other.zip")?.download)
        XCTAssertNil(release(good, draft: true))
        XCTAssertNil(Release(data: Data("{}".utf8), repository: "Zen501/Tessera"))
        XCTAssertNil(Release.latestURL("a/b/c")); XCTAssertNil(Release.latestURL("a/..")); XCTAssertNil(Release.latestURL("")); XCTAssertNil(Release.latestURL("a/b?x"))
        XCTAssertEqual(Release.latestURL("Zen501/Tessera")?.absoluteString, "https://api.github.com/repos/Zen501/Tessera/releases/latest")
    }

    func testUpgradeTo09() {
        let block = "updates {\n    check = true                # asks GitHub once a day whether there's a new version. Nothing is installed by itself\n}\n"
        XCTAssertTrue(defaultConfig.contains(block))
        let none = defaultConfig.replacingOccurrences(of: block, with: "")
        // With both docks, NewDock goes and the other one stays in sight.
        let both = [("taskbar:enabled", "true"), ("dock:show", "hover"), ("launcher:style", "newdock")].reduce(none) { ConfigWriter.set($1.0, to: $1.1, in: $0) }
        let new = ConfigMigration.upgrade(both)!, c = Config(new)
        XCTAssertTrue(c.problems.isEmpty, "\(c.problems)")
        XCTAssertFalse(c.bool("taskbar:enabled")); XCTAssertTrue(c.bool("dock:enabled")); XCTAssertEqual(c.text("dock:show"), "always"); XCTAssertEqual(c.text("launcher:style"), "drawer")
        XCTAssertNil(ConfigMigration.upgrade(new))
        // Turned off already: the rest stays as it was.
        let off = Config(ConfigMigration.upgrade(ConfigWriter.set("dock:show", to: "hover", in: none))!)
        XCTAssertEqual(off.text("dock:show"), "hover")
        // Turning NewDock back on afterwards lasts.
        XCTAssertNil(ConfigMigration.upgrade(ConfigWriter.set("taskbar:enabled", to: "true", in: new)))
    }
}
