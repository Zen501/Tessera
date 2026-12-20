import XCTest
@testable import TesseraCore

final class EightTests: XCTestCase {
    func testSymbols() {
        XCTAssertEqual(AppSymbol.name(bundleID: "dev.tessera.terminal", app: "Tessera Terminal"), "terminal")
        XCTAssertEqual(AppSymbol.name(bundleID: "com.spotify.client", app: "Spotify"), "music.note")
        XCTAssertEqual(AppSymbol.name(bundleID: "company.thebrowser.Browser", app: "Arc"), "globe")
        XCTAssertEqual(AppSymbol.name(bundleID: "com.example.research", app: "Research"), "macwindow")
        XCTAssertEqual(AppSymbol.name(bundleID: "com.roblox.RobloxStudio", app: "RobloxStudio"), "chevron.left.forwardslash.chevron.right")
    }

    func testTimedLyrics() {
        let l = Lyrics(timed: "[ar:someone]\r\n[00:10.50] second\n[00:02.00][01:00.0] first\nno time\n[00:20.00]\n")
        XCTAssertEqual(l.lines.map(\.text), ["first", "second", "", "first"])
        XCTAssertEqual(l.lines.map(\.time), [2, 10.5, 20, 60])
        XCTAssertTrue(l.isTimed)
        XCTAssertNil(l.line(at: 1)); XCTAssertEqual(l.line(at: 2), 0); XCTAssertEqual(l.line(at: 15), 1); XCTAssertEqual(l.line(at: 500), 3)
        XCTAssertFalse(Lyrics(timed: "words only").isTimed)
        XCTAssertNil(Lyrics(plain: "a\nb\n\n").line(at: 3)); XCTAssertEqual(Lyrics(plain: "a\nb\n\n").lines.count, 2)
    }

    func testLyricsTitles() {
        func c(_ t: String, _ a: String) -> [String] { let r = Lyrics.clean(title: t, artist: a); return [r.title, r.artist] }
        XCTAssertEqual(c("Song (Official Video)", "Band"), ["Song", "Band"])
        XCTAssertEqual(c("Band - Song [Lyric Video]", "uploader99"), ["Song", "Band"])
        XCTAssertEqual(c("Song - Remastered 2011", "Band"), ["Song", "Band"])
        XCTAssertEqual(c("Song - 2011 Remaster", "Band"), ["Song", "Band"])
        XCTAssertEqual(c("Song feat. Other", "Band"), ["Song", "Band"])
        XCTAssertTrue(Lyrics.supports(source: "SoundCloud · Chrome")); XCTAssertTrue(Lyrics.supports(source: "Spotify")); XCTAssertFalse(Lyrics.supports(source: "YouTube · Safari"))
        XCTAssertEqual(Lyrics.searchURL(title: "A & B", artist: "C")?.absoluteString, "https://lrclib.net/api/search?track_name=A%20%26%20B&artist_name=C")
    }

    func testBestLyrics() {
        let data = Data(#"[{"duration":300,"syncedLyrics":"[00:01.00] far"},{"duration":201,"plainLyrics":"near"},{"duration":205,"syncedLyrics":"[00:01.00] timed","plainLyrics":"x"}]"#.utf8)
        XCTAssertEqual(Lyrics.best(from: data, seconds: 200)?.lines.first?.text, "timed")
        XCTAssertEqual(Lyrics.best(from: data, seconds: 300)?.lines.first?.text, "far")
        XCTAssertEqual(Lyrics.best(from: data, seconds: 50)?.isTimed, false)
        XCTAssertNil(Lyrics.best(from: Data("[]".utf8), seconds: 1))
        XCTAssertEqual(Lyrics.best(from: Data(#"[{"duration":10,"instrumental":true}]"#.utf8), seconds: nil)?.isInstrumental, true)
    }

    func testWeatherPlaces() {
        let data = Data(#"{"results":[{"name":"Paris","latitude":48.85,"longitude":2.35,"admin1":"Ile-de-France","country":"France"},{"name":"Paris","latitude":33.66,"longitude":-95.5,"admin1":"Texas","country":"United States"}]}"#.utf8)
        let all = Weather.places(from: data)
        XCTAssertEqual(all.map(\.detail), ["Ile-de-France, France", "Texas, United States"])
        let back = Weather.Place(saved: all[1].saved)
        XCTAssertEqual(back?.name, "Paris"); XCTAssertEqual(back?.longitude, -95.5)
        XCTAssertNil(Weather.Place(saved: "Paris")); XCTAssertNil(Weather.Place(saved: "999, 0, x"))
        XCTAssertEqual(Weather.guess("Asia/Riyadh"), "Riyadh"); XCTAssertEqual(Weather.guess("America/New_York"), "New York"); XCTAssertNil(Weather.guess("Etc/GMT")); XCTAssertNil(Weather.guess("UTC"))
    }

    func testOwnColors() {
        func lum(_ c: Int) -> Double { [16, 8, 0].enumerated().reduce(0) { r, p in
            let x = Double(c >> p.element & 255) / 255, v = x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4)
            return r + v * [0.2126, 0.7152, 0.0722][p.offset] } }
        for b in stride(from: 0, through: 0xFFFFFF, by: 0x0F1A37) {
            let p = Palette(background: b, accent: 0x123456, second: 0x654321)
            XCTAssertEqual(p.base, b); XCTAssertEqual(p.accentA, 0x123456)
            let hi = max(lum(p.text), lum(b)), lo = min(lum(p.text), lum(b))
            XCTAssertGreaterThan((hi + 0.05) / (lo + 0.05), 3.9, String(b, radix: 16))
        }
    }

    func testUpgradeTo08() {
        let old = defaultConfig.replacingOccurrences(of: "media {\n    lyrics = false              # looks up the words of the song that's playing on lrclib.net\n}\n", with: "")
            .replacingOccurrences(of: "    bar = none                  #", with: "    bar = always                #").replacingOccurrences(of: "bind = $mainMod, Z, toggledesktop", with: "# gone")
        XCTAssertEqual(Config(old).text("infinite:bar"), "always")
        let new = ConfigMigration.upgrade(old)!, c = Config(new)
        XCTAssertTrue(c.problems.isEmpty, "\(c.problems)")
        XCTAssertEqual(c.text("infinite:bar"), "none")
        XCTAssertEqual(c.binds.last { $0.action == .toggleDesktop }?.keyName, "Z")
        XCTAssertNil(ConfigMigration.upgrade(new))
        XCTAssertTrue(Config(defaultConfig).problems.isEmpty)
        XCTAssertEqual(Config(defaultConfig).text("decoration:custom_accent"), "#7A4A44")
    }

    func testTwoPictures() throws {
        let dir = NSTemporaryDirectory() + UUID().uuidString, file = dir + "-a.gif"
        try Data("GIF89a".utf8).write(to: URL(fileURLWithPath: file))
        try FetchPicture.session.keep(file, in: dir)
        XCTAssertNotNil(FetchPicture.session.current(in: dir)); XCTAssertNil(FetchPicture.current(in: dir))
        FetchPicture.session.remove(in: dir)
        XCTAssertNil(FetchPicture.session.current(in: dir))
    }
}
