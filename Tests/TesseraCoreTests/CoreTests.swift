#if canImport(CoreGraphics)
import CoreGraphics
#endif
import XCTest
@testable import TesseraCore

private let screen = CGRect(x: 0, y: 0, width: 1600, height: 1000)

private func info(_ id: WindowID, pid: Int32? = nil, app: String = "App", title: String = "", frame: CGRect = CGRect(x: 100, y: 100, width: 600, height: 400), tileable: Bool = true) -> WindowInfo {
    WindowInfo(id: id, pid: pid ?? Int32(id), app: app, bundleID: "com.test.\(app)", title: title, frame: frame, tileable: tileable)
}

private func makeWorld(_ infos: [WindowInfo] = [], config: String = "", twoScreens: Bool = false) -> World {
    let w = World(), c = Config(config)
    w.configure(World.Settings(c), rules: c.rules)
    var m = [Monitor(id: 1, frame: screen, usable: CGRect(x: 0, y: 40, width: 1600, height: 960))]
    if twoScreens { m.append(Monitor(id: 2, frame: CGRect(x: 1600, y: 0, width: 1600, height: 1000), usable: CGRect(x: 1600, y: 40, width: 1600, height: 960))) }
    w.setMonitors(m)
    for i in infos.indices { w.sync(present: Array(infos[...i])) { _ in .closed } }
    return w
}

/// Every layout must cover its area exactly, with no overlaps, whatever was done to it.
private func assertCovers(_ layout: Tiling, _ area: CGRect, file: StaticString = #filePath, line: UInt = #line) {
    let t = layout.tiles(in: area)
    XCTAssertEqual(Set(t.keys), Set(layout.windows), file: file, line: line)
    XCTAssertEqual(layout.windows.count, Set(layout.windows).count, file: file, line: line)
    guard !t.isEmpty else { return }
    let total = t.values.reduce(0) { $0 + $1.width * $1.height }
    XCTAssertEqual(total, area.width * area.height, accuracy: 1, file: file, line: line)
    let r = Array(t.values)
    for i in r.indices { for j in r.indices where j > i {
        let x = r[i].intersection(r[j])
        XCTAssertTrue(x.isNull || x.width < 0.01 || x.height < 0.01, "tiles overlap", file: file, line: line)
    } }
}

final class TilingTests: XCTestCase {
    func testDwindleSpiral() {
        let l = DwindleLayout()
        l.insert(1, near: nil, side: nil, in: screen)
        l.insert(2, near: 1, side: nil, in: screen)
        l.insert(3, near: 2, side: nil, in: screen)
        let t = l.tiles(in: screen)
        XCTAssertEqual(t[1], CGRect(x: 0, y: 0, width: 800, height: 1000))
        XCTAssertEqual(t[2], CGRect(x: 800, y: 0, width: 800, height: 500))
        XCTAssertEqual(t[3], CGRect(x: 800, y: 500, width: 800, height: 500))
    }

    func testRemoveGivesSpaceToSibling() {
        let l = DwindleLayout()
        for i in 1...3 { l.insert(WindowID(i), near: WindowID(i - 1), side: nil, in: screen) }
        l.remove(1)
        let t = l.tiles(in: screen)
        XCTAssertEqual(t[2], CGRect(x: 0, y: 0, width: 1600, height: 500))
        l.remove(2); l.remove(3)
        XCTAssertTrue(l.windows.isEmpty)
    }

    func testMoveEdgeOnlyWorksOnSharedEdges() {
        let l = DwindleLayout()
        l.insert(1, near: nil, side: nil, in: screen)
        l.insert(2, near: 1, side: nil, in: screen)
        XCTAssertTrue(l.moveEdge(.right, of: 1, by: 160, in: screen))
        XCTAssertEqual(l.tiles(in: screen)[1]!.width, 960, accuracy: 0.01)
        XCTAssertFalse(l.moveEdge(.left, of: 1, by: 160, in: screen))
        XCTAssertFalse(l.moveEdge(.down, of: 1, by: 160, in: screen))
        l.grow(2, dx: 160, dy: 0, in: screen)
        XCTAssertEqual(l.tiles(in: screen)[2]!.width, 800, accuracy: 0.01)
    }

