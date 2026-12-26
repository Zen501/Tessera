import CoreGraphics
import NewDockKit
import SwiftUI
import TesseraCore

/// One shape on its way to another, like a drop that changes its mind.
struct MorphShape: Shape {
    let from: TypedShape, to: TypedShape
    var part: CGFloat
    var animatableData: CGFloat { get { part } set { part = newValue } }

    func path(in r: CGRect) -> Path {
        let points = to.outline(from: from, part: Double(part)), k = min(r.width, r.height) / 2
        var p = Path()
        for (i, o) in points.enumerated() {
            let at = CGPoint(x: r.midX + CGFloat(o.x) * k, y: r.midY + CGFloat(o.y) * k)
            if i == 0 { p.move(to: at) } else { p.addLine(to: at) }
        }
        p.closeSubpath()
        return p
    }
}

/// What shows while you type a password. Each letter lands as a dot, and the dot flows into the next shape in your list.
/// The shapes follow their order and never the letters, so they give nothing away.
struct TypedRow: View {
    let look: Look
    let count: Int
    let style: String
    let symbols: [TypedShape]
    let width: CGFloat
    let animates: Bool
    private static let most = 24

    var body: some View {
        let shown = style == "hidden" ? 0 : min(count, Self.most)
        // They move closer together when it gets long.
        let pitch = min(21, width / CGFloat(max(shown, 1))), size = min(13, pitch * 0.82)
        HStack(spacing: max(pitch - size, 1)) {
            ForEach(0..<shown, id: \.self) { i in
                TypedMark(look: look, shape: style == "dots" || symbols.isEmpty ? .dot : symbols[i % symbols.count], isNew: i == shown - 1, animates: animates)
                    .frame(width: size, height: size)
                    .transition(.scale(scale: 0.1).combined(with: .opacity))
            }
        }
        .frame(width: width, height: 26)
        .animation(animates ? .spring(response: 0.42, dampingFraction: 0.64) : nil, value: shown)
        .allowsHitTesting(false).accessibilityHidden(true)
        .environment(\.layoutDirection, .leftToRight)
    }
}

private struct TypedMark: View {
    let look: Look
    let shape: TypedShape
    let isNew: Bool
    let animates: Bool
    @StateObject private var part = Local<CGFloat>(0)

    var body: some View {
        MorphShape(from: .dot, to: shape, part: part.value)
            .fill(isNew ? look.accent : look.text)
            // The newest one is a little bigger, until the next one comes.
            .scaleEffect(isNew ? 1.28 : 1)
            .animation(animates ? .spring(response: 0.4, dampingFraction: 0.55) : nil, value: isNew)
            .onAppear {
                guard animates else { part.value = 1; return }
                after(0.07) { withAnimation(.spring(response: 0.46, dampingFraction: 0.56)) { part.value = 1 } }
            }
    }
}

/// In Settings > Lock screen: what you'd see, and which shapes take part.
struct TypedOptions: View {
    @ObservedObject var model: ShellModel
    let look: Look
    @StateObject private var typed = Local(0)
    @StateObject private var typing = Local<Timer?>(nil)
    private static let names: [TypedShape: String] = [.dot: "Dot", .heart: "Heart", .star: "Star", .flower: "Flower", .diamond: "Diamond", .square: "Square", .triangle: "Triangle", .drop: "Drop", .sun: "Sun", .clover: "Clover"]

    var body: some View {
        let style = model.config.text("lock:typed"), picked = TypedShape.list(model.config.text("lock:symbols"))
        SettingsGroup(look: look, title: "While you type the password", note: "They only follow their order, never the letters, so nobody can read anything from them. Hidden shows nothing at all, not even how many letters there are.") {
            SettingsRow(look: look, name: "Show") {
                HStack { ForEach([("symbols", "Symbols"), ("dots", "Dots"), ("hidden", "Hidden")], id: \.0) { v, name in PillButton(look: look, title: name, filled: style == v) { model.setOption("lock:typed", v) } } }
            }
            SettingsRow(look: look, name: "It looks like this") {
                TypedRow(look: look, count: typed.value, style: style, symbols: picked, width: 196, animates: model.animates).padding(.horizontal, 12).frame(height: 40).background(Capsule().fill(look.surface.opacity(0.95)))
            }
            if style == "symbols" {
                PickedList(model: model, look: look, key: "lock:symbols", all: TypedShape.allCases.map { ($0.rawValue, Self.names[$0] ?? "") }) { id, on in
                    MorphShape(from: .dot, to: TypedShape(rawValue: id) ?? .dot, part: 1).fill(on ? look.onAccent : look.text).frame(width: 17, height: 17)
                }
            }
        }
        .onAppear {
            typing.value?.invalidate()
            typing.value = every(0.5) { typed.value = typed.value >= 9 ? 0 : typed.value + 1 }
        }
        .onDisappear { typing.value?.invalidate(); typing.value = nil }
    }
}

/// Tiles to show or hide things, numbered in the order you clicked them. Right-click one to move it.
struct PickedList<Icon: View>: View {
    @ObservedObject var model: ShellModel
    let look: Look
    let key: String
    let all: [(id: String, name: String)]
    @ViewBuilder let icon: (String, Bool) -> Icon

    init(model: ShellModel, look: Look, key: String, all: [(String, String)], @ViewBuilder icon: @escaping (String, Bool) -> Icon) {
        self.model = model
        self.look = look
        self.key = key
        self.all = all.map { (id: $0.0, name: $0.1) }
        self.icon = icon
    }
    private var picked: [String] { Picked.list(model.config.text(key), all: all.map(\.id)) }
    private func save(_ l: [String]) { model.setOption(key, Picked.text(l)) }

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 5), spacing: 8) {
            ForEach(all, id: \.id) { item in tile(item.id, item.name) }
        }
        .padding(14).frame(maxWidth: .infinity).background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(look.surface.opacity(0.7)))
    }

    private func tile(_ id: String, _ name: String) -> some View {
        let place = picked.firstIndex(of: id), on = place != nil
        return HoverButton(look: look, radius: 14, help: name, action: { save(Picked.toggle(id, in: picked)) }) {
            VStack(spacing: 7) {
                icon(id, on).frame(width: on ? 46 : 36, height: 34).background(RoundedRectangle(cornerRadius: on ? 12 : 17, style: .continuous).fill(on ? look.accent : look.text.opacity(0.1)))
                Text(L(name)).font(.system(size: 11, weight: .medium)).lineLimit(1).minimumScaleFactor(0.75).foregroundStyle(on ? look.text : look.dim)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 9)
            .overlay(alignment: .topTrailing) { if let place { Text(verbatim: "\(place + 1)").font(.system(size: 9.5, weight: .bold)).monospacedDigit().foregroundStyle(look.accent).padding(5) } }
        }
        .popMenu {
            guard on else { return [MenuEntry("Show", symbol: "eye") { save(Picked.toggle(id, in: picked)) }] }
            return [
                MenuEntry("Move earlier", symbol: "arrow.left") { save(Picked.move(id, by: -1, in: picked)) },
                MenuEntry("Move later", symbol: "arrow.right") { save(Picked.move(id, by: 1, in: picked)) },
                MenuEntry("Hide", symbol: "eye.slash") { save(Picked.toggle(id, in: picked)) },
            ]
        }
        .animation(model.animates ? .spring(response: 0.42, dampingFraction: 0.62) : nil, value: place)
    }
}
