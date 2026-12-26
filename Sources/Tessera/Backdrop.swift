import AppKit
import CoreGraphics
import NewDockKit
import QuartzCore
import TesseraCore

/// Tessera's own desktop: one borderless window per display, above the Mac's wallpaper and icons and
/// below every app. The gaps between tiled windows are part of it, which is what makes dividers draggable.
@MainActor
final class Backdrop {
    private struct Surface { var panel: OverlayPanel; var view: BackdropView }
    private var surfaces: [UInt32: Surface] = [:]
    private var slideTimer: Timer?
    private var slide = 0
    private var config = Config()
    private(set) var isOn = false
    let icons = DesktopIcons()
    let sound = SoundBars(), matrix = MatrixRain()
    /// What the main display shows now.
    private(set) var current: Wallpaper.Kind?
    var onNewWallpaper: ((Wallpaper.Kind) -> Void)?

    var actions = BackdropView.Actions()
    /// Set when the battery is nearly empty.
    var isSaving = false { didSet { if isSaving != oldValue { updatePower() } } }

    /// Above the desktop icons, below the widgets.
    static let level = Int(CGWindowLevelForKey(.desktopIconWindow)) + 1
    /// Over the apps, for the infinite desktop that only shows pictures of them.
    var isRaised = false {
        didSet { if isRaised != oldValue { for s in surfaces.values { s.panel.level = level } } }
    }
    private var level: NSWindow.Level { isRaised ? Shield.level : NSWindow.Level(rawValue: Self.level) }

    /// Moving wallpapers are drawn in the theme's colours, so "auto" has to count as a new theme when they change.
    private var themeKey: String {
        let name = config.text("decoration:theme")
        return name == "auto" || name == "custom" ? "\(name) \(Theme.named(name).accentA) \(Theme.named(name).accentB) \(Theme.named(name).base)" : name
    }

