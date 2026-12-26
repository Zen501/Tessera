import AppKit
import SwiftUI
import TesseraCore

struct BarView: View {
    @ObservedObject var model: ShellModel
    let display: UInt32
    let hasNotch: Bool
    let startIcon: AnyView

    private var look: Look { model.look }
    private var islands: Bool { look.style == "islands" }
    private var radius: CGFloat { min(look.rounding, 17) }

    var body: some View {
        ZStack {
            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    start
                    workspaces
                    layoutButton
                }
                .padding(.horizontal, 5).frame(maxHeight: .infinity)
                .panel(look, radius: radius, shown: islands)
                if hasNotch { title(maxWidth: 300) }
                Spacer(minLength: 12)
                status
            }
            if !hasNotch { title(maxWidth: 420) }
        }
        .foregroundStyle(look.text)
        .font(.system(size: 12, weight: .medium))
        .padding(.horizontal, islands ? 0 : look.framed ? 14 : 6)
        .panel(look, radius: look.style == "solid" ? 0 : radius, shown: !islands && !look.framed)
        .padding(.horizontal, look.style == "solid" || look.framed ? 0 : 10)
        .padding(.top, look.style == "solid" || look.framed ? 0 : 6)
    }

    private var start: some View {
        HoverButton(look: look, help: "Start", action: { model.perform(.startMenu) }) {
            startIcon.frame(width: 24, height: 24)
        }
        .popMenu { BarIcon.menu(model) }
    }

    private var workspaces: some View { WorkspacePill(model: model, display: display, cell: 22, vertical: false) }

    private var layoutButton: some View {
        HoverButton(look: look, help: "Layout: \(model.layoutName). Click to switch.", action: { model.perform(.setLayout(nil)) }) {
            Image(systemName: model.layoutName == "master" ? "rectangle.lefthalf.inset.filled" : "rectangle.split.2x2")
                .foregroundStyle(look.dim).padding(5)
        }
    }

    @ViewBuilder
    private func title(maxWidth: CGFloat) -> some View {
        if model.away || model.paused {
            HoverButton(look: look, radius: radius, help: "Resume", action: { model.paused ? model.togglePause() : model.useThisSpace() }) {
                Label(model.paused ? "Tiling is off. Turn on" : "Tiling is on another desktop. Use this one", systemImage: "pause.circle")
                    .padding(.horizontal, 12).frame(maxHeight: .infinity)
            }
            .panel(look, radius: radius, shown: islands)
        } else if !model.title.isEmpty {
            HoverButton(look: look, radius: radius, help: "Show all workspaces", action: { model.stopPeeking(); model.perform(.overview) }) {
                HStack(spacing: 7) {
                    Image(nsImage: model.icon(path: nil, pid: model.focusedPid)).resizable().frame(width: 16, height: 16)
                    Text(model.title).lineLimit(1).truncationMode(.middle)
                }
                .padding(.horizontal, 12).frame(maxHeight: .infinity)
            }
            .onHover { h in if let id = model.focusedWindow { model.peek(id, h) } }
            .panel(look, radius: radius, shown: islands)
            // After the background, so the island hugs short titles and long ones are cut at the limit.
            .frame(maxWidth: maxWidth, alignment: hasNotch ? .leading : .center)
        }
    }

    private var status: some View {
        HStack(spacing: 6) {
            if !model.problems.isEmpty {
                HoverButton(look: look, help: "Problems in tessera.conf", action: { model.perform(.settings) }) {
                    Label("\(model.problems.count)", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).padding(5)
                }
            }
            HoverButton(look: look, help: "Quick settings", action: { model.perform(.quickSettings) }) {
                HStack(spacing: 12) {
                    reading("cpu", "\(Int(model.system.cpu * 100))%")
                    reading("memorychip", "\(Int(model.system.memory * 100))%")
                    reading("arrow.down", Self.speed(model.system.download), width: 46)
                    if let v = model.volume { reading(model.muted || v == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill", "\(Int((v * 100).rounded()))%") }
                    if let b = model.system.battery {
                        reading(model.system.charging ? "battery.100.bolt" : b > 60 ? "battery.75" : b > 20 ? "battery.50" : "battery.25", "\(b)%")
                            .foregroundStyle(b <= 20 && !model.system.charging ? Color.orange : look.text)
                    }
                }
                .padding(.horizontal, 9).frame(maxHeight: .infinity)
            }
            HoverButton(look: look, help: "Dashboard", action: { model.perform(.dashboard) }) {
                HStack(spacing: 6) {
                    Image(systemName: "calendar").font(.system(size: 11, weight: .semibold)).foregroundStyle(look.accent).overlay(alignment: .topTrailing) { DueDot(notes: model.notes).offset(x: 5, y: -4) }
                    Text(Self.clock(model.now, full: model.config.bool("bar:clock_24h"))).monospacedDigit().fontWeight(.semibold)
                }
                .padding(.horizontal, 9).frame(maxHeight: .infinity)
            }
        }
        .padding(.horizontal, 3).frame(maxHeight: .infinity)
        .panel(look, radius: radius, shown: islands)
    }

    private func reading(_ symbol: String, _ value: String, width: CGFloat = 30) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).font(.system(size: 11)).foregroundStyle(look.accent)
            Text(value).monospacedDigit().lineLimit(1).frame(width: width, alignment: .leading)
        }
    }

    static func speed(_ bytes: Double) -> String {
        bytes >= 1_000_000 ? String(format: "%.1f MB", bytes / 1_000_000) : "\(Int(bytes / 1000)) KB"
    }

    private static func formatter(_ f: String) -> DateFormatter { let d = DateFormatter(); d.dateFormat = f; return d }
    private static let long = formatter("EEE d MMM  HH:mm"), short = formatter("EEE d MMM  h:mm a")
    private static let long24 = formatter("HH:mm"), long12 = formatter("h:mm")
    static func time(_ date: Date, full: Bool) -> String { (full ? long24 : long12).string(from: date) }
    static func clock(_ date: Date, full: Bool) -> String { (full ? long : short).string(from: date) }
}
