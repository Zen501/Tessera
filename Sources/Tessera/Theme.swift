import AppKit
import Combine
import NewDockKit
import SwiftUI
import TesseraCore

struct Theme {
    var base: NSColor, surface: NSColor, text: NSColor, dim: NSColor, accentA: NSColor, accentB: NSColor
    var isLight = false

    private init(_ base: Int, _ surface: Int, _ text: Int, _ dim: Int, _ a: Int, _ b: Int, light: Bool = false) {
        func c(_ hex: Int) -> NSColor {
            NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
        }
        self.base = c(base); self.surface = c(surface); self.text = c(text); self.dim = c(dim)
        accentA = c(a); accentB = c(b); isLight = light
    }

    static func color(_ hex: Int) -> NSColor {
        NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
    }

    init(_ p: Palette) { self.init(p.base, p.surface, p.text, p.dim, p.accentA, p.accentB, light: Palette.isLight(p.base)) }

    /// Made from the wallpaper. Until one has been read, a soft rose scheme stands in.
    nonisolated(unsafe) static var auto: Theme?

    /// Made from the colours in the config file.
    nonisolated(unsafe) static var custom: Theme?

    static let all: [(name: String, theme: Theme)] = [
        ("tide", Theme(0x0D1720, 0x1B2A36, 0xE3EEF3, 0x8CA3B0, 0x2FC6F0, 0x3DE0A0)),
        ("petal", Theme(0x191114, 0x2E2126, 0xF3DEE3, 0xB79DA5, 0xFFB1C8, 0xD3BBFF)),
        ("ember", Theme(0x1C1210, 0x31201B, 0xF6E9E2, 0xB79A8E, 0xFF7A45, 0xFFC247)),
        ("orchid", Theme(0x17111F, 0x2A2038, 0xEFE8F7, 0xA597B8, 0xC77DFF, 0xFF6FA8)),
        ("moss", Theme(0x11170F, 0x212B1D, 0xEAF1E3, 0x9AAA8D, 0x9BD35A, 0xE6D75C)),
        ("paper", Theme(0xF4F1EA, 0xE2DDD1, 0x26241F, 0x6E695D, 0x1F6FD6, 0xD6457A, light: true)),
        ("blossom", Theme(0xFFF4F1, 0xF8DFDA, 0x2B1A17, 0x8A6A64, 0x7A4A44, 0xC07A6E, light: true)),
    ]

    /// Plain greys and one blue, for the Task Manager.
    static func windows(light: Bool) -> Theme {
        light ? Theme(0xF3F3F3, 0xFFFFFF, 0x1B1B1B, 0x5F5F5F, 0x005FB8, 0x0078D4, light: true) : Theme(0x202020, 0x2D2D2D, 0xFFFFFF, 0xC5C5C5, 0x60CDFF, 0x4CC2FF)
    }

    static func named(_ name: String) -> Theme {
        if name == "auto" { return auto ?? named("petal") }
        if name == "custom" { return custom ?? named("blossom") }
        return (all.first { $0.name == name } ?? all[0]).theme
    }
}

/// What a view needs to draw itself.
struct Look {
    var theme = Theme.named("tide")
    var glass = false
    var style = "frame"
    var framed: Bool { style == "frame" }
    var rounding: CGFloat = 12

    init() {}
    init(_ c: Config) {
        func color(_ key: String, _ other: Int) -> Int { parseColors(c.text(key)).first ?? other }
        Theme.custom = Theme(Palette(background: color("decoration:custom_background", 0xFFF4F1), accent: color("decoration:custom_accent", 0x7A4A44), second: color("decoration:custom_accent2", 0xC98A7D)))
        theme = Theme.named(c.text("decoration:theme"))
        glass = c.bool("decoration:glass")
        style = c.text("bar:style")
        rounding = c.number("decoration:rounding")
    }

    static func windows(light: Bool) -> Look {
        var l = Look()
        l.theme = Theme.windows(light: light)
        l.style = "windows"
        l.rounding = 5
        return l
    }
    var isWindows: Bool { style == "windows" }
    /// The corners of small things.
    var soft: CGFloat { min(rounding, 9) }

