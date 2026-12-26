import AppKit
import Combine
import CoreGraphics
import NewDockKit
import ScreenCaptureKit
import SwiftUI
import TesseraCore

/// Small pictures of windows, for the zoomed-out desktop. Only if Screen Recording is allowed already; it's never asked for here.
@MainActor
final class Snapshots: ObservableObject {
    @Published private(set) var pictures: [WindowID: CGImage] = [:]

    /// One window, as it looks now, even when something covers it.
    nonisolated static func picture(of id: WindowID, width: CGFloat) async -> CGImage? {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false), let w = content.windows.first(where: { $0.windowID == id }) else { return nil }
        return await shoot(w, width: width)
    }
    nonisolated static func shoot(_ w: SCWindow, width: CGFloat) async -> CGImage? {
        let c = SCStreamConfiguration(), k = min(width / max(w.frame.width, 1), 2)
        c.width = max(Int(w.frame.width * k), 2)
        c.height = max(Int(w.frame.height * k), 2)
        c.showsCursor = false
        // Only the window itself, so the picture fits exactly on it.
        c.ignoreShadowsSingleWindow = true
        return try? await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: w), configuration: c)
    }

    func take(_ ids: [WindowID]) {
        pictures = pictures.filter { ids.contains($0.key) }
        guard CGPreflightScreenCaptureAccess() else { return }
        Task { [weak self] in
            guard let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false) else { return }
            for w in content.windows where ids.contains(w.windowID) {
                guard let image = await Self.shoot(w, width: 900) else { continue }
                self?.pictures[w.windowID] = image
            }
        }
    }
}

/// The whole infinite desktop at once. Click a window to go to it, drag it to put it somewhere else.
struct ZoomedOut: View {
    @ObservedObject var model: ShellModel
    @StateObject private var shots = Snapshots()
    @StateObject private var open = Local(false)
    @StateObject private var carried = Local<(id: WindowID, by: CGSize)?>(nil)
    private var look: Look { model.look }

    var body: some View {
        GeometryReader { g in
            let f = fit(g.size)
            ZStack(alignment: .topLeading) {
                Color.black.opacity(open.value ? 0.45 : 0).onTapGesture { model.closeOverlays() }
                let here = f.place(CGRect(x: 0, y: 0, width: 1, height: 1))
                RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(look.accent.opacity(0.8), style: StrokeStyle(lineWidth: 2, dash: [8, 7]))
                    .frame(width: here.width, height: here.height).offset(x: here.minX, y: here.minY).allowsHitTesting(false)
                ForEach(model.map) { w in card(w, f.place(w.rect), f) }
                VStack {
                    Spacer()
                    Text(L("Click a window to go to it, or drag it somewhere else. Click beside them to stay.")).font(.system(size: 13, weight: .medium))
                        .padding(.horizontal, 18).padding(.vertical, 10).panel(look, radius: 18)
                }
                .frame(width: g.size.width).padding(.bottom, 30).allowsHitTesting(false)
            }
            // It starts at the size things really are and moves away from you.
            .scaleEffect(open.value ? 1 : near(f, g.size).by, anchor: near(f, g.size).from)
            .opacity(open.value ? 1 : 0)
        }
        .foregroundStyle(look.text)
        .onAppear { start() }
        .onChange(of: model.zoomedOut) { _, on in if on { start() } else { open.value = false } }
    }

    /// How much bigger the desktop really is, and the point that stays still while it shrinks from there.
    private func near(_ f: Fit, _ size: CGSize) -> (by: CGFloat, from: UnitPoint) {
        let k: CGFloat = min(size.width / max(f.scale.width, 1), 4)
        guard k > 1.01 else { return (1, .center) }
        let here = f.place(CGRect(x: 0, y: 0, width: 1, height: 1))
        let x: CGFloat = (here.midX * k - size.width / 2) / (k - 1), y: CGFloat = (here.midY * k - size.height / 2) / (k - 1)
        return (k, UnitPoint(x: x / max(size.width, 1), y: y / max(size.height, 1)))
    }

    private func start() {
        shots.take(model.map.map(\.id))
        withAnimation(model.animates ? .spring(response: 0.42, dampingFraction: 0.86) : nil) { open.value = true }
    }

    private struct Fit { var origin: CGPoint, scale: CGSize; func place(_ r: CGRect) -> CGRect { CGRect(x: origin.x + r.minX * scale.width, y: origin.y + r.minY * scale.height, width: r.width * scale.width, height: r.height * scale.height) } }
    private func fit(_ size: CGSize) -> Fit {
        let all = model.map.map(\.rect).reduce(CGRect(x: 0, y: 0, width: 1, height: 1)) { $0.union($1) }, shape = model.mapShape
        let k = min(size.width * 0.86 / (all.width * shape), size.height * 0.78 / all.height, size.height * 0.6), s = CGSize(width: k * shape, height: k)
        return Fit(origin: CGPoint(x: (size.width - all.width * s.width) / 2 - all.minX * s.width, y: (size.height - all.height * s.height) / 2 - all.minY * s.height), scale: s)
    }

    private func card(_ w: MapItem, _ r: CGRect, _ f: Fit) -> some View {
        let mine = carried.value?.id == w.id, by = mine ? carried.value?.by ?? .zero : .zero, corner = min(12, r.width / 6)
        return ZStack {
            if let image = shots.pictures[w.id] { Image(decorative: image, scale: 2).resizable() } else {
                look.base.opacity(0.92)
                VStack(spacing: 8) {
                    Image(nsImage: model.icon(path: nil, pid: w.pid)).resizable().frame(width: min(r.height * 0.42, 72), height: min(r.height * 0.42, 72))
                    if r.height > 90 { Text(w.title).font(.system(size: 12, weight: .medium)).lineLimit(1).padding(.horizontal, 8) }
                }
            }
        }
        .frame(width: max(r.width, 8), height: max(r.height, 8))
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: corner, style: .continuous).strokeBorder(w.pid == model.focusedPid ? look.accent : look.text.opacity(0.18), lineWidth: w.pid == model.focusedPid ? 2 : 1))
        .shadow(color: Color.black.opacity(0.4), radius: mine ? 26 : 14, x: 0, y: mine ? 16 : 8)
        .scaleEffect(mine ? 1.04 : 1)
        .offset(x: r.minX + by.width, y: r.minY + by.height)
        .gesture(DragGesture(minimumDistance: 4)
            .onChanged { e in carried.value = (w.id, e.translation) }
            .onEnded { e in
                let t = e.translation
                carried.value = nil
                model.placeWindow(w.id, w.rect.offsetBy(dx: t.width / f.scale.width, dy: t.height / f.scale.height))
            })
        .onTapGesture { model.closeOverlays(); model.reveal(w.id) }
        .popMenu {[
            MenuEntry("Go to it", symbol: "scope") { model.closeOverlays(); model.reveal(w.id) },
            MenuEntry("Close window", symbol: "xmark") { model.closeWindow(w.id) },
        ]}
        .accessibilityLabel(w.title)
    }
}
