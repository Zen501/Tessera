import AppKit
import CoreGraphics
import NewDockKit
import SwiftUI
import TesseraCore

/// How Tessera's dock looks. In every style it stays in the middle of the bottom edge.
struct DockLook: Equatable {
    static let styles: [(id: String, name: String)] = [("classic", "Classic"), ("glass", "Glass"), ("pill", "Pill"), ("water", "Water"), ("tiles", "Tiles"), ("line", "Line"), ("clear", "Only icons")]
    let style: String
    /// Grows out of the edge of the screen. Otherwise it floats a little above it.
    let attached: Bool
    /// 0...100
    let seeThrough: CGFloat, blur: CGFloat
    static let gap: CGFloat = 10

    init(_ c: Config, usually: Bool) {
        style = c.text("dock:style")
        seeThrough = c.number("dock:see_through")
        blur = c.number("dock:blur")
        switch c.text("dock:attached") {
        case "yes": attached = true
        case "no": attached = false
        default: attached = usually
        }
    }
    /// Exactly like the frame, so the two can be one piece.
    var isPlain: Bool { style == "classic" && seeThrough == 0 }
    /// Only the icons, without anything behind the whole row.
    var isBare: Bool { ["tiles", "line", "clear"].contains(style) }

    @MainActor func radius(_ c: Config) -> CGFloat {
        let tall = DockRow.height(c)
        return style == "pill" ? tall / 2 : attached ? max(c.number("frame:rounding"), 12) : 20
    }
    @MainActor static func moves(_ model: ShellModel) -> Bool { model.animates && ["video", "animated"].contains(model.config.text("wallpaper:kind")) }
}

/// What's behind the icons.
struct DockBack: View {
    @ObservedObject var model: ShellModel
    let dockLook: DockLook
    /// The list of all apps is open above the row. That needs a background in any style.
    var expanded = false
    var depth: CGFloat = 1, spread: CGFloat = 1
    private var look: Look { model.look }

    var body: some View {
        let bare = dockLook.isBare && !expanded, r = expanded ? min(dockLook.radius(model.config), 26) : dockLook.radius(model.config)
        ZStack(alignment: .bottom) {
            if !bare {
                if dockLook.attached { surface(DrawerShape(edge: .bottom, radius: r, fillet: Drawer.fillet, depth: depth, spread: spread), r) }
                else { surface(RoundedRectangle(cornerRadius: r, style: .continuous), r) }
            } else if dockLook.style == "line" {
                Capsule().fill(look.sweep).frame(height: 3).padding(.horizontal, dockLook.attached ? Drawer.fillet + 10 : 10).opacity(Double(min(max(spread, 0), 1)))
            }
        }
    }

    private func surface<S: Shape>(_ shape: S, _ r: CGFloat) -> some View {
        let amount = Double(dockLook.seeThrough) / 100, isGlass = dockLook.style == "glass", isOpen = depth > 0.9
        return ZStack {
            if amount > 0, dockLook.blur > 0 {
                FrostedDock(radius: r, attached: dockLook.attached, frost: Double(dockLook.blur) / 100, moving: DockLook.moves(model)).opacity(isOpen ? 1 : 0).animation(model.animates ? .easeOut(duration: 0.2) : nil, value: isOpen)
            }
            shape.fill(look.base.opacity(1 - amount))
            if dockLook.style == "water" { WaterFill(look: look, level: 0.46, moves: model.animates && isOpen, height: 7, strength: 0.32).clipShape(shape) }
            if isGlass {
                shape.fill(LinearGradient(colors: [Color.white.opacity(look.theme.isLight ? 0.35 : 0.13), Color.white.opacity(0.01)], startPoint: .top, endPoint: .bottom))
                shape.stroke(look.shine, lineWidth: 1).clipShape(shape)
            }
        }
        .allowsHitTesting(false)
    }
}

/// Frosted glass in the shape of the dock.
private struct FrostedDock: NSViewRepresentable {
    let radius: CGFloat
    let attached: Bool
    let frost: Double
    let moving: Bool

    final class Holder: NSView {
        let glass = FrostedBack.Glass(frame: .zero)
        var key = ""
        override init(frame: NSRect) {
            super.init(frame: frame)
            glass.material = .fullScreenUI
            glass.blendingMode = .behindWindow
            glass.state = .active
            glass.autoresizingMask = [.width, .height]
            addSubview(glass)
        }
        required init?(coder: NSCoder) { fatalError("not used") }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func layout() { super.layout(); glass.frame = bounds }
    }
    func makeNSView(context: Context) -> Holder { Holder(frame: .zero) }
    func updateNSView(_ v: Holder, context: Context) {
        v.glass.alphaValue = CGFloat(min(max(frost, 0), 1))
        v.glass.moving = moving
        let key = "\(radius) \(attached)"
        guard key != v.key else { return }
        v.key = key
        v.glass.maskImage = Self.mask(radius, attached)
    }

