import AppKit
import CoreGraphics
import QuartzCore
import TesseraCore

/// Light that plays over the screen for a moment: when windows open and close, and where you click the desktop.
/// Everything is drawn by Core Animation in one see-through panel per display, which leaves as soon as it's over.
@MainActor
final class Effects {
    private var panels: [UInt32: (panel: OverlayPanel, root: CALayer, until: Double)] = [:]
    private var accentA = NSColor.white, accentB = NSColor.white, radius: CGFloat = 12
    private var windowsOn = true, rippleOn = true

    func style(_ c: Config, theme: Theme) {
        let moves = c.bool("animations:enabled")
        windowsOn = moves && c.bool("effects:windows")
        rippleOn = moves && c.bool("effects:ripple")
        accentA = theme.accentA
        accentB = theme.accentB
        radius = c.number("decoration:rounding")
    }

    /// The layer to draw in, with its origin at the bottom left of the display `r` is on.
    private func stage(for r: CGRect, seconds: Double, below: Bool = false) -> (layer: CALayer, offset: CGPoint)? {
        let middle = CGPoint(x: r.midX, y: r.midY)
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(middle) }) else { return nil }
        let id = screen.displayID, now = CACurrentMediaTime()
        var p = panels[id] ?? {
            let panel = OverlayPanel(level: NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue - 3)), view = NSView(), root = CALayer()
            panel.ignoresMouseEvents = true
            view.layer = root
            view.wantsLayer = true
            panel.contentView = view
            return (panel, root, 0)
        }()
        p.until = max(p.until, now + seconds)
        panels[id] = p
        p.panel.setFrame(screen.frame, display: true)
        if !p.panel.isVisible { p.panel.orderFrontRegardless() }
        after(seconds + 0.1) { [weak self] in
            // A big invisible window would still cost a little on every frame.
            if let p = self?.panels[id], CACurrentMediaTime() >= p.until { p.panel.orderOut(nil) }
        }
        return (p.root, CGPoint(x: -screen.frame.minX, y: -screen.frame.minY))
    }

    private func move(_ l: CALayer, _ key: String, _ from: Any, _ to: Any, _ seconds: Double, delay: Double = 0, curve: CAMediaTimingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0, 0, 1)) {
        let a = CABasicAnimation(keyPath: key)
        a.fromValue = from
        a.toValue = to
        a.duration = seconds
        a.beginTime = delay > 0 ? CACurrentMediaTime() + delay : 0
        a.fillMode = .both
        a.isRemovedOnCompletion = false
        a.timingFunction = curve
        l.add(a, forKey: key)
    }

    private func add(_ l: CALayer, to root: CALayer, for seconds: Double) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        root.addSublayer(l)
        CATransaction.commit()
        after(seconds) { l.removeFromSuperlayer() }
    }

    /// A band of light runs around the new window and a sheen crosses it. `frame` is in AppKit's coordinates.
    func opened(_ frame: CGRect) {
        guard windowsOn, frame.width > 80, frame.height > 60, let s = stage(for: frame, seconds: 0.95) else { return }
        let r = frame.offsetBy(dx: s.offset.x, dy: s.offset.y), holder = CALayer()
        holder.frame = r
        let outline = CGPath(roundedRect: holder.bounds, cornerWidth: min(radius, r.width / 2), cornerHeight: min(radius, r.height / 2), transform: nil)

        for (i, color) in [accentA, accentB].enumerated() {
            let ring = CAShapeLayer()
            ring.frame = holder.bounds
            ring.path = outline
            ring.fillColor = nil
            ring.strokeColor = color.cgColor
            ring.lineWidth = 3
            ring.contentsScale = 2
            ring.lineCap = .round
            ring.shadowColor = color.cgColor
            ring.shadowOpacity = 1
            ring.shadowRadius = 12
            ring.shadowOffset = .zero
            holder.addSublayer(ring)
            // Two ends chase each other around the edge.
            let start = Double(i) * 0.5
            move(ring, "strokeStart", start, start + 0.5, 0.75, curve: CAMediaTimingFunction(name: .easeInEaseOut))
            move(ring, "strokeEnd", start + 0.02, start + 0.5, 0.5)
            move(ring, "opacity", 1, 0, 0.35, delay: 0.5)
        }

        let pane = CALayer(), sheen = CAGradientLayer(), cut = CAShapeLayer()
        pane.frame = holder.bounds
        cut.path = outline
        pane.mask = cut
        sheen.colors = [0, 0.26, 0].map { NSColor.white.withAlphaComponent($0).cgColor }
        sheen.startPoint = CGPoint(x: 0, y: 0.4)
        sheen.endPoint = CGPoint(x: 1, y: 0.6)
        sheen.frame = CGRect(x: 0, y: 0, width: r.width * 0.6, height: r.height)
        pane.addSublayer(sheen)
        holder.addSublayer(pane)
        move(sheen, "position.x", -r.width * 0.35, r.width * 1.35, 0.7, delay: 0.08)
        sheen.position.x = -r.width
        add(holder, to: s.layer, for: 0.95)
    }

    /// The window comes apart into small tiles that drift up and go out.
    func closed(_ frame: CGRect) {
        guard windowsOn, frame.width > 80, frame.height > 60, let s = stage(for: frame, seconds: 0.95) else { return }
        let r = frame.offsetBy(dx: s.offset.x, dy: s.offset.y), holder = CALayer()
        holder.frame = r

        let ghost = CALayer()
        ghost.frame = holder.bounds
        ghost.cornerRadius = radius
        ghost.backgroundColor = accentA.withAlphaComponent(0.14).cgColor
        ghost.borderColor = accentA.withAlphaComponent(0.7).cgColor
        ghost.borderWidth = 1.5
        ghost.opacity = 0
        holder.addSublayer(ghost)
        move(ghost, "transform.scale", 1, 0.86, 0.32)
        move(ghost, "opacity", 1, 0, 0.3)

        // About 150 tiles whatever the size, more where the window was tall.
        let columns = 15, rows = 10, w = r.width / CGFloat(columns), h = r.height / CGFloat(rows)
        for i in 0..<columns * rows {
            let x = CGFloat(i % columns), y = CGFloat(i / columns), tile = CALayer(), chance = Double.random(in: 0...1)
            let side = min(w, h) * CGFloat.random(in: 0.14...0.34)
            tile.bounds = CGRect(x: 0, y: 0, width: side, height: side)
            tile.position = CGPoint(x: (x + CGFloat.random(in: 0.2...0.8)) * w, y: (y + CGFloat.random(in: 0.2...0.8)) * h)
            tile.cornerRadius = side * 0.3
            tile.backgroundColor = (chance < 0.5 ? accentA : accentB).cgColor
            tile.opacity = 0
            holder.addSublayer(tile)
            // From the bottom up, like paper catching fire.
            let delay = Double(y) / Double(rows) * 0.22 + chance * 0.1, time = 0.35 + chance * 0.2
            move(tile, "opacity", 0.9, 0, time, delay: delay, curve: CAMediaTimingFunction(name: .easeIn))
            move(tile, "transform.scale", 1, 0.2, time, delay: delay)
            move(tile, "position.y", tile.position.y, tile.position.y + CGFloat.random(in: 18...70), time, delay: delay)
            move(tile, "position.x", tile.position.x, tile.position.x + CGFloat.random(in: -22...22), time, delay: delay)
        }
        add(holder, to: s.layer, for: 0.95)
    }

    /// A ring that spreads from the pointer.
    func ripple(at p: CGPoint) {
        guard rippleOn, let s = stage(for: CGRect(origin: p, size: .zero), seconds: 0.6) else { return }
        for (i, size) in [CGFloat(120), 70].enumerated() {
            let ring = CAShapeLayer()
            ring.bounds = CGRect(x: 0, y: 0, width: size, height: size)
            ring.position = CGPoint(x: p.x + s.offset.x, y: p.y + s.offset.y)
            ring.path = CGPath(ellipseIn: ring.bounds, transform: nil)
            ring.fillColor = accentA.withAlphaComponent(0.12).cgColor
            ring.strokeColor = (i == 0 ? accentA : accentB).withAlphaComponent(0.8).cgColor
            ring.lineWidth = 1.6
            ring.contentsScale = 2
            ring.opacity = 0
            move(ring, "transform.scale", 0.05, 1, 0.5, delay: Double(i) * 0.05)
            move(ring, "opacity", 0.9, 0, 0.5, delay: Double(i) * 0.05, curve: CAMediaTimingFunction(name: .easeOut))
            add(ring, to: s.layer, for: 0.6)
        }
    }
}