    func testRandomOperationsKeepScreenCovered() {
        var rng = SystemRandomNumberGenerator()
        for layout in [DwindleLayout(), MasterLayout()] as [Tiling] {
            for step in 0..<3000 {
                let all = layout.windows
                let pick = all.randomElement(using: &rng) ?? 0
                let dir = Direction.allCases.randomElement(using: &rng)!
                switch Int.random(in: 0..<9, using: &rng) {
                case 0, 1: if all.count < 12 { layout.insert(WindowID(step + 1), near: all.randomElement(), side: Bool.random() ? dir : nil, in: screen) }
                case 2: layout.remove(pick)
                case 3: if let o = all.randomElement() { layout.swap(pick, o) }
                case 4: layout.moveEdge(dir, of: pick, by: CGFloat.random(in: -400...400), in: screen)
                case 5: layout.toggleSplit(pick)
                case 7:
                    if all.count < 12 { layout.insertAtEdge(WindowID(200_000 + step), side: dir) }
                    let twin = layout.copy(), before = layout.tiles(in: screen)
                    XCTAssertEqual(twin.tiles(in: screen), before)
                    twin.remove(pick); twin.equalize()
                    XCTAssertEqual(layout.tiles(in: screen), before, "a copy must not change the original")
                case 6: if !all.isEmpty { layout.replace(pick, with: WindowID(100_000 + step)) }
                default: layout.grow(pick, dx: 50, dy: -50, in: screen)
                }
                assertCovers(layout, screen)
            }
            layout.equalize()
            assertCovers(layout, screen)
        }
    }
}

final class WorldTests: XCTestCase {
    func testGapsAndBorder() {
        let w = makeWorld([info(1), info(2)])
        let v = w.placement().visible
        // 10 px to the screen edge, 10 px (2 x gaps_in) between windows, plus 2 px of border on each side.
        XCTAssertEqual(v[1]!.minX, 12); XCTAssertEqual(v[1]!.minY, 52)
        XCTAssertEqual(v[2]!.minX - v[1]!.maxX, 14)
        XCTAssertEqual(v[2]!.maxX, 1588)
    }

    func testWorkspacesHideAndComeBack() {
        let w = makeWorld([info(1), info(2)])
        let before = w.placement()
        w.go(to: .id(3))
        XCTAssertEqual(w.placement().hidden, [1, 2])
        XCTAssertNil(w.focused)
        w.go(to: .previous)
        XCTAssertEqual(w.placement(), before)
    }

    func testMoveToWorkspace() {
        let w = makeWorld([info(1), info(2)])
        w.move(2, to: .id(4), follow: false)
        XCTAssertEqual(w.placement().hidden, [2]); XCTAssertEqual(w.focused, 1)
        w.move(1, to: .id(4), follow: true)
        XCTAssertEqual(Set(w.placement().visible.keys), [1, 2])
        XCTAssertEqual(w.monitors[0].workspace, 4)
    }

    func testSpecialWorkspaceOverlays() {
        let w = makeWorld([info(1), info(2)])
        w.move(2, to: .special, follow: false)
        XCTAssertEqual(w.placement().hidden, [2])
        w.toggleSpecial()
        XCTAssertEqual(w.placement().visible.count, 2)
        XCTAssertEqual(w.placement().above, [2]); XCTAssertEqual(w.focused, 2)
        w.didFocus(1)
        XCTAssertEqual(w.placement().hidden, [2])
    }

    func testFocusFollowsGeometry() {
        let w = makeWorld([info(1), info(2), info(3)])
        XCTAssertEqual(w.focused, 3)
        XCTAssertEqual(w.moveFocus(.up), 2)
        XCTAssertEqual(w.moveFocus(.left), 1)
        XCTAssertEqual(w.moveFocus(.left), 1)
    }

