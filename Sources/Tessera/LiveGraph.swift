import AppKit
import CoreGraphics
import QuartzCore
import SwiftUI

/// A line that moves to the left as time goes by. Core Animation does the moving, so it's smooth and costs almost nothing.
struct LiveGraph: NSViewRepresentable {
    enum Second { case dashed, filled }

    let values: [Double]
    var others: [Double] = []
    var second = Second.dashed
    /// The value at the upper edge.
    var top = 1.0
    let color: NSColor
    let tick: Int
    /// Seconds between two values. 0 stands still.
    let interval: Double
    /// How many values fit from edge to edge.
    var steps: CGFloat = 60
    var grid = true
    var radius: CGFloat = 8

    func makeNSView(context: Context) -> GraphSurface { GraphSurface(frame: .zero) }
    func updateNSView(_ v: GraphSurface, context: Context) { v.show(self) }
}

final class GraphSurface: NSView {
    /// Holds everything and cuts it off at the border. AppKit decides about the view's own layer, and there it lets things stick out.
    private let box = CALayer()
    private let moving = CALayer(), columns = CAShapeLayer(), levels = CAShapeLayer(), fill = CAShapeLayer(), line = CAShapeLayer(), otherFill = CAShapeLayer(), other = CAShapeLayer()
    private var graph: LiveGraph?

    override init(frame: NSRect) {
        super.init(frame: frame)
        let root = CALayer()
        layer = root
        wantsLayer = true
        clipsToBounds = true
        root.addSublayer(box)
        box.masksToBounds = true
        box.borderWidth = 1
        box.addSublayer(levels)
        box.addSublayer(moving)
        for l in [columns, fill, otherFill, line, other] { moving.addSublayer(l) }
        for l in [columns, levels, line, other] { l.fillColor = nil }
        columns.lineWidth = 1
        levels.lineWidth = 1
        line.lineWidth = 1.6
        line.lineJoin = .round
        other.lineWidth = 1.2
        other.lineJoin = .round
    }
    required init?(coder: NSCoder) { super.init(coder: coder) }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        draw(moves: false)
    }

    func show(_ g: LiveGraph) {
        let moves = graph.map { $0.tick != g.tick } ?? false
        graph = g
        draw(moves: moves && g.interval > 0)
    }

    private func draw(moves: Bool) {
        guard let g = graph, bounds.width > 4, bounds.height > 4 else { return }
        let w = bounds.width, h = bounds.height, step = w / g.steps, every = max(Int(g.steps / 20), 1), scale = window?.backingScaleFactor ?? 2
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        moving.frame = bounds
        box.frame = bounds
        box.cornerRadius = g.radius
        box.borderColor = g.color.withAlphaComponent(0.55).cgColor
        for l in [columns, levels, fill, line, otherFill, other] { l.frame = bounds; l.contentsScale = scale }

        levels.isHidden = !g.grid
        columns.isHidden = !g.grid
        if g.grid {
            let across = CGMutablePath(), up = CGMutablePath()
            for i in 1..<10 { let y = (h * CGFloat(i) / 10).rounded() + 0.5; across.move(to: CGPoint(x: 0, y: y)); across.addLine(to: CGPoint(x: w, y: y)) }
            // The upright lines travel with the values.
            var x = w - CGFloat(g.tick % every) * step
            while x > -step { up.move(to: CGPoint(x: x, y: 0)); up.addLine(to: CGPoint(x: x, y: h)); x -= step * CGFloat(every) }
            levels.path = across
            columns.path = up
            levels.strokeColor = g.color.withAlphaComponent(0.13).cgColor
            columns.strokeColor = g.color.withAlphaComponent(0.13).cgColor
        }

        func paths(_ all: [Double]) -> (line: CGPath, area: CGPath)? {
            guard all.count > 1 else { return nil }
            let l = CGMutablePath(), n = all.count
            func point(_ i: Int) -> CGPoint { CGPoint(x: w - CGFloat(n - 1 - i) * step, y: 1 + (h - 3) * CGFloat(min(max(all[i] / max(g.top, 0.000001), 0), 1))) }
            l.move(to: point(0))
            for i in 1..<n { l.addLine(to: point(i)) }
            let a = CGMutablePath()
            a.addPath(l)
            a.addLine(to: CGPoint(x: point(n - 1).x, y: 0))
            a.addLine(to: CGPoint(x: point(0).x, y: 0))
            a.closeSubpath()
            return (l, a)
        }
        let first = paths(g.values), second = paths(g.others)
        line.path = first?.line
        fill.path = first?.area
        line.strokeColor = g.color.cgColor
        fill.fillColor = g.color.withAlphaComponent(0.2).cgColor
        other.path = second?.line
        other.strokeColor = g.color.withAlphaComponent(0.85).cgColor
        other.lineDashPattern = g.second == .dashed ? [4, 3] : nil
        otherFill.path = g.second == .filled ? second?.area : nil
        otherFill.fillColor = g.color.withAlphaComponent(0.3).cgColor
        CATransaction.commit()

        guard moves else { return }
        let slide = CABasicAnimation(keyPath: "transform.translation.x")
        slide.fromValue = step
        slide.toValue = 0
        slide.duration = g.interval
        slide.timingFunction = CAMediaTimingFunction(name: .linear)
        moving.add(slide, forKey: "slide")
    }
}
