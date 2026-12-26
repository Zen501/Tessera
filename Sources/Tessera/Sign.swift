import CoreGraphics
import NewDockKit
import SwiftUI

/// Tessera's sign: a Mac window made of tiles. The icon file was drawn with the same numbers.
/// With `moves` the tiles change places now and then, like windows do.
struct SignView: View {
    let size: CGFloat
    var moves = false

    private static func color(_ c: Int) -> Color { Color(nsColor: Theme.color(c)) }
    /// Where the split between left and right and the one between top and bottom are, and which tile is the tall one.
    private static let layouts: [(x: CGFloat, y: CGFloat, tall: Int)] = [(0.5, 0.5, 0), (0.64, 0.36, 0), (0.36, 0.6, 1), (0.5, 0.5, 2)]

    var body: some View {
        let height = size * 0.857, small = size < 40, gap = size * (small ? 0.061 : 0.046), bar = size * (small ? 0.178 : 0.154)
        VStack(spacing: gap) {
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: size * 0.061, style: .continuous).fill(Self.color(0xC9DCF3))
                if !small {
                    HStack(spacing: size * 0.036) {
                        ForEach([0xD9657B, 0xD69A45, 0x5F7C9E], id: \.self) { c in Circle().fill(Self.color(c)).frame(width: size * 0.06, height: size * 0.06) }
                    }
                    .padding(.leading, size * 0.066)
                }
            }
            .frame(height: bar)
            TimelineView(.animation(minimumInterval: 3.2, paused: !moves)) { t in
                tiles(CGSize(width: size, height: height - bar - gap), gap, moves ? Int(t.date.timeIntervalSinceReferenceDate / 3.2) % Self.layouts.count : 0)
            }
        }
        .frame(width: size, height: height)
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityHidden(true)
    }

    private func tiles(_ room: CGSize, _ gap: CGFloat, _ step: Int) -> some View {
        let l = Self.layouts[step], colors = [0x7F9CC0, 0xFFD9A0, 0x4F6A8C]
        let left = (room.width - gap) * l.x, right = room.width - gap - left, top = (room.height - gap) * l.y, low = room.height - gap - top
        return ZStack(alignment: .topLeading) {
            ForEach(0..<3, id: \.self) { i in
                // The tall one is on the left, the other two share the right side.
                let place = (i - l.tall + 3) % 3
                let r = place == 0 ? CGRect(x: 0, y: 0, width: left, height: room.height) : place == 1 ? CGRect(x: left + gap, y: 0, width: right, height: top) : CGRect(x: left + gap, y: top + gap, width: right, height: low)
                RoundedRectangle(cornerRadius: size * 0.071, style: .continuous).fill(Self.color(colors[i])).frame(width: r.width, height: r.height).offset(x: r.minX, y: r.minY)
            }
        }
        .frame(width: room.width, height: room.height, alignment: .topLeading)
        .animation(.spring(response: 0.7, dampingFraction: 0.78), value: step)
    }
}

/// The dark ground of the icon.
struct SignGround: View {
    var body: some View {
        LinearGradient(colors: [Color(nsColor: Theme.color(0x1F2A3A)), Color(nsColor: Theme.color(0x0E141D))], startPoint: .top, endPoint: .bottom).accessibilityHidden(true)
    }
}

/// The app icon, for the top of the bar.
struct SignIcon: View {
    let size: CGFloat
    var moves = false

    var body: some View {
        ZStack {
            SignGround()
            SignView(size: size * 0.68, moves: moves)
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.26, style: .continuous))
    }
}

/// What's at the start of the bar: a picture of your own, or else `usual`.
struct BarIcon: View {
    @ObservedObject var model: ShellModel
    @ObservedObject var picture: FetchPictureModel
    let usual: AnyView
    var size: CGFloat = 30

    var body: some View {
        let round = model.config.bool("bar:logo_round")
        Group {
            if let p = picture.picture {
                PictureView(picture: p, plays: model.animates, fills: round).frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: round ? size / 2 : size * 0.18, style: .continuous))
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
            } else { usual }
        }
        .onAppear { picture.refresh() }
    }

    static func choose(_ model: ShellModel) { model.barPicture.choose { model.notify($0, $1, symbol: "exclamationmark.triangle.fill") } }

    static func menu(_ model: ShellModel) -> [MenuEntry] {
        var all = [MenuEntry("Choose logo…", symbol: "photo") { choose(model) }]
        if model.barPicture.picture != nil {
            let round = model.config.bool("bar:logo_round")
            all.append(MenuEntry("Round logo", symbol: round ? "checkmark.circle.fill" : "circle") { model.setOption("bar:logo_round", round ? "false" : "true") })
            all.append(MenuEntry("Use default", symbol: "arrow.uturn.backward") { model.barPicture.remove() })
        }
        return all + [.separator, MenuEntry("About this Mac", symbol: "laptopcomputer") { model.openThisMac() }, MenuEntry("Bar settings…", symbol: "gearshape") { model.settingsTab = "panels"; model.perform(.settings) }]
    }
}
