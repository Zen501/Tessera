import AppKit
import SwiftUI

/// The "^" flyout: big CPU and memory rings with %, graphs, network, disk and battery.
final class SystemMonitorPanel: FlyoutPanel {
    private let telemetry: Telemetry

    init(model: DockModel, settings: TaskbarSettings, status: SystemStatus, telemetry: Telemetry) {
        self.telemetry = telemetry
        super.init(settings: settings)
        setContent(SystemMonitorView(telemetry: telemetry, status: status, settings: settings, model: model,
                                     close: { [weak self] in self?.hide() }))
    }

    override func willOpen() { telemetry.panelOpen = true }
    override func didClose() { telemetry.panelOpen = false }

    override func placement(anchor: NSRect, size: NSSize) -> NSPoint {
        trayPlacement(settings, anchor: anchor, size: size)
    }
}

struct SystemMonitorView: View {
    @ObservedObject var telemetry: Telemetry
    @ObservedObject var status: SystemStatus
    @ObservedObject var settings: TaskbarSettings
    @ObservedObject var model: DockModel
    let close: () -> Void

    private var radius: CGFloat { settings.useLiquidGlass ? 24 : 12 }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("System").font(.system(size: 14, weight: .bold))
                Spacer()
                Text(Host.current().localizedName ?? "Mac")
                    .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }

            // Big rings
            HStack(spacing: 14) {
                RingCard(title: "CPU",
                         value: telemetry.cpu / 100,
                         color: settings.cpuColor,
                         detail: "\(telemetry.coreCount) cores",
                         history: telemetry.cpuHistory)
                RingCard(title: "Memory",
                         value: telemetry.ramFraction,
                         color: settings.ramColor,
                         detail: "\(Telemetry.gigabytes(telemetry.ramUsed)) of \(Telemetry.gigabytes(telemetry.ramTotal))",
                         history: telemetry.ramHistory)
            }

            // Smaller rows
            VStack(spacing: 10) {
                InfoRow(symbol: "arrow.up.arrow.down", title: "Network",
                        value: "↑ \(Telemetry.rate(telemetry.upload))/s   ↓ \(Telemetry.rate(telemetry.download))/s")
                if telemetry.diskTotal > 0 {
                    let used = 1 - Double(telemetry.diskFree) / Double(telemetry.diskTotal)
                    InfoRow(symbol: "internaldrive", title: "Disk",
                            value: "\(Telemetry.gigabytes(UInt64(max(0, telemetry.diskFree)))) free",
                            fraction: used, color: settings.vividAccent)
                }
                if let b = status.battery {
                    InfoRow(symbol: SystemStatus.batterySymbol(b), title: "Battery",
                            value: "\(b.level)%" + (b.charging ? " · Charging" : (b.onAC ? " · Plugged in" : "")),
                            fraction: Double(b.level) / 100,
                            color: b.level < 20 && !b.charging ? .red : .green)
                }
            }

            Divider().opacity(0.4)
            HStack {
                Button {
                    close()
                    model.launch(URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"))
                } label: {
                    Label("Activity Monitor", systemImage: "waveform.path.ecg")
                }
                .buttonStyle(.borderless)
                Spacer()
                Image(systemName: "paintpalette")
                    .help("Change ring colors in Taskbar settings")
                    .onTapGesture { close(); model.onOpenSettings?() }
            }
            .font(.system(size: 12))
        }
        .padding(18)
        .frame(width: 380)
        .fixedSize(horizontal: false, vertical: true)
        .background(BarBackground(cornerRadius: radius, settings: settings))
        .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
            .strokeBorder(Color.primary.opacity(settings.useLiquidGlass ? 0 : 0.12)))
        .environment(\.colorScheme, settings.isDark ? .dark : .light)
    }
}

/// A card with a big circular progress ring, the % in the middle, and a mini graph.
struct RingCard: View {
    let title: String
    let value: Double        // 0…1
    let color: Color
    let detail: String
    let history: [Double]

    private var clamped: Double { min(max(value, 0), 1) }

    var body: some View {
        VStack(spacing: 10) {
            ZStack {
                Circle()
                    .stroke(color.opacity(0.16), lineWidth: 12)
                Circle()
                    .trim(from: 0, to: max(0.005, clamped))
                    .stroke(
                        AngularGradient(colors: [color.opacity(0.55), color, color],
                                        center: .center, startAngle: .degrees(0), endAngle: .degrees(360 * clamped)),
                        style: StrokeStyle(lineWidth: 12, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .shadow(color: color.opacity(0.5), radius: 6)
                VStack(spacing: 0) {
                    Text("\(Int((clamped * 100).rounded()))%")
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                        .monospacedDigit()
                    Text(title)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 118, height: 118)
            .animation(.spring(response: 0.6, dampingFraction: 0.85), value: clamped)

            Sparkline(values: history, color: color)
                .frame(height: 26)

            Text(detail)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(12)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.primary.opacity(0.06)))
    }
}

/// Tiny line graph with a soft fill.
struct Sparkline: View {
    let values: [Double]
    let color: Color

    var body: some View {
        GeometryReader { geo in
            let pts = points(in: geo.size)
            ZStack {
                if pts.count > 1 {
                    Path { p in
                        p.move(to: CGPoint(x: pts[0].x, y: geo.size.height))
                        pts.forEach { p.addLine(to: $0) }
                        p.addLine(to: CGPoint(x: pts[pts.count - 1].x, y: geo.size.height))
                        p.closeSubpath()
                    }
                    .fill(LinearGradient(colors: [color.opacity(0.35), color.opacity(0)], startPoint: .top, endPoint: .bottom))
                    Path { p in
                        p.move(to: pts[0])
                        pts.dropFirst().forEach { p.addLine(to: $0) }
                    }
                    .stroke(color, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                }
            }
        }
    }

    private func points(in size: CGSize) -> [CGPoint] {
        guard values.count > 1 else { return [] }
        let step = size.width / CGFloat(max(59, values.count - 1))
        let startX = size.width - step * CGFloat(values.count - 1)
        return values.enumerated().map { i, v in
            CGPoint(x: startX + CGFloat(i) * step, y: size.height * (1 - CGFloat(min(max(v, 0), 1))) )
        }
    }
}

struct InfoRow: View {
    let symbol: String
    let title: String
    let value: String
    var fraction: Double? = nil
    var color: Color = .accentColor

    var body: some View {
        VStack(spacing: 5) {
            HStack(spacing: 8) {
                Image(systemName: symbol).frame(width: 18)
                Text(title).font(.system(size: 12, weight: .medium))
                Spacer()
                Text(value).font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
            }
            if let fraction {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.primary.opacity(0.1))
                        Capsule().fill(color)
                            .frame(width: geo.size.width * CGFloat(min(max(fraction, 0), 1)))
                    }
                }
                .frame(height: 5)
                .animation(.easeOut(duration: 0.4), value: fraction)
            }
        }
        .font(.system(size: 12))
    }
}
