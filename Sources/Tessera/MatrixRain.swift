import AppKit
import CoreGraphics
import QuartzCore
import TesseraCore

/// Falling letters, like cmatrix in a terminal. Each column is a strip of letters that stands still and a light that
/// runs down behind it, so Core Animation does all the work and the processor rests.
@MainActor
final class MatrixRain {
    let layer = CALayer()
    private var key = ""
    private static let letters = Array("ﾊﾐﾋｰｳｼﾅﾓﾆｻﾜﾂｵﾘｱﾎﾃﾏｹﾒｴｶｷﾑﾕﾗｾﾈｽﾀﾇﾍ0123456789:.=*+-<>¦")

    func apply(theme: Theme, size: CGSize, scale: CGFloat, on: Bool) {
        let new = on ? "\(size) \(scale) \(theme.accentA) \(theme.text)" : ""
        guard new != key else { return }
        key = new
        layer.sublayers?.forEach { $0.removeFromSuperlayer() }
        guard on, size.width > 1, size.height > 1 else { return }
        let step: CGFloat = 17, font = NSFont.monospacedSystemFont(ofSize: 14, weight: .bold), rows = Int(size.height / step) + 2, columns = Int(size.width / step) + 1
        let light = [theme.accentA.withAlphaComponent(0), theme.accentA.withAlphaComponent(0.25), theme.accentA.withAlphaComponent(0.9), theme.text, theme.text.withAlphaComponent(0)].map(\.cgColor)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for c in 0..<columns {
            let column = CALayer(), letters = CATextLayer(), glow = CAGradientLayer(), frame = CGRect(x: CGFloat(c) * step, y: 0, width: step, height: size.height)
            column.frame = frame
            letters.frame = CGRect(origin: .zero, size: frame.size)
            letters.contentsScale = scale
            letters.alignmentMode = .center
            letters.isWrapped = true
            let line = NSMutableParagraphStyle()
            line.minimumLineHeight = step
            line.maximumLineHeight = step
            line.alignment = .center
            let text = (0..<rows).map { _ in String(Self.letters.randomElement() ?? "0") }.joined(separator: "\n")
            letters.string = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.white, .paragraphStyle: line])
            // Layers count from the bottom: the bright end of the light is the lower one.
            let long = size.height * CGFloat.random(in: 0.3...0.75)
            glow.frame = CGRect(x: 0, y: 0, width: step, height: long)
            glow.startPoint = CGPoint(x: 0.5, y: 1)
            glow.endPoint = CGPoint(x: 0.5, y: 0)
            glow.colors = light
            glow.locations = [0, 0.35, 0.93, 0.985, 1]
            column.addSublayer(glow)
            column.mask = letters
            layer.addSublayer(column)
            let fall = CABasicAnimation(keyPath: "position.y")
            fall.fromValue = size.height + long / 2
            fall.toValue = -long / 2
            fall.duration = Double.random(in: 4...11)
            fall.repeatCount = .infinity
            // Somewhere on its way already.
            fall.timeOffset = Double.random(in: 0...fall.duration)
            fall.isRemovedOnCompletion = false
            glow.add(fall, forKey: "fall")
        }
        layer.opacity = 0.85
        CATransaction.commit()
    }

    func setAsleep(_ s: Bool) {
        guard !key.isEmpty, (layer.speed == 0) != s else { return }
        if s {
            layer.timeOffset = layer.convertTime(CACurrentMediaTime(), from: nil)
            layer.speed = 0
        } else {
            let stopped = layer.timeOffset
            layer.speed = 1
            layer.timeOffset = 0
            layer.beginTime = 0
            layer.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) - stopped
        }
    }
}
