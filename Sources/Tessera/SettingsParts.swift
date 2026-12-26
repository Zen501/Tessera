import AppKit
import Darwin
import SwiftUI
import TesseraCore

/// A titled block of rows. The rows sit close together and share the outer corners.
struct SettingsGroup<Content: View>: View {
    let look: Look
    var title = ""
    var note = ""
    @ViewBuilder let content: () -> Content
    @ObservedObject private var spot = SettingsSpot.shared

    init(look: Look, title: String = "", note: String = "", @ViewBuilder content: @escaping () -> Content) { self.look = look; self.title = title; self.note = note; self.content = content }

    var body: some View {
        let lit = !title.isEmpty && spot.lit == title
        VStack(alignment: .leading, spacing: 8) {
            if !title.isEmpty { Text(L(title)).font(.system(size: 13, weight: .medium)).foregroundStyle(lit ? look.accent : look.text).padding(.leading, 6).padding(.top, 4).id(title) }
            VStack(spacing: 2) { content() }.clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(look.accent.opacity(lit ? 0.9 : 0), lineWidth: 2).allowsHitTesting(false))
            if !note.isEmpty { Text(L(note)).font(.system(size: 11)).foregroundStyle(look.dim).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 6) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SettingsRow<Control: View>: View {
    let look: Look
    let name: String
    var detail = ""
    var symbol = ""
    @ViewBuilder let control: () -> Control

    var body: some View {
        HStack(spacing: 12) {
            if !symbol.isEmpty { Image(systemName: symbol).font(.system(size: 14, weight: .medium)).foregroundStyle(look.accent).frame(width: 22) }
            VStack(alignment: .leading, spacing: 2) {
                Text(L(name)).font(.system(size: 13, weight: .medium))
                if !detail.isEmpty { Text(L(detail)).font(.system(size: 11)).foregroundStyle(look.dim).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 12)
            control()
        }
        .padding(.horizontal, 16).padding(.vertical, 9)
        .frame(maxWidth: .infinity, minHeight: 46)
        .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(look.surface.opacity(0.7)))
    }
}

struct PillButton: View {
    let look: Look
    let title: String
    var filled = false
    let action: () -> Void

    var body: some View {
        HoverButton(look: look, radius: 15, help: title, action: action) {
            Text(L(title)).font(.system(size: 12, weight: .semibold)).foregroundStyle(filled ? look.onAccent : look.accent)
                .padding(.horizontal, 14).frame(height: 30)
                .background(Capsule().fill(filled ? look.accent : look.accent.opacity(0.14)))
        }
    }
}

/// Shows changes while dragging, but only writes the config file on release.
struct OptionSlider: View {
    let look: Look
    let name: String
    let value: Double
    let range: ClosedRange<Double>
    let step: Double
    var show: (Double) -> String = { Calculator.format($0) }
    let commit: (Double) -> Void
    @StateObject private var dragging = Local<Double?>(nil)
    @StateObject private var editing = Local(false)

    var body: some View {
        let shown = min(max(dragging.value ?? value, range.lowerBound), range.upperBound)
        HStack(spacing: 10) {
            Slider(value: Binding(get: { shown }, set: { new in
                let snapped = (new / step).rounded() * step
                // Arrow keys change the value without a drag, so there's no release to wait for.
                if editing.value { dragging.value = snapped } else { commit(snapped) }
            }), in: range) { active in
                editing.value = active
                if !active, let d = dragging.value { commit(d); dragging.value = nil }
            }
            .frame(width: 190).accessibilityLabel(name)
            Text(show(shown)).font(.system(size: 12, weight: .medium)).monospacedDigit().foregroundStyle(look.dim).frame(width: 58, alignment: .trailing)
        }
    }
}

/// A text option, saved when you press Return or leave the field.
struct OptionText: View {
    let look: Look
    let value: String
    let prompt: String
    let commit: (String) -> Void
    @StateObject private var typed = Local<String?>(nil)

    var body: some View {
        TextField("", text: Binding(get: { typed.value ?? value }, set: { typed.value = $0 }), prompt: Text(L(prompt)).foregroundColor(look.dim))
            .textFieldStyle(.plain).multilineTextAlignment(.trailing)
            .font(.system(size: 13)).frame(width: 220)
            .onSubmit(save)
            .onDisappear(perform: save)
    }
    private func save() {
        if let t = typed.value, t != value { commit(t.trimmingCharacters(in: .whitespaces)) }
        typed.value = nil
    }
}

/// Two colours for the window border. Waits for the colour panel to rest before saving.
struct BorderColors: View {
    @ObservedObject var model: ShellModel
    @StateObject private var edited = Local<[Int]?>(nil)
    @StateObject private var change = Local(0)

    private var saved: [Int] { parseColors(model.config.text("general:border_colors")) }
    private var shown: [Int] {
        if let e = edited.value { return e }
        if saved.count >= 2 { return Array(saved.prefix(2)) }
        return [Self.hex(model.look.theme.accentA), Self.hex(model.look.theme.accentB)]
    }

    var body: some View {
        HStack {
            ColorPicker("First color", selection: binding(0), supportsOpacity: false).labelsHidden()
            ColorPicker("Second color", selection: binding(1), supportsOpacity: false).labelsHidden()
            if !(saved.isEmpty && edited.value == nil) { PillButton(look: model.look, title: "Follow theme") { edited.value = nil; model.setOption("general:border_colors", "") } }
        }
        .disabled(model.config.text("general:border_style") == "rainbow")
    }

    private func binding(_ i: Int) -> Binding<Color> {
        Binding(get: { Color(nsColor: Theme.color(shown[i])) }, set: { new in
            var all = shown
            all[i] = Self.hex(NSColor(new))
            edited.value = all
            change.value += 1
            let mine = change.value
            after(0.3) {
                guard change.value == mine else { return }
                model.setOption("general:border_colors", all.map { String(format: "#%06X", $0) }.joined(separator: ", "))
                edited.value = nil
            }
        })
    }

    static func hex(_ c: NSColor) -> Int {
        guard let c = c.usingColorSpace(.sRGB) else { return 0xFFFFFF }
        func v(_ x: CGFloat) -> Int { Int((min(max(x, 0), 1) * 255).rounded()) }
        return v(c.redComponent) << 16 | v(c.greenComponent) << 8 | v(c.blueComponent)
    }
}

/// Facts about this Mac.
/// A theme from three colours of your own. Choosing one switches to it.
struct OwnColors: View {
    @ObservedObject var model: ShellModel
    @StateObject private var edited = Local<[Int]?>(nil)
    @StateObject private var change = Local(0)
    private static let keys = ["decoration:custom_background", "decoration:custom_accent", "decoration:custom_accent2"]

    private var shown: [Int] { edited.value ?? Self.keys.map { parseColors(model.config.text($0)).first ?? 0x808080 } }

    var body: some View {
        HStack {
            ColorPicker("Background", selection: binding(0), supportsOpacity: false).labelsHidden()
            ColorPicker("First color", selection: binding(1), supportsOpacity: false).labelsHidden()
            ColorPicker("Second color", selection: binding(2), supportsOpacity: false).labelsHidden()
            if model.config.text("decoration:theme") != "custom" { PillButton(look: model.look, title: "Use them", filled: true) { save(shown) } }
        }
    }

    private func save(_ all: [Int]) { model.setOptions(zip(Self.keys, all).map { ($0, String(format: "#%06X", $1)) } + [("decoration:theme", "custom")]) }

    private func binding(_ i: Int) -> Binding<Color> {
        Binding(get: { Color(nsColor: Theme.color(shown[i])) }, set: { new in
            var all = shown
            all[i] = BorderColors.hex(NSColor(new))
            edited.value = all
            change.value += 1
            let mine = change.value
            // The colour panel sends every step on the way.
            after(0.25) {
                guard change.value == mine else { return }
                save(all)
                edited.value = nil
            }
        })
    }
}

enum About {
    static func system(_ name: String) -> String {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return "" }
        var out = [CChar](repeating: 0, count: size)
        return sysctlbyname(name, &out, &size, nil, 0) == 0 ? String(cString: out) : ""
    }

    static var macOS: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "\(v.majorVersion).\(v.minorVersion)" + (v.patchVersion > 0 ? ".\(v.patchVersion)" : "")
    }

