import AppKit
import NewDockKit
import SwiftUI
import TesseraCore

/// The bar on the left or right side. With the Frame style it has no background: the frame is its background.
struct SideBarView: View {
    @ObservedObject var model: ShellModel
    let display: UInt32
    let startIcon: AnyView

    private var look: Look { model.look }
    private var width: CGFloat { model.config.number("bar:width") }
    private var cell: CGFloat { width - 16 }

    var body: some View {
        VStack(spacing: 8) {
            HoverButton(look: look, radius: 12, help: "Start", action: { model.perform(.startMenu) }) {
                startIcon.frame(width: cell, height: cell)
            }
            .popMenu { BarIcon.menu(model) }
            WorkspacePill(model: model, display: display, cell: cell - 4)
            HoverButton(look: look, radius: 10, help: "Layout: \(model.layoutName). Click to switch.", action: { model.perform(.setLayout(nil)) }) {
                Image(systemName: model.layoutName == "master" ? "rectangle.lefthalf.inset.filled" : "rectangle.split.2x2")
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(look.dim).frame(width: cell, height: cell * 0.8)
            }
            Spacer(minLength: 8)
            window
            Spacer(minLength: 8)
            clock
            status
            HoverButton(look: look, radius: 12, help: "Lock, log out, restart or shut down", action: { model.perform(.session) }) {
                Image(systemName: "power").font(.system(size: 14, weight: .bold)).foregroundStyle(look.accent).frame(width: cell, height: cell)
            }
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(look.text)
        .panel(look, radius: look.style == "solid" ? 0 : min(look.rounding, 18), shown: !look.framed)
        .padding(look.framed || look.style == "solid" ? 0 : 6)
        .animation(FrameMotion.move, value: model.title)
    }

    /// The focused app and its title, reading downwards. Point at it to see the window, click it to see them all.
    @ViewBuilder
    private var window: some View {
        if model.away || model.paused {
            HoverButton(look: look, radius: 12, help: model.paused ? "Tiling is off. Turn it on" : "Tiling is on another desktop. Use this one",
                        action: { if model.paused { model.togglePause() } else { model.useThisSpace() } }) {
                Image(systemName: "pause.circle.fill").font(.system(size: 18)).foregroundStyle(look.accent).frame(width: cell, height: cell)
            }
        } else {
            let title = model.title.isEmpty ? L("Desktop") : model.title
            Button { model.stopPeeking(); model.perform(.overview) } label: {
                VStack(spacing: 7) {
                    Image(systemName: model.title.isEmpty ? "desktopcomputer" : model.focusedSymbol).font(.system(size: 14, weight: .semibold)).frame(width: cell, height: 20)
                    // As long as there's room between the workspaces and the clock.
                    GeometryReader { g in
                        Text(title)
                            .font(.system(size: 12.5, weight: .medium, design: .monospaced)).lineLimit(1).truncationMode(.tail)
                            .frame(width: g.size.height, height: cell, alignment: .leading)
                            .rotationEffect(.degrees(90))
                            .frame(width: cell, height: g.size.height)
                    }
                    .frame(width: cell).frame(minHeight: 30, maxHeight: 230)
                }
                .foregroundStyle(look.accent)
                .id(title)
                .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 18)), removal: .opacity.combined(with: .offset(y: -18))))
                .contentShape(Rectangle())
            }
            .buttonStyle(SoftPress()).accessibilityLabel(title)
            .onHover { h in if let id = model.focusedWindow { model.peek(id, h) } }
        }
    }

    private var clock: some View {
        Button { model.perform(.dashboard) } label: {
            VStack(spacing: 1) {
                Image(systemName: "calendar").font(.system(size: 12, weight: .semibold)).overlay(alignment: .topTrailing) { DueDot(notes: model.notes).offset(x: 5, y: -4) }.padding(.bottom, 3)
                ForEach(Array(BarView.time(model.now, full: model.config.bool("bar:clock_24h")).split(separator: ":").enumerated()), id: \.offset) { _, part in
                    Text(part.count < 2 ? "0" + part : String(part))
                        .font(.system(size: 15, weight: .bold, design: .rounded)).monospacedDigit().contentTransition(.numericText())
                }
            }
            .foregroundStyle(look.accent)
            .frame(width: cell).padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help("Dashboard")
        .animation(FrameMotion.move, value: model.now)
    }

    private var status: some View {
        Button { model.perform(.quickSettings) } label: {
            VStack(spacing: 10) {
                if !model.problems.isEmpty { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
                if let v = model.volume { Image(systemName: model.muted || v == 0 ? "speaker.slash.fill" : v < 0.5 ? "speaker.wave.1.fill" : "speaker.wave.2.fill") }
                if let b = model.system.battery {
                    Image(systemName: model.system.charging ? "battery.100.bolt" : b > 60 ? "battery.75" : b > 20 ? "battery.50" : "battery.25")
                        .foregroundStyle(b <= 20 && !model.system.charging ? Color.orange : look.text)
                }
                Image(systemName: "slider.horizontal.3")
            }
            .font(.system(size: 12, weight: .semibold))
            .frame(width: cell).padding(.vertical, 11)
            .background(Capsule().fill(look.surface))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help("Quick settings")
    }
}

/// Where the moving marker starts and ends. The two sides travel at different speeds, so it stretches
/// towards the new workspace like a drop and then catches up.
@MainActor
final class MarkerModel: ObservableObject {
    @Published private(set) var start: CGFloat = 0
    @Published private(set) var end: CGFloat = 0
    private var goal: (CGFloat, CGFloat)?

    func go(to a: CGFloat, _ b: CGFloat, animated: Bool) {
        guard let old = goal, animated else { goal = (a, b); start = a; end = b; return }
        guard old != (a, b) else { return }
        goal = (a, b)
        let forward = a >= old.0
        withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) { if forward { end = b } else { start = a } }
        after(0.07) { [weak self] in
            guard let self, let g = self.goal, g == (a, b) else { return }
            withAnimation(.spring(response: 0.46, dampingFraction: 0.68)) { if forward { self.start = a } else { self.end = b } }
        }
    }
}

struct MarkerShape: Shape {
    var start: CGFloat
    var end: CGFloat
    /// Across the bar, and how long it is at rest.
    let size: CGFloat, rest: CGFloat
    let vertical: Bool

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(start, end) }
        set { start = newValue.first; end = newValue.second }
    }

    func path(in r: CGRect) -> Path {
        // The same amount of water: longer means thinner.
        let long = max(abs(end - start), size * 0.6), thin = size * (1 - 0.3 * min(max((long - rest) / 110, 0), 1)), from = min(start, end)
        let box = vertical ? CGRect(x: r.midX - thin / 2, y: r.minY + from, width: thin, height: long) : CGRect(x: r.minX + from, y: r.midY - thin / 2, width: long, height: thin)
        return Path(roundedRect: box, cornerRadius: min(thin, long) / 2)
    }
}

