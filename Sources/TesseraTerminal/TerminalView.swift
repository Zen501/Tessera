import AppKit
import CoreGraphics
import CoreText
import Foundation
import QuartzCore
import TerminalCore
import TesseraCore

/// Everything a pane needs to know about how to look and behave.
@MainActor
struct Appearance {
    var config: TerminalConfig
    var scheme: Scheme
    var fontSize: CGFloat
    var padding: CGFloat { CGFloat(config.number("window_padding_width")) }
}

@MainActor
protocol TerminalViewOwner: AnyObject {
    func perform(_ action: String, from view: TerminalView) -> Bool
    func becameActive(_ view: TerminalView)
    func titleChanged(_ view: TerminalView)
    func rang(_ view: TerminalView)
    func ended(_ view: TerminalView, failed: Bool)
    func menu(for view: TerminalView) -> NSMenu
}

/// One pane: shows a session and sends it keys, mouse and pasted text.
@MainActor
final class TerminalView: NSView, @preconcurrency NSTextInputClient {
    private static var count = 0
    let id: Int
    let session: Session
    weak var owner: TerminalViewOwner?
    private(set) var look: Appearance
    private var fonts: FontSet
    private var terminal: Terminal { session.terminal }
    private var started = false

    // Layers. `doc` moves as a whole while scrolling.
    private let stage = CALayer(), clip = CALayer(), doc = CALayer(), rowsLayer = CALayer()
    private let selectionLayer = CAShapeLayer(), matchLayer = CAShapeLayer(), currentMatchLayer = CAShapeLayer(), linkLayer = CAShapeLayer()
    private let cursorLayer = CAShapeLayer(), cursorGlyph = CALayer(), markedLayer = CALayer()
    private let scrollBar = CALayer(), flash = CALayer()
    private var rows: [Int: CALayer] = [:]
    private var spare: [CALayer] = []
    /// Pictures of the lines on screen, by the line's stamp, so text that only moved isn't drawn again.
    private var pictures: [Int: CGImage] = [:]
    private var lastInks: Inks?
    /// Pictures programs have sent: the layers on screen, and what's been decoded.
    private let imageLayer = CALayer()
    private var shownImages: [String: CALayer] = [:]
    private var decoded: [Int: AnimatedPicture] = [:]
    private var decoding: Set<Int> = []

    // Motion
    private var link: CADisplayLink?
    private var lastTick: CFTimeInterval = 0
    private var dirty = true
    private var lastStart = 0
    private var wasAlternate = false
    /// How far up the user has scrolled, in points. 0 follows the newest output.
    private var scroll: CGFloat = 0
    private var scrollTarget: CGFloat?
    /// What's left of the slide after new lines appeared.
    private var glide: CGFloat = 0
    private var cursor = CursorMotion()
    private var cursorPlaced = false
    private var syncSince: CFTimeInterval?
    private var scrollBarUntil: CFTimeInterval = 0

    private var blinkTimer: Timer?
    private var blinkOff = false
    private var lastKey: CFTimeInterval = 0

    // Selection
    private var selection: (from: Position, to: Position)?
    private var anchor: (from: Position, to: Position)?
    private var selecting = 1
    private var autoScroll: CGFloat = 0
    private var pressedButton: Int?
    private var lastCell: (Int, Int)?
    private var wheel: CGFloat = 0
    private var hoverLink: (url: String, from: Position, to: Position)?
    private(set) var matches: [(Position, Position)] = []
    private(set) var currentMatch = 0

    private var marked = NSAttributedString(string: "")
    private var markedRangeInside = NSRange(location: 0, length: 0)

    var isActive = false { didSet { if isActive != oldValue { activeChanged() } } }
    /// Where this pane is going, so the text is laid out once for the final size and not on every step of an animation.
    private(set) var goal = CGRect.zero