    func testFocusingHiddenWindowBringsItsWorkspace() {
        let w = makeWorld([info(1)])
        w.go(to: .id(2))
        XCTAssertTrue(w.didFocus(1))
        XCTAssertEqual(w.monitors[0].workspace, 1)
    }

    func testRelativeWorkspacesWrapAndOfferOneEmpty() {
        let w = makeWorld([info(1)])
        w.go(to: .relative(1)); XCTAssertEqual(w.monitors[0].workspace, 2)
        w.go(to: .relative(1)); XCTAssertEqual(w.monitors[0].workspace, 1)
    }

    func testFloatingRoundTrip() {
        let w = makeWorld([info(1), info(2)])
        w.toggleFloating(2)
        let p = w.placement()
        XCTAssertEqual(p.above, [2]); XCTAssertEqual(p.visible[1]!.width, 1576)
        w.toggleFloating(2)
        XCTAssertEqual(w.placement().above, []); XCTAssertEqual(w.placement().visible.count, 2)
    }

    func testFullscreen() {
        let w = makeWorld([info(1), info(2)])
        w.toggleFullscreen(1, keepBar: false)
        XCTAssertEqual(w.placement().visible[1], screen); XCTAssertEqual(w.coveredMonitors, [1])
        w.toggleFullscreen(1, keepBar: false)
        XCTAssertTrue(w.coveredMonitors.isEmpty)
    }

    /// A game that switches itself to full screen is left alone, and goes back to its tile afterwards.
    func testGamesCoverTheScreenThemselves() {
        let w = makeWorld([info(1), info(2), info(3, frame: CGRect(x: 50, y: 60, width: 500, height: 400), tileable: false)]), tile = w.placement().visible[1]!
        XCTAssertFalse(w.noticeSize(1, tile)); XCTAssertTrue(w.noticeSize(1, screen))
        XCTAssertEqual(w.placement().visible[1], screen); XCTAssertEqual(w.coveredMonitors, [1]); XCTAssertEqual(w.placement().above.last, 1)
        XCTAssertFalse(w.noticeSize(2, w.placement().visible[2]!)); XCTAssertEqual(w.coveredMonitors, [1])
        XCTAssertTrue(w.noticeSize(1, tile)); XCTAssertEqual(w.placement().visible[1], tile); XCTAssertTrue(w.coveredMonitors.isEmpty)
        // A borderless one that floats.
        XCTAssertTrue(w.noticeSize(3, screen)); w.setFloatFrame(3, screen); XCTAssertEqual(w.placement().visible[3], screen)
        XCTAssertTrue(w.noticeSize(3, CGRect(x: 10, y: 60, width: 600, height: 400))); XCTAssertEqual(w.placement().visible[3]?.width, 600)
        // One the user put in full screen stays there, whatever size the app really takes.
        w.toggleFullscreen(2, keepBar: false); XCTAssertFalse(w.noticeSize(2, screen)); XCTAssertFalse(w.noticeSize(2, tile)); XCTAssertEqual(w.coveredMonitors, [1])
    }

    func testShowDesktop() {
        let w = makeWorld([info(1), info(2)])
        w.toggleShowDesktop(); XCTAssertTrue(w.placement().visible.isEmpty)
        w.toggleShowDesktop(); XCTAssertEqual(w.placement().visible.count, 2)
    }

    func testNothingCoversProtectedBars() {
        let w = makeWorld([info(1), info(2, frame: CGRect(x: 1200, y: 900, width: 600, height: 400), tileable: false)], config: "desktop {\n fullscreen_hides_bars = false\n}", twoScreens: true)
        let usable = w.monitors[0].usable
        w.toggleFullscreen(1, keepBar: false)
        XCTAssertEqual(w.placement().visible[1], usable); XCTAssertTrue(w.coveredMonitors.isEmpty)
        XCTAssertTrue(usable.contains(w.placement().visible[2]!))
        for p in [CGPoint(x: -300, y: -50), CGPoint(x: 700, y: 980), CGPoint(x: 1300, y: 500)] {
            w.setFloatFrame(2, CGRect(origin: p, size: CGSize(width: 400, height: 300)))
            let f = w.placement().visible[2]!
            XCTAssertTrue(w.monitors.contains { $0.usable.contains(f) }, "\(f)")
        }
    }

