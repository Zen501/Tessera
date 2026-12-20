import AppKit
import SwiftUI

/// Drives the open/close animation of a flyout from SwiftUI (smoother than moving the window).
@MainActor
final class FlyoutAnimator: ObservableObject {
    @Published var shown = false
    /// How far a drawer has to travel to be out of sight.
    @Published var length: CGFloat = 600
}

/// Wraps flyout content: soft shadow + the chosen animation (Windows rise, slide, fade, zoom, bounce).
struct FlyoutContainer<Content: View>: View {
    @ObservedObject var animator: FlyoutAnimator
    @ObservedObject var settings: TaskbarSettings
    let margin: CGFloat
    let content: Content

    private var edge: DrawerEdge {
        switch settings.edge {
        case .bottom: return .bottom
        case .top: return .top
        case .left: return .left
        case .right: return .right
        }
    }

    @ViewBuilder
    var body: some View {
        if settings.isFramed { drawer } else { flyout }
    }

    /// With the Frame style, menus are drawers that grow out of the dock.
    private var drawer: some View {
        let away = animator.shown || settings.startAnimation == .off ? 0 : animator.length + 30
        let fillet: CGFloat = 22, vertical = settings.edge.isVertical
        return content
            .padding(vertical ? .vertical : .horizontal, fillet)
            .background(DrawerShape(edge: edge, radius: 25, fillet: fillet).fill(Color(nsColor: HostSpace.color?() ?? .black)))
            .offset(x: edge == .left ? -away : edge == .right ? away : 0, y: edge == .top ? -away : edge == .bottom ? away : 0)
            .padding(vertical ? .vertical : .horizontal, margin - fillet)
            .padding(vertical ? .horizontal : .vertical, margin)
            .clipShape(EdgeClip(edge: edge, margin: margin))
    }

    private var flyout: some View {
        content
            .compositingGroup()
            .shadow(color: .black.opacity(0.28), radius: 16, y: 6)
            .padding(margin)
            .opacity(isHidden ? 0 : 1)
            .scaleEffect(scale, anchor: anchor)
            .offset(offset)
    }

    private var style: TaskbarSettings.StartAnimation { settings.startAnimation }
    private var isHidden: Bool { style != .off && !animator.shown }

    private var scale: CGFloat {
        guard isHidden else { return 1 }
        switch style {
        case .zoom:    return 0.86
        case .bounce:  return 0.55
        case .windows: return 0.98
        default:       return 1
        }
    }

    /// Hidden position: pushed toward the taskbar.
    private var offset: CGSize {
        guard isHidden else { return .zero }
        let d: CGFloat
        switch style {
        case .windows: d = 70
        case .slide:   d = 26
        case .bounce:  d = 18
        default:       d = 0
        }
        switch settings.edge {
        case .bottom: return CGSize(width: 0, height: d)
        case .top:    return CGSize(width: 0, height: -d)
        case .left:   return CGSize(width: -d, height: 0)
        case .right:  return CGSize(width: d, height: 0)
        }
    }

    private var anchor: UnitPoint {
        switch settings.edge {
        case .bottom: return .bottom
        case .top:    return .top
        case .left:   return .leading
        case .right:  return .trailing
        }
    }
}

/// Base class for Start, Quick Settings and the ^ monitor: positions next to the taskbar,
/// animates in/out, closes on Esc or click outside.
class FlyoutPanel: NSPanel, NSWindowDelegate {
    static let margin: CGFloat = 26   // room for the shadow / animation
    let settings: TaskbarSettings
    let flyoutAnimator = FlyoutAnimator()
    private(set) var isOpen = false
    private var hostingView: NSView?

