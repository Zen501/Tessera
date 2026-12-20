import AppKit
import Combine
import NewDockKit
import SwiftUI
import TesseraCore

/// How loud and how bright, for the sliders at the edge of the screen.
@MainActor
final class LevelsModel: ObservableObject {
    @Published private(set) var volume: Double?
    @Published private(set) var muted = false
    /// nil on displays macOS can't dim. Then there's only the one slider.
    @Published private(set) var brightness: Double?
    private var display: UInt32 = 0
    private var holdUntil = Date.distantPast

    var count: Int { (volume == nil ? 0 : 1) + (brightness == nil ? 0 : 1) }

    func read(_ id: UInt32) {
        display = id
        // Not while you're dragging: the Mac answers a moment late.
        guard Date() > holdUntil else { return }
        let v = Volume.level, m = Volume.muted, b = Hardware.brightness(id)
        func near(_ a: Double?, _ b: Double?) -> Bool { (a == nil) == (b == nil) && abs((a ?? 0) - (b ?? 0)) < 0.004 }
        if !near(v, volume) { volume = v }
        if m != muted { muted = m }
        if !near(b, brightness) { brightness = b }
    }
    func setVolume(_ v: Double) {
        holdUntil = Date().addingTimeInterval(0.6)
        volume = v
        Volume.level = v
        if muted, v > 0 { muted = false; Volume.muted = false }
    }
    func toggleMute() { muted.toggle(); Volume.muted = muted }
    func setBrightness(_ v: Double) { holdUntil = Date().addingTimeInterval(0.6); brightness = v; Hardware.setBrightness(v, display) }
}

struct LevelsView: View {
    @ObservedObject var model: ShellModel
    @ObservedObject var levels: LevelsModel
    static func size(_ count: Int) -> CGSize { CGSize(width: 66, height: count > 1 ? 384 : 206) }
    private var look: Look { model.look }