    func testMinimisedWindowReturnsToItsWorkspace() {
        let w = makeWorld([info(1), info(2)])
        w.toggleFloating(2)
        w.sync(present: [info(1)]) { _ in .parked }
        XCTAssertNil(w.windows[2])
        w.go(to: .id(5))
        w.sync(present: [info(1), info(2)]) { _ in .closed }
        XCTAssertEqual(w.windows[2]?.workspace, 1); XCTAssertEqual(w.windows[2]?.floating, true)
    }

    func testNativeTabSwitchKeepsTile() {
        let w = makeWorld([info(1, pid: 9), info(2, pid: 8), info(3, pid: 7)])
        let tile = w.placement().visible[1]!
        w.sync(present: [info(20, pid: 9), info(2, pid: 8), info(3, pid: 7)]) { _ in .parked }
        XCTAssertEqual(w.placement().visible[20], tile)
        w.sync(present: [info(1, pid: 9), info(2, pid: 8), info(3, pid: 7)]) { _ in .parked }
        XCTAssertEqual(w.windows.count, 3)
        XCTAssertEqual(w.windows[1]?.workspace, 1)
    }

    func testDropZones() {
        // 1 on the left; 2 over 3 on the right.
        func fresh() -> World { makeWorld([info(1), info(2), info(3)]) }
        func check(_ w: World, _ id: WindowID, _ p: CGPoint, _ body: ([WindowID: CGRect]) -> Void, line: UInt = #line) {
            let preview = w.dropPreview(id, at: p), before = w.placement()
            XCTAssertEqual(w.placement(), before, line: line)
            w.drop(id, at: p)
            let v = w.placement().visible
            // The preview includes the border, the window sits inside it.
            if let preview { XCTAssertTrue(preview.shrunk(by: 2).isClose(to: v[id]!, tolerance: 1.5), "\(preview) \(v[id]!)", line: line) }
            body(v)
        }
        // Middle of another window: swap.
        check(fresh(), 1, CGPoint(x: 1200, y: 280)) { XCTAssertGreaterThan($0[1]!.minX, $0[2]!.minX); XCTAssertEqual($0[2]!.height, 936) }
        // Its right side: split it there.
        check(fresh(), 1, CGPoint(x: 1480, y: 280)) { XCTAssertGreaterThan($0[1]!.minX, $0[2]!.maxX); XCTAssertEqual($0[1]!.minY, $0[2]!.minY) }
        // The screen edge: the whole side.
        check(fresh(), 3, CGPoint(x: 800, y: 990)) { XCTAssertEqual($0[3]!.width, 1576) }
        check(fresh(), 3, CGPoint(x: 8, y: 500)) { XCTAssertEqual($0[3]!.minX, 12); XCTAssertEqual($0[3]!.height, 936) }
        // Its own place: nothing.
        let w = fresh(), before = w.placement()
        XCTAssertNil(w.dropPreview(2, at: CGPoint(x: 1300, y: 300)))
        w.drop(2, at: CGPoint(x: 1300, y: 300)); XCTAssertEqual(w.placement(), before)
    }

