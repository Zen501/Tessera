import AppKit
import ApplicationServices
import CoreGraphics
import TesseraCore

/// Moves windows with springs, in step with the display. At most one request per window is in flight,
/// so slow apps skip frames instead of building up a backlog.
@MainActor
final class Mover {
    enum Step { case move, resize, settle }
    private struct Request { var proxy: AppProxy, element: AXUIElement, rect: CGRect, step: Step }
    private struct Motion {
        var spring: RectSpring
        /// For apps that are slow to redraw: the size they keep until they arrive.
        var held: CGSize?
    }

    private var motions: [WindowID: Motion] = [:]
    private var handles: [WindowID: (AppProxy, AXUIElement)] = [:]
    private var inFlight: Set<WindowID> = []
    private var waiting: [WindowID: Request] = [:]
    private var sentSize: [WindowID: CGSize] = [:]
    /// How long each app takes to answer, in seconds, averaged.
    private var cost: [pid_t: Double] = [:]
    private let ticker = DisplayTicker()

    /// nil turns animation off.
    var style: SpringStyle?
    /// Every intermediate frame, for the border to follow.
    var onFrame: ((WindowID, CGRect) -> Void)?
    /// Where the window actually ended up; some apps have minimum sizes or snap to a text grid.
    var onSettled: ((WindowID, CGRect) -> Void)?

    init() { ticker.onTick = { [weak self] in self?.tick($0) } }

    func isMoving(_ id: WindowID) -> Bool { motions[id] != nil || inFlight.contains(id) || waiting[id] != nil }

    func move(_ id: WindowID, _ proxy: AppProxy, _ element: AXUIElement, from: CGRect?, to: CGRect, animated: Bool) {
        handles[id] = (proxy, element)
        guard animated, style != nil, let from, !from.isClose(to: to, tolerance: 1) else {
            motions[id] = nil
            onFrame?(id, to)
            send(id, Request(proxy: proxy, element: element, rect: to, step: .settle))
            return
        }
        // A window already on its way keeps its speed and just changes direction.
        var motion = motions[id] ?? Motion(spring: RectSpring(from: from, to: to))
        motion.spring.target = to
        let heavy = (cost[proxy.pid] ?? 0) > 0.022
        let now = motion.spring.rect
        motion.held = heavy ? CGSize(width: min(now.width, to.width), height: min(now.height, to.height)) : nil
        motions[id] = motion
        ticker.start()
    }

    /// Moves at once and doesn't ask where the window ended up: used while dragging.
    func nudge(_ id: WindowID, _ proxy: AppProxy, _ element: AXUIElement, to: CGRect) {
        handles[id] = (proxy, element)
        motions[id] = nil
        onFrame?(id, to)
        send(id, Request(proxy: proxy, element: element, rect: to, step: step(id, to.size)))
    }

    func forget(_ id: WindowID) {
        motions[id] = nil
        waiting[id] = nil
        handles[id] = nil
        sentSize[id] = nil
    }

    /// Resizing is the expensive part, so it's only asked for when the size really changes.
    private func step(_ id: WindowID, _ size: CGSize) -> Step { sentSize[id] == size ? .move : .resize }

    private func tick(_ seconds: Double) {
        guard let style else { motions = [:]; ticker.stop(); return }
        for (id, var m) in motions {
            guard let (proxy, element) = handles[id] else { motions[id] = nil; continue }
            let arrived = m.spring.advance(seconds, style)
            motions[id] = arrived ? nil : m
            let rect = m.spring.rect.rounded()
            onFrame?(id, rect)
            if arrived { send(id, Request(proxy: proxy, element: element, rect: rect, step: .settle)); continue }
            let frame = m.held.map { CGRect(origin: rect.origin, size: $0) } ?? rect
            send(id, Request(proxy: proxy, element: element, rect: frame, step: step(id, frame.size)))
        }
        if motions.isEmpty { ticker.stop() }
    }

    private func send(_ id: WindowID, _ r: Request) {
        if inFlight.contains(id) { waiting[id] = r; return }
        inFlight.insert(id)
        sentSize[id] = r.rect.size
        let element = UncheckedBox(r.element), proxy = r.proxy, rect = r.rect, step = r.step
        proxy.queue.async {
            let start = ProcessInfo.processInfo.systemUptime
            let actual = proxy.place(element.value, at: rect, step: step)
            let took = ProcessInfo.processInfo.systemUptime - start
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    if step == .resize { self.cost[proxy.pid] = (self.cost[proxy.pid] ?? took) * 0.8 + took * 0.2 }
                    self.finished(id, step == .settle ? (actual ?? rect) : nil)
                }
            }
        }
    }

    private func finished(_ id: WindowID, _ settled: CGRect?) {
        inFlight.remove(id)
        if var next = waiting.removeValue(forKey: id) {
            // The size it was queued with may have been sent in the meantime, or not at all.
            if next.step != .settle { next.step = step(id, next.rect.size) }
            send(id, next)
        } else if let settled, motions[id] == nil { onSettled?(id, settled) }
    }
}

/// Carries a value the compiler can't prove is thread-safe. AXUIElement is.
struct UncheckedBox<T>: @unchecked Sendable {
    let value: T
    init(_ value: T) { self.value = value }
}
