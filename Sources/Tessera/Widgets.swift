import AppKit
import NewDockKit
import SwiftUI
import TesseraCore

/// Desktop widgets, each in its own window, so they can be dragged anywhere.
@MainActor
final class WidgetBoard {
    private var panels: [String: OverlayPanel] = [:]
    private var grab: (offset: CGPoint, name: String)?
    private let model: ShellModel
    private var area = CGRect.zero
    /// How far the infinite desktop has moved them, in AppKit's directions.
    private var shift = CGPoint.zero
    private var endless = false

    static let sizes: [(name: String, size: CGSize)] = [
        ("clock", CGSize(width: 270, height: 118)), ("system", CGSize(width: 250, height: 196)),
        ("calendar", CGSize(width: 250, height: 236)), ("note", CGSize(width: 250, height: 190)),
    ]

    init(model: ShellModel) { self.model = model }

    /// Where widgets are now, so icons keep clear of them.
    var frames: [CGRect] { panels.values.filter(\.isVisible).map { $0.frame.offsetBy(dx: -shift.x, dy: -shift.y) } }

    func look(at camera: CGPoint) {
        let new = endless ? CGPoint(x: -camera.x, y: camera.y) : .zero, d = CGPoint(x: new.x - shift.x, y: new.y - shift.y)
        guard d != .zero else { return }
        shift = new
        for (name, p) in panels where grab?.name != name { p.setFrameOrigin(CGPoint(x: p.frame.minX + d.x, y: p.frame.minY + d.y)) }
    }

    /// Positions are saved as fractions, so they still make sense on another display.
    private func saved(_ name: String) -> CGPoint? {
        (UserDefaults.standard.array(forKey: "widget." + name) as? [Double]).flatMap { $0.count == 2 ? CGPoint(x: $0[0], y: $0[1]) : nil }
    }

    func reset() {
        for (name, _) in Self.sizes { UserDefaults.standard.removeObject(forKey: "widget." + name) }
        layout(model.config, in: area, level: NSWindow.Level(rawValue: Backdrop.level + 1))
    }

    /// `area` is in AppKit coordinates.
    func layout(_ c: Config, in area: CGRect, level: NSWindow.Level) {
        self.area = area
        endless = c.bool("desktop:infinite")
        if !endless { shift = .zero }
        let corner = c.text("widgets:position")
        var y: CGFloat = 24
        for (name, size) in Self.sizes {
            guard c.bool("widgets:enabled"), c.bool("widgets:" + name) else { panels[name]?.orderOut(nil); continue }
            let p = panels[name] ?? make(name)
            panels[name] = p
            p.level = level
            var origin: CGPoint
            if let s = saved(name) {
                origin = CGPoint(x: area.minX + s.x * area.width, y: area.minY + s.y * area.height)
            } else {
                origin = CGPoint(x: corner.hasSuffix("left") ? area.minX + 32 : area.maxX - size.width - 32,
                                 y: corner.hasPrefix("top") ? area.maxY - y - size.height : area.minY + y)
                y += size.height + 12
            }
            if !endless {
                origin.x = min(max(origin.x, area.minX), area.maxX - size.width)
                origin.y = min(max(origin.y, area.minY), area.maxY - size.height)
            }
            origin = CGPoint(x: origin.x + shift.x, y: origin.y + shift.y)
            if grab?.name != name { p.setFrame(CGRect(origin: origin, size: size), display: true) }
            if !p.isVisible { p.orderFrontRegardless() }
        }
    }

    private func make(_ name: String) -> OverlayPanel {
        let p = OverlayPanel(level: .normal)
        p.acceptsKeys = name == "note"
        let view = WidgetView(model: model, name: name, drag: { [weak self] done in self?.drag(name, done) })
        let h = PanelHostingView(rootView: view)
        h.sizingOptions = []
        p.contentView = h
        return p
    }

