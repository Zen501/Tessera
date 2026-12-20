import AppKit
import Combine
import CoreGraphics
import NewDockKit
import SwiftUI
import TesseraCore

// MARK: - Quick settings

struct QuickSettingsView: View {
    static let size = CGSize(width: 340, height: 420)
    @ObservedObject var model: ShellModel
    private var look: Look { model.look }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                tile("Tiling", "rectangle.split.2x2", on: !model.paused) { model.togglePause() }
                option("Focus follows mouse", "cursorarrow.rays", "input:follow_mouse")
                option("Animations", "wand.and.stars", "animations:enabled")
                option("Widgets", "square.grid.2x2", "widgets:enabled")
                option("Glass", "drop", "decoration:glass")
                option("Taskbar", "dock.rectangle", "taskbar:enabled")
                option("Full-screen desktop", "macwindow.on.rectangle", "desktop:enabled")
                option("Hide menu bar", "menubar.rectangle", "desktop:hide_menu_bar")
            }
            if let volume = model.volume {
                HStack(spacing: 10) {
                    Button { Volume.muted.toggle(); model.muted.toggle() } label: {
                        Image(systemName: model.muted ? "speaker.slash.fill" : "speaker.wave.2.fill").frame(width: 20)
                    }
                    .buttonStyle(.plain).accessibilityLabel(model.muted ? "Unmute" : "Mute")
                    Slider(value: Binding(get: { volume }, set: { model.volume = $0; Volume.level = $0 }), in: 0...1)
                        .tint(look.accent).accessibilityLabel("Volume")
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(L("Theme")).font(.system(size: 11, weight: .semibold)).foregroundStyle(look.dim)
                HStack(spacing: 10) {
                    ForEach(Theme.all, id: \.name) { name, theme in
                        Button { model.setOption("decoration:theme", name) } label: {
                            Circle()
                                .fill(LinearGradient(colors: [Color(nsColor: theme.accentA), Color(nsColor: theme.accentB)], startPoint: .topLeading, endPoint: .bottomTrailing))
                                .frame(width: 26, height: 26)
                                .padding(3)
                                .overlay(Circle().strokeBorder(look.text, lineWidth: model.config.text("decoration:theme") == name ? 2 : 0))
                        }
                        .buttonStyle(.plain).help(name.capitalized).accessibilityLabel("\(name) theme")
                    }
                }
            }
            Spacer(minLength: 0)
            HStack {
                Text("↓ \(BarView.speed(model.system.download))/s   ↑ \(BarView.speed(model.system.upload))/s").monospacedDigit().foregroundStyle(look.dim)
                Spacer()
                Button("Settings") { model.perform(.settings) }.buttonStyle(.plain).foregroundStyle(look.accent)
            }
            .font(.system(size: 12))
        }
        .padding(16)
    }

    private func option(_ name: String, _ symbol: String, _ key: String) -> some View {
        let on = model.config.bool(key)
        return tile(name, symbol, on: on) { model.setOption(key, on ? "false" : "true") }
    }

    private func tile(_ name: String, _ symbol: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol).frame(width: 18)
                Text(L(name)).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
            }
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 10).frame(height: 38)
            .foregroundStyle(on ? look.onAccent : look.text)
            .background {
                let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
                if on { shape.fill(look.accent) } else { shape.fill(look.surface.opacity(0.8)) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name).accessibilityValue(on ? "On" : "Off")
    }
}

struct MonthView: View {
    let look: Look
    let today: Date

    var body: some View {
        let cal = Calendar.current
        let start = cal.dateInterval(of: .month, for: today)?.start ?? today
        let days = cal.range(of: .day, in: .month, for: today)?.count ?? 30
        let lead = (cal.component(.weekday, from: start) - cal.firstWeekday + 7) % 7
        let names = (0..<7).map { cal.veryShortWeekdaySymbols[($0 + cal.firstWeekday - 1) % 7] }
        let day = cal.component(.day, from: today)
        VStack(alignment: .leading, spacing: 8) {
            Text(today, format: .dateTime.month(.wide).year()).font(.system(size: 13, weight: .semibold))
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 4) {
                ForEach(0..<7, id: \.self) { Text(names[$0]).foregroundStyle(look.dim) }
                ForEach(0..<(lead + days), id: \.self) { i in
                    if i < lead { Color.clear.frame(height: 22) }
                    else {
                        Text("\(i - lead + 1)").monospacedDigit()
                            .foregroundStyle(i - lead + 1 == day ? look.onAccent : look.text)
                            .frame(width: 22, height: 22)
                            .background { if i - lead + 1 == day { Circle().fill(look.sweep) } }
                    }
                }
            }
            .font(.system(size: 11))
        }
    }
}

