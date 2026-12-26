import XCTest
@testable import TesseraCore

final class BrowsingTests: XCTestCase {
    private func go(_ s: String) -> String? { Browsing.destination(s)?.absoluteString }

    func testWarnsBeforeEmailAndBanks() throws {
        func care(_ s: String) throws -> Browsing.Care? { Browsing.care(try XCTUnwrap(URL(string: s))) }
        for s in ["https://mail.google.com/mail/u/0", "https://www.gmail.com", "https://accounts.google.com/v3/signin/identifier?x=1", "https://accounts.google.com/ServiceLogin?service=mail", "https://outlook.live.com/", "https://www.icloud.com/mail"] { XCTAssertEqual(try care(s), .mail, s) }
        for s in ["https://www.paypal.com/", "https://alrajhibank.com.sa/en", "https://www.riyadbank.com", "https://online.bankofamerica.com/", "https://banking.example.de", "https://name.bank/x", "https://www.alinma.com"] { XCTAssertEqual(try care(s), .bank, s) }
        for s in ["https://www.youtube.com/watch?v=1", "https://music.youtube.com", "https://accounts.google.com/ServiceLogin?passive=true&service=youtube", "https://open.spotify.com", "https://soundcloud.com", "https://www.google.com/search?q=gmail+bank", "https://notgmail.com", "https://embankments.org", "about:blank"] { XCTAssertNil(try care(s), s) }
        // Everybody reads it once, also those who had the browser before.
        XCTAssertFalse(try JSONDecoder().decode(BrowserState.self, from: Data("{\"engine\":\"brave\"}".utf8)).knowsLimits)
        var b = BrowserState(); b.knowsLimits = true
        XCTAssertTrue(try JSONDecoder().decode(BrowserState.self, from: JSONEncoder().encode(b)).knowsLimits)
    }

    func testAddresses() {
        XCTAssertEqual(go("example.com"), "https://example.com"); XCTAssertEqual(go(" example.com/a?b=c#d "), "https://example.com/a?b=c#d")
        XCTAssertEqual(go("http://example.com"), "http://example.com"); XCTAssertEqual(go("localhost:8080/x"), "http://localhost:8080/x")
        XCTAssertEqual(go("192.168.1.1"), "http://192.168.1.1"); XCTAssertEqual(go("sub.example.co.uk:444"), "https://sub.example.co.uk:444")
        XCTAssertNil(go("   "))
    }

    func testEverythingElseIsASearch() {
        for s in ["cats", "what is 3.5", "3.5", "v1.2", "a b.com", "javascript:alert(1)", "file:///etc/passwd", "data:text/html,hi", "user@example.com", "example.com:99999", "http://", "a..b", "tel:123", "C++"] {
            XCTAssertTrue(go(s)?.hasPrefix("https://duckduckgo.com/?q=") == true, "\(s) \(go(s) ?? "")")
        }
        XCTAssertEqual(go("C++"), "https://duckduckgo.com/?q=C%2B%2B")
        XCTAssertEqual(Browsing.destination("a&b", engine: "brave")?.absoluteString, "https://search.brave.com/search?q=a%26b")
        XCTAssertTrue(Browsing.destination("x", engine: "?")?.host == "duckduckgo.com")
    }

    func testShown() {
        XCTAssertEqual(Browsing.shown(URL(string: "https://www.example.com/very/long")), "example.com"); XCTAssertEqual(Browsing.shown(URL(string: "http://localhost:80/")), "localhost:80")
        XCTAssertEqual(Browsing.shown(URL(string: "https://bank.com@evil.example/")), "evil.example"); XCTAssertEqual(Browsing.shown(nil), "")
    }

