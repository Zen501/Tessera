import AppKit
import CoreGraphics
import NewDockKit
import SwiftUI
import TesseraCore

/// The corner of the frame, grown: it lies against the top and the right edge and melts into both.
/// `depth` is how far it has come out of the side, `spread` how far down it has run.
struct CornerShape: Shape {
    var radius: CGFloat, fillet: CGFloat
    var depth: CGFloat, spread: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(depth, spread) }
        set { depth = newValue.first; spread = newValue.second }
    }

    func path(in r: CGRect) -> Path {
        let w = max((r.width - fillet) * depth, 0.5), h = max((r.height - fillet) * (0.3 + 0.7 * max(spread, 0)), 1)
        let f = max(min(fillet, w / 2, h / 2), 0.1), c = max(min(radius, w - f, h - f), 0.1), k: CGFloat = 0.5523, tail: CGFloat = 80
        // The front bulges while it's still pouring out.
        let bulge = min(max(depth - spread, -0.05), 0.3) * min(max(h - c - f, 0), 160) * 0.35
        // u runs left from the right edge, v down from the top.
        func p(_ u: CGFloat, _ v: CGFloat) -> CGPoint { CGPoint(x: r.maxX - u, y: r.minY + v) }
        var path = Path()
        path.move(to: p(-tail, -tail))
        path.addLine(to: p(w + f, -tail))
        path.addLine(to: p(w + f, 0))
        path.addCurve(to: p(w, f), control1: p(w + f * (1 - k), 0), control2: p(w, f * (1 - k)))
        let mid = (f + h - c) / 2, reach = (h - c - f) / 4
        path.addCurve(to: p(w + bulge, mid), control1: p(w, f + reach), control2: p(w + bulge, mid - reach))
        path.addCurve(to: p(w, h - c), control1: p(w + bulge, mid + reach), control2: p(w, h - c - reach))
        path.addCurve(to: p(w - c, h), control1: p(w, h - c * (1 - k)), control2: p(w - c * (1 - k), h))
        path.addLine(to: p(f, h))
        path.addCurve(to: p(0, h + f), control1: p(f * (1 - k), h), control2: p(0, h + f * (1 - k)))
        path.addLine(to: p(-tail, h + f))
        path.closeSubpath()
        return path
    }
}

/// What the notification corner shows. It moves like every other drawer, and keeps the last message while it slides
/// back in, so it never closes empty.
@MainActor
final class ToastTray: ObservableObject {
    @Published private(set) var items: [Toast] = []
    let state = DrawerState()
    private var isOpen = false
    var animates: () -> Bool = { true }
    var onHidden: () -> Void = {}

    func show(_ new: [Toast]) {
        let moves = animates()
        guard !new.isEmpty else { if isOpen { close(moves) }; return }
        if isOpen {
            if new != items { withAnimation(moves ? FrameMotion.open : nil) { items = new } }
            return
        }
        isOpen = true
        items = new
        // One refresh in the closed position first, so there's something to animate from.
        after(0.016) { [weak self] in if let self, self.isOpen { self.state.set(true, animated: moves) } }
    }

    private func close(_ moves: Bool) {
        isOpen = false
        state.set(false, animated: moves)
        after(moves ? FrameMotion.closeTime : 0.01) { [weak self] in
            guard let self, !self.isOpen else { return }
            self.items = []
            self.onHidden()
        }
    }
}

/// Tessera's messages, in the corner of the frame. The newest is on top.
struct ToastsView: View {
    @ObservedObject var model: ShellModel
    @ObservedObject var tray: ToastTray
    @ObservedObject var state: DrawerState
    static let width: CGFloat = 344
    /// The window: room for four messages, the curves and some swing.
    static let size = CGSize(width: width + Drawer.fillet + 40, height: 560)

    var body: some View {
        let look = model.look
        let shape = CornerShape(radius: model.config.number("frame:rounding"), fillet: Drawer.fillet, depth: state.depth, spread: state.spread)
        VStack(spacing: 8) {
            ForEach(tray.items.reversed()) { t in
                ToastCard(look: look, toast: t, animates: model.animates) { model.dismiss(t) }
                    .transition(.asymmetric(insertion: .offset(y: -24).combined(with: .opacity), removal: .offset(x: Self.width).combined(with: .opacity)))
            }
        }
        .padding(12)
        .frame(width: Self.width)
        .fixedSize(horizontal: false, vertical: true)
        .opacity(state.shown ? 1 : 0.2)
        .offset(x: (1 - state.depth) * Self.width)
        .padding(.leading, Drawer.fillet).padding(.bottom, Drawer.fillet)
        .clipShape(shape)
        .drawerSurface(look, shape)
        .onHover { model.holdsToasts = $0 }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        .foregroundStyle(look.text)
        .environment(\.layoutDirection, .leftToRight)
        .clipped()
    }
}

/// One message. It waits while the pointer is on it and shows all of its text. Click it or push it out to the right.
private struct ToastCard: View {
    let look: Look
    let toast: Toast
    let animates: Bool
    let dismiss: () -> Void
    @StateObject private var hover = Local(false)
    @StateObject private var pulled = Local<CGFloat>(0)

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: toast.symbol).font(.system(size: 16, weight: .semibold)).foregroundStyle(look.accent).frame(width: 38, height: 38)
                .background(Circle().fill(look.accent.opacity(0.16)))
            VStack(alignment: .leading, spacing: 2) {
                Text(L(toast.title)).font(.system(size: 13, weight: .semibold)).lineLimit(hover.value ? 3 : 1)
                if !toast.message.isEmpty { Text(L(toast.message)).font(.system(size: 12)).foregroundStyle(look.dim).lineLimit(hover.value ? 9 : 2) }
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
            .environment(\.layoutDirection, Strings.isRightToLeft ? .rightToLeft : .leftToRight)
            Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(look.dim).frame(width: 14, height: 14).opacity(hover.value ? 1 : 0)
        }
        .padding(11)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(look.surface.opacity(hover.value ? 1 : 0.7)))
        .contentShape(Rectangle())
        .offset(x: pulled.value).opacity(1 - Double(min(pulled.value / 260, 0.8)))
        .onHover { h in withAnimation(animates ? FrameMotion.move : nil) { hover.value = h } }
        .gesture(DragGesture(minimumDistance: 6)
            .onChanged { pulled.value = max($0.translation.width, 0) }
            .onEnded { g in
                if g.translation.width > 80 || g.predictedEndTranslation.width > 220 { dismiss() }
                else { withAnimation(animates ? FrameMotion.open : nil) { pulled.value = 0 } }
            })
        .onTapGesture(perform: dismiss)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { dismiss() }
    }
}
