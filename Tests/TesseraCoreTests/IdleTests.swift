import XCTest
@testable import TesseraCore

final class IdleTests: XCTestCase {
    typealias D = IdleTracker.Decision
    func testStagesComeInOrder() {
        var t = IdleTracker()
        func at(_ idle: Double, battery: Bool = false) -> D { t.update(now: 10_000 + idle, idle: idle, busy: false, onBattery: battery, locked: false) }
        XCTAssertEqual(at(179), D()); XCTAssertEqual(at(180), D(dim: true)); XCTAssertEqual(at(300), D(dim: true, lock: true)); XCTAssertEqual(at(600), D(dim: true, lock: true, off: true))
        XCTAssertEqual(at(90, battery: true), D(dim: true)); XCTAssertEqual(at(150, battery: true), D(dim: true, lock: true))
    }

    /// The end of a film must not lock the screen at that very moment.
    func testVideoKeepsItAwakeAndRestartsTheClock() {
        var t = IdleTracker()
        for s in stride(from: 0.0, to: 7200, by: 60) { XCTAssertEqual(t.update(now: s, idle: s, busy: true, onBattery: true, locked: false), D()) }
        XCTAssertEqual(t.update(now: 7200, idle: 7200, busy: false, onBattery: false, locked: false), D())
        XCTAssertTrue(t.update(now: 7140 + 300, idle: 7440, busy: false, onBattery: false, locked: false).lock)
        t.configure(Config("idle {\n lock = false\n}")); XCTAssertFalse(t.update(now: 9999, idle: 9999, busy: false, onBattery: false, locked: false).lock)
    }

    func testLockedScreenTurnsOffSoon() {
        var t = IdleTracker()
        XCTAssertEqual(t.update(now: 100, idle: 10, busy: false, onBattery: false, locked: true), D()); XCTAssertEqual(t.update(now: 100, idle: 61, busy: true, onBattery: false, locked: true), D(dim: true, off: true))
        var never = IdleTracker(Config("idle {\n screen_off = false\n dim = false\n}")); XCTAssertEqual(never.update(now: 100, idle: 900, busy: false, onBattery: false, locked: true), D())
    }

    func testWrongPasswordsSlowDown() {
        var r = LockRules(now: 0, automatic: true, grace: 4)
        XCTAssertTrue(r.opensFreely(now: 3)); XCTAssertFalse(r.opensFreely(now: 4)); XCTAssertFalse(LockRules(now: 0, automatic: false, grace: 4).opensFreely(now: 0))
        for _ in 0..<4 { r.failed(now: 10) }; XCTAssertEqual(r.wait(now: 10), 0); XCTAssertFalse(r.opensFreely(now: 1))
        r.failed(now: 10); XCTAssertEqual(r.wait(now: 10), 30); XCTAssertEqual(r.wait(now: 41), 0)
        for _ in 0..<40 { r.failed(now: 10) }; XCTAssertEqual(r.wait(now: 10), 900)
    }

    func testBrightness() {
        let low = Brightness.onBattery(0.8, factor: 0.75); XCTAssertEqual(low, 0.6, accuracy: 0.001)
        XCTAssertEqual(Brightness.onPower(low, lowered: (0.8, low)), 0.8); XCTAssertEqual(Brightness.onPower(0.3, lowered: (0.8, low)), 0.3)
        XCTAssertEqual(Brightness.idle(0.05, level: 0.1), 0.05)
    }

    func testWeather() {
        let w = Weather(data: Data(#"{"current":{"time":"x","temperature_2m":10.2,"apparent_temperature":9.6,"weather_code":0,"is_day":1},"daily":{"time":["x"],"temperature_2m_max":[18.0],"temperature_2m_min":[7.1]}}"#.utf8))
        XCTAssertEqual(w?.summary.name, "Clear"); XCTAssertEqual(w?.high, 18); XCTAssertNil(Weather(data: Data("{}".utf8)))
        XCTAssertNil(Weather.place(from: Data(#"{"generationtime_ms":0.5}"#.utf8)))
        let p = Weather.place(from: Data(#"{"results":[{"name":"Riyadh","latitude":24.68773,"longitude":46.72185}]}"#.utf8))!
        XCTAssertTrue(Weather.url(p, fahrenheit: false)!.absoluteString.contains("latitude=24.7")); XCTAssertNotNil(Weather.placeURL("الرياض & x"))
    }

    func testUpgradeFrom04() {
        let old = "icons {\n}\nwallpaper {\n}\nframe {\n}\nbind = ALT, X, exec, open ~\n", new = Config(ConfigMigration.upgrade(old)!)
        XCTAssertEqual(new.problems, []); XCTAssertEqual(new.binds.map(\.action), [.exec("open ~"), .wallpapers, .toggleInfinite, .home, .nextWallpaper, .previousWallpaper, .toggleDesktop, .notes, .taskManager]); XCTAssertEqual(new.number("idle:lock_minutes"), 5)
        XCTAssertNil(ConfigMigration.upgrade(ConfigMigration.upgrade(old)!)); XCTAssertNil(ConfigMigration.upgrade(defaultConfig))
    }
}
