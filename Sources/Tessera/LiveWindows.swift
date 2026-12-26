import AppKit
import CoreGraphics
import TesseraCore

/// Tessera's own terminal and browser are real windows on the infinite desktop, not pictures. This tells them where to be.
@MainActor
final class LiveWindows {
    private struct Place: Equatable { var end: LiveLink.End, at: CGPoint, size: CGSize, zoom: CGFloat, visible: Bool }
    private struct Landing { var end: LiveLink.End, from: CGRect, to: CGRect, size: CGSize, t = 0.0, seconds: Double }
    private var link: LiveLink?
    private var places: [WindowID: Place] = [:], landings: [WindowID: Landing] = [:]
    /// The ones that answered, and whether they can be drawn smaller and bigger.
    private var answers: [WindowID: Bool] = [:]
    private let ticker = DisplayTicker()
    private var turn = 0
    /// One of them answered, so its picture isn't needed any more.
    var onReady: () -> Void = {}
    /// You moved or resized one by hand, from the top left of the main display.
    var onMoved: (WindowID, CGRect) -> Void = { _, _ in }
    var onLanded: () -> Void = {}

    init() { ticker.onTick = { [weak self] in self?.tick($0) } }

    var ids: Set<WindowID> { Set(places.keys) }
    func answered(_ id: WindowID) -> Bool { answers[id] != nil }
    /// Whether the window itself can be seen at this zoom, and the picture has to go.
    func shows(_ id: WindowID, zoom: CGFloat) -> Bool { answers[id].map { $0 || abs(zoom - 1) < 0.001 } ?? false }

    /// `at` counts from the top left of the main display.
    func place(_ id: WindowID, of end: LiveLink.End, at p: CGPoint, size: CGSize, zoom: CGFloat, visible: Bool) {
        if link == nil { link = LiveLink(.shell) { [weak self] all in MainActor.assumeIsolated { all.forEach { self?.heard($0) } } } }
        let new = Place(end: end, at: p, size: size, zoom: abs(zoom - 1) < 0.001 ? 1 : zoom, visible: visible)
        guard places[id] != new else { return }
        // An app that isn't running, or is from before this was possible, stays a picture.
        guard send(id, new) else { return }
        places[id] = new
        // The last one has to arrive, even if the one before it was lost in a hurry.
        turn += 1
        let mine = turn
        after(0.12) { [weak self] in
            guard let self, mine == self.turn, self.landings.isEmpty else { return }
            for (id, p) in self.places { self.send(id, p) }
        }
    }

    @discardableResult
    private func send(_ id: WindowID, _ p: Place) -> Bool { link?.send(.place(id: id, pid: getpid(), at: p.at, size: p.size, zoom: p.zoom, visible: p.visible), to: p.end) ?? false }

    /// Flies there together with the pictures, and is a normal window again.
    func land(_ homes: [WindowID: CGRect], seconds: Double) {
        guard !places.isEmpty else { return }
        turn += 1
        for (id, p) in places {
            guard p.visible, shows(id, zoom: p.zoom), let home = homes[id], seconds > 0 else { free(id, homes[id]); continue }
            landings[id] = Landing(end: p.end, from: CGRect(x: p.at.x, y: p.at.y, width: p.size.width * p.zoom, height: p.size.height * p.zoom), to: home, size: p.size, seconds: seconds)
        }
        if landings.isEmpty { onLanded() } else { ticker.start() }
    }

    func release() {
        turn += 1
        ticker.stop()
        landings = [:]
        guard !places.isEmpty else { return }
        for id in Array(places.keys) { free(id, nil) }
        onLanded()
    }

    /// The window is closed.
    func forget(_ id: WindowID) { places[id] = nil; answers[id] = nil; landings[id] = nil }

    private func free(_ id: WindowID, _ home: CGRect?) {
        if let end = places[id]?.end { link?.send(.free(id: id, home: home), to: end) }
        forget(id)
    }

    private func tick(_ seconds: Double) {
        for (id, var l) in landings {
            l.t = min(l.t + seconds / l.seconds, 1)
            landings[id] = l
            guard l.t < 1 else { free(id, l.to); continue }
            let e = CGFloat(1 - pow(1 - l.t, 3))
            func way(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * e }
            let zoom = answers[id] == true ? way(l.from.width, l.to.width) / max(l.size.width, 1) : 1
            send(id, Place(end: l.end, at: CGPoint(x: way(l.from.minX, l.to.minX), y: way(l.from.minY, l.to.minY)), size: l.size, zoom: zoom, visible: true))
        }
        if landings.isEmpty { ticker.stop(); onLanded() }
    }

    private func heard(_ m: LiveMessage) {
        switch m {
        case .ready(let id, let scales):
            guard places[id] != nil else { return }
            answers[id] = scales
            onReady()
        case .moved(let id, let r):
            guard var p = places[id], landings[id] == nil else { return }
            p.at = r.origin
            p.size = r.size
            places[id] = p
            onMoved(id, r)
        case .place, .free: break
        }
    }
}
