import AppKit
import AVFoundation
import CoreImage
import ImageIO
import QuartzCore
import TesseraCore

struct Wallpaper: Equatable {
    enum Kind: Equatable { case animated(String), picture(String), video(String) }
    var kind: Kind
    var fit = "fill"
    var dim = 0.0
    var blur = 0.0

    static let pictureTypes: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "tif", "tiff", "gif", "webp", "bmp"]
    static let videoTypes: Set<String> = ["mov", "mp4", "m4v"]
    static func isVideo(_ path: String) -> Bool { videoTypes.contains((path as NSString).pathExtension.lowercased()) }
    static func canShow(_ path: String) -> Bool { isVideo(path) || pictureTypes.contains((path as NSString).pathExtension.lowercased()) }

    /// The colours of a picture, for the automatic theme.
    static func palette(_ image: CGImage) -> Palette? {
        let side = 48
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let c = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            c.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        return drawn ? Palette(pixels: pixels) : nil
    }

    /// A picture to read colours from: the wallpaper itself, or a moment near the start of a video.
    static func sample(_ kind: Kind, _ done: @escaping @Sendable (Palette?) -> Void) {
        switch kind {
        case .animated: done(nil)
        case .picture(let path):
            DispatchQueue.global(qos: .userInitiated).async { done(load(path, pixels: 96).flatMap(palette)) }
        case .video(let path):
            still(path, pixels: 96) { done($0.flatMap(palette)) }
        }
    }

    /// One frame of a video.
    static func still(_ path: String, pixels: CGFloat, _ done: @escaping @Sendable (CGImage?) -> Void) {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: URL(fileURLWithPath: path)))
        generator.maximumSize = CGSize(width: pixels, height: pixels)
        generator.appliesPreferredTrackTransform = true
        generator.generateCGImageAsynchronously(for: CMTime(seconds: 1, preferredTimescale: 600)) { image, _, _ in
            done(image)
            // It stops working the moment nobody holds on to it.
            withExtendedLifetime(generator) {}
        }
    }

    static func pictures(in folder: WallpaperFolder) -> [String] { files(in: folder, pictureTypes) }
    static func everything(in folder: WallpaperFolder) -> [String] { files(in: folder, pictureTypes.union(videoTypes)) }

    /// Only what's really in the folder: a link that leads somewhere else is left out.
    private static func files(in folder: WallpaperFolder, _ types: Set<String>) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
            .filter { !$0.hasPrefix(".") && types.contains(($0 as NSString).pathExtension.lowercased()) }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            .compactMap(folder.file)
    }

    /// The last few pictures, already decoded, so going back and forth is instant.
    private final class Decoded { let image: CGImage; init(_ i: CGImage) { image = i } }
    nonisolated(unsafe) private static let recent: NSCache<NSString, Decoded> = {
        let c = NSCache<NSString, Decoded>()
        c.countLimit = 6
        return c
    }()

    static func cached(_ path: String, pixels: CGFloat, blur: Double = 0) -> CGImage? {
        let changed = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
        let key = "\(path)|\(Int(pixels))|\(blur)|\(changed?.timeIntervalSince1970 ?? 0)" as NSString
        if let hit = recent.object(forKey: key) { return hit.image }
        guard let image = load(path, pixels: pixels, blur: blur) else { return nil }
        recent.setObject(Decoded(image), forKey: key)
        return image
    }

    /// Decodes at screen size, not at full size: a 48-megapixel photo would take 200 MB otherwise.
    static func load(_ path: String, pixels: CGFloat, blur: Double = 0) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceShouldCacheImmediately: true,
                                        kCGImageSourceThumbnailMaxPixelSize: Int(max(pixels, 64))]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        guard blur > 0 else { return image }
        let input = CIImage(cgImage: image)
        // Clamping first keeps the edges from fading to black.
        let soft = input.clampedToExtent().applyingGaussianBlur(sigma: blur).cropped(to: input.extent)
        return CIContext().createCGImage(soft, from: input.extent) ?? image
    }
}

