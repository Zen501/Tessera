#if canImport(ImageIO) && canImport(QuartzCore)
import CoreGraphics
import Foundation
import ImageIO
import QuartzCore

/// A picture that may move. GIFs, and PNGs and WebPs with several frames, play as they were made.
public struct AnimatedPicture: @unchecked Sendable {
    public let frames: [CGImage]
    /// Seconds per frame.
    public let delays: [Double]
    public var first: CGImage { frames[0] }
    public var moves: Bool { frames.count > 1 }

    public init(still: CGImage) { frames = [still]; delays = [0] }

    /// `pixels` is the longest side. Long animations get smaller frames, so one can't fill the memory.
    public init?(data: Data, pixels: Int) {
        guard let source = CGImageSourceCreateWithData(NSData(data: data), nil) else { return nil }
        let all = CGImageSourceGetCount(source)
        guard all > 0 else { return nil }
        let count = min(all, 400), budget = Double(160 << 20) / Double(count) / 4
        let side = max(min(pixels, count > 1 ? Int(budget.squareRoot()) : pixels), 32)
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: side]
        var images: [CGImage] = [], times: [Double] = []
        for i in 0..<count {
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, i, options as CFDictionary) else { continue }
            images.append(image)
            times.append(count > 1 ? Self.delay(source, i) : 0)
        }
        guard !images.isEmpty else { return nil }
        frames = images
        delays = times
    }

    private static func delay(_ source: CGImageSource, _ i: Int) -> Double {
        let all = CGImageSourceCopyPropertiesAtIndex(source, i, nil) as NSDictionary? as? [String: Any] ?? [:]
        for (group, names) in [("{GIF}", ["UnclampedDelayTime", "DelayTime"]), ("{PNG}", ["UnclampedDelayTime", "DelayTime"]), ("{WebP}", ["UnclampedDelayTime", "DelayTime"])] {
            guard let p = all[group] as? [String: Any] else { continue }
            for n in names { if let v = (p[n] as? NSNumber)?.doubleValue, v > 0 { return v < 0.011 ? 0.1 : v } }
        }
        return 0.1
    }

    /// Shows it in a layer. Core Animation changes the frames by itself.
    public func show(in layer: CALayer, plays: Bool = true) {
        layer.contents = first
        layer.removeAnimation(forKey: "frames")
        guard moves, plays else { return }
        let total = delays.reduce(0, +)
        var at = 0.0, times: [NSNumber] = []
        for d in delays { times.append(NSNumber(value: at / total)); at += d }
        let a = CAKeyframeAnimation(keyPath: "contents")
        a.values = frames
        a.keyTimes = times + [1]
        a.calculationMode = .discrete
        a.duration = total
        a.repeatCount = .infinity
        a.isRemovedOnCompletion = false
        layer.add(a, forKey: "frames")
    }
}
#endif