    static var uptime: String {
        let minutes = Int(ProcessInfo.processInfo.systemUptime / 60)
        if minutes >= 1440 { return "\(minutes / 1440)d \(minutes % 1440 / 60)h" }
        return minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes)m"
    }

    /// How full the startup disk is, 0...1.
    static var disk: Double {
        let v = try? URL(fileURLWithPath: "/System/Volumes/Data").resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey])
        guard let all = v?.volumeTotalCapacity, all > 0, let free = v?.volumeAvailableCapacityForImportantUsage else { return 0 }
        return min(max(1 - Double(free) / Double(all), 0), 1)
    }

    /// The version of Tessera Terminal, wherever it's installed.
    static var terminal: String {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: "dev.tessera.terminal").flatMap { Bundle(url: $0)?.infoDictionary?["CFBundleShortVersionString"] as? String } ?? ""
    }

    static var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "" }
}

/// A still that suggests each moving wallpaper.
struct MotionThumbnail: View {
    let name: String
    let look: Look

    var body: some View {
        let a = Color(nsColor: look.theme.accentA), b = Color(nsColor: look.theme.accentB)
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            ZStack {
                look.base
                switch name {
                case "waves":
                    ForEach(0..<4, id: \.self) { i in
                        Path { p in
                            let level = h * (0.35 + CGFloat(i) * 0.16)
                            p.move(to: CGPoint(x: 0, y: level))
                            p.addCurve(to: CGPoint(x: w, y: level), control1: CGPoint(x: w * 0.35, y: level - 22), control2: CGPoint(x: w * 0.65, y: level + 22))
                            p.addLine(to: CGPoint(x: w, y: h))
                            p.addLine(to: CGPoint(x: 0, y: h))
                        }
                        .fill((i % 2 == 0 ? a : b).opacity(0.28))
                    }
                case "stars":
                    ForEach(0..<26, id: \.self) { i in
                        Circle().fill(i % 4 == 0 ? a : look.text.opacity(0.7))
                            .frame(width: CGFloat(i % 3) + 1.5, height: CGFloat(i % 3) + 1.5)
                            .position(x: CGFloat((i * 67) % 100) / 100 * w, y: CGFloat((i * 41) % 100) / 100 * h)
                    }
                case "tiles":
                    ForEach(0..<28, id: \.self) { i in
                        RoundedRectangle(cornerRadius: 4).fill(a.opacity(0.07 + Double((i % 7 + i / 7) % 5) * 0.07))
                            .frame(width: w / 7 - 3, height: h / 4 - 3)
                            .position(x: (CGFloat(i % 7) + 0.5) * w / 7, y: (CGFloat(i / 7) + 0.5) * h / 4)
                    }
                default:
                    Circle().fill(a.opacity(0.6)).frame(width: w * 0.75).blur(radius: 22).position(x: w * 0.25, y: h * 0.8)
                    Circle().fill(b.opacity(0.55)).frame(width: w * 0.65).blur(radius: 22).position(x: w * 0.8, y: h * 0.2)
                }
            }
        }
    }
}
