#if canImport(CoreGraphics)
import CoreGraphics
#endif
import XCTest
@testable import TesseraCore

private func info(_ id: WindowID, _ frame: CGRect = CGRect(x: 100, y: 100, width: 600, height: 400), tileable: Bool = true) -> WindowInfo {
    WindowInfo(id: id, pid: Int32(id), app: "App", bundleID: "com.test", title: "", frame: frame, tileable: tileable)
}

private func world(_ count: Int, infinite: Bool) -> World {
    let w = World()
    w.configure(World.Settings(Config("desktop {\n infinite = \(infinite)\n}")), rules: [])
    w.setMonitors([Monitor(id: 1, frame: CGRect(x: 0, y: 0, width: 1600, height: 1000), usable: CGRect(x: 40, y: 40, width: 1520, height: 920))])
    for i in 0..<count { w.sync(present: (0...i).map { info(WindowID($0 + 1)) }) { _ in .closed } }
    return w
}
private func set(_ w: World, infinite: Bool) { var s = w.settings; s.infinite = infinite; w.configure(s, rules: []) }

final class CanvasTests: XCTestCase {
    func testTilesComeLooseInPlaceAndGoBack() {
        let w = world(3, infinite: false), before = w.placement().visible
        set(w, infinite: true)
        XCTAssertEqual(w.placement().visible, before)
        XCTAssertNil(w.divider(at: CGPoint(x: 800, y: 500)))
        w.pan(w.activeWorkspace!, dx: 5000, dy: -300)
        XCTAssertTrue(w.placement().visible.isEmpty); XCTAssertEqual(w.placement().hidden.count, 3)
        set(w, infinite: false)
        XCTAssertEqual(w.activeWorkspace!.layout.windows.count, 3); XCTAssertEqual(w.activeWorkspace!.camera, .zero)
        XCTAssertEqual(Set(w.placement().visible.keys), [1, 2, 3]); XCTAssertFalse(w.windows[1]!.floating)
    }

    func testPanAndHome() {
        let w = world(2, infinite: true), ws = w.activeWorkspace!, start = w.windows[1]!.floatFrame
        w.goHome(ws)
        let home = w.windows[1]!.floatFrame
        w.pan(ws, dx: 250, dy: 90); w.pan(ws, dx: -1000, dy: 10)
        XCTAssertEqual(w.windows[1]!.floatFrame, home.offsetBy(dx: 750, dy: -100))
        w.goHome(ws)
        XCTAssertEqual(w.windows[1]!.floatFrame, home); XCTAssertEqual(ws.camera, .zero)
        XCTAssertEqual(start.size, home.size)
    }

    func testNewWindowsGetTheirOwnPlaceAndComeIntoView() {
        let w = world(6, infinite: true), f = w.windows.values.map(\.floatFrame)
        for i in f.indices { for j in f.indices where j > i { XCTAssertFalse(f[i].intersects(f[j])) } }
        let newest = w.windows[6]!.floatFrame
        XCTAssertTrue(w.monitors[0].usable.contains(newest)); XCTAssertEqual(w.focused, 6)
        // Focus travels to windows that can't be seen.
        XCTAssertNil(w.placement().visible[1])
        for _ in 0..<5 { _ = w.moveFocus(.left) }
        XCTAssertEqual(w.focused, 1)
        w.bringIntoView(1)
        XCTAssertTrue(w.monitors[0].usable.contains(w.windows[1]!.floatFrame))
    }

    func testTopEdgeAndSides() {
        let w = world(1, infinite: true), ws = w.activeWorkspace!, f = w.windows[1]!.floatFrame
        w.pan(ws, dx: 0, dy: f.minY + 100)
        // Its title bar waits at the top, then it goes.
        XCTAssertEqual(w.placement().visible[1]?.minY, 40)
        w.pan(ws, dx: 0, dy: 300)
        XCTAssertNil(w.placement().visible[1])
        w.goHome(ws)
        w.pan(ws, dx: f.minX + 200, dy: 0)
        XCTAssertEqual(w.placement().visible[1]?.minX, -200)
        XCTAssertEqual(w.map(of: ws).count, 1)
        // Full screen still works, and holds the view still.
        w.toggleFullscreen(1, keepBar: false)
        XCTAssertEqual(w.placement().visible[1], w.monitors[0].cover); XCTAssertTrue(w.placement().hidden.isEmpty)
        let c = ws.camera
        w.pan(ws, dx: 50, dy: 50)
        XCTAssertEqual(ws.camera, c)
    }