    init(settings: TaskbarSettings) {
        self.settings = settings
        super.init(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100),
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false                 // the SwiftUI shadow moves with the animation
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) + 1)
        collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle]
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        delegate = self
    }

    func setContent<V: View>(_ view: V) {
        let root = FlyoutContainer(animator: flyoutAnimator, settings: settings, margin: Self.margin, content: view)
        let hosting = FirstMouseHostingView(rootView: root)
        contentView = hosting
        hostingView = hosting
    }

    override var canBecomeKey: Bool { true }

    /// Where the content's bottom-left corner goes. Subclasses override.
    func placement(anchor: NSRect, size: NSSize) -> NSPoint {
        NSPoint(x: anchor.midX - size.width / 2, y: anchor.maxY + 12)
    }

    func willOpen() {}
    func didOpen() {}
    func didClose() {}

    func toggle(anchor: NSRect) { isOpen ? hide() : show(anchor: anchor) }

    func show(anchor: NSRect) {
        willOpen()
        hostingView?.layoutSubtreeIfNeeded()
        let full = hostingView?.fittingSize ?? NSSize(width: 300, height: 300)
        let m = Self.margin
        let inner = NSSize(width: full.width - m * 2, height: full.height - m * 2)

        var p = placement(anchor: anchor, size: inner)
        if let vf = NSScreen.screens.first?.visibleFrame {   // keep it on screen
            p.x = min(max(p.x, vf.minX + 8), vf.maxX - inner.width - 8)
            p.y = min(max(p.y, vf.minY + 8), vf.maxY - inner.height - 8)
        }
        setFrame(NSRect(x: p.x - m, y: p.y - m, width: full.width, height: full.height), display: true)

        flyoutAnimator.length = settings.edge.isVertical ? inner.width : inner.height
        isOpen = true
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) { flyoutAnimator.shown = false }
        alphaValue = 1
        // Not activating Tessera means the app you were in gets the keyboard back when this closes.
        makeKeyAndOrderFront(nil)

        // Let SwiftUI draw the hidden state once, then animate in.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.016) { [weak self] in
            guard let self, self.isOpen else { return }
            withAnimation(self.openAnimation) { self.flyoutAnimator.shown = true }
        }
        didOpen()
    }

    func hide() {
        guard isOpen else { return }
        isOpen = false
        didClose()
        guard settings.startAnimation != .off else { orderOut(nil); return }
        withAnimation(closeAnimation) { flyoutAnimator.shown = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + FrameMotion.closeTime) { [weak self] in
            guard let self, !self.isOpen else { return }
            self.orderOut(nil)
        }
    }

    private var openAnimation: Animation {
        if settings.isFramed { return FrameMotion.open }
        switch settings.startAnimation {
        case .windows: return .timingCurve(0.1, 0.9, 0.2, 1.0, duration: 0.32)
        case .slide:   return .easeOut(duration: 0.24)
        case .fade:    return .easeInOut(duration: 0.2)
        case .zoom:    return .spring(response: 0.32, dampingFraction: 0.82)
        case .bounce:  return .spring(response: 0.42, dampingFraction: 0.58)
        case .off:     return .linear(duration: 0)
        }
    }

    private var closeAnimation: Animation {
        settings.isFramed ? FrameMotion.close : settings.startAnimation == .bounce ? .easeIn(duration: 0.16) : .easeIn(duration: 0.14)
    }

    // A right-click menu takes the keyboard for a moment. The panel under it stays.
    func windowDidResignKey(_ notification: Notification) { if !PopMenu.shared.isOpen { hide() } }
    override func cancelOperation(_ sender: Any?) { hide() }
}

/// Places a flyout at the tray end of the taskbar.
@MainActor
func trayPlacement(_ settings: TaskbarSettings, anchor a: NSRect, size: NSSize) -> NSPoint {
    let edge = settings.edge
    if settings.isFramed {   // flush with the dock, and clear of the frame's round corner
        let side: CGFloat = 60
        switch edge {
        case .bottom: return NSPoint(x: a.maxX - size.width - side, y: a.maxY)
        case .top:    return NSPoint(x: a.maxX - size.width - side, y: a.minY - size.height)
        case .left:   return NSPoint(x: a.maxX, y: a.minY + side)
        case .right:  return NSPoint(x: a.minX - size.width, y: a.minY + side)
        }
    }
    let gap: CGFloat = 12
    switch edge {
    case .bottom: return NSPoint(x: a.maxX - size.width - gap, y: a.maxY + gap)
    case .top:    return NSPoint(x: a.maxX - size.width - gap, y: a.minY - gap - size.height)
    case .left:   return NSPoint(x: a.maxX + gap, y: a.minY + gap)
    case .right:  return NSPoint(x: a.minX - gap - size.width, y: a.minY + gap)
    }
}