    func testDividers() {
        let w = makeWorld([info(1), info(2), info(3)])
        XCTAssertNil(w.divider(at: CGPoint(x: 400, y: 500)))
        XCTAssertNil(w.divider(at: CGPoint(x: 3, y: 500)))
        let d = w.divider(at: CGPoint(x: 800, y: 300))!
        XCTAssertEqual(d.leftOf, 1); XCTAssertNil(d.above)
        // Far past the limit and back: the divider has to end up under the pointer again.
        w.moveDivider(d, to: CGPoint(x: 5000, y: 300)); w.moveDivider(d, to: CGPoint(x: 600, y: 300))
        let v = w.placement().visible
        XCTAssertEqual((v[1]!.maxX + v[2]!.minX) / 2, 600, accuracy: 1)
        let cross = w.divider(at: CGPoint(x: 600, y: 520))!
        XCTAssertEqual(cross.leftOf, 1); XCTAssertEqual(cross.above, 2)
        w.moveDivider(cross, to: CGPoint(x: 900, y: 300))
        XCTAssertEqual(w.placement().visible[3]!.minY, 307, accuracy: 1)
    }

    func testTwoMonitors() {
        let w = makeWorld([info(1), info(2, frame: CGRect(x: 1800, y: 100, width: 500, height: 400))], twoScreens: true)
        XCTAssertEqual(w.windows[2]?.workspace, 2)
        w.didFocus(1)
        XCTAssertEqual(w.moveFocus(.right), 2); XCTAssertEqual(w.focusedMonitor, 2)
        w.moveFocused(.left)
        XCTAssertEqual(w.windows[2]?.workspace, 1); XCTAssertEqual(w.focusedMonitor, 1)
        // Unplugging a display must not lose windows.
        w.move(2, to: .id(2), follow: true)
        w.setMonitors([w.monitors[0]])
        w.go(to: .id(2))
        XCTAssertNotNil(w.placement().visible[2])
    }

    func testRules() {
        let w = makeWorld([info(1), info(2, app: "Spotify"), info(3, app: "Calc"), info(4, app: "Skip")], config: """
        windowrule = workspace 3, class:Spotify
        windowrule = float, class:^com\\.test\\.Calc$
        windowrulev2 = ignore, class:Skip, title:.*
        windowrule = ignore, class:Skip
        """)
        XCTAssertEqual(w.windows[2]?.workspace, 3)
        XCTAssertEqual(w.windows[3]?.floating, true)
        XCTAssertNil(w.windows[4])
    }

    /// Throws thousands of random events at the model and checks nothing is lost or duplicated.
    func testRandomSessions() {
        for session in 0..<40 {
            let w = makeWorld(twoScreens: session % 2 == 0)
            var alive: [WindowID: WindowInfo] = [:]
            for step in 1...400 {
                let pick = w.windows.keys.sorted().randomElement()
                let d = Direction.allCases.randomElement()!
                let target: WorkspaceTarget = [.id(Int.random(in: 1...10)), .relative([-1, 1].randomElement()!), .previous, .special].randomElement()!
                switch Int.random(in: 0..<17) {
                case 0, 1, 2:
                    if alive.count < 15 {
                        alive[WindowID(step)] = info(WindowID(step), pid: Int32.random(in: 1...4), frame: CGRect(x: .random(in: 0...2800), y: 100, width: 300, height: 300), tileable: Int.random(in: 0..<5) > 0)
                    }
                case 3: if let k = alive.keys.randomElement() { alive[k] = nil }
                case 4: w.go(to: target)
                case 5: if let pick { w.move(pick, to: target, follow: .random()) }
                case 6: _ = w.moveFocus(d)
                case 7: w.moveFocused(d)
                case 8: if let pick { w.toggleFloating(pick) }
                case 9: if let pick { w.toggleFullscreen(pick, keepBar: .random()) }
                case 10: if let pick { w.drop(pick, at: CGPoint(x: .random(in: 0...3200), y: .random(in: 0...1000))) }
                case 11: w.switchLayout(nil)
                case 12: if let pick { w.setFloatFrame(pick, CGRect(x: .random(in: 0...3000), y: 50, width: 200, height: 200)) }
                case 13: w.resizeFocused(dx: .random(in: -200...200), dy: .random(in: -200...200))
                case 14: if let pick { w.didFocus(pick) }
                case 15:
                    let p = CGPoint(x: .random(in: 0...3200), y: .random(in: 0...1000))
                    if let pick { _ = w.dropPreview(pick, at: p) }
                    if let d = w.divider(at: p) { w.moveDivider(d, to: CGPoint(x: .random(in: 0...3200), y: .random(in: 0...1000))) }
                default: w.swapNext(); _ = w.cycle(1)
                }
                w.sync(present: Array(alive.values)) { _ in .closed }
                XCTAssertEqual(Set(w.windows.keys), Set(alive.keys))
                let p = w.placement()
                XCTAssertEqual(Set(p.visible.keys).union(p.hidden), Set(alive.keys))
                XCTAssertTrue(Set(p.visible.keys).isDisjoint(with: p.hidden))
                XCTAssertEqual(w.workspaces.values.flatMap(\.windows).count, alive.count)
                for ws in w.workspaces.values {
                    assertCovers(ws.layout, screen)
                    XCTAssertEqual(Set(ws.history), Set(ws.windows))
                    XCTAssertTrue(ws.windows.allSatisfy { w.windows[$0]?.workspace == ws.id })
                }
                if let f = w.focused { XCTAssertNotNil(p.visible[f]) }
                XCTAssertEqual(Set(w.monitors.map(\.workspace)).count, w.monitors.count)
            }
        }
    }
}

