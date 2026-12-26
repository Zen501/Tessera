/// Decides when Tessera may listen to the keyboard and mouse before other apps do.
///
/// Whoever listens there holds up every key and click on the whole Mac until it has answered. So as soon as
/// anything is wrong, Tessera has to let go, and it may only come back once all is well for sure.
public struct TapGuard: Sendable {
    public enum Step: Sendable, Equatable {
        case nothing
        /// Listen again.
        case resume
        /// Let everything pass for now, but keep the place in line.
        case rest
        /// The permission is gone. Give up the place completely.
        case leave
    }

    /// Seconds without an answer from the rest of Tessera before it stops listening.
    public static let patience = 2.5
    /// This often in `window` seconds macOS may cut it off before it takes a break of `pause` seconds.
    public static let strikes = 3, window = 30.0, pause = 60.0

    private var cuts: [Double] = []
    private var restsUntil = 0.0
    private var refusals = 0
    public private(set) var isResting = false

    public init() {}

    /// - Parameters:
    ///   - isTrusted: what macOS says about the permission.
    ///   - isRefused: whether a real question to macOS was turned down. It notices sooner than `isTrusted`.
    ///   - silence: seconds since the rest of Tessera last answered.
    ///   - isListening: false when macOS has cut it off, or while it rests.
    public mutating func step(now: Double, isTrusted: Bool, isRefused: Bool, silence: Double, isListening: Bool) -> Step {
        refusals = isRefused ? refusals + 1 : 0
        if !isTrusted || refusals >= 2 { return .leave }
        if silence > Self.patience {
            if isResting, !isListening { return .nothing }
            isResting = true
            return .rest
        }
        if isRefused { return .nothing }
        guard !isListening else { isResting = false; return .nothing }
        if !isResting, now >= restsUntil {
            // Nobody here stopped it, so macOS did: it was too slow, or something is wrong with the permission.
            cuts = cuts.filter { now - $0 < Self.window } + [now]
            if cuts.count >= Self.strikes { cuts = []; restsUntil = now + Self.pause }
        }
        guard now >= restsUntil else { return .nothing }
        isResting = false
        return .resume
    }

    public func isOnBreak(_ now: Double) -> Bool { now < restsUntil }
}