/// How one wallpaper gives way to the next. The names are swww's.
struct WallpaperTransition {
    static let all = ["grow", "outer", "wipe", "wave", "slide", "fade"]
    var name = "fade"
    var seconds = 0.7
    /// For wipe and wave, in degrees: 0 moves to the right, 90 upwards.
    var angle = 30.0
    /// For grow and outer, in the view's coordinates.
    var origin: CGPoint?
}

/// Draws a wallpaper with Core Animation, so even the moving ones cost almost no CPU.
@MainActor
final class WallpaperView: NSView {
    private let content = CALayer(), shade = CALayer()
    private var current: CALayer?
    private var shown: Wallpaper?
    private var shownTheme: String?
    private var player: AVQueuePlayer?
    private var looper: AVPlayerLooper?
    private var loading = 0
    private var asleep = false
    var transition = WallpaperTransition()
    /// Wallpapers on their way out, oldest first.
    private var leaving: [CALayer] = []

    override init(frame: NSRect) {
        super.init(frame: frame)
        let root = CALayer()
        root.masksToBounds = true
        layer = root
        wantsLayer = true
        root.addSublayer(content)
        root.addSublayer(shade)
        shade.backgroundColor = NSColor.black.cgColor
        shade.opacity = 0
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let changed = content.bounds.size != bounds.size
        // Not `frame`: that would undo the infinite desktop's drift.
        content.bounds = bounds
        content.position = CGPoint(x: bounds.midX, y: bounds.midY)
        shade.frame = bounds
        current?.frame = bounds
        CATransaction.commit()
        guard changed, let shown else { return }
        // The moving ones are drawn for one size, so they're made again. Anything else only if it never got to show.
        var moving = false
        if case .animated = shown.kind { moving = true }
        if moving || (current == nil && loading == 0) { self.shown = nil; show(shown, theme: lastTheme, name: shownTheme ?? "") }
    }

    private var lastTheme = Theme.named("tide")

