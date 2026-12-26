import CoreGraphics
import NewDockKit
import SwiftUI
import TesseraCore

/// A drawing of the chip: a tile for every core, in colors of its own for every generation. Tessera's own design.
struct ChipPicture: View {
    let processor: Processor
    var size: CGFloat = 236
    let animates: Bool
    @StateObject private var light = Local(CGFloat(-1))

    var body: some View {
        let style = ChipStyle(processor.name), u = size / 236
        let first = Color(hue: style.first, saturation: 0.62, brightness: 1), second = Color(hue: style.second, saturation: 0.78, brightness: 0.72), deep = Color(hue: style.second, saturation: 0.7, brightness: 0.2)
        ZStack {
            pins(u, Color(hue: style.first, saturation: 0.25, brightness: 0.78))
            RoundedRectangle(cornerRadius: 30 * u, style: .continuous).fill(LinearGradient(colors: [deep, Color(hue: style.second, saturation: 0.6, brightness: 0.1)], startPoint: .top, endPoint: .bottom))
                .frame(width: 208 * u, height: 208 * u)
                .overlay(RoundedRectangle(cornerRadius: 30 * u, style: .continuous).strokeBorder(first.opacity(0.35), lineWidth: 1.5 * u))
                .shadow(color: first.opacity(style.glow), radius: (14 + 7 * CGFloat(style.size.rawValue)) * u, x: 0, y: 4 * u)
            VStack(spacing: 10 * u) {
                HStack(spacing: 6 * u) {
                    // An Ultra is two chips that work as one.
                    let halves = style.size == .ultra ? 2 : 1
                    ForEach(0..<halves, id: \.self) { _ in die(halves, u, first, second) }
                }
                Text(verbatim: processor.short.isEmpty ? "CPU" : processor.short).font(.system(size: 30 * u, weight: .heavy, design: .rounded)).foregroundStyle(.white)
                    .lineLimit(1).minimumScaleFactor(0.35).frame(width: 172 * u, height: 36 * u)
            }
        }
        .frame(width: size, height: size)
        .environment(\.layoutDirection, .leftToRight)
        .onAppear(perform: shine)
        .onHover { if $0 { shine() } }
        .accessibilityElement(children: .ignore).accessibilityLabel(processor.name)
    }

    private func shine() {
        guard animates else { return }
        light.value = -1
        after(0.05) { withAnimation(.easeInOut(duration: 1.3)) { light.value = 1 } }
    }

    private func die(_ halves: Int, _ u: CGFloat, _ first: Color, _ second: Color) -> some View {
        let room = CGSize(width: (halves == 2 ? 84 : 174) * u, height: 116 * u), counts = processor.kinds.map { max($0.cores / halves, 1) }
        return Canvas { g, s in
            let all = Self.tiles(counts, s, u)
            for t in all { g.fill(Path(roundedRect: t.rect, cornerRadius: 4 * u, style: .continuous), with: .color(.white.opacity(t.isFast ? 0.88 : 0.45))) }
        }
        .frame(width: room.width, height: room.height)
        .background(LinearGradient(colors: [first, second], startPoint: .topLeading, endPoint: .bottomTrailing))
        // The light that passes over it.
        .overlay {
            LinearGradient(colors: [.white.opacity(0), .white.opacity(0.4), .white.opacity(0)], startPoint: .leading, endPoint: .trailing)
                .frame(width: 60 * u, height: 260 * u).rotationEffect(.degrees(24)).offset(x: light.value * 170 * u).allowsHitTesting(false)
        }
        .clipShape(RoundedRectangle(cornerRadius: 14 * u, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14 * u, style: .continuous).strokeBorder(Color.white.opacity(0.25), lineWidth: 1).allowsHitTesting(false))
    }

    /// The fast cores in big tiles at the top, the others in low ones below. They always fill the whole die.
    private nonisolated static func tiles(_ counts: [Int], _ s: CGSize, _ u: CGFloat) -> [(rect: CGRect, isFast: Bool)] {
        var rows: [(count: Int, isFast: Bool)] = []
        let most = counts.reduce(0, +) > 32 ? 12 : s.width < 100 * u ? 4 : 6
        for (i, n) in counts.enumerated() {
            let lines = max((n + most - 1) / most, 1)
            // 11 cores are 6 and 5, not 6, 4 and 1.
            for l in 0..<lines { rows.append((n / lines + (l < n % lines ? 1 : 0), i == 0)) }
        }
        guard !rows.isEmpty else { return [] }
        let gap = 5 * u, edge = 12 * u, parts = rows.reduce(CGFloat(0)) { $0 + ($1.isFast ? 2 : 1.1) }
        let one = (s.height - edge * 2 - gap * CGFloat(rows.count - 1)) / parts
        var out: [(rect: CGRect, isFast: Bool)] = [], y = edge
        for r in rows {
            let height = max(one * (r.isFast ? 2 : 1.1), 1), width = max((s.width - edge * 2 - gap * CGFloat(r.count - 1)) / CGFloat(max(r.count, 1)), 1)
            for i in 0..<r.count { out.append((CGRect(x: edge + CGFloat(i) * (width + gap), y: y, width: width, height: height), r.isFast)) }
            y += height + gap
        }
        return out
    }

