import AppKit

/// The glowing rectangle that shows where a dragged window will land.
@MainActor
final class SnapPreview {
    private let panel = OverlayPanel(level: NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue - 1))
    private let box = NSView()
    private var target: CGRect?

    init() {
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.transient, .ignoresCycle]
        box.wantsLayer = true
        panel.contentView = box
    }

    func style(color: NSColor, radius: CGFloat) {
        box.layer?.backgroundColor = color.withAlphaComponent(0.2).cgColor
        box.layer?.borderColor = color.withAlphaComponent(0.9).cgColor
        box.layer?.borderWidth = 2
        box.layer?.cornerRadius = radius
    }

    /// In Accessibility coordinates; nil hides it.
    func show(_ rect: CGRect?) {
        guard rect != target else { return }
        let wasHidden = target == nil
        target = rect
        guard let rect else { panel.orderOut(nil); return }
        let frame = flipped(rect)
        if wasHidden {
            // Grow out of its own middle, so it's clear where it came from.
            panel.setFrame(frame.insetBy(dx: frame.width * 0.12, dy: frame.height * 0.12), display: true)
            panel.orderFrontRegardless()
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.16
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrame(frame, display: true)
        }
    }
}