    /// Follows the pointer itself. The gesture's own distances jump around, because the window under it moves.
    private func drag(_ name: String, _ done: Bool) {
        guard let p = panels[name] else { return }
        let mouse = NSEvent.mouseLocation
        if grab?.name != name { grab = (CGPoint(x: mouse.x - p.frame.minX, y: mouse.y - p.frame.minY), name) }
        guard let g = grab else { return }
        p.setFrame(CGRect(x: mouse.x - g.offset.x, y: mouse.y - g.offset.y, width: p.frame.width, height: p.frame.height), display: true)
        guard done else { return }
        grab = nil
        guard area.width > 0, area.height > 0 else { return }
        UserDefaults.standard.set([Double((p.frame.minX - shift.x - area.minX) / area.width), Double((p.frame.minY - shift.y - area.minY) / area.height)], forKey: "widget." + name)
    }
}

struct WidgetView: View {
    @ObservedObject var model: ShellModel
    let name: String
    let drag: (Bool) -> Void
    @StateObject private var shown = Local(false)
    private var look: Look { model.look }

    var body: some View {
        content
            .foregroundStyle(look.text)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .scaleEffect(shown.value ? 1 : 0.9)
            .opacity(shown.value ? 1 : 0)
            .onAppear { withAnimation(FrameMotion.open.delay(0.5)) { shown.value = true } }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 3).onChanged { _ in drag(false) }.onEnded { _ in drag(true) })
            .popMenu {[
                MenuEntry("Hide this widget", symbol: "eye.slash") { model.setOption("widgets:" + name, "false") },
                MenuEntry("Put widgets back in the corner", symbol: "arrow.uturn.backward") { model.resetWidgets() },
                .separator,
                MenuEntry("Desktop settings…", symbol: "gearshape") { model.settingsTab = "desktop"; model.perform(.settings) },
            ]}
    }

    @ViewBuilder
    private var content: some View {
        switch name {
        case "clock": clock
        case "system": system
        case "calendar": MonthView(look: look, today: model.now).padding(14).frame(maxHeight: .infinity, alignment: .top).panel(look, radius: look.rounding + 2)
        default: note
        }
    }

    private var clock: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(BarView.time(model.now, full: model.config.bool("bar:clock_24h")))
                .font(.system(size: 72, weight: .semibold, design: .rounded)).monospacedDigit()
                .foregroundStyle(look.sweep)
            Text(model.now, format: .dateTime.weekday(.wide).day().month(.wide)).font(.system(size: 15, weight: .medium))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var system: some View {
        VStack(alignment: .leading, spacing: 10) {
            meter("CPU", model.system.cpu)
            Sparkline(values: model.cpuHistory).stroke(look.sweep, style: StrokeStyle(lineWidth: 2, lineJoin: .round)).frame(maxHeight: .infinity)
            meter("Memory", model.system.memory)
            if let b = model.system.battery { meter(model.system.charging ? "Battery, charging" : "Battery", Double(b) / 100) }
        }
        .padding(14)
        .panel(look, radius: look.rounding + 2)
    }

    private var note: some View {
        TextEditor(text: Binding(get: { model.note }, set: { model.note = $0 }))
            .font(.system(size: 13))
            .scrollContentBackground(.hidden)
            .padding(.horizontal, 10).padding(.top, 22).padding(.bottom, 10)
            .overlay(alignment: .top) {
                // Something to hold on to, since dragging inside the text selects it.
                Capsule().fill(look.text.opacity(0.25)).frame(width: 36, height: 4).padding(.top, 9)
            }
            .panel(look, radius: look.rounding + 2)
            .accessibilityLabel("Note")
    }

    private func meter(_ name: String, _ value: Double) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(L(name))
                Spacer()
                Text("\(Int((value * 100).rounded()))%").monospacedDigit().foregroundStyle(look.dim)
            }
            .font(.system(size: 12, weight: .medium))
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(look.surface)
                    Capsule().fill(look.sweep).frame(width: max(g.size.width * CGFloat(min(max(value, 0), 1)), 5))
                }
            }
            .frame(height: 5)
        }
        .accessibilityElement(children: .combine)
    }
}