    func apply(_ c: Config, on: Bool) {
        config = c
        isOn = on
        slideTimer?.invalidate()
        slideTimer = nil
        let alive = on && Self.isAlive(c), style = c.text("visualizer:style")
        if let main = NSScreen.screens.first { sound.apply(c, theme: Theme.named(c.text("decoration:theme")), size: main.frame.size, on: alive && ["bars", "water"].contains(style)); matrix.apply(theme: Theme.named(c.text("decoration:theme")), size: main.frame.size, scale: main.backingScaleFactor, on: alive && style == "matrix") }
        guard on else {
            for s in surfaces.values { s.panel.orderOut(nil) }
            return
        }
        let screens = NSScreen.screens
        for (id, s) in surfaces where !screens.contains(where: { $0.displayID == id }) { s.panel.close(); surfaces[id] = nil }
        for screen in screens {
            let id = screen.displayID
            let s = surfaces[id] ?? make()
            surfaces[id] = s
            s.view.actions = actions
            if id == screens.first?.displayID { s.view.show(icons, sound, matrix) }
            s.panel.setFrame(screen.frame, display: true)
            let w = wallpaper(for: screen)
            if id == screens.first?.displayID, w.kind != current { current = w.kind; onNewWallpaper?(w.kind) }
            s.view.wallpaper.transition = transition(on: screen)
            s.view.wallpaper.show(w, theme: Theme.named(c.text("decoration:theme")), name: themeKey)
            if !s.panel.isVisible {
                s.panel.alphaValue = 0
                s.panel.orderFrontRegardless()
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.45
                    s.panel.animator().alphaValue = 1
                }
            }
        }
        updatePower()
        if c.text("wallpaper:kind") == "slideshow" {
            slideTimer = every(Double(c.number("wallpaper:minutes")) * 60) { [weak self] in self?.next() }
        }
    }

    /// Whether there are bars, rain or facts on the desktop now.
    static func isAlive(_ c: Config) -> Bool {
        let show = c.text("visualizer:show")
        return c.bool("desktop:enabled") && (show == "always" || (show == "infinite" && c.bool("desktop:infinite")))
    }

    private func transition(on screen: NSScreen) -> WallpaperTransition {
        let p = NSEvent.mouseLocation, inside = screen.frame.contains(p)
        return WallpaperTransition(name: config.bool("animations:enabled") ? config.text("wallpaper:transition") : "none",
                                   seconds: Double(config.number("wallpaper:transition_duration")), angle: Double(config.number("wallpaper:transition_angle")),
                                   origin: inside ? CGPoint(x: p.x - screen.frame.minX, y: p.y - screen.frame.minY) : nil)
    }

    /// Gets pictures ready before they're asked for.
    func prepare(_ paths: [String]) {
        guard isOn else { return }
        for s in surfaces.values { paths.forEach { s.view.wallpaper.prepare($0, blur: Double(config.number("wallpaper:blur"))) } }
    }

    private func make() -> Surface {
        let panel = OverlayPanel(level: level), view = BackdropView(frame: .zero)
        panel.contentView = view
        NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: panel, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.updatePower() }
        }
        return Surface(panel: panel, view: view)
    }

    /// How far the infinite desktop has moved under the main display.
    func look(at camera: CGPoint, zoom: CGFloat) {
        guard let id = NSScreen.screens.first?.displayID else { return }
        surfaces[id]?.view.look(at: camera, zoom: zoom, endless: config.bool("desktop:infinite"))
    }

    /// Moving wallpapers rest when hidden and in Low Power Mode.
    func updatePower() {
        let saving = isSaving || ProcessInfo.processInfo.isLowPowerModeEnabled
        for s in surfaces.values { s.view.wallpaper.setAsleep(saving || !s.panel.occlusionState.contains(.visible)) }
        if let id = NSScreen.screens.first?.displayID, let main = surfaces[id] {
            let hidden = saving || !main.panel.occlusionState.contains(.visible)
            sound.setAsleep(hidden)
            matrix.setAsleep(hidden)
        }
    }

    func wallpaper(for screen: NSScreen) -> Wallpaper {
        // Anything outside the wallpaper folder counts as not there.
        let folder = WallpaperFolder(config), path = folder.file(config.text("wallpaper:path"))
        var w = Wallpaper(kind: .animated(config.text("wallpaper:motion")))
        switch config.text("wallpaper:kind") {
        case "picture": if let path { w.kind = .picture(path) }
        case "video": if let path { w.kind = .video(path) }
        case "slideshow":
            let all = Wallpaper.pictures(in: folder)
            if !all.isEmpty { w.kind = .picture(all[slide % all.count]) }
        default: break
        }
        w.fit = config.text("wallpaper:fit")
        w.dim = Double(config.number("wallpaper:dim"))
        w.blur = Double(config.number("wallpaper:blur"))
        return w
    }

    /// The next picture in a slideshow. For the animated kind, the caller changes the design instead.
    func next(_ step: Int = 1) {
        // Counting from far enough up never goes below the first picture.
        slide = max(slide + step, 0)
        apply(config, on: isOn)
    }
}

@MainActor
final class BackdropView: NSView {
    struct Actions {
        var divider: (CGPoint) -> World.Divider? = { _ in nil }
        var moveDivider: (World.Divider, CGPoint) -> Void = { _, _ in }
        var endDivider: () -> Void = {}
        var clicked: () -> Void = {}
        var doubleClicked: () -> Void = {}
        var menu: () -> Void = {}
        /// The desktop was scrolled or dragged by hand, in points to the right and down.
        var scrolled: (CGFloat, CGFloat) -> Void = { _, _ in }
        /// The infinite desktop is held and moved.
        var pointer: (PointerEvent) -> Void = { _ in }
    }