final class PaletteTests: XCTestCase {
    private func contrast(_ a: Int, _ b: Int) -> Double {
        func lum(_ c: Int) -> Double {
            let v = [c >> 16 & 255, c >> 8 & 255, c & 255].map { x -> Double in let s = Double(x) / 255; return s <= 0.03928 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4) }
            return 0.2126 * v[0] + 0.7152 * v[1] + 0.0722 * v[2]
        }
        let x = lum(a), y = lum(b)
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    func testAlwaysReadable() {
        var pictures: [[UInt8]] = [[], [0, 0, 0, 255], [255, 255, 255, 255], [255, 0, 0, 255], [0, 0, 255, 255], [255, 255, 0, 255]]
        for _ in 0..<300 {
            let c: [UInt8] = (0..<3).map { _ in UInt8.random(in: 0...255) }
            var picture: [UInt8] = []
            for _ in 0..<200 {
                for x in c { picture.append(UInt8(clamping: Int(x) + Int.random(in: -30...30))) }
                picture.append(255)
            }
            pictures.append(picture)
        }
        for p in pictures {
            let k = Palette(pixels: p)
            XCTAssertGreaterThan(contrast(k.text, k.base), 10); XCTAssertGreaterThan(contrast(k.dim, k.surface), 4.5)
            XCTAssertGreaterThan(contrast(k.accentA, k.base), 5.5); XCTAssertGreaterThan(contrast(k.accentB, k.base), 5.5)
        }
    }

    func testFindsTheMainColour() {
        func hue(_ c: Int) -> Double { Palette.hsl(Double(c >> 16 & 255) / 255, Double(c >> 8 & 255) / 255, Double(c & 255) / 255).0 * 360 }
        let blue: [UInt8] = (0..<1200).map { [20, 80, 220, 255][$0 % 4] }, orange: [UInt8] = (0..<400).map { [240, 140, 20, 255][$0 % 4] }
        let p = Palette(pixels: blue + orange + [UInt8](repeating: 10, count: 4000))
        XCTAssertEqual(hue(p.accentA), 222, accuracy: 12); XCTAssertEqual(hue(p.accentB), 33, accuracy: 12)
        XCTAssertEqual(parseColors("#7C5CFF, 33ccff, nope, #12"), [0x7C5CFF, 0x33CCFF])
    }
}

final class SpringTests: XCTestCase {
    func testArrivesOnTimeAndOnTarget() {
        let a = CGRect(x: 0, y: 0, width: 800, height: 600), b = CGRect(x: 800, y: 40, width: 400, height: 900)
        for (name, limit) in [("smooth", 0.6), ("snappy", 0.4), ("bouncy", 0.9)] {
            for hz in [30.0, 60, 120] {
                var s = RectSpring(from: a, to: b), t = 0.0, overshoot: CGFloat = 0
                while !s.advance(1 / hz, SpringStyle(named: name, duration: 0.26)), t < 3 { t += 1 / hz; overshoot = max(overshoot, s.rect.minX - 800) }
                XCTAssertEqual(s.rect, b); XCTAssertLessThan(t, limit, "\(name) \(hz)")
                if name == "bouncy" { XCTAssertGreaterThan(overshoot, 5) } else { XCTAssertLessThan(overshoot, 1) }
            }
        }
    }

