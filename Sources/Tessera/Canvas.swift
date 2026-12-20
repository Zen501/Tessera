import AppKit
import Combine
import NewDockKit
import SwiftUI
import TesseraCore

/// Glides the infinite desktop to where it should be. While you scroll it's simply there at once.
@MainActor
final class CameraMotion {
    private let ticker = DisplayTicker()
    private var now = CGPoint.zero, goal = CGPoint.zero
    private var spring: RectSpring?
    var style: SpringStyle?
    var onMove: (CGPoint) -> Void = { _ in }

    init() { ticker.onTick = { [weak self] in self?.tick($0) } }

    func go(to p: CGPoint, animated: Bool) {
        goal = p
        guard animated, style != nil, hypot(p.x - now.x, p.y - now.y) > 1 else {
            spring = nil
            ticker.stop()
            now = p
            onMove(p)
            return
        }
        // The same spring as the windows, so they and the desktop move as one.
        func rect(_ c: CGPoint) -> CGRect { CGRect(x: c.x, y: c.y, width: 1, height: 1) }
        if spring == nil { spring = RectSpring(from: rect(now), to: rect(p)) } else { spring?.target = rect(p) }
        ticker.start()
    }

    private func tick(_ seconds: Double) {
        guard var s = spring, let style else { ticker.stop(); return }
        let arrived = s.advance(seconds, style)
        spring = arrived ? nil : s
        now = arrived ? goal : s.rect.origin
        onMove(now)
        if arrived { ticker.stop() }
    }
}

struct MapItem: Identifiable, Equatable {
    var id: WindowID
    var pid: pid_t
    var title = ""
    /// In screens: 0...1 is what you see now.
    var rect: CGRect
}

/// A small map of the infinite desktop. It shows up while you move, and a click goes there.
struct MapView: View {
    static let size = CGSize(width: 232, height: 150)
    @ObservedObject var model: ShellModel
    let go: (CGPoint) -> Void
    private var look: Look { model.look }

    var body: some View {
        GeometryReader { g in
            let f = fit(g.size)
            ZStack(alignment: .topLeading) {
                ForEach(model.map) { w in
                    let r = f.place(w.rect)
                    RoundedRectangle(cornerRadius: 4, style: .continuous).fill(look.text.opacity(w.pid == model.focusedPid ? 0.34 : 0.18))
                        .overlay {
                            let side = min(r.width, r.height, 20)
                            if side > 7 { Image(nsImage: model.icon(path: nil, pid: w.pid)).resizable().frame(width: side, height: side) }
                        }
                        .frame(width: max(r.width, 3), height: max(r.height, 3)).offset(x: r.minX, y: r.minY)
                }
                let v = f.place(CGRect(x: 0, y: 0, width: 1, height: 1))
                RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(look.accent, lineWidth: 2)
                    .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(look.accent.opacity(0.12)))
                    .frame(width: v.width, height: v.height).offset(x: v.minX, y: v.minY)
            }
            .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onEnded { e in
                go(CGPoint(x: (e.location.x - f.origin.x) / f.scale.width, y: (e.location.y - f.origin.y) / f.scale.height))
            })
        }
        .padding(10)
        .panel(look, radius: 16)
        .opacity(model.showsMap ? 1 : 0)
        .scaleEffect(model.showsMap ? 1 : 0.92)
        .animation(model.animates ? .easeOut(duration: 0.22) : nil, value: model.showsMap)
        .accessibilityLabel(L("Map of the desktop"))
    }

    private struct Fit {
        var origin: CGPoint, scale: CGSize
        func place(_ r: CGRect) -> CGRect { CGRect(x: origin.x + r.minX * scale.width, y: origin.y + r.minY * scale.height, width: r.width * scale.width, height: r.height * scale.height) }
    }

    /// Everything, the screen included, with the proportions of the display.
    private func fit(_ size: CGSize) -> Fit {
        let all = model.map.map(\.rect).reduce(CGRect(x: 0, y: 0, width: 1, height: 1)) { $0.union($1) }
        let shape = model.mapShape, w = all.width * shape, h = all.height
        let k = min(size.width / max(w, 0.01), size.height / max(h, 0.01)), scale = CGSize(width: k * shape, height: k)
        return Fit(origin: CGPoint(x: (size.width - all.width * scale.width) / 2 - all.minX * scale.width, y: (size.height - all.height * scale.height) / 2 - all.minY * scale.height), scale: scale)
    }
}