    func show(_ w: Wallpaper, theme: Theme, name: String) {
        lastTheme = theme
        layer?.backgroundColor = theme.base.cgColor
        shade.opacity = Float(w.dim)
        var same = shown
        same?.dim = w.dim
        var themed = false
        if case .animated = w.kind { themed = true }
        guard same != w || (themed && shownTheme != name) else { shown = w; return }
        guard bounds.width > 1 else { shown = w; shownTheme = name; return }
        shown = w
        shownTheme = name
        loading += 1
        let request = loading

        switch w.kind {
        case .animated(let motion):
            stopVideo()
            swap(to: Motions.layer(motion, size: bounds.size, theme: theme))
        case .picture(let path):
            let scale = window?.backingScaleFactor ?? 2, pixels = max(bounds.width, bounds.height) * scale * 1.25, blur = w.blur, fit = w.fit
            DispatchQueue.global(qos: .userInitiated).async {
                let image = UncheckedBox(Wallpaper.cached(path, pixels: pixels, blur: blur))
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        // Something newer was chosen while this was loading.
                        guard request == self.loading else { return }
                        self.stopVideo()
                        guard let picture = image.value else {
                            self.swap(to: Motions.layer("aurora", size: self.bounds.size, theme: theme))
                            return
                        }
                        let l = CALayer()
                        l.contents = picture
                        l.contentsGravity = fit == "fit" ? .resizeAspect : fit == "stretch" ? .resize : .resizeAspectFill
                        self.swap(to: l)
                    }
                }
            }
        case .video(let path):
            stopVideo()
            let queue = AVQueuePlayer()
            queue.isMuted = true
            queue.preventsDisplaySleepDuringVideoPlayback = false
            looper = AVPlayerLooper(player: queue, templateItem: AVPlayerItem(url: URL(fileURLWithPath: path)))
            let l = AVPlayerLayer(player: queue)
            l.videoGravity = w.fit == "fit" ? .resizeAspect : w.fit == "stretch" ? .resize : .resizeAspectFill
            player = queue
            swap(to: l)
            if !asleep { queue.play() }
        }
    }

    /// On the infinite desktop the wallpaper moves a little with the view, but never so far that its edge shows.
    func drift(_ shift: CGPoint?) {
        guard let shift, bounds.width > 1 else { content.setAffineTransform(.identity); return }
        func soft(_ v: CGFloat, _ room: CGFloat) -> CGFloat { room * 0.05 * tanh(v / (room * 3)) }
        content.setAffineTransform(CGAffineTransform(translationX: soft(shift.x, bounds.width), y: soft(shift.y, bounds.height)).scaledBy(x: 1.11, y: 1.11))
    }

    private func stopVideo() {
        player?.pause()
        looper?.disableLooping()
        looper = nil
        player = nil
    }

    /// Decodes a picture that will probably be wanted next.
    func prepare(_ path: String, blur: Double) {
        guard bounds.width > 1 else { return }
        let pixels = max(bounds.width, bounds.height) * (window?.backingScaleFactor ?? 2) * 1.25
        DispatchQueue.global(qos: .utility).async { _ = Wallpaper.cached(path, pixels: pixels, blur: blur) }
    }

    private func swap(to new: CALayer) {
        let old = current
        current = new
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        new.frame = bounds
        content.addSublayer(new)
        CATransaction.commit()
        guard let old else { return }
        var name = transition.name
        if name == "random" { name = ["grow", "outer", "wipe", "wave", "slide"].randomElement() ?? "grow" }
        // These two move the old picture, and can't do that while it's still arriving itself.
        if !leaving.isEmpty, ["outer", "slide"].contains(name) { name = "grow" }
        guard name != "none", !asleep else {
            (leaving + [old]).forEach { $0.removeFromSuperlayer() }
            leaving = []
            return
        }
        leaving.append(old)
        let seconds = name == "fade" ? min(transition.seconds, 0.7) : transition.seconds
        play(name, new: new, old: old, seconds)
        let gone = leaving
        after(seconds + 0.05) { [weak self] in
            gone.forEach { $0.removeFromSuperlayer() }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            new.mask = nil
            CATransaction.commit()
            self?.leaving.removeAll { l in gone.contains { $0 === l } }
        }
    }

    private func play(_ name: String, new: CALayer, old: CALayer, _ seconds: Double) {
        let size = bounds.size, middle = CGPoint(x: size.width / 2, y: size.height / 2)
        func animate(_ l: CALayer, _ key: String, _ from: Any, _ to: Any) {
            let a = CABasicAnimation(keyPath: key)
            a.fromValue = from
            a.toValue = to
            a.duration = seconds
            a.timingFunction = CAMediaTimingFunction(controlPoints: 0.54, 0, 0.34, 0.99)
            a.fillMode = .forwards
            a.isRemovedOnCompletion = false
            l.add(a, forKey: key)
        }
        /// A circle around the pointer that reaches the farthest corner.
        func circle() -> CALayer {
            var p = transition.origin ?? middle
            p = CGPoint(x: min(max(p.x, 0), size.width), y: min(max(p.y, 0), size.height))
            let radius = hypot(max(p.x, size.width - p.x), max(p.y, size.height - p.y)) + 2, l = CALayer()
            l.bounds = CGRect(x: 0, y: 0, width: radius * 2, height: radius * 2)
            l.position = p
            l.cornerRadius = radius
            l.backgroundColor = CGColor(red: 0, green: 0, blue: 0, alpha: 1)
            return l
        }
        /// A square big enough to cover the screen at any angle, with a wavy front edge if asked.
        func curtain(wave: CGFloat) -> CALayer {
            let side = hypot(size.width, size.height) + 4, l = CAShapeLayer(), path = CGMutablePath()
            path.move(to: CGPoint(x: -side / 2, y: -side / 2))
            var y = -side / 2
            while y <= side / 2 {
                path.addLine(to: CGPoint(x: side / 2 + wave * (1 + sin(y / side * 10 * .pi)), y: y))
                y += 6
            }
            path.addLine(to: CGPoint(x: side / 2, y: side / 2))
            path.addLine(to: CGPoint(x: -side / 2, y: side / 2))
            path.closeSubpath()
            l.path = path
            l.position = middle
            let turn = CGFloat(transition.angle) * .pi / 180
            l.transform = CATransform3DMakeRotation(turn, 0, 0, 1)
            let far = side + wave * 2
            animate(l, "position", NSValue(point: CGPoint(x: middle.x - cos(turn) * far, y: middle.y - sin(turn) * far)), NSValue(point: middle))
            return l
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        switch name {
        case "grow":
            let c = circle()
            new.mask = c
            animate(c, "transform.scale", 0.001, 1)
        case "outer":
            let c = circle()
            content.insertSublayer(new, below: old)
            old.mask = c
            animate(c, "transform.scale", 1, 0.001)
        case "wipe": new.mask = curtain(wave: 0)
        case "wave": new.mask = curtain(wave: 26)
        case "slide":
            animate(new, "transform.translation.x", size.width, 0)
            animate(old, "transform.translation.x", 0, -size.width * 0.35)
        default: animate(new, "opacity", 0, 1)
        }
        CATransaction.commit()
    }

    /// Stops all movement while nobody can see it, or to save power.
    func setAsleep(_ sleep: Bool) {
        guard sleep != asleep else { return }
        asleep = sleep
        if sleep {
            let t = content.convertTime(CACurrentMediaTime(), from: nil)
            content.speed = 0
            content.timeOffset = t
            player?.pause()
        } else {
            let paused = content.timeOffset
            content.speed = 1
            content.timeOffset = 0
            content.beginTime = 0
            content.beginTime = content.convertTime(CACurrentMediaTime(), from: nil) - paused
            player?.play()
        }
    }
}