    func testChangingTargetKeepsSpeed() {
        let style = SpringStyle(named: "smooth", duration: 0.26)
        var s = RectSpring(from: .init(x: 0, y: 0, width: 100, height: 100), to: .init(x: 1000, y: 0, width: 100, height: 100))
        for _ in 0..<5 { _ = s.advance(1.0 / 120, style) }
        let before = s.rect.minX
        _ = s.advance(1.0 / 120, style)
        let step = s.rect.minX - before
        s.target.origin.x = 1400
        let at = s.rect.minX
        _ = s.advance(1.0 / 120, style)
        XCTAssertGreaterThan(s.rect.minX - at, step * 0.8)
    }
}

final class ConfigTests: XCTestCase {
    func testUpgradeFrom01() {
        let old = "# mine\nanimations {\n    duration = 180\n}\ntaskbar {\n    enabled = true\n    icon_size = 36\n    pinned = com.apple.finder\n}\nbar {\n    height = 40\n}\nbind = ALT, Q, exec, kitty\n"
        let new = ConfigMigration.upgrade(old)!, c = Config(new)
        XCTAssertEqual(c.problems, [])
        XCTAssertEqual(c.number("bar:height"), 40); XCTAssertFalse(c.bool("taskbar:enabled")); XCTAssertEqual(c.number("animations:duration"), 260)
        XCTAssertTrue(new.hasPrefix("# mine\n")); XCTAssertTrue(new.contains("exec, kitty"))
        XCTAssertEqual(c.text("bar:style"), "frame"); XCTAssertTrue(c.binds.contains { $0.action == .dashboard })
        // Straight from 0.2, where only the frame is new.
        let v2 = "wallpaper {\n    kind = video\n}\nbar {\n    style = islands\n}\nanimations {\n    duration = 180\n}\n", c2 = Config(ConfigMigration.upgrade(v2)!)
        XCTAssertEqual(c2.problems, []); XCTAssertEqual(c2.text("wallpaper:kind"), "video"); XCTAssertEqual(c2.number("animations:duration"), 180); XCTAssertEqual(c2.text("bar:style"), "frame")
        XCTAssertNil(ConfigMigration.upgrade(new)); XCTAssertNil(ConfigMigration.upgrade(defaultConfig))
        // From 0.3: Apple's Terminal makes way for ours, and keys in use are left alone.
        let v3 = "$terminal = open -na Terminal\n$mainMod = ALT\nwallpaper {\n}\nframe {\n}\nbind = $mainMod, Q, exec, $terminal # mine\nbind = $mainMod, W, exec, open -a Safari\n", c3 = Config(ConfigMigration.upgrade(v3)!)
        XCTAssertEqual(c3.problems, []); XCTAssertEqual(c3.binds.map(\.action), [.terminal, .exec("open -a Safari"), .dock, .wallpapers, .lock, .toggleInfinite, .home, .nextWallpaper, .previousWallpaper, .toggleDesktop, .notes, .taskManager])
        XCTAssertEqual(Config(ConfigMigration.upgrade(v3.replacingOccurrences(of: "open -na Terminal", with: "open -na Ghostty"))!).binds.first?.action, .exec("open -na Ghostty"))
        let path = "/Users/sam/Pictures/My #1 photo, big.jpg"
        XCTAssertEqual(Config(ConfigWriter.set("wallpaper:path", to: path, in: defaultConfig)).text("wallpaper:path"), path)
    }

