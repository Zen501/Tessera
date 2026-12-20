import AppKit
import Combine
import CoreGraphics
import NewDockKit
import QuartzCore
import SwiftUI
import TesseraCore

@MainActor
final class ShieldState: ObservableObject {
    /// The window under the pointer, from the top left of the display.
    @Published var rect: CGRect?
    @Published var title = ""
    @Published var pid: pid_t = 0
}

/// On the infinite desktop the windows are things you pick up, look over and choose from. This clear sheet lies on
/// top of them: a click goes into an app, a drag moves it, and everywhere else the desktop itself moves.
@MainActor
final class Shield {
    private struct Sheet { var panel: OverlayPanel; var view: ShieldView; var state: ShieldState }
    private var sheets: [UInt32: Sheet] = [:]
    var actions = ShieldView.Actions()

    func place(_ screens: [NSScreen], model: ShellModel) {
        let ids = Set(screens.map(\.displayID))
        for (id, s) in sheets where !ids.contains(id) { s.state.rect = nil; s.panel.orderOut(nil); sheets[id] = nil }
        for screen in screens {
            let s = sheets[screen.displayID] ?? make(model)
            sheets[screen.displayID] = s
            s.view.actions = actions
            if s.panel.frame != screen.frame { s.panel.setFrame(screen.frame, display: true) }
            if !s.panel.isVisible { s.panel.orderFrontRegardless() }
        }
    }

    private func make(_ model: ShellModel) -> Sheet {
        let panel = OverlayPanel(level: NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue - 2)), state = ShieldState(), view = ShieldView(state: state)
        let label = PanelHostingView(rootView: ShieldLabel(model: model, state: state))
        label.sizingOptions = []
        label.autoresizingMask = [.width, .height]
        view.addSubview(label)
        panel.contentView = view
        label.frame = view.bounds
        return Sheet(panel: panel, view: view, state: state)
    }
}

@MainActor
final class ShieldView: NSView {
    struct Actions {
        /// Points and frames are Core Graphics': from the top left of the main display.
        var window: (CGPoint) -> (id: WindowID, frame: CGRect, title: String, pid: pid_t)? = { _ in nil }
        var enter: (WindowID) -> Void = { _ in }
        var pointer: (PointerEvent) -> Void = { _ in }
        var scrolled: (CGFloat, CGFloat) -> Void = { _, _ in }
        var clicked: () -> Void = {}
        var menu: (WindowID?) -> Void = { _ in }
    }
    var actions = Actions()
    private let state: ShieldState
    private var pressed: (at: CGPoint, id: WindowID?)?
    private var isMoving = false

    init(state: ShieldState) {
        self.state = state
        super.init(frame: .zero)
        wantsLayer = true
        // Fully transparent pixels let the pointer through to whatever is below.
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.01).cgColor
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override func hitTest(_ point: NSPoint) -> NSView? { frame.contains(point) ? self : nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var pointer: CGPoint {
        let p = NSEvent.mouseLocation
        return CGPoint(x: p.x, y: (NSScreen.screens.first?.frame.height ?? 0) - p.y)
    }

    private func look() {
        guard !isMoving, let window else { return }
        let w = actions.window(pointer)
        if let w {
            let f = flipped(w.frame)
            let r = CGRect(x: f.minX - window.frame.minX, y: window.frame.maxY - f.maxY, width: f.width, height: f.height)
            if state.title != w.title { state.title = w.title }
            if state.pid != w.pid { state.pid = w.pid }
            if state.rect != r { state.rect = r }
        } else if state.rect != nil { state.rect = nil }
    }

    override func mouseMoved(with event: NSEvent) { look() }
    override func mouseExited(with event: NSEvent) { state.rect = nil }
    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) { rightMouseDown(with: event); return }
        pressed = (pointer, actions.window(pointer)?.id)
    }
    override func mouseDragged(with event: NSEvent) {
        guard let from = pressed else { return }
        let p = pointer
        if !isMoving {
            guard hypot(p.x - from.at.x, p.y - from.at.y) > 4 else { return }
            isMoving = true
            state.rect = nil
            actions.pointer(.began(.move, from.at))
        }
        actions.pointer(.moved(p))
    }
    override func mouseUp(with event: NSEvent) {
        defer { pressed = nil }
        if isMoving { isMoving = false; actions.pointer(.ended(pointer)); look(); return }
        guard let from = pressed else { return }
        if let id = from.id { state.rect = nil; actions.enter(id) } else { actions.clicked() }
    }
    override func rightMouseDown(with event: NSEvent) { actions.menu(actions.window(pointer)?.id) }
    override func scrollWheel(with event: NSEvent) {
        let k: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 36
        state.rect = nil
        actions.scrolled(-event.scrollingDeltaX * k, -event.scrollingDeltaY * k)
    }
}

/// An outline that flows from window to window, with the name below it.
private struct ShieldLabel: View {
    @ObservedObject var model: ShellModel
    @ObservedObject var state: ShieldState
    @StateObject private var last = Local(CGRect.zero)
    private var look: Look { model.look }

    var body: some View {
        let r = state.rect ?? last.value, on = state.rect != nil
        ZStack(alignment: .topLeading) {
            Color.clear
            RoundedRectangle(cornerRadius: look.rounding + 4, style: .continuous).fill(look.accent.opacity(0.1))
                .overlay(RoundedRectangle(cornerRadius: look.rounding + 4, style: .continuous).strokeBorder(look.sweep, lineWidth: 3))
                .frame(width: r.width + 8, height: r.height + 8).offset(x: r.minX - 4, y: r.minY - 4)
            HStack(spacing: 8) {
                Image(nsImage: model.icon(path: nil, pid: state.pid)).resizable().frame(width: 20, height: 20)
                Text(state.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                Text(L("Click to open")).font(.system(size: 11)).foregroundStyle(look.dim)
            }
            .padding(.horizontal, 14).frame(height: 34).frame(maxWidth: 420).fixedSize(horizontal: true, vertical: false)
            .panel(look, radius: 17)
            .frame(width: 440).offset(x: r.midX - 220, y: r.maxY - 48)
        }
        .foregroundStyle(look.text)
        .opacity(on ? 1 : 0)
        .animation(model.animates ? FrameMotion.move : nil, value: state.rect)
        .environment(\.layoutDirection, .leftToRight)
        .allowsHitTesting(false)
        .onChange(of: state.rect) { _, new in if let new { last.value = new } }
    }
}