    var base: Color { Color(nsColor: theme.base) }
    var surface: Color { Color(nsColor: theme.surface) }
    var text: Color { Color(nsColor: theme.text) }
    var dim: Color { Color(nsColor: theme.dim) }
    var accent: Color { Color(nsColor: theme.accentA) }
    var sweep: LinearGradient {
        LinearGradient(colors: [Color(nsColor: theme.accentA), Color(nsColor: theme.accentB)], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
    /// The edge of a piece of glass: bright where the light comes from, and again a little on the far side.
    var shine: LinearGradient {
        LinearGradient(colors: [Color.white.opacity(0.55), Color.white.opacity(0.08), Color.white.opacity(0.03), Color.white.opacity(0.26)], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
    /// Text on top of the accent colours.
    var onAccent: Color {
        guard let c = theme.accentA.usingColorSpace(.sRGB) else { return base }
        func v(_ x: CGFloat) -> Int { Int((min(max(x, 0), 1) * 255).rounded()) }
        guard Palette.isLight(v(c.redComponent) << 16 | v(c.greenComponent) << 8 | v(c.blueComponent)) else { return .white }
        return theme.isLight ? text : base
    }
}

private struct PanelBackground: ViewModifier {
    let look: Look
    let radius: CGFloat
    let shown: Bool

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if !shown {
            content
        } else if look.glass {
            glass(content, shape)
        } else {
            solid(content, shape)
        }
    }

    private func solid(_ content: Content, _ shape: RoundedRectangle) -> some View {
        content
            .background(shape.fill(look.base.opacity(0.93)))
            .overlay(shape.strokeBorder(look.text.opacity(0.09), lineWidth: 1))
    }

    @ViewBuilder
    private func glass(_ content: Content, _ shape: RoundedRectangle) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            content
                .glassEffect(.regular.tint(look.base.opacity(0.28)).interactive(), in: shape)
                .overlay(shape.strokeBorder(look.shine, lineWidth: 1).allowsHitTesting(false))
                .shadow(color: Color.black.opacity(0.22), radius: 18, x: 0, y: 8)
        } else {
            frosted(content, shape)
        }
        #else
        frosted(content, shape)
        #endif
    }

    private func frosted(_ content: Content, _ shape: RoundedRectangle) -> some View {
        content
            .background(shape.fill(LinearGradient(colors: [look.text.opacity(0.1), look.text.opacity(0.02)], startPoint: .top, endPoint: .bottom)))
            .background(shape.fill(look.base.opacity(0.38)))
            .background(shape.fill(.ultraThinMaterial))
            .overlay(shape.strokeBorder(look.shine, lineWidth: 1))
            .shadow(color: Color.black.opacity(0.22), radius: 18, x: 0, y: 8)
    }
}

extension View {
    /// A drawer's background. With Liquid Glass on, the desktop shows through it.
    @ViewBuilder
    func drawerSurface<S: Shape>(_ look: Look, _ shape: S) -> some View {
        if look.glass {
            #if compiler(>=6.2)
            if #available(macOS 26.0, *) { glassEffect(.regular.tint(look.base.opacity(0.4)), in: shape) } else { background(shape.fill(look.base.opacity(0.62))).background(shape.fill(.ultraThinMaterial)) }
            #else
            background(shape.fill(look.base.opacity(0.62))).background(shape.fill(.ultraThinMaterial))
            #endif
        } else { background(shape.fill(look.base)) }
    }

    func panel(_ look: Look, radius: CGFloat, shown: Bool = true) -> some View {
        modifier(PanelBackground(look: look, radius: radius, shown: shown))
    }
}

/// View-local state. Plain `@State` became a macro in the macOS 27 SDK, and the plugin that expands it
/// only comes with Xcode. This builds with the command line tools alone.
final class Local<Value>: ObservableObject {
    @Published var value: Value
    init(_ value: Value) { self.value = value }
}

/// Gives a little under the finger and springs back.
struct SoftPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.93 : 1).animation(.spring(response: 0.26, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

/// A button that only changes its background on hover.
struct HoverButton<Label: View>: View {
    let look: Look
    var radius: CGFloat = 8
    var selected = false
    var help = ""
    let action: () -> Void
    @ViewBuilder let label: () -> Label
    @StateObject private var hovering = Local(false)

    var body: some View {
        Button(action: action) {
            label()
                .background(RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(selected ? look.accent.opacity(0.22) : look.text.opacity(hovering.value ? 0.12 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(SoftPress())
        .onHover { h in withAnimation(.easeOut(duration: 0.14)) { hovering.value = h } }
        .help(L(help))
        .accessibilityLabel(L(help))
    }
}
