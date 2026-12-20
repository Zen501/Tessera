import Foundation

/// Decides when the screen dims, locks and turns off.
public struct IdleTracker: Sendable {
    public struct Decision: Equatable, Sendable {
        public var dim = false, lock = false, off = false
        public init(dim: Bool = false, lock: Bool = false, off: Bool = false) { self.dim = dim; self.lock = lock; self.off = off }
    }

    /// In seconds. nil means never.
    public var dimAfter: Double?, lockAfter: Double?, offAfter: Double?
    public var batteryFactor = 1.0
    /// A locked screen nobody looks at doesn't need to stay on.
    public static let offWhenLocked = 60.0
    private var lastBusy = -Double.infinity

    public init(_ c: Config = Config()) {
        func time(_ on: String, _ minutes: String) -> Double? { c.bool(on) ? Double(c.number(minutes)) * 60 : nil }
        dimAfter = time("idle:dim", "idle:dim_minutes")
        lockAfter = time("idle:lock", "idle:lock_minutes")
        offAfter = time("idle:screen_off", "idle:screen_off_minutes")
        batteryFactor = c.bool("battery:faster") ? 0.5 : 1
    }

    /// Takes new times without forgetting that a video just ended.
    public mutating func configure(_ c: Config) {
        let busy = lastBusy
        self = IdleTracker(c)
        lastBusy = busy
    }

    /// `idle` is the time since anyone touched the keyboard, mouse or trackpad. `busy` means something is playing that
    /// nobody has to touch: a video, a call, a game. The clock starts again when it ends.
    public mutating func update(now: Double, idle: Double, busy: Bool, onBattery: Bool, locked: Bool) -> Decision {
        if busy, !locked { lastBusy = now }
        let quiet = locked ? idle : min(idle, now - lastBusy), k = onBattery ? batteryFactor : 1
        func due(_ t: Double?) -> Bool { t.map { quiet >= $0 * k } ?? false }
        if locked {
            let off = offAfter != nil && quiet >= Self.offWhenLocked
            return Decision(dim: quiet >= Self.offWhenLocked / 2 && dimAfter != nil, lock: false, off: off)
        }
        return Decision(dim: due(dimAfter), lock: due(lockAfter), off: due(offAfter))
    }
}

/// What happens after wrong passwords, and the moment in which a lock that just came by itself can still be waved away.
public struct LockRules: Sendable {
    public private(set) var failures = 0
    private var blockedUntil = -Double.infinity
    public let lockedAt: Double
    /// Seconds in which touching the mouse unlocks, when the lock came from the timer.
    public let grace: Double

    public init(now: Double, automatic: Bool, grace: Double) {
        lockedAt = now
        self.grace = automatic ? grace : 0
    }

    public func opensFreely(now: Double) -> Bool { now - lockedAt < grace && failures == 0 }

    /// Seconds until the next try is allowed.
    public func wait(now: Double) -> Double { max(blockedUntil - now, 0) }

    public mutating func failed(now: Double) {
        failures += 1
        // Five free tries, then 30 seconds, a minute, two, up to fifteen minutes.
        if failures >= 5 { blockedUntil = now + min(30 * pow(2, Double(failures - 5)), 900) }
    }
}

/// How bright the screen should be.
public enum Brightness {
    /// Going to battery turns it down by a factor; coming back turns it up by the same one, unless it was changed by hand since.
    public static func onBattery(_ current: Double, factor: Double) -> Double { max(current * factor, 0.05) }
    public static func onPower(_ current: Double, lowered: (from: Double, to: Double)) -> Double {
        abs(current - lowered.to) < 0.03 ? lowered.from : current
    }
    /// Idle dimming never makes the screen brighter.
    public static func idle(_ current: Double, level: Double) -> Double { min(current, level) }
}