    func testDraggedWindowsStayWhereTheyAre() {
        let w = world(1, infinite: true)
        w.setFloatFrame(1, CGRect(x: -300, y: 900, width: 600, height: 400))
        XCTAssertEqual(w.windows[1]!.floatFrame, CGRect(x: -300, y: 900, width: 600, height: 400))
        // Minimised and back: the same kind of window as before.
        w.sync(present: []) { _ in .parked }
        w.sync(present: [info(1)]) { _ in .closed }
        XCTAssertTrue(w.windows[1]!.wasTiled)
        set(w, infinite: false)
        XCTAssertFalse(w.windows[1]!.floating)
    }

    func testBringHere() {
        for endless in [false, true] {
            let w = world(2, infinite: endless)
            w.move(1, to: .id(3), follow: false)
            XCTAssertNil(w.placement().visible[1])
            XCTAssertTrue(w.bringHere(1))
            XCTAssertEqual(w.windows[1]!.workspace, w.activeWorkspace!.id); XCTAssertEqual(w.focused, 1); XCTAssertNotNil(w.placement().visible[1])
            XCTAssertFalse(w.bringHere(1)); XCTAssertEqual(w.windows[1]!.floating, endless)
        }
    }

    func testIconsOutsideTheScreen() {
        var g = IconGrid(area: CGRect(x: 0, y: 0, width: 400, height: 300), size: CGSize(width: 100, height: 100), flow: .downFromLeft)
        XCTAssertEqual(g.cell(at: CGPoint(x: 950, y: -50)), IconGrid.Cell(3, 0))
        g.endless = true
        XCTAssertEqual(g.cell(at: CGPoint(x: 950, y: -50)), IconGrid.Cell(9, -1))
        let all = g.arrange(["a", "b"], saved: ["a": IconGrid.Cell(9, -1)])
        XCTAssertEqual(all["a"], IconGrid.Cell(9, -1)); XCTAssertEqual(all["b"], IconGrid.Cell(0, 0))
        g.endless = false
        XCTAssertEqual(g.arrange(["a"], saved: ["a": IconGrid.Cell(9, -1)])["a"], IconGrid.Cell(0, 0))
    }
}

final class WallpaperFolderTests: XCTestCase {
    func testOnlyTheFolderCounts() throws {
        let fm = FileManager.default, root = NSTemporaryDirectory() + "tessera-\(UUID().uuidString)"
        defer { try? fm.removeItem(atPath: root) }
        let f = WallpaperFolder(path: root + "/walls")
        f.create()
        for p in ["walls/a.jpg", "secret.jpg", "walls-not/b.jpg"] {
            try fm.createDirectory(atPath: (root + "/" + p as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try p.write(toFile: root + "/" + p, atomically: true, encoding: .utf8)
        }
        try fm.createSymbolicLink(atPath: root + "/walls/link.jpg", withDestinationPath: root + "/secret.jpg")
        XCTAssertNotNil(f.file("a.jpg")); XCTAssertNotNil(f.file(root + "/walls/a.jpg"))
        for bad in ["", "../secret.jpg", "link.jpg", root + "/secret.jpg", root + "/walls/../secret.jpg", root + "/walls-not/b.jpg", "/etc/passwd", "nothing.jpg", root + "/walls"] { XCTAssertNil(f.file(bad), bad) }
        // Adding copies, and never overwrites.
        let added = try f.add(root + "/secret.jpg")
        XCTAssertEqual((added as NSString).lastPathComponent, "secret.jpg"); XCTAssertTrue(fm.fileExists(atPath: root + "/secret.jpg"))
        XCTAssertEqual(try f.add(root + "/secret.jpg"), added)
        try "other".write(toFile: root + "/walls-not/secret.jpg", atomically: true, encoding: .utf8)
        XCTAssertEqual((try f.add(root + "/walls-not/secret.jpg") as NSString).lastPathComponent, "secret 2.jpg")
    }

    func testEmptySettingMeansTheUsualFolder() {
        XCTAssertTrue(WallpaperFolder(Config("wallpaper {\n folder =\n}")).path.hasSuffix("/Pictures/Tessera Wallpapers"))
        let old = ConfigMigration.upgrade(defaultConfig.replacingOccurrences(of: "toggleinfinite", with: "showdesktop").replacingOccurrences(of: "folder = ~/Pictures/Tessera Wallpapers", with: "folder ="))!
        XCTAssertEqual(Config(old).text("wallpaper:folder"), "~/Pictures/Tessera Wallpapers")
        XCTAssertNil(ConfigMigration.upgrade(old))
    }
}
