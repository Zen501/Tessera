import AppKit
import CoreGraphics
import IOKit
import IOKit.pwr_mgt
import NewDockKit
import QuartzCore
import TesseraCore

/// Turns displays down and back up. Displays macOS can't dim get a dark layer instead.
@MainActor
final class Dimmer {
    private static let savedKey = "brightnessBeforeDim"
    private var saved: [UInt32: Double] = [:]
    private var veils: [UInt32: OverlayPanel] = [:]
    private var fades: [UInt32: Timer] = [:]
    private(set) var isDimmed = false

    /// If Tessera ended while the screen was dim, the old brightness is still on record.
    init() {
        guard let old = UserDefaults.standard.dictionary(forKey: Self.savedKey) as? [String: Double] else { return }
        for (id, b) in old { if let id = UInt32(id) { Hardware.setBrightness(b, id) } }
        UserDefaults.standard.removeObject(forKey: Self.savedKey)
    }

    func dim(to level: Double) {
        guard !isDimmed else { return }
        isDimmed = true
        for s in NSScreen.screens {
            let id = s.displayID
            if let now = Hardware.brightness(id) {
                // Coming back while still on the way up: the target is the real brightness, not this moment's.
                if saved[id] == nil { saved[id] = now }
                fade(id, to: Brightness.idle(now, level: level), 1.2)
            } else {
                let v = veils[id] ?? OverlayPanel(level: NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()) + 1))
                veils[id] = v
                v.ignoresMouseEvents = true
                v.backgroundColor = .black
                v.setFrame(s.frame, display: true)
                v.alphaValue = 0
                v.orderFrontRegardless()
                NSAnimationContext.runAnimationGroup { c in c.duration = 1.2; v.animator().alphaValue = CGFloat(min(1 - level, 0.85)) }
            }
        }
        UserDefaults.standard.set(Dictionary(uniqueKeysWithValues: saved.map { (String($0.key), $0.value) }), forKey: Self.savedKey)
    }

    func restore(fast: Bool = false) {
        guard isDimmed else { return }
        isDimmed = false
        for (id, b) in saved {
            if fast { fades[id]?.invalidate(); fades[id] = nil; Hardware.setBrightness(b, id); saved[id] = nil }
            else { fade(id, to: b, 0.25) { [weak self] in if self?.isDimmed == false { self?.saved[id] = nil } } }
        }
        for v in veils.values {
            NSAnimationContext.runAnimationGroup { c in c.duration = 0.2; v.animator().alphaValue = 0 }
            after(0.25) { [weak self] in if self?.isDimmed == false { v.orderOut(nil) } }
        }
        UserDefaults.standard.removeObject(forKey: Self.savedKey)
    }

    func fade(_ id: UInt32, to goal: Double, _ seconds: Double, _ done: @escaping @MainActor () -> Void = {}) {
        fades[id]?.invalidate()
        guard let from = Hardware.brightness(id) else { return }
        let start = CACurrentMediaTime()
        fades[id] = every(1.0 / 60) { [weak self] in
            let t = min((CACurrentMediaTime() - start) / seconds, 1), smooth = t * t * (3 - 2 * t)
            Hardware.setBrightness(from + (goal - from) * smooth, id)
            if t >= 1 { self?.fades[id]?.invalidate(); self?.fades[id] = nil; done() }
        }
    }
}

/// Watches for nobody being there, and for the power cable.
@MainActor
final class IdleWatcher {
    private var tracker = IdleTracker()
    private var config = Config()
    private var timer: Timer?
    private let dimmer = Dimmer()
    private var offAt: Double?
    /// What going to battery did to each display's brightness.
    private var lowered: [UInt32: (from: Double, to: Double)] = [:]
    private var wasOnBattery: Bool?

    var battery: () -> (level: Int?, charging: Bool) = { (nil, true) }
    var isLocked: () -> Bool = { false }
    var isPlaying: () -> Bool = { false }
    var lock: () -> Void = {}
    var onSaving: (Bool) -> Void = { _ in }

    func start(_ c: Config) {
        apply(c)
        pace(1)
    }

    private var step = 0.0
    /// Once a second is plenty, except while the screen is dim: then it should brighten the moment you're back.
    private func pace(_ seconds: Double) {
        guard step != seconds else { return }
        step = seconds
        timer?.invalidate()
        timer = every(seconds) { [weak self] in self?.tick() }
    }

    func apply(_ c: Config) {
        config = c
        tracker.configure(c)
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        step = 0
        dimmer.restore(fast: true)
        // Leave the brightness as it would be without us.
        for (id, l) in lowered { if let now = Hardware.brightness(id) { Hardware.setBrightness(Brightness.onPower(now, lowered: l), id) } }
        lowered = [:]
    }

    /// Seconds since anyone touched anything. Counted by macOS, without seeing what was touched.
    private static var idle: Double {
        guard let any = CGEventType(rawValue: ~0) else { return 0 }
        return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: any)
    }

    /// Video players, calls and most games ask macOS to keep the display on.
    private static var somethingKeepsTheScreenOn: Bool {
        var status: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsStatus(&status) == kIOReturnSuccess, let all = status?.takeRetainedValue() as? [String: Int] else { return false }
        return (all["PreventUserIdleDisplaySleep"] ?? 0) > 0 || (all["NoDisplaySleepAssertion"] ?? 0) > 0
    }

    private func tick() {
        let (level, charging) = battery(), onBattery = level != nil && !charging, now = ProcessInfo.processInfo.systemUptime, idle = Self.idle
        power(onBattery)
        onSaving(onBattery && Double(level ?? 100) < Double(config.number("battery:saver_below")))

        let waits = config.bool("idle:wait_for_video")
        // Only worth asking when it would make a difference.
        let busy = idle > 5 && waits && (isPlaying() || Self.somethingKeepsTheScreenOn)
        let d = tracker.update(now: now, idle: idle, busy: busy, onBattery: onBattery, locked: isLocked())
        if d.dim { dimmer.dim(to: Double(config.number("idle:dim_level"))) } else { dimmer.restore() }
        pace(dimmer.isDimmed ? 0.1 : 1)
        if d.lock { lock() }
        if d.off {
            // Once per stretch of quiet. If something else wakes the screen, don't fight it.
            if offAt == nil { offAt = now; Power.screenOff() }
        } else { offAt = nil }
    }

    private func power(_ onBattery: Bool) {
        // While dimmed the brightness isn't the real one, so this waits until somebody is back.
        guard onBattery != wasOnBattery, !dimmer.isDimmed else { return }
        let first = wasOnBattery == nil
        wasOnBattery = onBattery
        if onBattery {
            // Starting up on battery isn't a change: the brightness is already what you want it to be.
            guard !first, config.bool("battery:dim") else { return }
            for s in NSScreen.screens {
                guard let b = Hardware.brightness(s.displayID) else { continue }
                let low = Brightness.onBattery(b, factor: Double(config.number("battery:dim_level")))
                lowered[s.displayID] = (b, low)
                dimmer.fade(s.displayID, to: low, 0.8)
            }
        } else {
            for (id, l) in lowered { if let b = Hardware.brightness(id) { dimmer.fade(id, to: Brightness.onPower(b, lowered: l), 0.8) } }
            lowered = [:]
        }
    }
}