/// The moving wallpapers.
@MainActor
enum Motions {
    static let all = ["aurora", "waves", "stars", "tiles"]

    static func layer(_ name: String, size: CGSize, theme: Theme) -> CALayer {
        let root = CALayer()
        root.frame = CGRect(origin: .zero, size: size)
        root.backgroundColor = theme.base.cgColor
        root.masksToBounds = true
        switch name {
        case "waves": waves(root, size, theme)
        case "stars": stars(root, size, theme)
        case "tiles": tiles(root, size, theme)
        default: aurora(root, size, theme)
        }
        return root
    }

    private static func loop(_ key: String, _ from: Any, _ to: Any, _ seconds: Double, back: Bool = true) -> CABasicAnimation {
        let a = CABasicAnimation(keyPath: key)
        a.fromValue = from
        a.toValue = to
        a.duration = seconds
        a.autoreverses = back
        a.repeatCount = .infinity
        a.timingFunction = CAMediaTimingFunction(name: back ? .easeInEaseOut : .linear)
        a.isRemovedOnCompletion = false
        return a
    }

    private static func aurora(_ root: CALayer, _ size: CGSize, _ theme: Theme) {
        let spots: [(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat, Double)] = [
            (0.15, 0.20, 0.45, 0.45, 0.95, 31), (0.85, 0.25, 0.60, 0.60, 0.80, 37),
            (0.50, 0.95, 0.25, 0.70, 0.90, 43), (0.90, 0.90, 0.70, 0.40, 0.65, 29),
        ]
        for (i, s) in spots.enumerated() {
            let blob = CAGradientLayer(), d = max(size.width, size.height) * s.4
            let color = i % 2 == 0 ? theme.accentA : theme.accentB
            blob.type = .radial
            blob.colors = [color.withAlphaComponent(theme.isLight ? 0.4 : 0.5).cgColor, color.withAlphaComponent(0.16).cgColor, color.withAlphaComponent(0).cgColor]
            blob.locations = [0, 0.45, 1]
            blob.startPoint = CGPoint(x: 0.5, y: 0.5)
            blob.endPoint = CGPoint(x: 1, y: 1)
            blob.bounds = CGRect(x: 0, y: 0, width: d, height: d)
            blob.position = CGPoint(x: size.width * s.0, y: size.height * s.1)
            blob.add(loop("position.x", size.width * s.0, size.width * s.2, s.5), forKey: "x")
            blob.add(loop("position.y", size.height * s.1, size.height * s.3, s.5 * 0.73), forKey: "y")
            blob.add(loop("transform.scale", 0.85, 1.2, s.5 * 0.57), forKey: "scale")
            root.addSublayer(blob)
        }
    }