    let wallpaper = WallpaperView(frame: .zero)
    var actions = Actions()
    private let handle = CALayer(), dots = CALayer()
    /// Where things on the desktop are drawn, next to where they'd be without the infinite desktop.
    private var shift = CGPoint.zero, zoom: CGFloat = 1, isEndless = false
    /// Where the infinite desktop was taken hold of, and whether it has moved since.
    private var held: (at: CGPoint, moves: Bool)?
    private static let spacing: CGFloat = 44
    private let top = NSView(frame: .zero)
    private var icons: DesktopIcons?
    private var dragging: World.Divider?
    private var highlighted: World.Divider?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        wallpaper.autoresizingMask = [.width, .height]
        wallpaper.frame = bounds
        addSubview(wallpaper)
        top.frame = bounds
        top.wantsLayer = true
        top.autoresizingMask = [.width, .height]
        addSubview(top)
        top.layer?.addSublayer(dots)
        top.layer?.addSublayer(handle)
        dots.isHidden = true
        handle.cornerRadius = 3
        handle.opacity = 0
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// The icons live on the main display, under the divider handle.
    func show(_ new: DesktopIcons, _ sound: SoundBars, _ matrix: MatrixRain) {
        guard icons !== new else { return }
        icons = new
        top.layer?.insertSublayer(sound.layer, at: 1)
        top.layer?.insertSublayer(matrix.layer, at: 1)
        top.layer?.insertSublayer(new.layer, at: 3)
        registerForDraggedTypes([.fileURL])
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard icons != nil else { return [] }
        return sender.draggingSourceOperationMask.contains(.link) ? .link : .copy
    }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let icons, let files = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !files.isEmpty else { return false }
        let p = convert(sender.draggingLocation, from: nil)
        icons.dropped(files, at: CGPoint(x: (p.x - shift.x) / zoom, y: (p.y - shift.y) / zoom))
        return true
    }

    private func local(_ e: NSEvent) -> CGPoint {
        let p = convert(e.locationInWindow, from: nil)
        return CGPoint(x: (p.x - shift.x) / zoom, y: (p.y - shift.y) / zoom)
    }

    // MARK: The infinite desktop

    /// Icons move with the view. A field of dots shows the movement, and the wallpaper follows a little, as if it were further away.
    func look(at camera: CGPoint, zoom z: CGFloat, endless: Bool) {
        isEndless = endless
        zoom = endless ? z : 1
        shift = endless ? BoardView(zoom: z, camera: camera, size: bounds.size).layerOffset : .zero
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        icons?.layer.setAffineTransform(CGAffineTransform(a: zoom, b: 0, c: 0, d: zoom, tx: shift.x, ty: shift.y))
        if endless { drawDots() }
        dots.isHidden = !endless
        // Dots that come too close together would only be a haze, so from further away there are fewer.
        var k = zoom
        while k < 0.7 { k *= 2 }
        let s = Self.spacing * k
        func rest(_ v: CGFloat) -> CGFloat { let r = v.truncatingRemainder(dividingBy: s); return r < 0 ? r + s : r }
        dots.anchorPoint = .zero
        dots.bounds = CGRect(x: 0, y: 0, width: bounds.width / k + Self.spacing * 2, height: bounds.height / k + Self.spacing * 2)
        dots.setAffineTransform(CGAffineTransform(scaleX: k, y: k))
        dots.position = CGPoint(x: rest(shift.x) - s, y: rest(shift.y) - s)
        wallpaper.drift(endless ? CGPoint(x: -camera.x, y: camera.y) : nil)
        CATransaction.commit()
    }

    private var dotsScale: CGFloat = 0
    private func drawDots() {
        let scale = window?.backingScaleFactor ?? 2, s = Self.spacing
        guard dotsScale != scale else { return }
        dotsScale = scale
        let tile = NSImage(size: CGSize(width: s, height: s), flipped: false) { r in
            NSColor.white.withAlphaComponent(0.22).setFill()
            NSBezierPath(ovalIn: CGRect(x: r.midX - 1.2, y: r.midY - 1.2, width: 2.4, height: 2.4)).fill()
            return true
        }
        dots.backgroundColor = NSColor(patternImage: tile).cgColor
    }

    override func scrollWheel(with event: NSEvent) {
        let k: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 36
        actions.scrolled(-event.scrollingDeltaX * k, -event.scrollingDeltaY * k)
    }
    override func otherMouseDragged(with event: NSEvent) { actions.scrolled(-event.deltaX, -event.deltaY) }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    /// Everything on the desktop is handled here, not by the wallpaper views.
    override func hitTest(_ point: NSPoint) -> NSView? { frame.contains(point) ? self : nil }

    private var pointer: CGPoint {
        let p = NSEvent.mouseLocation
        return CGPoint(x: p.x, y: (NSScreen.screens.first?.frame.height ?? 0) - p.y)
    }

    private func highlight(_ d: World.Divider?) {
        guard d != highlighted else { return }
        highlighted = d
        guard let d, let window else { handle.opacity = 0; return }
        let f = flipped(d.frame).offsetBy(dx: -window.frame.minX, dy: -window.frame.minY)
        // A short grip in the middle of the gap; a square where two dividers cross.
        let thick = min(min(f.width, f.height), 6)
        let wide = f.width > f.height
        let size = d.leftOf != nil && d.above != nil ? CGSize(width: 12, height: 12)
            : CGSize(width: wide ? min(f.width * 0.3, 140) : thick, height: wide ? thick : min(f.height * 0.3, 140))
        let p = window.mouseLocationOutsideOfEventStream
        let center = d.leftOf != nil && d.above != nil ? p : CGPoint(x: f.midX, y: f.midY)
        handle.backgroundColor = NSColor.white.withAlphaComponent(0.85).cgColor
        handle.frame = CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height)
        handle.opacity = 1
    }

    override func mouseMoved(with event: NSEvent) {
        guard dragging == nil else { return }
        highlight(actions.divider(pointer))
        icons?.moved(highlighted == nil ? local(event) : nil)
    }
    override func mouseExited(with event: NSEvent) { if dragging == nil { highlight(nil); icons?.moved(nil) } }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) { rightMouseDown(with: event); return }
        dragging = actions.divider(pointer)
        if dragging != nil { return }
        let adding = !event.modifierFlags.intersection([.command, .shift]).isEmpty
        if let icons, icons.down(local(event), clicks: event.clickCount, adding: adding) { actions.clicked(); return }
        // Holding on to an empty place moves the infinite desktop. With shift or command it still draws a frame around icons.
        if isEndless, !adding { icons?.up(local(event), adding: true); held = (pointer, false) }
        if event.clickCount == 2 { actions.doubleClicked() } else { actions.clicked() }
    }

    override func mouseDragged(with event: NSEvent) {
        if let from = held {
            let p = pointer
            if !from.moves {
                guard hypot(p.x - from.at.x, p.y - from.at.y) > 4 else { return }
                held?.moves = true
                actions.pointer(.grabbed(from.at))
            }
            NSCursor.closedHand.set()
            actions.pointer(.moved(p))
            return
        }
        guard let d = dragging else { icons?.dragged(local(event)); return }
        actions.moveDivider(d, pointer)
        highlight(actions.divider(pointer) ?? d)
    }

    override func mouseUp(with event: NSEvent) {
        if let from = held {
            held = nil
            if from.moves { NSCursor.arrow.set(); actions.pointer(.ended(pointer)) }
            return
        }
        guard dragging != nil else {
            icons?.up(local(event), adding: !event.modifierFlags.intersection([.command, .shift, .control]).isEmpty)
            return
        }
        dragging = nil
        actions.endDivider()
        highlight(actions.divider(pointer))
    }

    override func rightMouseDown(with event: NSEvent) {
        if let icons, icons.showMenu(at: local(event)) { return }
        actions.menu()
    }
}
