import AppKit
import AudioToolbox
import CoreAudio
import CoreGraphics
import QuartzCore
import TesseraCore

/// Listens to what the Mac is playing, only to see how loud each pitch is. Nothing is kept or written down:
/// the newest twentieth of a second is all there ever is. macOS asks before any of this can happen.
final class SoundTap: @unchecked Sendable {
    private let lock = NSLock()
    private var ring = [Float](repeating: 0, count: Spectrum.size), at = 0, heard = 0
    private var tap = AudioObjectID(0), device = AudioObjectID(0), proc: AudioDeviceIOProcID?
    private(set) var rate = 48_000.0
    private let queue = DispatchQueue(label: "dev.tessera.sound", qos: .userInteractive)

    /// The newest samples in order, or none if nothing has come in since the last time.
    func samples() -> [Float] {
        lock.withLock {
            guard heard > 0 else { return [] }
            heard = max(heard - 1, 0)
            return Array(ring[at...] + ring[..<at])
        }
    }

    /// Returns a problem in words, or nil. It can wait for the person to answer macOS, so never call it on the main thread.
    func start() -> String? {
        guard proc == nil else { return nil }
        guard #available(macOS 14.4, *) else { return "The sound bars need macOS 14.4 or later." }
        let wanted = CATapDescription(monoGlobalTapButExcludeProcesses: [])
        wanted.name = "Tessera sound bars"
        wanted.isPrivate = true
        guard AudioHardwareCreateProcessTap(wanted, &tap) == noErr, tap != 0 else { return "macOS didn't allow listening to the sound." }

        var format = AudioStreamBasicDescription(), size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        var what = AudioObjectPropertyAddress(mSelector: kAudioTapPropertyFormat, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        if AudioObjectGetPropertyData(tap, &what, 0, nil, &size, &format) == noErr, format.mSampleRate > 0 { rate = format.mSampleRate }

        let about: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Tessera sound bars", kAudioAggregateDeviceUIDKey: "dev.tessera.sound." + UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true, kAudioAggregateDeviceIsStackedKey: false, kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: wanted.uuid.uuidString, kAudioSubTapDriftCompensationKey: true]],
        ]
        guard AudioHardwareCreateAggregateDevice(about as CFDictionary, &device) == noErr else { stop(); return "The sound bars couldn't start." }
        let made = AudioDeviceCreateIOProcIDWithBlock(&proc, device, queue) { [weak self] _, input, _, _, _ in self?.take(input) }
        guard made == noErr, let proc, AudioDeviceStart(device, proc) == noErr else { stop(); return "The sound bars couldn't start." }
        return nil
    }

    private func take(_ list: UnsafePointer<AudioBufferList>) {
        for b in UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: list)) {
            guard let data = b.mData else { continue }
            let step = max(Int(b.mNumberChannels), 1), count = Int(b.mDataByteSize) / MemoryLayout<Float>.size, p = data.assumingMemoryBound(to: Float.self)
            lock.withLock {
                for i in stride(from: 0, to: count, by: step) { ring[at] = p[i]; at = (at + 1) % ring.count }
                // Good for a few pictures. If the sound stops coming, the bars fall.
                heard = 8
            }
            return
        }
    }

    func stop() {
        if let proc { AudioDeviceStop(device, proc); AudioDeviceDestroyIOProcID(device, proc) }
        proc = nil
        if device != 0 { AudioHardwareDestroyAggregateDevice(device); device = 0 }
        if tap != 0, #available(macOS 14.4, *) { AudioHardwareDestroyProcessTap(tap) }
        tap = 0
        lock.withLock { heard = 0 }
    }
}

/// Bars along the bottom of the desktop that dance to the music.
@MainActor
final class SoundBars {
    let layer = CALayer()
    private let tap = SoundTap(), ticker = DisplayTicker(), control = DispatchQueue(label: "dev.tessera.sound.control")
    private var spectrum = Spectrum(bars: 64)
    private var bars: [CALayer] = []
    /// The other way to show it: two waves that rise with the music and never stand quite still.
    private let waves = [CAShapeLayer(), CAShapeLayer()]
    private var isWater = false, time = 0.0
    private var size = CGSize.zero, height: CGFloat = 130
    private var wanted = false, running = false, refused = false, quiet = 0.0, sinceCheck = 0.0
    var onProblem: (String) -> Void = { _ in }

    init() {
        ticker.onTick = { [weak self] in self?.tick($0) }
        waves.forEach(layer.addSublayer)
    }