/// The workspaces. Each one shows the apps in it, an empty one is a dot, and a drop of colour marks where you are.
struct WorkspacePill: View {
    @ObservedObject var model: ShellModel
    let display: UInt32
    /// Across the bar.
    let cell: CGFloat
    var vertical = true
    @StateObject private var marker = MarkerModel()

    private var look: Look { model.look }
    private var style: String { model.config.text("bar:icons") }
    private static let gap: CGFloat = 3
    private var pitch: CGFloat { cell * 0.74 }

    private func length(_ w: WorkspaceItem) -> CGFloat {
        if style == "numbers" { return cell }
        return w.apps.isEmpty ? (w.active ? cell : cell * 0.62) : max(CGFloat(w.apps.count) * pitch + cell - pitch, cell)
    }

    var body: some View {
        let items = model.workspaces[display] ?? []
        let starts = items.reduce(into: [CGFloat(0)]) { $0.append($0.last! + length($1) + Self.gap) }
        let i = items.firstIndex { $0.active } ?? 0, from = starts[i], to = from + (items.isEmpty ? cell : length(items[i]))
        ZStack(alignment: vertical ? .top : .leading) {
            MarkerShape(start: marker.start, end: marker.end, size: cell, rest: to - from, vertical: vertical).fill(look.sweep)
            if vertical { VStack(spacing: Self.gap) { spaces(items) } } else { HStack(spacing: Self.gap) { spaces(items) } }
        }
        .frame(width: vertical ? cell : nil, height: vertical ? nil : cell)
        .padding(3)
        .background(Capsule().fill(look.surface))
        .animation(model.animates ? FrameMotion.move : nil, value: items)
        .onAppear { marker.go(to: from, to, animated: false) }
        .onChange(of: "\(from) \(to)") { _, _ in marker.go(to: from, to, animated: model.animates) }
    }

    private func spaces(_ items: [WorkspaceItem]) -> some View {
        ForEach(items) { ws in
            space(ws)
                .frame(width: vertical ? cell : length(ws), height: vertical ? length(ws) : cell)
                .contentShape(Rectangle())
                .onTapGesture { model.perform(.workspace(.id(ws.id))) }
                .help(L("Workspace %@", "\(ws.id)"))
                .accessibilityElement(children: .contain).accessibilityLabel(L("Workspace %@", "\(ws.id)")).accessibilityAddTraits(.isButton)
        }
    }

    @ViewBuilder
    private func space(_ ws: WorkspaceItem) -> some View {
        if style == "numbers" {
            Text("\(ws.id)").font(.system(size: 12, weight: .bold, design: .rounded)).foregroundStyle(ws.active ? look.onAccent : ws.occupied ? look.text : look.dim.opacity(0.7))
        } else if ws.apps.isEmpty {
            Circle().fill(ws.active ? look.onAccent : look.dim.opacity(0.5)).frame(width: ws.active ? 8 : 6, height: ws.active ? 8 : 6)
        } else if vertical {
            VStack(spacing: 0) { ForEach(ws.apps) { app($0, ws.active) } }
        } else {
            HStack(spacing: 0) { ForEach(ws.apps) { app($0, ws.active) } }
        }
    }

    private func app(_ a: BarApp, _ active: Bool) -> some View {
        BarAppIcon(model: model, app: a, color: active ? look.onAccent : look.text, size: cell * 0.5, colored: style == "color")
            .frame(width: vertical ? cell : pitch, height: vertical ? pitch : cell)
            .contentShape(Rectangle())
            .onTapGesture { model.stopPeeking(); model.reveal(a.id) }
            .onHover { model.peek(a.id, $0) }
            .transition(.scale(scale: 0.2).combined(with: .opacity))
    }
}

private struct BarAppIcon: View {
    @ObservedObject var model: ShellModel
    let app: BarApp
    let color: Color
    let size: CGFloat
    let colored: Bool
    @StateObject private var hover = Local(false)

    var body: some View {
        ZStack {
            if colored { Image(nsImage: model.icon(path: nil, pid: app.pid)).resizable().frame(width: size * 1.2, height: size * 1.2) }
            else { Image(systemName: app.symbol).font(.system(size: size * 0.82, weight: .semibold)).foregroundStyle(color) }
        }
        .scaleEffect(hover.value ? 1.22 : 1)
        .onHover { h in withAnimation(model.animates ? FrameMotion.open : nil) { hover.value = h } }
        .accessibilityLabel(app.name)
    }
}