    /// Drawn once and stretched in the middle, so it fits a dock of any width.
    private static func mask(_ r: CGFloat, _ attached: Bool) -> NSImage {
        let f = attached ? Drawer.fillet : 0, side = r + f, size = CGSize(width: side * 4 + 2, height: side * 2 + 2)
        let image = NSImage(size: size, flipped: true) { rect in
            NSColor.black.setFill()
            if attached { NSBezierPath(cgPath: DrawerShape(edge: .bottom, radius: r, fillet: f, tail: 0).path(in: rect).cgPath).fill() }
            else { NSBezierPath(roundedRect: rect, xRadius: r, yRadius: r).fill() }
            return true
        }
        image.capInsets = NSEdgeInsets(top: r, left: side, bottom: attached ? f : r, right: side)
        image.resizingMode = .stretch
        return image
    }
}

/// In Settings > Panels.
struct DockOptions: View {
    @ObservedObject var model: ShellModel
    let look: Look
    private var now: DockLook { DockLook(model.config, usually: model.look.framed) }
    private func slide(_ name: String, _ key: String) -> some View {
        SettingsRow(look: look, name: name) {
            OptionSlider(look: look, name: name, value: Double(model.config.number(key)), range: 0...100, step: 5, show: { "\(Int($0))%" }) { model.setOption(key, Calculator.format($0)) }
        }
    }

    var body: some View {
        SettingsGroup(look: look, title: "Look of Tessera's dock", note: "It stays in the middle at the bottom. You can also right-click an empty place in the dock.") {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                ForEach(DockLook.styles, id: \.id) { s in tile(s.id, s.name) }
            }
            .padding(14).frame(maxWidth: .infinity).background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(look.surface.opacity(0.7)))
            SettingsRow(look: look, name: "At the edge of the screen") {
                HStack { ForEach([(true, "Connected"), (false, "Floating")], id: \.0) { v, name in PillButton(look: look, title: name, filled: now.attached == v) { model.setOption("dock:attached", v ? "yes" : "no") } } }
            }
            slide("See-through", "dock:see_through")
            slide("Blur", "dock:blur")
        }
    }

    static func choose(_ model: ShellModel, _ style: String) {
        // Glass you can't see through would be no glass.
        if style == "glass", model.config.number("dock:see_through") == 0 { model.setOptions([("dock:style", style), ("dock:see_through", "55")]) } else { model.setOption("dock:style", style) }
    }

    private func tile(_ id: String, _ name: String) -> some View {
        let on = now.style == id
        return HoverButton(look: look, radius: 14, selected: on, help: name, action: { Self.choose(model, id) }) {
            VStack(spacing: 7) {
                ZStack(alignment: .bottom) {
                    RoundedRectangle(cornerRadius: 9, style: .continuous).fill(LinearGradient(colors: [look.accent.opacity(0.45), look.accent.opacity(0.15)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    sample(id).padding(.bottom, now.attached ? 0 : 5)
                }
                .frame(height: 54).clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                Text(L(name)).font(.system(size: 11.5, weight: on ? .bold : .medium)).lineLimit(1).foregroundStyle(on ? look.accent : look.text)
            }
            .padding(7)
        }
        .animation(model.animates ? FrameMotion.open : nil, value: on)
    }

    /// A tiny dock.
    private func sample(_ id: String) -> some View {
        let bare = ["tiles", "line", "clear"].contains(id)
        return HStack(spacing: 4) {
            ForEach(0..<4, id: \.self) { _ in
                RoundedRectangle(cornerRadius: 3, style: .continuous).fill(look.text.opacity(0.85)).frame(width: id == "tiles" ? 7 : 10, height: id == "tiles" ? 7 : 10)
                    .padding(id == "tiles" ? 3 : 0).background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(look.base.opacity(id == "tiles" ? 0.8 : 0)))
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background {
            if !bare {
                RoundedRectangle(cornerRadius: id == "pill" ? 10 : 6, style: .continuous).fill(look.base.opacity(id == "glass" ? 0.4 : 0.95))
                    .overlay { if id == "water" { WaterFill(look: look, level: 0.5, moves: false, height: 3, strength: 0.5).clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous)) } }
                    .overlay { if id == "glass" { RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.white.opacity(0.5), lineWidth: 1) } }
            }
        }
        .overlay(alignment: .bottom) { if id == "line" { Capsule().fill(look.accent).frame(height: 2) } }
    }
}