// MARK: - Workspace overview

struct OverviewView: View {
    @ObservedObject var model: ShellModel
    private var look: Look { model.look }

    @ViewBuilder
    var body: some View { if model.config.bool("desktop:infinite") { ZoomedOut(model: model) } else { spaces } }

    private var spaces: some View {
        let spaces = model.overview()
        return VStack(spacing: 18) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 250, maximum: 330), spacing: 18)], spacing: 18) {
                ForEach(spaces, id: \.id) { space in card(space.id, space.active, space.windows) }
            }
            Text(L("Click a window to go to it. Drag it onto another workspace to move it.")).font(.system(size: 12)).foregroundStyle(look.dim)
        }
        .padding(26)
        .foregroundStyle(look.text)
        .panel(look, radius: look.rounding + 10)
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.35).onTapGesture { model.closeOverlays() })
    }

    private func card(_ id: Int, _ active: Bool, _ windows: [MiniWindow]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("Workspace %@", "\(id)")).font(.system(size: 12, weight: .semibold)).foregroundStyle(active ? look.accent : look.dim)
            GeometryReader { g in
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 10, style: .continuous).fill(look.surface.opacity(0.6))
                        .onTapGesture { model.closeOverlays(); model.perform(.workspace(.id(id))) }
                    ForEach(windows) { w in
                        mini(w)
                            .frame(width: max(w.rect.width * g.size.width - 4, 24), height: max(w.rect.height * g.size.height - 4, 20))
                            .offset(x: w.rect.minX * g.size.width + 2, y: w.rect.minY * g.size.height + 2)
                    }
                }
            }
            .aspectRatio(1.6, contentMode: .fit)
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(look.sweep, lineWidth: active ? 2 : 0))
            .dropDestination(for: String.self) { items, _ in
                guard let window = items.first.flatMap({ WindowID($0) }) else { return false }
                model.moveWindow(window, id)
                model.objectWillChange.send()
                return true
            }
        }
    }

    private func mini(_ w: MiniWindow) -> some View {
        VStack(spacing: 4) {
            Image(nsImage: model.icon(path: nil, pid: w.pid)).resizable().scaledToFit().frame(maxWidth: 30, maxHeight: 30)
            Text(w.title).font(.system(size: 9)).lineLimit(1).foregroundStyle(look.dim)
        }
        .padding(4)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(look.base))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(look.text.opacity(0.12)))
        .contentShape(Rectangle())
        .onTapGesture { model.closeOverlays(); model.reveal(w.id) }
        .draggable(String(w.id))
        .popMenu {[MenuEntry("Close window", symbol: "xmark") { model.closeWindow(w.id); after(0.5) { model.objectWillChange.send() } }]}
        .help(w.title)
    }
}

struct Sparkline: Shape {
    var values: [Double]
    func path(in r: CGRect) -> Path {
        Path { p in
            guard values.count > 1 else { return }
            for (i, v) in values.enumerated() {
                let point = CGPoint(x: r.minX + r.width * CGFloat(i) / CGFloat(values.count - 1),
                                    y: r.maxY - r.height * CGFloat(min(max(v, 0), 1)))
                if i == 0 { p.move(to: point) } else { p.addLine(to: point) }
            }
        }
    }
}

// MARK: - Toasts

struct ToastsView: View {
    @ObservedObject var model: ShellModel
    private var look: Look { model.look }

    var body: some View {
        VStack(spacing: 8) {
            ForEach(model.toasts) { toast in
                Button { model.dismiss(toast) } label: {
                    HStack(spacing: 12) {
                        Image(systemName: toast.symbol).font(.system(size: 16, weight: .semibold)).foregroundStyle(look.accent).frame(width: 40, height: 40)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(look.text.opacity(0.08)))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L(toast.title)).font(.system(size: 13, weight: .semibold))
                            if !toast.message.isEmpty { Text(L(toast.message)).font(.system(size: 12)).foregroundStyle(look.dim).lineLimit(4) }
                        }
                        Spacer(minLength: 0)
                    }
                    .multilineTextAlignment(.leading)
                    .padding(12).frame(width: 320)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(look.text)
                .panel(look, radius: look.rounding)
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .animation(FrameMotion.open, value: model.toasts)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
    }
}