    func testDefaultConfigIsValidAndMatchesDefaults() {
        let c = Config(defaultConfig)
        XCTAssertEqual(c.problems, [])
        for (key, option) in Config.options { XCTAssertEqual(c.text(key), option.value, key) }
        XCTAssertEqual(c.mouseBinds.count, 2); XCTAssertEqual(c.scrollBinds.count, 2)
        let q = c.binds.first { $0.keyName == "Q" }
        XCTAssertEqual(q?.action, .terminal); XCTAssertEqual(q?.modifiers, .option)
    }

    func testProblemsAreReportedAndSkipped() {
        let c = Config("general {\n gaps_in = lots\n gaps_out = 20\n}\nbind = ALT, Q, nosuch\nbind = , Q, killactive\nwhat\nwindowrule = float, class:[\nbar {")
        XCTAssertEqual(c.problems.map(\.line), [2, 5, 6, 7, 8, 9])
        XCTAssertEqual(c.number("general:gaps_out"), 20); XCTAssertEqual(c.number("general:gaps_in"), 5)
        XCTAssertTrue(c.binds.isEmpty)
    }

    func testCommentsVariablesAndLineEndings() {
        let c = Config("$main = ALT\r\n$mainMod = CTRL # x\r\nbind = $mainMod SHIFT, T, exec, echo ##1, two # note\r\n")
        XCTAssertEqual(c.problems, [])
        XCTAssertEqual(c.binds.first?.modifiers, [.control, .shift])
        XCTAssertEqual(c.binds.first?.action, .exec("echo #1, two"))
    }

    func testWriterKeepsTheRestOfTheFile() {
        let out = ConfigWriter.set("general:gaps_in", to: "9", in: defaultConfig)
        XCTAssertEqual(Config(out).number("general:gaps_in"), 9)
        let a = defaultConfig.components(separatedBy: "\n"), b = out.components(separatedBy: "\n")
        XCTAssertEqual(a.count, b.count); XCTAssertEqual(zip(a, b).filter { $0 != $1 }.count, 1)
        XCTAssertTrue(ConfigWriter.set("general:layout", to: "master", in: defaultConfig).contains("layout = master  # dwindle or master"))
        // Missing option, missing section, empty file.
        XCTAssertEqual(Config(ConfigWriter.set("bar:height", to: "40", in: "bar {\n}\n")).number("bar:height"), 40)
        XCTAssertEqual(Config(ConfigWriter.set("bar:height", to: "40", in: "")).number("bar:height"), 40)
        for (key, o) in Config.options { XCTAssertEqual(Config(ConfigWriter.set(key, to: o.value, in: "# hi")).problems, [], key) }
    }
}

final class LauncherTests: XCTestCase {
    func testCalculator() {
        XCTAssertEqual(Calculator.evaluate("2+3*4"), 14)
        XCTAssertEqual(Calculator.evaluate("-(2^3)^2 / 4"), -16)
        XCTAssertEqual(Calculator.evaluate("2^3^2"), 512)
        for bad in ["", "42", "2+", "1/0", "(1+2", "hello+1", "1..2+1", "٣+٤", String(repeating: "(", count: 5000) + "1+1"] { XCTAssertNil(Calculator.evaluate(bad), bad) }
        XCTAssertEqual(Calculator.format(0.1 + 0.2), "0.3"); XCTAssertEqual(Calculator.format(1e6), "1000000")
    }

    func testFuzzyRanking() {
        func best(_ q: String, _ all: [String]) -> String? { all.compactMap { n in Fuzzy.score(q, n).map { (n, $0) } }.max { $0.1 < $1.1 }?.0 }
        let apps = ["Safari", "System Settings", "Visual Studio Code", "Music", "Messages", "Disk Utility"]
        XCTAssertEqual(best("saf", apps), "Safari"); XCTAssertEqual(best("vsc", apps), "Visual Studio Code")
        XCTAssertEqual(best("set", apps), "System Settings"); XCTAssertEqual(best("util", apps), "Disk Utility")
        XCTAssertNil(best("zzz", apps))
    }
}
