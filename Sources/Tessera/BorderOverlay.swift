import AppKit
import CoreGraphics
import QuartzCore
import TesseraCore

/// The coloured line around the focused window.
///
/// It asks the window server where the window is on every screen refresh, so it stays on the window no
/// matter who moves it: Tessera, you, or the app. When focus changes it glides from one window to the next.
@MainActor
final class BorderOverlay {
    private let panel = OverlayPanel(level: NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue - 2))
    private let holder = CALayer(), gradient = CAGradientLayer(), outline = CAShapeLayer()
    /// Light that falls outside the window only.
    private let halo = CAShapeLayer(), haloCut = CAShapeLayer()
    private var glow: CGFloat = 0
    private let ticker = DisplayTicker()
    private var width: CGFloat = 2, radius: CGFloat = 12
    private var spins = true, animated = true

    private var window: WindowID?
    /// Where the window is meant to be, for when its real place isn't known or is still the hiding corner.
    private var expected = CGRect.zero
    private var glide: RectSpring?
    private var drawn: CGRect?
    private var activeUntil: TimeInterval = 0
    private static let glideStyle = SpringStyle(frequency: 22, damping: 0.82)

    init() {
        // One still, screen-sized panel. Only the layers inside move, which can't tear or lag like a moving window.
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.transient, .ignoresCycle]
        let view = NSView()
        // A view's own layer doesn't fade by itself, but the ones inside it do.
        view.layer = CALayer()
        view.wantsLayer = true
        view.layer?.addSublayer(halo)
        view.layer?.addSublayer(holder)
        halo.fillColor = nil
        halo.shadowOffset = .zero
        halo.shadowOpacity = 1
        halo.opacity = 0
        haloCut.fillRule = .evenOdd
        halo.mask = haloCut
        panel.contentView = view
        outline.fillColor = nil
        outline.strokeColor = NSColor.black.cgColor
        gradient.startPoint = CGPoint(x: 0, y: 0)
        gradient.endPoint = CGPoint(x: 1, y: 1)
        holder.addSublayer(gradient)
        holder.mask = outline
        holder.opacity = 0
        ticker.onTick = { [weak self] in self?.tick($0) }
    }

    func style(_ c: Config, theme: Theme) {
        width = c.number("general:border_size")
        radius = c.number("decoration:rounding")
        spins = c.bool("decoration:border_spin")
        animated = c.bool("animations:enabled")
        glow = c.number("effects:glow")
        let own = parseColors(c.text("general:border_colors")).map(Theme.color)
        var colors = own.isEmpty ? [theme.accentA, theme.accentB] : own
        switch c.text("general:border_style") {
        case "solid": colors = [colors[0], colors[0]]
        case "rainbow": colors = [0xFF5F6D, 0xFFB347, 0xF9F871, 0x5EE6A8, 0x4FC3F7, 0x9D7BFF, 0xFF6FB5].map(Theme.color)
        default: if colors.count == 1 { colors.append(theme.accentB) }
        }
        let new = colors.map(\.cgColor)
        halo.strokeColor = colors[0].withAlphaComponent(0.55).cgColor
        halo.shadowColor = colors[0].cgColor
        halo.shadowRadius = glow * 0.8
        if glow <= 0 { halo.opacity = 0 }
        if let old = gradient.presentation()?.colors ?? gradient.colors, old.count == new.count {
            let fade = CABasicAnimation(keyPath: "colors")
            fade.fromValue = old
            fade.toValue = new
            fade.duration = 0.5
            gradient.add(fade, forKey: "colors")
        }
        gradient.colors = new
        poke()
    }

    func hide() {
        guard window != nil else { return }
        window = nil
        glide = nil
        ticker.stop()
        holder.opacity = 0   // layers fade on their own
        halo.opacity = 0
    }

    /// Puts the border on a window. `frame` is in Accessibility coordinates.
    func focus(_ id: WindowID, expected frame: CGRect) {
        expected = frame
        guard width > 0 else { hide(); return }
        if id != window {
            let fresh = window == nil
            window = id
            let goal = actual() ?? frame
            // From the last window, or from slightly outside when there wasn't one.
            glide = animated ? RectSpring(from: fresh ? goal.insetBy(dx: -18, dy: -18) : drawn ?? goal, to: goal) : nil
            holder.opacity = 1
            halo.opacity = glow > 0 ? 0.85 : 0
            if !panel.isVisible { panel.orderFrontRegardless() }
            if spins, animated { turn() }
        }
        poke()
    }

    func expect(_ id: WindowID, _ frame: CGRect) { if id == window { expected = frame; poke() } }

    /// Something may be moving: watch every refresh for a moment. Costs nothing the rest of the time.
    func poke(_ seconds: TimeInterval = 0.7) {
        guard window != nil else { return }
        activeUntil = max(activeUntil, ProcessInfo.processInfo.systemUptime + seconds)
        ticker.start()
    }

    private func actual() -> CGRect? {
        guard let window, let f = Private.bounds(of: window), f.width > 40, f.height > 40 else { return nil }
        // Still in the hiding corner, on its way here.
        let seen = f.intersection(NSScreen.screens.reduce(CGRect.null) { $0.union(flipped($1.frame)) })
        return seen.width > 60 && seen.height > 60 ? f : nil
    }

    private func tick(_ seconds: Double) {
        guard window != nil else { ticker.stop(); return }
        let goal = actual() ?? expected
        var rect = goal
        if var g = glide {
            g.target = goal
            let arrived = g.advance(seconds, Self.glideStyle)
            rect = arrived ? goal : g.rect
            glide = arrived ? nil : g
        }
        if rect != drawn { draw(rect); activeUntil = max(activeUntil, ProcessInfo.processInfo.systemUptime + 0.25) }
        if glide == nil, NSEvent.pressedMouseButtons == 0, ProcessInfo.processInfo.systemUptime > activeUntil { ticker.stop() }
    }

    private func draw(_ rect: CGRect) {
        drawn = rect
        let target = flipped(rect)
        // The display it's mostly on.
        func share(_ s: NSScreen) -> CGFloat { let x = s.frame.intersection(target); return x.isNull ? 0 : x.width * x.height }
        guard let screen = NSScreen.screens.max(by: { share($0) < share($1) }) else { return }
        if panel.frame != screen.frame { panel.setFrame(screen.frame, display: false) }
        let local = target.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY).insetBy(dx: -width / 2, dy: -width / 2)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        holder.frame = CGRect(origin: .zero, size: screen.frame.size)
        outline.frame = holder.frame
        outline.contentsScale = screen.backingScaleFactor
        outline.lineWidth = width
        let r = min(radius + width / 2, local.width / 2, local.height / 2)
        outline.path = CGPath(roundedRect: local, cornerWidth: r, cornerHeight: r, transform: nil)
        halo.frame = holder.frame
        haloCut.frame = holder.frame
        if glow > 0, let shape = outline.path {
            halo.lineWidth = width + 2
            halo.path = shape
            let cut = CGMutablePath()
            cut.addRect(holder.frame)
            cut.addPath(shape)
            haloCut.path = cut
        }
        // A square big enough to cover the window at any angle.
        let side = hypot(local.width, local.height)
        gradient.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        gradient.position = CGPoint(x: local.midX, y: local.midY)
        CATransaction.commit()
    }

    /// One turn per focus change. A never-ending spin would keep the GPU awake all day.
    private func turn() {
        let a = CABasicAnimation(keyPath: "transform.rotation.z")
        a.fromValue = 0
        a.toValue = -2 * Double.pi
        a.duration = 1.3
        a.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0, 0, 1)
        gradient.add(a, forKey: "turn")
    }
}
