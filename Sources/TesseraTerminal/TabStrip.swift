import AppKit
import Combine
import SwiftUI
import TerminalCore

@MainActor
final class TabStripModel: ObservableObject {
    struct Item: Identifiable, Equatable { var id: Int; var title: String; var busy = false }
    @Published var items: [Item] = []
    @Published var selected = 0
    @Published var scheme = Scheme.named[0].scheme
    /// Room for the window's own buttons.
    @Published var inset: CGFloat = 78
    @Published var pill = true
    var select: (Int) -> Void = { _ in }
    var close: (Int) -> Void = { _ in }
    var move: (Int, Int) -> Void = { _, _ in }
    var add: () -> Void = {}
}

struct TabStrip: View {
    @ObservedObject var model: TabStripModel
    @StateObject private var hovered = Local<Int?>(nil)
    private var text: Color { Color(nsColor: .hex(model.scheme.foreground)) }

    var body: some View {
        HStack(spacing: 6) {
            Color.clear.frame(width: model.inset, height: 1)
            GeometryReader { g in
                if model.items.count > 1 { tabs(g.size.width) } else {
                    Text(model.items.first?.title ?? "")
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(text.opacity(0.6)).lineLimit(1)
                        .frame(width: g.size.width, height: g.size.height)
                        .allowsHitTesting(false)
                }
            }
            Button(action: model.add) {
                Image(systemName: "plus").font(.system(size: 11, weight: .semibold)).foregroundStyle(text.opacity(0.6)).frame(width: 26, height: 24).contentShape(Rectangle())
            }
            .buttonStyle(.plain).help("New tab").accessibilityLabel("New tab")
            .padding(.trailing, 8)
        }
    }

    private func tabs(_ width: CGFloat) -> some View {
        let each = min((width - 4) / CGFloat(max(model.items.count, 1)), 220)
        let index = model.items.firstIndex { $0.id == model.selected } ?? 0
        return ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: model.pill ? 9 : 2, style: .continuous)
                .fill(Color(nsColor: .hex(model.scheme.cursor, 0.2)))
                .frame(width: max(each - 4, 10), height: 25)
                .offset(x: CGFloat(index) * each + 2)
                .animation(.spring(response: 0.32, dampingFraction: 0.82), value: index)
            HStack(spacing: 0) {
                ForEach(model.items) { item in
                    HStack(spacing: 5) {
                        if item.busy { Circle().fill(Color(nsColor: .hex(model.scheme.ansi[3]))).frame(width: 5, height: 5) }
                        Text(item.title).font(.system(size: 12, weight: item.id == model.selected ? .semibold : .regular)).lineLimit(1).truncationMode(.middle)
                        if hovered.value == item.id {
                            Button { model.close(item.id) } label: { Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).frame(width: 15, height: 15).contentShape(Rectangle()) }
                                .buttonStyle(.plain).accessibilityLabel("Close tab")
                        }
                    }
                    .foregroundStyle(text.opacity(item.id == model.selected ? 1 : 0.55))
                    .padding(.horizontal, 8)
                    .frame(width: each, height: 28)
                    .contentShape(Rectangle())
                    .onTapGesture { model.select(item.id) }
                    .onHover { hovered.value = $0 ? item.id : (hovered.value == item.id ? nil : hovered.value) }
                    .gesture(DragGesture(minimumDistance: 12).onEnded { d in
                        let from = model.items.firstIndex(of: item) ?? 0, steps = Int((d.translation.width / each).rounded())
                        model.move(from, min(max(from + steps, 0), model.items.count - 1))
                    })
                    .transition(.opacity)
                }
            }
            .animation(.spring(response: 0.32, dampingFraction: 0.86), value: model.items.map(\.id))
        }
        .frame(maxHeight: .infinity)
    }
}
