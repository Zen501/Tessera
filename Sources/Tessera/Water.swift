import CoreGraphics
import NewDockKit
import SwiftUI
import TesseraCore

/// The surface of water: two slow waves on top of each other.
struct WaveShape: Shape {
    /// 0 is empty, 1 is full.
    var level: CGFloat
    var height: CGFloat
    var phase: Double

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(level, height) }
        set { level = newValue.first; height = newValue.second }
    }
    func path(in r: CGRect) -> Path {
        let top = r.maxY - r.height * min(max(level, 0), 1), steps = max(Int(r.width / 6), 8)
        // Flat at the very bottom and top, so nothing sticks out.
        let calm = height * min(max(min(level, 1 - level) * 12, 0), 1)
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.maxY))
        for i in 0...steps {
            let u = Double(i) / Double(steps)
            let y = sin(u * 2 * .pi * 1.3 + phase) * 0.65 + sin(u * 2 * .pi * 2.1 - phase * 0.7) * 0.35
            p.addLine(to: CGPoint(x: r.minX + r.width * CGFloat(u), y: top + calm * CGFloat(y)))
        }
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        p.closeSubpath()
        return p
    }
}

/// Water that rises with the song. It only moves while something plays.
struct WaterFill: View {
    let look: Look
    let level: Double
    let moves: Bool
    var height: CGFloat = 7
    var strength = 0.2

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !moves)) { t in
            let phase = t.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 6283)
            ZStack {
                WaveShape(level: CGFloat(level), height: height, phase: phase * 1.1 + 2).fill(look.accent.opacity(strength * 0.6))
                WaveShape(level: CGFloat(level) * 0.97, height: height * 0.8, phase: -phase * 0.9).fill(look.accent.opacity(strength))
            }
        }
        .animation(.linear(duration: 0.3), value: level)
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// The front of a stream: its edge moves a little.
private struct StreamShape: Shape {
    var part: CGFloat
    var phase: Double
    var animatableData: CGFloat { get { part } set { part = newValue } }
    func path(in r: CGRect) -> Path {
        let x = r.minX + r.width * part, soft = min(r.height * 0.45, r.width * part)
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addLine(to: CGPoint(x: x - soft, y: r.minY))
        let swing = CGFloat(sin(phase)) * soft * 0.4
        p.addCurve(to: CGPoint(x: x - soft, y: r.maxY), control1: CGPoint(x: x + soft * 0.4 + swing, y: r.minY), control2: CGPoint(x: x + soft * 0.4 - swing, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
        p.closeSubpath()
        return p
    }
}

/// How far the song is. Drag it to go somewhere else, if the player allows that.
struct WaterBar: View {
    let look: Look
    let part: Double
    let moves: Bool
    var seek: ((Double) -> Void)?
    @StateObject private var held = Local<Double?>(nil)
    @StateObject private var over = Local(false)

    var body: some View {
        let thick: CGFloat = seek != nil && (over.value || held.value != nil) ? 10 : 7
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(look.text.opacity(0.13))
                TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !moves)) { t in
                    StreamShape(part: CGFloat(held.value ?? part), phase: t.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 6283) * 3).fill(look.sweep)
                }
                .clipShape(Capsule())
            }
            .frame(height: thick).frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { d in if seek != nil { held.value = min(max(Double(d.location.x / max(g.size.width, 1)), 0), 1) } }
                .onEnded { _ in if let h = held.value { seek?(h) }; held.value = nil })
        }
        .frame(height: 18)
        .onHover { over.value = $0 }
        .animation(FrameMotion.move, value: thick)
        .animation(held.value == nil ? .linear(duration: 0.25) : nil, value: part)
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityElement(children: .ignore).accessibilityLabel(L("Position in the song")).accessibilityValue("\(Int(part * 100))%")
    }
}

/// Things in a column come in one after the other, like water running down.
struct Pour: ViewModifier {
    let shown: Bool
    let index: Int
    let animates: Bool
    var from: CGFloat = -40
    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(x: shown ? 0 : from)
            .scaleEffect(shown ? 1 : 0.94)
            .animation(animates ? .spring(response: 0.62, dampingFraction: 0.72).delay(shown ? 0.07 * Double(index) + 0.08 : 0) : nil, value: shown)
    }
}