    private func pins(_ u: CGFloat, _ color: Color) -> some View {
        Canvas { g, s in
            for i in 0..<9 {
                let p = (38 + CGFloat(i) * 20 - 5) * u, long = 14 * u, wide = 8 * u
                for r in [CGRect(x: p, y: 2 * u, width: wide, height: long), CGRect(x: p, y: s.height - 2 * u - long, width: wide, height: long), CGRect(x: 2 * u, y: p, width: long, height: wide), CGRect(x: s.width - 2 * u - long, y: p, width: long, height: wide)] {
                    g.fill(Path(roundedRect: r, cornerRadius: 2.5 * u, style: .continuous), with: .color(color))
                }
            }
        }
        .frame(width: size, height: size)
    }
}

/// Short names for the buttons, and the way back.
@MainActor
enum FlexWords {
    static func short(_ name: String) -> String {
        for p in ["NVIDIA GeForce ", "AMD ", "Apple ", "Samsung SSD ", "Intel "] where name.hasPrefix(p) { return String(name.dropFirst(p.count)) }
        return name
    }
    static func size(_ gigabytes: Int) -> String { gigabytes >= 1000 && gigabytes % 1000 == 0 ? "\(gigabytes / 1000) TB" : "\(gigabytes) GB" }
    static func reset(_ shell: ShellModel) { shell.setOptions(Flex.real) }
}

/// Shows while the names and amounts aren't the Mac's own.
struct FlexBadge: View {
    let look: Look
    var body: some View {
        HStack(spacing: 4) { Image(systemName: "sparkles").font(.system(size: 9, weight: .bold)); Text(verbatim: "Flex").font(.system(size: 10.5, weight: .bold)) }
            .foregroundStyle(look.accent).padding(.horizontal, 8).frame(height: 20).background(Capsule().fill(look.accent.opacity(0.15)))
            .help(L("Some of these names and amounts are made up. Settings has the way back.")).transition(.scale(scale: 0.6).combined(with: .opacity))
    }
}

struct FlexOptions: View {
    @ObservedObject var shell: ShellModel
    let look: Look

    var body: some View {
        let f = Flex(shell.config)
        SettingsGroup(look: look, title: "Flex", note: "Only changes what the Task Manager and cpufetch show. Your Mac stays as it is, and a small Flex sign shows while it's on.") {
            part("Memory", f.memory > 0 ? FlexWords.size(f.memory) : "", "The real amount", save: { t in shell.setOption("flex:memory", "\(t.isEmpty ? 0 : Flex.gigabytes(t) ?? f.memory)") }) {
                ForEach(Flex.memories, id: \.self) { n in pill(FlexWords.size(n), f.memory == n) { shell.setOption("flex:memory", f.memory == n ? "0" : "\(n)") } }
            }
            part("CPU", f.cpu, "The real name", save: { shell.setOption("flex:cpu", Flex.clean($0)) }) { names(Flex.cpus, f.cpu, "flex:cpu") }
            part("GPU", f.gpu, "The real name", save: { shell.setOption("flex:gpu", Flex.clean($0)) }) { names(Flex.gpus, f.gpu, "flex:gpu") }
            part("SSD", f.disk, "The real name", save: { shell.setOption("flex:disk", Flex.clean($0)) }) {
                ForEach(Flex.disks, id: \.name) { d in
                    pill(FlexWords.short(d.name), f.disk == d.name) { shell.setOptions(f.disk == d.name ? [("flex:disk", ""), ("flex:disk_size", "0")] : [("flex:disk", d.name), ("flex:disk_size", "\(d.size)")]) }
                }
            }
            SettingsRow(look: look, name: "SSD size") {
                OptionText(look: look, value: f.diskSize > 0 ? FlexWords.size(f.diskSize) : "", prompt: "The real amount") { t in shell.setOption("flex:disk_size", "\(t.isEmpty ? 0 : Flex.gigabytes(t) ?? f.diskSize)") }
            }
            SettingsRow(look: look, name: "Back to my real Mac", detail: "Brings back every real name and amount") {
                PillButton(look: look, title: "Reset", filled: f.isOn) { FlexWords.reset(shell) }.opacity(f.isOn ? 1 : 0.4).disabled(!f.isOn)
            }
        }
    }

    private func names(_ all: [String], _ now: String, _ key: String) -> some View {
        ForEach(all, id: \.self) { n in pill(FlexWords.short(n), now == n) { shell.setOption(key, now == n ? "" : n) } }
    }

    private func pill(_ title: String, _ on: Bool, _ action: @escaping () -> Void) -> some View {
        HoverButton(look: look, radius: 8, help: title, action: action) {
            Text(title).font(.system(size: 12, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.75).foregroundStyle(on ? look.onAccent : look.accent)
                .padding(.horizontal, 6).frame(maxWidth: .infinity).frame(height: 32)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(on ? look.accent : look.accent.opacity(0.13)))
        }
    }

    /// A field for anything you like, and one click for the usual ones.
    private func part<C: View>(_ name: String, _ value: String, _ prompt: String, save: @escaping (String) -> Void, @ViewBuilder _ pills: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Text(L(name)).font(.system(size: 13, weight: .medium))
                Spacer(minLength: 12)
                OptionText(look: look, value: value, prompt: prompt, commit: save)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) { pills() }
        }
        .padding(.horizontal, 16).padding(.vertical, 11)
        .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(look.surface.opacity(0.7)))
    }
}