    func testLinks() {
        func w(_ s: String, main: Bool = true, pressed: Bool = true) -> Browsing.Way { Browsing.way(URL(string: s)!, isMain: main, isPressed: pressed) }
        XCTAssertEqual(w("https://a.b"), .go); XCTAssertEqual(w("about:blank"), .go); XCTAssertEqual(w("about:config"), .refuse)
        for s in ["file:///etc/passwd", "javascript:x", "data:text/html,x", "smb://server", "x-apple.systempreferences:x", "SSH://x"] { XCTAssertEqual(w(s), .refuse, s) }
        XCTAssertEqual(w("data:text/html,x", main: false), .go)
        XCTAssertEqual(w("mailto:a@b.c"), .ask); XCTAssertEqual(w("mailto:a@b.c", pressed: false), .refuse); XCTAssertEqual(w("zoommtg:x", main: false), .refuse)
    }

    func testFileNames() {
        XCTAssertEqual(Browsing.fileName("../../.ssh/authorized_keys"), "-..-.ssh-authorized_keys"); XCTAssertEqual(Browsing.fileName(".hidden"), "hidden"); XCTAssertEqual(Browsing.fileName(" \u{0} "), "download")
        XCTAssertEqual(Browsing.fileName("photo\u{202E}gpj.app"), "photogpj.app"); XCTAssertEqual(Browsing.fileName("a:b/c.pdf"), "a-b-c.pdf")
        let long = Browsing.fileName(String(repeating: "x", count: 500) + ".pdf"); XCTAssertEqual(long.count, 104); XCTAssertTrue(long.hasSuffix(".pdf"))
        XCTAssertEqual(Browsing.freeName("a.pdf") { ["a.pdf", "a 2.pdf"].contains($0) }, "a 3.pdf"); XCTAssertEqual(Browsing.freeName("a") { _ in false }, "a")
        XCTAssertTrue(Browsing.isProgram("x.DMG")); XCTAssertTrue(Browsing.isProgram("x.pdf.command")); XCTAssertFalse(Browsing.isProgram("x.pdf"))
    }

    func testColors() {
        XCTAssertEqual(Browsing.pageColor("rgb(255, 0, 16)"), 0xFF0010); XCTAssertEqual(Browsing.pageColor("rgba(1, 2, 3, 0.9)"), 0x010203)
        for s in ["rgba(0, 0, 0, 0)", "red", "rgb(300, 0, 0)", "rgb(1,2)", "rgb(1,2,3);x", String(repeating: "rgb(", count: 100)] { XCTAssertNil(Browsing.pageColor(s), s) }
        let c = Browsing.colors("# x\nforeground #112233\nbackground #ffffff\ncursor #0000ff\nbad #12\n")
        XCTAssertEqual(c?.back, 0xFFFFFF); XCTAssertEqual(c?.text, 0x112233); XCTAssertEqual(c?.accent, 255); XCTAssertNil(Browsing.colors("background #fff"))
    }

    func testBlockListIsValid() throws {
        let rules = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(Browsing.blockList().utf8)) as? [[String: Any]])
        XCTAssertEqual(rules.count, Browsing.blocked.count + 1); XCTAssertEqual(Set(Browsing.blocked).count, Browsing.blocked.count)
        let filters = rules.dropLast().compactMap { ($0["trigger"] as? [String: Any])?["url-filter"] as? String }
        func blocks(_ u: String) -> Bool { filters.contains { u.range(of: $0, options: .regularExpression) != nil } }
        XCTAssertTrue(blocks("https://ad.doubleclick.net/x")); XCTAssertTrue(blocks("https://criteo.com/")); XCTAssertFalse(blocks("https://notcriteo.com/")); XCTAssertFalse(blocks("https://example.com/?u=https://criteo.com/"))
    }

    func testStateSurvives() throws {
        var s = BrowserState()
        s.toggleFavorite("A", "https://a.b"); s.toggleFavorite("", "https://c.d"); s.toggleFavorite("A", "https://a.b"); s.tabs = ["https://x.y"]; s.clearness = 0.6
        XCTAssertEqual(s.favorites.map(\.title), ["https://c.d"])
        XCTAssertEqual(try JSONDecoder().decode(BrowserState.self, from: JSONEncoder().encode(s)), s)
        XCTAssertEqual(try JSONDecoder().decode(BrowserState.self, from: Data(#"{"clearness": 9, "tabs": 3, "blocks": false}"#.utf8)).clearness, 1)
    }
}