    func apply(_ c: Config, theme: Theme, size: CGSize, on: Bool) {
        let count = Int(c.number("visualizer:bars"))
        height = c.number("visualizer:height")
        if count != spectrum.bars.count || bars.isEmpty || self.size != size {
            self.size = size
            spectrum = Spectrum(bars: count)
            bars.forEach { $0.removeFromSuperlayer() }
            let pitch = size.width / CGFloat(max(count, 1)), w = max((pitch * 0.68).rounded(), 2)
            bars = (0..<count).map { i in
                let l = CALayer()
                l.anchorPoint = CGPoint(x: 0.5, y: 0)
                l.position = CGPoint(x: (CGFloat(i) + 0.5) * pitch, y: 0)
                l.bounds = CGRect(x: 0, y: 0, width: w, height: 0)
                l.cornerRadius = min(w * 0.28, 5)
                l.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
                layer.addSublayer(l)
                return l
            }
        }
        isWater = c.text("visualizer:style") == "water"
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (w, color) in zip(waves, [theme.accentB, theme.accentA]) { w.isHidden = !isWater; w.fillColor = color.withAlphaComponent(0.42).cgColor; w.frame = CGRect(origin: .zero, size: size) }
        for (i, b) in bars.enumerated() {
            b.isHidden = isWater
            // From one accent to the other, pale like in a dark room.
            let part = CGFloat(i) / CGFloat(max(bars.count - 1, 1)), mixed = theme.accentA.blended(withFraction: part, of: theme.accentB) ?? theme.accentA
            b.backgroundColor = (mixed.blended(withFraction: 0.35, of: theme.text) ?? mixed).withAlphaComponent(0.88).cgColor
        }
        CATransaction.commit()
        if !on { refused = false }
        guard on != wanted, !(on && refused) else { return }
        wanted = on
        if on { listen() } else { rest() }
    }

    private func listen() {
        let tap = tap
        control.async { [weak self] in
            let problem = tap.start()
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if let problem, self.isWater, self.wanted {
                        // Without the sound the water still moves.
                        self.refused = true; self.running = true; self.ticker.start(); self.onProblem(problem); return
                    }
                    if let problem { self.wanted = false; self.refused = true; self.onProblem(problem); return }
                    self.running = true
                    if self.wanted { self.ticker.start() } else { self.rest() }
                }
            }
        }
    }

    private func rest() {
        running = false
        ticker.stop()
        let tap = tap
        control.async { tap.stop() }
        CATransaction.begin()
        for b in bars { b.bounds.size.height = 0 }
        waves.forEach { $0.path = nil }
        CATransaction.commit()
    }

    /// While the desktop can't be seen there's nothing to draw.
    func setAsleep(_ s: Bool) { if running { if s { ticker.stop() } else { ticker.start() } } }

    private func tick(_ seconds: Double) {
        // In silence it only looks ten times a second.
        if quiet > 2, !isWater { sinceCheck += seconds; if sinceCheck < 0.1 { return } }
        let step = max(seconds, sinceCheck)
        sinceCheck = 0
        spectrum.update(tap.samples(), rate: tap.rate, seconds: min(step, 0.1))
        quiet = spectrum.isSilent ? quiet + step : 0
        if isWater { flow(step); return }
        if quiet > 0.5 { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (b, v) in zip(bars, spectrum.bars) { b.bounds.size.height = (CGFloat(v) * height).rounded() }
        CATransaction.commit()
    }

    /// Low notes lift the left side, high ones the right, smoothed so it stays water.
    private func flow(_ seconds: Double) {
        time += seconds
        let all = spectrum.bars, n = all.count
        guard n > 0 else { return }
        let points = 48
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (k, w) in waves.enumerated() {
            let path = CGMutablePath(), way = k == 0 ? 1.0 : -1.0
            path.move(to: CGPoint(x: 0, y: -10))
            for i in 0...points {
                let x = Double(i) / Double(points), middle = Int(x * Double(n - 1)), reach = max(n / 10, 1)
                let near = all[max(middle - reach, 0)...min(middle + reach, n - 1)]
                let loud = near.reduce(0.0) { $0 + Double($1) } / Double(near.count)
                let swell = sin(x * 7 + time * 1.1 * way + Double(k)) * 9 + sin(x * 15 - time * 1.7 * way) * 4
                path.addLine(to: CGPoint(x: size.width * CGFloat(x), y: CGFloat(26 + swell + loud * Double(height) * 1.25)))
            }
            path.addLine(to: CGPoint(x: size.width, y: -10))
            path.closeSubpath()
            w.path = path
        }
        CATransaction.commit()
    }

    func stop() { if wanted { wanted = false; rest() } }
}