    var body: some View {
        VStack(spacing: 16) {
            if let v = levels.volume {
                WaterSlider(look: look, value: levels.muted ? 0 : v, symbol: levels.muted || v == 0 ? "speaker.slash.fill" : v < 0.5 ? "speaker.wave.1.fill" : "speaker.wave.2.fill", name: "Volume", moves: model.animates,
                            tap: { levels.toggleMute() }) { levels.setVolume($0) }
            }
            if let b = levels.brightness {
                WaterSlider(look: look, value: b, symbol: b < 0.4 ? "sun.min.fill" : "sun.max.fill", name: "Brightness", moves: model.animates, tap: {}) { levels.setBrightness($0) }
            }
            if levels.count == 0 {
                Image(systemName: "speaker.slash").font(.system(size: 20, weight: .semibold)).foregroundStyle(look.accent)
                Text(L("Not supported")).font(.system(size: 11, weight: .medium)).multilineTextAlignment(.center)
            }
        }
        .padding(.vertical, 18).padding(.horizontal, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A tall glass: the level is water that sloshes when it changes, and a round knob floats on it.
struct WaterSlider: View {
    let look: Look
    let value: Double
    let symbol: String, name: String
    let moves: Bool
    let tap: () -> Void
    let set: (Double) -> Void
    @StateObject private var dragging = Local(false)
    @StateObject private var changed = Local(Date.distantPast)
    @StateObject private var showsNumber = Local(false)
    private static let knob: CGFloat = 36

    private var level: CGFloat { CGFloat(min(max(value, 0), 1)) }

    var body: some View {
        GeometryReader { g in glass(room: g.size.height - Self.knob) }
            .frame(width: 36)
            .onChange(of: value) { _, _ in moved() }
            .accessibilityElement(children: .ignore).accessibilityLabel(L(name)).accessibilityValue("\(Int(value * 100)) %")
            .accessibilityAdjustableAction { d in set(min(max(value + (d == .increment ? 0.06 : -0.06), 0), 1)) }
    }

    private func moved() {
        changed.value = Date()
        let mine = changed.value
        withAnimation(.easeOut(duration: 0.12)) { showsNumber.value = true }
        after(1.1) { if changed.value == mine { withAnimation(.easeOut(duration: 0.2)) { showsNumber.value = false } } }
    }

    private func glass(room: CGFloat) -> some View {
        let y: CGFloat = room * (1 - level), still = !moves || (!dragging.value && !showsNumber.value), drag = dragging.value
        return ZStack(alignment: .top) {
            Capsule().fill(look.accent.opacity(0.14))
            TimelineView(.animation(minimumInterval: 1.0 / 60, paused: still)) { t in water(t.date, y + Self.knob / 2) }.clipShape(Capsule())
            handle.offset(y: y)
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { e in pull(e, y, room) }.onEnded { _ in release() })
        .animation(moves ? .spring(response: drag ? 0.14 : 0.42, dampingFraction: drag ? 1 : 0.72) : nil, value: value)
    }

    private func water(_ now: Date, _ top: CGFloat) -> some View {
        let since: Double = max(now.timeIntervalSince(changed.value), 0), high: Double = moves ? 5 * exp(-since * 2.2) : 0
        return WaterShape(level: top, height: CGFloat(high), phase: now.timeIntervalSinceReferenceDate * 7).fill(look.accent.opacity(0.85))
    }

    private var handle: some View {
        ZStack {
            Circle().fill(look.text).shadow(color: Color.black.opacity(0.28), radius: 5, x: 0, y: 2)
            if showsNumber.value { Text("\(Int((level * 100).rounded()))").font(.system(size: 13, weight: .bold, design: .rounded)).monospacedDigit().transition(.opacity) }
            else { Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).transition(.opacity) }
        }
        .foregroundStyle(look.base)
        .frame(width: Self.knob, height: Self.knob)
        .scaleEffect(dragging.value ? 1.1 : 1)
    }

    private func pull(_ e: DragGesture.Value, _ y: CGFloat, _ room: CGFloat) {
        if !dragging.value {
            // A click on the knob itself mutes; the level only follows once you move.
            let onKnob = abs(e.startLocation.y - y - Self.knob / 2) < Self.knob / 2
            guard abs(e.translation.height) > 2 || !onKnob else { return }
            withAnimation(FrameMotion.open) { dragging.value = true }
        }
        let part: CGFloat = (e.location.y - Self.knob / 2) / max(room, 1)
        set(Double(1 - min(max(part, 0), 1)))
    }
    private func release() { if dragging.value { withAnimation(FrameMotion.open) { dragging.value = false } } else { tap() } }
}

/// Water up to `level` from the top, with small waves.
struct WaterShape: Shape {
    var level: CGFloat
    let height: CGFloat
    let phase: Double
    var animatableData: CGFloat { get { level } set { level = newValue } }

    func path(in r: CGRect) -> Path {
        Path { p in
            p.move(to: CGPoint(x: r.minX, y: r.maxY))
            for i in 0...12 {
                let x = CGFloat(i) / 12
                p.addLine(to: CGPoint(x: r.minX + r.width * x, y: r.minY + level + height * CGFloat(sin(phase + Double(x) * 5.2))))
            }
            p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
            p.closeSubpath()
        }
    }
}

/// Tessera's own little drop. It keeps you company in the power menu until you put your own picture or GIF there.
struct DropPet: View {
    let look: Look
    let moves: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !moves)) { t in
            let s = moves ? t.date.timeIntervalSinceReferenceDate : 0, bob = sin(s * 2.4), blink = s.truncatingRemainder(dividingBy: 3.7) > 3.55
            ZStack {
                Ellipse().fill(Color.black.opacity(0.16)).frame(width: 40 + 5 * bob, height: 7).offset(y: 34)
                ZStack {
                    DropBody().fill(look.sweep)
                    Ellipse().fill(Color.white.opacity(0.45)).frame(width: 9, height: 15).rotationEffect(.degrees(24)).offset(x: -13, y: 2)
                    HStack(spacing: 15) { ForEach(0..<2, id: \.self) { _ in Capsule().fill(look.onAccent).frame(width: 5.5, height: blink ? 1.5 : 9) } }.offset(x: CGFloat(sin(s * 0.7)) * 2, y: 13)
                    Smile().stroke(look.onAccent, style: StrokeStyle(lineWidth: 2, lineCap: .round)).frame(width: 9, height: 4).offset(x: CGFloat(sin(s * 0.7)) * 2, y: 22)
                }
                .frame(width: 54, height: 66)
                .scaleEffect(x: 1 + 0.04 * bob, y: 1 - 0.04 * bob, anchor: .bottom)
                .offset(y: -3 * abs(bob))
            }
        }
        .accessibilityHidden(true)
    }
}

private struct DropBody: Shape {
    func path(in r: CGRect) -> Path {
        Path { p in
            let w = r.width, c = CGPoint(x: r.midX, y: r.maxY - w / 2)
            p.move(to: CGPoint(x: r.midX, y: r.minY))
            p.addCurve(to: CGPoint(x: r.maxX, y: c.y), control1: CGPoint(x: r.midX + w * 0.1, y: r.minY + w * 0.3), control2: CGPoint(x: r.maxX, y: c.y - w * 0.36))
            p.addCurve(to: CGPoint(x: r.midX, y: r.maxY), control1: CGPoint(x: r.maxX, y: c.y + w * 0.28), control2: CGPoint(x: r.midX + w * 0.28, y: r.maxY))
            p.addCurve(to: CGPoint(x: r.minX, y: c.y), control1: CGPoint(x: r.midX - w * 0.28, y: r.maxY), control2: CGPoint(x: r.minX, y: c.y + w * 0.28))
            p.addCurve(to: CGPoint(x: r.midX, y: r.minY), control1: CGPoint(x: r.minX, y: c.y - w * 0.36), control2: CGPoint(x: r.midX - w * 0.1, y: r.minY + w * 0.3))
            p.closeSubpath()
        }
    }
}

private struct Smile: Shape {
    func path(in r: CGRect) -> Path {
        Path { p in
            p.move(to: CGPoint(x: r.minX, y: r.minY))
            p.addCurve(to: CGPoint(x: r.maxX, y: r.minY), control1: CGPoint(x: r.minX + r.width * 0.25, y: r.maxY), control2: CGPoint(x: r.maxX - r.width * 0.25, y: r.maxY))
        }
    }
}