    init(_ look: Appearance, scale: CGFloat) {
        Self.count += 1
        id = Self.count
        self.look = look
        fonts = FontSet(look.config, size: look.fontSize, scale: scale)
        let limit = look.config.number("scrollback_lines")
        session = Session(columns: 80, rows: 24, historyLimit: limit < 0 ? 1_000_000 : Int(limit))
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        clip.masksToBounds = true
        layer?.addSublayer(stage)
        stage.addSublayer(clip)
        clip.addSublayer(doc)
        for l in [rowsLayer, imageLayer, matchLayer, currentMatchLayer, selectionLayer, linkLayer, cursorLayer, cursorGlyph, markedLayer] { doc.addSublayer(l) }
        stage.addSublayer(scrollBar)
        stage.addSublayer(flash)
        scrollBar.opacity = 0
        scrollBar.cornerRadius = 2
        flash.opacity = 0
        linkLayer.fillColor = nil
        registerForDraggedTypes([.fileURL, .string])
        setAccessibilityRole(.textArea)
        setAccessibilityLabel("Terminal")
        colorsChanged()

        session.onOutput = { [weak self] in self?.output() }
        session.onEnd = { [weak self] failed in guard let self else { return }; self.owner?.ended(self, failed: failed) }
        terminal.onBell = { [weak self] in MainActor.assumeIsolated { self?.bell() } }
        terminal.onTitle = { [weak self] _ in MainActor.assumeIsolated { guard let self else { return }; self.owner?.titleChanged(self) } }
        terminal.onCopy = { text in MainActor.assumeIsolated { TerminalView.copy(text) } }
        terminal.colorLookup = { [weak self] n in
            MainActor.assumeIsolated {
                guard let s = self?.look.scheme else { return nil }
                return n == 256 ? s.foreground : n == 257 ? s.background : n == 258 ? s.cursor : s.color(n)
            }
        }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { false }

    var title: String {
        if !terminal.title.isEmpty { return terminal.title }
        if let running = session.runningProgram { return running }
        return session.directory.map { ($0 as NSString).lastPathComponent } ?? session.shell
    }

    // MARK: Size and look

    /// Where the pane is going. The grid takes its final size right away, even while the pane is still moving there.
    func place(_ frame: CGRect) {
        goal = frame
        fitGrid()
        wake()
    }

    private func fitGrid() {
        let p = look.padding
        let columns = Int((goal.width - p * 2) / fonts.cell.width), rows = Int((goal.height - p * 2) / fonts.cell.height)
        guard columns > 1, rows > 0 else { return }
        guard started else { session.resize(columns: columns, rows: rows, cell: fonts.cell); return }
        // While a window glides into its tile its size changes on every frame. The shell hears about it a few times, not sixty.
        let waiting = nextGrid != nil
        nextGrid = (columns, rows)
        if waiting { return }
        after(0.06) { [weak self] in
            guard let self, let g = self.nextGrid else { return }
            self.nextGrid = nil
            self.session.resize(columns: g.columns, rows: g.rows, cell: self.fonts.cell)
            self.wake()
        }
    }
    private var nextGrid: (columns: Int, rows: Int)?

    /// Starts the shell, now that the size is known. Otherwise its first lines would be laid out for the wrong width.
    func begin(_ start: (Session) -> Void) {
        guard !started else { return }
        started = true
        start(session)
        lastStart = terminal.screenStart
        wake()
    }

    func apply(_ new: Appearance, fade: Bool) {
        let scale = window?.backingScaleFactor ?? fonts.scale
        let same = { (k: String) in self.look.config.text(k) == new.config.text(k) }
        if new.fontSize != look.fontSize || scale != fonts.scale || !["font_family", "bold_font", "italic_font", "line_height"].allSatisfy(same) {
            fonts = FontSet(new.config, size: new.fontSize, scale: scale)
            cursorPlaced = false
        }
        let limit = new.config.number("scrollback_lines")
        terminal.historyLimit = limit < 0 ? 1_000_000 : Int(limit)
        look = new
        if fade, new.config.bool("animations") {
            let t = CATransition()
            t.duration = 0.3
            clip.add(t, forKey: "colors")
        }
        colorsChanged()
        fitGrid()
        restartBlink()
    }

    private func colorsChanged() {
        pictures = [:]
        lastInks = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let s = look.scheme
        selectionLayer.fillColor = .hex(s.selection, 0.32)
        matchLayer.fillColor = .hex(s.ansi[3], 0.3)
        currentMatchLayer.fillColor = .hex(s.ansi[3], 0.65)
        linkLayer.strokeColor = .hex(s.cursor)
        scrollBar.backgroundColor = .hex(s.foreground, 0.35)
        flash.backgroundColor = .hex(s.foreground, 0.16)
        CATransaction.commit()
        wake()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        if let scale = window?.backingScaleFactor, scale != fonts.scale { apply(look, fade: false) }
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // Everything inside counts from the top left, whatever the views around this one do.
        if let layer { stage.isGeometryFlipped = !layer.contentsAreFlipped() }
        stage.frame = bounds
        let p = look.padding
        clip.frame = CGRect(x: 0, y: p, width: bounds.width, height: max(bounds.height - p * 2, 0))
        flash.frame = bounds
        CATransaction.commit()
        wake()
    }

    // MARK: Frames

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        link?.invalidate()
        link = nil
        blinkTimer?.invalidate()
        guard window != nil else { return }
        let l = displayLink(target: self, selector: #selector(tick(_:)))
        l.add(to: .main, forMode: .common)
        link = l
        restartBlink()
        wake()
    }

    /// Frames are only drawn while something moves.
    private func wake() {
        dirty = true
        if link?.isPaused == true { link?.isPaused = false; lastTick = 0 }
    }

    private func output() { wake() }

    private var smooth: Bool { look.config.bool("animations") }

    @objc private func tick(_ l: CADisplayLink) {
        let now = l.timestamp, dt = lastTick == 0 ? 1.0 / 120 : min(now - lastTick, 0.1)
        lastTick = now
        // A program that redraws everything asks for the result to be shown in one go. Don't wait forever, though.
        if terminal.isSynchronizing {
            if syncSince == nil { syncSince = now }
            if now - (syncSince ?? now) < 0.15 { return }
        } else { syncSince = nil }

        var moving = false
        if let target = scrollTarget {
            scroll += (target - scroll) * CGFloat(1 - exp(-dt * 22))
            if abs(target - scroll) < 0.3 { scroll = target; scrollTarget = nil } else { moving = true }
            showScrollBar(now)
        }
        if autoScroll != 0 { scroll += autoScroll * CGFloat(dt) * 14; extendSelection(to: lastMouse); moving = true; showScrollBar(now) }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        refresh()
        if glide != 0 {
            glide *= CGFloat(exp(-dt * 26))
            if glide < 0.25 { glide = 0 } else { moving = true }
        }
        doc.position = CGPoint(x: look.padding, y: rounded(scroll + glide))
        if moveCursor(dt) { moving = true }
        if scrollBar.opacity > 0 {
            placeScrollBar()
            if now > scrollBarUntil { CATransaction.setDisableActions(false); scrollBar.opacity = 0 } else { moving = true }
        }
        CATransaction.commit()
        if !moving, !dirty { link?.isPaused = true }
    }

    private func rounded(_ v: CGFloat) -> CGFloat { (v * fonts.scale).rounded() / fonts.scale }
    private var limit: CGFloat { terminal.isAlternate ? 0 : CGFloat(terminal.history.count) * fonts.cell.height }
    private func y(_ line: Int) -> CGFloat { CGFloat(line - terminal.screenStart) * fonts.cell.height }

    private func refresh() {
        dirty = false
        let t = terminal, h = fonts.cell.height, start = t.screenStart
        let grown = start - lastStart
        if t.isAlternate != wasAlternate {
            wasAlternate = t.isAlternate
            scroll = 0; scrollTarget = nil; glide = 0; cursorPlaced = false
        } else if grown != 0 {
            cursor.shift(-CGFloat(grown) * h)
            if scroll > 0 {
                // Keep the lines the user is reading where they are.
                scroll += CGFloat(grown) * h
                scrollTarget = scrollTarget.map { $0 + CGFloat(grown) * h }
            } else if grown > 0, grown <= max(t.rows / 4, 1), smooth, look.config.bool("smooth_scroll") {
                glide = min(glide + CGFloat(grown) * h, h * 3)
            } else { glide = 0; cursorPlaced = false }
        }
        lastStart = start
        scroll = min(max(scroll, 0), limit)

        let inks = Inks(scheme: look.scheme, palette: t.palette, reversed: t.isReversed)
        if lastInks == nil || lastInks?.palette != inks.palette || lastInks?.reversed != inks.reversed { pictures = [:] }
        lastInks = inks
        let painter = RowPainter(fonts: fonts, inks: inks), over = painter.overhang
        let offset = scroll + glide
        let first = max(start - Int((offset / h).rounded(.up)), t.firstLine), last = min(start + t.rows - Int(offset / h) + 1, t.endLine)
        var fresh: [Int: CGImage] = [:]

        for (n, l) in rows where n < first || n >= last { l.isHidden = true; rows[n] = nil; spare.append(l) }
        for n in first..<max(last, first) {
            guard let line = t.line(n) else { continue }
            let row: CALayer
            if let r = rows[n] { row = r } else {
                row = spare.popLast() ?? { let l = CALayer(); rowsLayer.addSublayer(l); return l }()
                row.isHidden = false
                rows[n] = row
            }
            // Blank lines from before anything was written all carry stamp 0, and all look the same.
            let picture = fresh[line.stamp] ?? pictures[line.stamp] ?? painter.paint(line, t)
            fresh[line.stamp] = picture
            row.contentsScale = fonts.scale
            row.contents = picture
            row.frame = CGRect(x: 0, y: CGFloat(n - start) * h - over, width: fonts.cell.width * CGFloat(line.cells.count), height: h + over * 2)
        }
        pictures = fresh
        drawImages(first, last, start)
        if let s = selection, s.from.line < t.firstLine { selection = nil }
        drawSelection()
        drawMatches()
        drawLink()
    }

    // MARK: Pictures

    private func drawImages(_ first: Int, _ last: Int, _ start: Int) {
        let t = terminal
        guard !t.images.isEmpty || !shownImages.isEmpty else { return }
        var seen: Set<String> = []
        // One that starts above the window can still reach into it.
        for n in max(first - t.tallest, t.firstLine)..<max(last, first) {
            guard let line = t.line(n), !line.images.isEmpty else { continue }
            for (i, p) in line.images.enumerated() where n + p.rows > first {
                guard let source = t.images[p.image] else { continue }
                let key = "\(n) \(i) \(p.image)"
                seen.insert(key)
                let l = shownImages[key] ?? {
                    let l = CALayer()
                    l.contentsGravity = .resizeAspect
                    l.cornerRadius = 6
                    l.masksToBounds = true
                    imageLayer.addSublayer(l)
                    shownImages[key] = l
                    if let d = decoded[p.image] { d.show(in: l, plays: smooth) } else { decode(source) }
                    return l
                }()
                l.frame = CGRect(x: CGFloat(p.x) * fonts.cell.width, y: CGFloat(n - start) * fonts.cell.height, width: CGFloat(p.columns) * fonts.cell.width, height: CGFloat(p.rows) * fonts.cell.height)
            }
        }
        for (key, l) in shownImages where !seen.contains(key) { l.removeFromSuperlayer(); shownImages[key] = nil }
        for id in decoded.keys where t.images[id] == nil { decoded[id] = nil }
    }

    private func decode(_ image: TermImage) {
        guard decoding.insert(image.id).inserted else { return }
        let scale = fonts.scale
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let picture = AnimatedPicture(image, pixels: Int(900 * scale))
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.decoding.remove(image.id)
                    guard let picture else { return }
                    self.decoded[image.id] = picture
                    for (key, l) in self.shownImages where key.hasSuffix(" \(image.id)") { picture.show(in: l, plays: self.smooth) }
                }
            }
        }
    }

    // MARK: Cursor

    private var cursorShape: Terminal.CursorShape {
        if let s = terminal.cursorShape { return s }
        switch look.config.text("cursor_shape") {
        case "block": return .block
        case "underline": return .underline
        default: return .beam
        }
    }

    private func moveCursor(_ dt: Double) -> Bool {
        let t = terminal, c = t.cursor, cell = fonts.cell
        let visible = t.cursorVisible && !session.hasEnded && marked.length == 0
        cursorLayer.isHidden = !visible
        guard visible else { cursorGlyph.isHidden = true; return false }
        let wide = c.y < t.screen.count && c.x < t.screen[c.y].cells.count && t.screen[c.y].cells[c.x].width == 2
        let spot = CGRect(x: CGFloat(c.x) * cell.width, y: CGFloat(c.y) * cell.height, width: cell.width * (wide ? 2 : 1), height: cell.height)
        let thickness = CGFloat(look.config.number("cursor_beam_thickness"))
        let hollow = !(isActive && window?.isKeyWindow == true)
        var target = spot
        if !hollow {
            switch cursorShape {
            case .block: break
            case .beam: target.size.width = thickness
            case .underline: target = CGRect(x: spot.minX, y: spot.maxY - thickness, width: spot.width, height: thickness)
            }
        }
        let trail = look.config.number("cursor_trail")
        if !cursorPlaced || !smooth || !look.config.bool("cursor_smooth") { cursor.jump(to: target); cursorPlaced = true } else { cursor.move(to: target, trail: trail > 0 ? 3.2 : 1) }
        let moving = cursor.advance(dt)

        let path = CGMutablePath(), k = cursor.corners
        if hollow { path.addRect(target.insetBy(dx: 0.5, dy: 0.5)) } else { path.addLines(between: k); path.closeSubpath() }
        let inks = lastInks ?? Inks(scheme: look.scheme)
        cursorLayer.path = path
        cursorLayer.fillColor = hollow ? nil : .hex(inks.cursor)
        cursorLayer.strokeColor = hollow ? .hex(inks.cursor) : nil
        cursorLayer.lineWidth = hollow ? 1 : 0

        // Under a block, the letter is shown again in the background's colour.
        let solid = !hollow && cursorShape == .block && !moving && c.x < t.columns && c.y < t.rows
        cursorGlyph.isHidden = !solid
        if solid, let line = t.line(t.screenStart + c.y) { drawCursorGlyph(line, c, spot, inks) }
        return moving
    }

    private var glyphKey = ""
    private func drawCursorGlyph(_ line: TermLine, _ c: Terminal.Cursor, _ spot: CGRect, _ inks: Inks) {
        guard c.x < line.cells.count else { return }
        let key = "\(line.stamp) \(c.x) \(inks.cursor) \(fonts.cell)"
        let over = RowPainter(fonts: fonts, inks: inks).overhang
        cursorGlyph.frame = spot
        cursorGlyph.masksToBounds = true
        guard key != glyphKey else { return }
        glyphKey = key
        var flat = inks.scheme
        flat.foreground = Scheme.contrast(inks.background, inks.cursor) > 2 ? inks.background : inks.foreground
        // Plain letter, no background: the cursor is the background.
        let picture = RowPainter(fonts: fonts, inks: Inks(scheme: flat)).paint(line.plain(at: c.x), terminal)
        let l = cursorGlyph.sublayers?.first ?? { let l = CALayer(); cursorGlyph.addSublayer(l); return l }()
        l.contentsScale = fonts.scale
        l.contents = picture
        l.frame = CGRect(x: 0, y: -over, width: spot.width, height: spot.height + over * 2)
    }

    private func restartBlink() {
        lastKey = CACurrentMediaTime()
        setBlink(false)
        blinkTimer?.invalidate()
        blinkTimer = nil
        let wanted = look.config.number("cursor_blink_interval")
        guard window != nil, isActive, wanted != 0, terminal.cursorBlinks ?? true else { return }
        blinkTimer = every(wanted < 0 ? 0.6 : max(wanted, 0.1)) { [weak self] in
            guard let self else { return }
            if CACurrentMediaTime() - self.lastKey < 0.5 || self.terminal.cursorBlinks == false { self.setBlink(false); return }
            self.setBlink(!self.blinkOff)
        }
    }

    private func setBlink(_ off: Bool) {
        guard off != blinkOff else { return }
        blinkOff = off
        CATransaction.begin()
        CATransaction.setAnimationDuration(smooth ? 0.18 : 0)
        cursorLayer.opacity = off ? 0 : 1
        cursorGlyph.opacity = off ? 0 : 1
        CATransaction.commit()
    }

    private func activeChanged() {
        let dim = CGFloat(look.config.number("inactive_text_alpha"))
        NSAnimationContext.runAnimationGroup { c in
            c.duration = smooth ? 0.2 : 0
            animator().alphaValue = isActive ? 1 : dim
        }
        restartBlink()
        wake()
    }

    func windowFocusChanged(_ focused: Bool) {
        if terminal.reportsFocus, isActive { session.send(Array((focused ? "\u{1B}[I" : "\u{1B}[O").utf8)) }
        restartBlink()
        wake()
    }

    // MARK: Scrolling

    func scrollBy(lines: CGFloat) { scroll(to: (scrollTarget ?? scroll) + lines * fonts.cell.height) }
    func scrollToEnd(top: Bool) { scroll(to: top ? limit : 0) }
    private func scroll(to v: CGFloat) {
        let v = min(max(v, 0), limit)
        if smooth, look.config.bool("smooth_scroll") { scrollTarget = v } else { scroll = v; scrollTarget = nil; showScrollBar(CACurrentMediaTime()) }
        wake()
    }
    var visibleRows: CGFloat { CGFloat(terminal.rows) }

    private func showScrollBar(_ now: CFTimeInterval) {
        guard limit > 0 else { return }
        scrollBarUntil = now + 0.9
        if scrollBar.opacity == 0 { scrollBar.opacity = 1 }
    }

    private func placeScrollBar() {
        let visible = CGFloat(terminal.rows) * fonts.cell.height, total = limit + visible, room = bounds.height - 8
        guard total > 0 else { return }
        let length = max(room * visible / total, 28), at = (room - length) * (1 - (limit > 0 ? scroll / limit : 0))
        scrollBar.frame = CGRect(x: bounds.width - 7, y: 4 + at, width: 4, height: length)
    }

    override func scrollWheel(with e: NSEvent) {
        let h = fonts.cell.height, precise = e.hasPreciseScrollingDeltas
        let delta = (precise ? e.scrollingDeltaY : e.scrollingDeltaY * h * 3) * CGFloat(look.config.number("wheel_scroll_multiplier"))
        let mouse = terminal.mouseMode != .off && !e.modifierFlags.contains(.shift)
        guard mouse || (terminal.isAlternate && terminal.alternateScroll) else {
            if precise {
                scrollTarget = nil
                scroll = min(max(scroll + delta, 0), limit)
                showScrollBar(CACurrentMediaTime())
                wake()
            } else { scroll(to: (scrollTarget ?? scroll) + delta) }
            return
        }
        if e.phase == .began { wheel = 0 }
        wheel += delta
        while abs(wheel) >= h {
            let up = wheel > 0
            wheel -= up ? h : -h
            let (x, y) = cell(at: e)
            if mouse {
                if let b = InputEncoder.mouse(.wheel(up: up), x: x, y: y, KeyMods(e.modifierFlags), mode: terminal.mouseMode, sgr: terminal.mouseSGR) { session.send(b) }
            } else { session.send(InputEncoder.key(up ? .up : .down, [], applicationCursor: terminal.applicationCursorKeys)) }
        }
    }

    // MARK: Bell

    private func bell() {
        if look.config.bool("enable_audio_bell") { NSSound.beep() }
        if look.config.bool("visual_bell") {
            let a = CABasicAnimation(keyPath: "opacity")
            a.fromValue = 1
            a.toValue = 0
            a.duration = 0.35
            flash.add(a, forKey: "bell")
        }
        owner?.rang(self)
    }

    // MARK: Selection

    private static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    var selectedText: String? { selection.map { terminal.text(from: $0.from, to: $0.to) } }

    @objc func copy(_ sender: Any?) { if let s = selectedText, !s.isEmpty { Self.copy(s) } }
    @objc func paste(_ sender: Any?) { if let s = NSPasteboard.general.string(forType: .string) { paste(text: s) } }
    @objc override func selectAll(_ sender: Any?) {
        selection = (Position(line: terminal.firstLine, column: 0), Position(line: terminal.endLine - 1, column: terminal.columns - 1))
        wake()
    }

    func paste(text: String) {
        // Without bracketed paste every line would run as a command the moment it lands.
        if text.trimmingCharacters(in: .newlines).contains(where: \.isNewline), !terminal.bracketedPaste, !terminal.isAlternate {
            let alert = NSAlert()
            alert.messageText = "Paste several lines?"
            alert.informativeText = "This program runs each line as soon as it's pasted:\n\n" + text.prefix(400)
            alert.addButton(withTitle: "Paste")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        typed()
        session.send(InputEncoder.paste(text, bracketed: terminal.bracketedPaste))
    }

    private func outline(_ a: Position, _ b: Position, inset: CGFloat = 0) -> [CGRect] {
        let first = max(a.line, terminal.screenStart - Int(scroll / fonts.cell.height) - 2), last = min(b.line, terminal.screenStart + terminal.rows)
        guard first <= last else { return [] }
        return (first...last).map { n in
            let from = n == a.line ? a.column : 0, to = n == b.line ? b.column + 1 : terminal.columns
            return CGRect(x: CGFloat(from) * fonts.cell.width, y: y(n), width: CGFloat(max(to - from, 0)) * fonts.cell.width, height: fonts.cell.height)
        }
    }

    private func drawSelection() {
        guard let s = selection else { selectionLayer.path = nil; return }
        let path = CGMutablePath()
        outline(min(s.from, s.to), max(s.from, s.to)).forEach { path.addRect($0) }
        selectionLayer.path = path
    }

    private func position(at p: CGPoint) -> Position {
        let cell = fonts.cell
        let x = Int(((p.x - look.padding) / cell.width).rounded(.down)), row = Int(((p.y - look.padding - scroll) / cell.height).rounded(.down))
        return Position(line: min(max(terminal.screenStart + row, terminal.firstLine), terminal.endLine - 1), column: min(max(x, 0), terminal.columns - 1))
    }

    private func cell(at e: NSEvent) -> (Int, Int) {
        let p = convert(e.locationInWindow, from: nil)
        return (min(max(Int((p.x - look.padding) / fonts.cell.width), 0), terminal.columns - 1), min(max(Int((p.y - look.padding) / fonts.cell.height), 0), terminal.rows - 1))
    }

    private func reports(_ e: NSEvent) -> Bool { terminal.mouseMode != .off && !e.modifierFlags.contains(.shift) && !e.modifierFlags.contains(.command) }

    private func report(_ kind: InputEncoder.MouseEvent, _ e: NSEvent) {
        let (x, y) = cell(at: e)
        if case .move = kind { if let last = lastCell, last == (x, y) { return } }
        lastCell = (x, y)
        if let b = InputEncoder.mouse(kind, x: x, y: y, KeyMods(e.modifierFlags), mode: terminal.mouseMode, sgr: terminal.mouseSGR) { session.send(b) }
    }

    private var lastMouse = CGPoint.zero

    override func mouseDown(with e: NSEvent) {
        window?.makeFirstResponder(self)
        owner?.becameActive(self)
        let p = convert(e.locationInWindow, from: nil)
        if e.modifierFlags.contains(.command), let link = terminal.link(at: position(at: p)) { open(link.url); return }
        if reports(e) { pressedButton = 0; report(.press(0), e); return }
        pressedButton = nil
        lastMouse = p
        let at = position(at: p)
        if e.modifierFlags.contains(.shift), let a = anchor { selection = (min(a.from, at), max(a.to, at)); wake(); return }
        selecting = min(e.clickCount, 3)
        switch selecting {
        case 2: anchor = terminal.word(at: at).map { (from: $0.0, to: $0.1) }; selection = anchor
        case 3: anchor = wholeLine(at); selection = anchor
        default: anchor = (at, at); selection = nil
        }
        wake()
    }

    private func wholeLine(_ p: Position) -> (from: Position, to: Position) {
        let places = terminal.logicalLine(p.line).places
        return (Position(line: places.first?.line ?? p.line, column: 0), Position(line: places.last?.line ?? p.line, column: terminal.columns - 1))
    }

    override func mouseDragged(with e: NSEvent) {
        if let b = pressedButton { report(.move(b), e); return }
        lastMouse = convert(e.locationInWindow, from: nil)
        // Past the edge, the text follows.
        autoScroll = lastMouse.y < 0 ? min(-lastMouse.y, 120) * 1.5 + 30 : lastMouse.y > bounds.height ? -(min(lastMouse.y - bounds.height, 120) * 1.5 + 30) : 0
        extendSelection(to: lastMouse)
        wake()
    }

    private func extendSelection(to p: CGPoint) {
        guard let a = anchor else { return }
        let at = position(at: p)
        switch selecting {
        case 2: let w = terminal.word(at: at) ?? (at, at); selection = (min(a.from, w.0), max(a.to, w.1))
        case 3: let l = wholeLine(at); selection = (min(a.from, l.from), max(a.to, l.to))
        default: if at != a.from || selection != nil { selection = (min(a.from, at), max(a.from, at)) }
        }
        dirty = true
    }

    override func mouseUp(with e: NSEvent) {
        autoScroll = 0
        if let b = pressedButton { pressedButton = nil; report(.release(b), e); return }
        if look.config.text("copy_on_select") != "no", let s = selectedText, !s.isEmpty { Self.copy(s) }
    }

    override func rightMouseDown(with e: NSEvent) {
        window?.makeFirstResponder(self)
        owner?.becameActive(self)
        if reports(e) { report(.press(2), e) } else if let menu = owner?.menu(for: self) { NSMenu.popUpContextMenu(menu, with: e, for: self) }
    }
    override func rightMouseDragged(with e: NSEvent) { if reports(e) { report(.move(2), e) } }
    override func rightMouseUp(with e: NSEvent) { if reports(e) { report(.release(2), e) } }
    override func otherMouseDown(with e: NSEvent) { if reports(e) { report(.press(1), e) } else if let s = selectedText { paste(text: s) } }
    override func otherMouseUp(with e: NSEvent) { if reports(e) { report(.release(1), e) } }

    override func mouseMoved(with e: NSEvent) {
        if reports(e) { report(.move(nil), e) }
        updateLink(e.modifierFlags, convert(e.locationInWindow, from: nil))
    }
    override func flagsChanged(with e: NSEvent) {
        if let w = window { updateLink(e.modifierFlags, convert(w.mouseLocationOutsideOfEventStream, from: nil)) }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil))
    }
    override func resetCursorRects() { addCursorRect(bounds, cursor: hoverLink == nil ? .iBeam : .pointingHand) }

    private func updateLink(_ mods: NSEvent.ModifierFlags, _ p: CGPoint) {
        let new = mods.contains(.command) && bounds.contains(p) ? terminal.link(at: position(at: p)) : nil
        guard new?.url != hoverLink?.url || new?.from != hoverLink?.from else { return }
        hoverLink = new
        window?.invalidateCursorRects(for: self)
        wake()
    }

    private func drawLink() {
        guard let l = hoverLink else { linkLayer.path = nil; return }
        let path = CGMutablePath()
        for r in outline(l.from, l.to) {
            path.move(to: CGPoint(x: r.minX, y: r.maxY - 1.5))
            path.addLine(to: CGPoint(x: r.maxX, y: r.maxY - 1.5))
        }
        linkLayer.path = path
    }

    private func open(_ link: String) {
        guard let url = URL(string: link), let scheme = url.scheme?.lowercased() else { return }
        // Text in a terminal can come from anywhere. Web pages may open; files are only shown.
        if ["http", "https"].contains(scheme) { NSWorkspace.shared.open(url) } else if scheme == "file" { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    }

    // MARK: Search

    func search(_ text: String) {
        matches = terminal.search(text)
        currentMatch = max(matches.count - 1, 0)
        showMatch()
    }
    func nextMatch(_ step: Int) {
        guard !matches.isEmpty else { return }
        currentMatch = (currentMatch + step + matches.count) % matches.count
        showMatch()
    }
    private func showMatch() {
        if matches.indices.contains(currentMatch) {
            let up = CGFloat(terminal.screenStart - matches[currentMatch].0.line) * fonts.cell.height, middle = CGFloat(terminal.rows / 2) * fonts.cell.height
            if up + middle > 0, up - scroll > -fonts.cell.height || up - scroll < -CGFloat(terminal.rows - 1) * fonts.cell.height { scroll(to: up + middle) }
        }
        wake()
    }
    private func drawMatches() {
        guard !matches.isEmpty else { matchLayer.path = nil; currentMatchLayer.path = nil; return }
        let first = terminal.screenStart - Int(scroll / fonts.cell.height) - 1, all = CGMutablePath(), current = CGMutablePath()
        for (i, m) in matches.enumerated() where m.1.line >= first && m.0.line <= first + terminal.rows + 2 {
            for r in outline(m.0, m.1) { (i == currentMatch ? current : all).addRoundedRect(in: r, cornerWidth: min(2, r.width / 2), cornerHeight: min(2, r.height / 2)) }
        }
        matchLayer.path = all
        currentMatchLayer.path = current
    }

    // MARK: Keys

    private static let special: [UInt16: SpecialKey] = [
        126: .up, 125: .down, 123: .left, 124: .right, 115: .home, 119: .end, 116: .pageUp, 121: .pageDown, 114: .insert, 117: .delete,
        51: .backspace, 36: .enter, 76: .enter, 48: .tab, 53: .escape,
        122: .f1, 120: .f2, 99: .f3, 118: .f4, 96: .f5, 97: .f6, 98: .f7, 100: .f8, 101: .f9, 109: .f10, 103: .f11, 111: .f12,
    ]
    private static let latin: [UInt16: Character] = {
        let signs: [String: Character] = ["equal": "=", "minus": "-", "bracketright": "]", "bracketleft": "[", "apostrophe": "'", "semicolon": ";", "backslash": "\\", "comma": ",", "slash": "/", "period": ".", "grave": "`", "space": " "]
        var out: [UInt16: Character] = [:]
        for (name, code) in KeyCodes.table { if name.count == 1 { out[code] = Character(name) } else if let s = signs[name] { out[code] = s } }
        return out
    }()

    /// The key as a Latin keyboard would name it, so ⌃C works while typing Arabic.
    private static func base(_ e: NSEvent) -> Character? {
        if let c = e.charactersIgnoringModifiers?.lowercased().first, c.isASCII, c.asciiValue ?? 0 >= 32 { return c }
        return latin[e.keyCode]
    }

    private func shortcut(_ e: NSEvent) -> Bool {
        let mods = KeyMods(e.modifierFlags)
        let names = Self.special[e.keyCode].map { [$0.rawValue] } ?? ([Self.base(e), Self.latin[e.keyCode]].compactMap { $0.map(String.init) })
        for name in names { if let action = look.config.maps[TerminalConfig.Chord(mods, name)] { return owner?.perform(action, from: self) ?? false } }
        return false
    }

    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        guard window?.firstResponder === self, e.type == .keyDown, e.modifierFlags.contains(.command) else { return super.performKeyEquivalent(with: e) }
        return shortcut(e) || super.performKeyEquivalent(with: e)
    }

    private func typed() {
        if scroll > 0 { scroll(to: 0) }
        if selection != nil { selection = nil }
        lastKey = CACurrentMediaTime()
        setBlink(false)
        wake()
    }

    override func keyDown(with e: NSEvent) {
        if hasMarkedText() { interpretKeyEvents([e]); return }
        if session.hasEnded { if Self.special[e.keyCode] == .enter { owner?.ended(self, failed: false) }; return }
        if shortcut(e) { return }
        let mods = KeyMods(e.modifierFlags)
        if mods.contains(.command) { return }
        if let k = Self.special[e.keyCode] {
            typed()
            session.send(InputEncoder.key(k, mods, applicationCursor: terminal.applicationCursorKeys))
            return
        }
        let alt = look.config.text("macos_option_as_alt"), raw = e.modifierFlags.rawValue
        let optionIsAlt = mods.contains(.option) && (["yes", "both"].contains(alt) || alt == "left" && raw & 0x20 != 0 || alt == "right" && raw & 0x40 != 0)
        if mods.contains(.control) || optionIsAlt, let base = Self.base(e) {
            // Option as Alt keeps the capital in ⌥⇧F.
            let key = optionIsAlt && !mods.contains(.control) && mods.contains(.shift) ? Character(String(base).uppercased()) : base
            if let bytes = InputEncoder.character(key, optionIsAlt || mods.contains(.control) && mods.contains(.option) ? mods : mods.subtracting(.option)) {
                typed()
                session.send(bytes)
                return
            }
        }
        // Input methods and dead keys get to see everything else first.
        interpretKeyEvents([e])
    }

    func insertText(_ string: Any, replacementRange: NSRange) {
        let text = (string as? NSAttributedString)?.string ?? string as? String ?? ""
        unmarkText()
        guard !text.isEmpty else { return }
        typed()
        session.send(Array(text.utf8))
    }
    override func insertText(_ string: Any) { insertText(string, replacementRange: NSRange(location: NSNotFound, length: 0)) }
    override func doCommand(by selector: Selector) {}

    func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        marked = string as? NSAttributedString ?? NSAttributedString(string: string as? String ?? "")
        markedRangeInside = selectedRange
        drawMarked()
    }
    func unmarkText() { if marked.length > 0 { marked = NSAttributedString(string: ""); drawMarked() } }
    func hasMarkedText() -> Bool { marked.length > 0 }
    func markedRange() -> NSRange { marked.length > 0 ? NSRange(location: 0, length: marked.length) : NSRange(location: NSNotFound, length: 0) }
    func selectedRange() -> NSRange { marked.length > 0 ? markedRangeInside : NSRange(location: 0, length: 0) }
    func validAttributesForMarkedText() -> [NSAttributedString.Key] { [] }
    func attributedSubstring(forProposedRange range: NSRange, actualRange: NSRangePointer?) -> NSAttributedString? { nil }
    func characterIndex(for point: NSPoint) -> Int { 0 }
    func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect {
        let c = terminal.cursor, cell = fonts.cell
        let r = CGRect(x: look.padding + CGFloat(c.x) * cell.width, y: look.padding + CGFloat(c.y) * cell.height, width: cell.width, height: cell.height)
        return window?.convertToScreen(convert(r, to: nil)) ?? .zero
    }

    /// Text an input method is still composing, drawn over the line at the cursor.
    private func drawMarked() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit(); wake() }
        guard marked.length > 0 else { markedLayer.contents = nil; markedLayer.isHidden = true; return }
        let text = NSAttributedString(string: marked.string, attributes: [.font: fonts.faces[0], .foregroundColor: NSColor.hex(look.scheme.foreground), .underlineStyle: NSUnderlineStyle.single.rawValue,
                                                                          .backgroundColor: NSColor.hex(Scheme.mix(look.scheme.background, look.scheme.foreground, 0.14))])
        let size = text.size()
        let image = NSImage(size: size, flipped: false) { r in text.draw(in: r); return true }
        markedLayer.isHidden = false
        markedLayer.contentsScale = fonts.scale
        markedLayer.contents = image.layerContents(forContentsScale: fonts.scale)
        markedLayer.frame = CGRect(x: CGFloat(terminal.cursor.x) * fonts.cell.width, y: CGFloat(terminal.cursor.y) * fonts.cell.height, width: size.width, height: size.height)
    }

    // MARK: Dropping files

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let board = sender.draggingPasteboard
        if let files = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !files.isEmpty {
            paste(text: files.map { "'" + $0.path.replacingOccurrences(of: "'", with: "'\\''") + "'" }.joined(separator: " ") + " ")
        } else if let text = board.string(forType: .string) { paste(text: text) } else { return false }
        window?.makeFirstResponder(self)
        owner?.becameActive(self)
        return true
    }

    override func accessibilityValue() -> Any? {
        terminal.text(from: Position(line: terminal.screenStart, column: 0), to: Position(line: terminal.endLine - 1, column: terminal.columns - 1))
    }

    func clear() {
        terminal.clearHistory()
        lastStart = terminal.screenStart
        scroll = 0
        // ⌃L makes the shell redraw its prompt at the top.
        session.send([12])
        wake()
    }

    func close() {
        link?.invalidate()
        link = nil
        blinkTimer?.invalidate()
        session.end()
        removeFromSuperview()
    }
}

extension KeyMods {
    init(_ f: NSEvent.ModifierFlags) {
        self = []
        if f.contains(.shift) { insert(.shift) }
        if f.contains(.option) { insert(.option) }
        if f.contains(.control) { insert(.control) }
        if f.contains(.command) { insert(.command) }
    }
}

private extension AnimatedPicture {
    /// Programs can also send bare pixels.
    init?(_ i: TermImage, pixels: Int) {
        guard let raw = i.raw else { self.init(data: i.data, pixels: pixels); return }
        let alpha = raw[2] == 4 ? CGImageAlphaInfo.last : .none
        guard let source = CGDataProvider(data: NSData(data: i.data)),
              let image = CGImage(width: raw[0], height: raw[1], bitsPerComponent: 8, bitsPerPixel: raw[2] * 8, bytesPerRow: raw[0] * raw[2], space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGBitmapInfo(rawValue: alpha.rawValue), provider: source, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        self.init(still: image)
    }
}