    private static func waves(_ root: CALayer, _ size: CGSize, _ theme: Theme) {
        for i in 0..<5 {
            let wave = CAShapeLayer(), length = size.width * (0.7 + CGFloat(i) * 0.17), height = size.height * (0.045 + CGFloat(i) * 0.008)
            let level = size.height * (0.62 - CGFloat(i) * 0.12)
            let path = CGMutablePath()
            path.move(to: CGPoint(x: 0, y: 0))
            var x: CGFloat = 0
            while x <= size.width + length + 8 {
                path.addLine(to: CGPoint(x: x, y: level + sin(x / length * 2 * .pi) * height))
                x += 8
            }
            path.addLine(to: CGPoint(x: x, y: 0))
            path.closeSubpath()
            wave.path = path
            wave.fillColor = (i % 2 == 0 ? theme.accentA : theme.accentB).withAlphaComponent(0.13).cgColor
            wave.add(loop("position.x", 0, -length, 26 + Double(i) * 9, back: false), forKey: "x")
            wave.add(loop("position.y", -size.height * 0.015, size.height * 0.015, 7 + Double(i) * 2), forKey: "y")
            root.addSublayer(wave)
        }
    }

    private static func stars(_ root: CALayer, _ size: CGSize, _ theme: Theme) {
        guard let dot = CGContext(data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        dot.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        dot.fillEllipse(in: CGRect(x: 1, y: 1, width: 14, height: 14))
        let field = CAEmitterLayer()
        field.emitterShape = .rectangle
        field.emitterMode = .surface
        field.emitterPosition = CGPoint(x: size.width / 2, y: size.height / 2)
        field.emitterSize = size
        field.emitterCells = [theme.text, theme.accentA, theme.accentB].enumerated().map { i, color in
            let cell = CAEmitterCell()
            cell.contents = dot.makeImage()
            cell.color = color.cgColor
            cell.birthRate = i == 0 ? 9 : 3
            cell.lifetime = 24
            cell.lifetimeRange = 8
            cell.velocity = 7
            cell.velocityRange = 6
            cell.emissionRange = .pi * 2
            cell.scale = i == 0 ? 0.09 : 0.16
            cell.scaleRange = 0.08
            cell.alphaRange = 0.5
            cell.alphaSpeed = -0.035
            return cell
        }
        // Starts with a full sky instead of an empty one.
        field.beginTime = CACurrentMediaTime() - 24
        root.addSublayer(field)
    }

    private static func tiles(_ root: CALayer, _ size: CGSize, _ theme: Theme) {
        let step: CGFloat = 88, columns = Int(size.width / step) + 2, rows = Int(size.height / step) + 2
        let tile = CALayer()
        tile.frame = CGRect(x: 0, y: 0, width: step - 10, height: step - 10)
        tile.cornerRadius = 14
        tile.backgroundColor = theme.accentA.cgColor
        tile.opacity = 0.05
        tile.add(loop("opacity", 0.03, 0.3, 4), forKey: "glow")
        let row = CAReplicatorLayer(), grid = CAReplicatorLayer()
        row.instanceCount = columns
        row.instanceTransform = CATransform3DMakeTranslation(step, 0, 0)
        row.instanceDelay = 0.34
        row.addSublayer(tile)
        grid.instanceCount = rows
        grid.instanceTransform = CATransform3DMakeTranslation(0, step, 0)
        grid.instanceDelay = 0.55
        grid.addSublayer(row)
        root.addSublayer(grid)
    }
}
