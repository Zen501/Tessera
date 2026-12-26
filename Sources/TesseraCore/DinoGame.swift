import Foundation

/// The dinosaur game browsers show without internet, for the lock screen. It plays by the same rules: it gets faster
/// all the time, cacti come in groups, birds come at three heights, and every 700 points it's night for a while.
/// Lengths are points of a field 150 high, heights go up from the ground, and speeds are per sixtieth of a second.
public struct DinoGame: Equatable, Sendable {
    public enum Phase: Equatable, Sendable { case ready, running, over }
    public enum Kind: Equatable, Sendable { case small, large, bird }
    public enum Sound: Equatable, Sendable { case jump, hundred, crash }
    public struct Obstacle: Equatable, Sendable, Identifiable {
        public let id: Int
        public let kind: Kind
        /// How many cacti stand together.
        public let count: Int
        public var x: Double
        /// How far its lower edge is off the ground.
        public let lift: Double
        fileprivate let extra: Double, gap: Double

        public var width: Double { DinoGame.size(kind).width * Double(count) }
    }
    struct Box { var left: Double, right: Double, bottom: Double, top: Double }

    public static let width = 600.0, height = 150.0, dinoX = 50.0
    public static func size(_ k: Kind) -> (width: Double, height: Double) {
        switch k {
        case .small: return (17, 35)
        case .large: return (25, 50)
        case .bird: return (46, 40)
        }
    }
    private static let gravity = 0.6

    public private(set) var phase = Phase.ready
    public private(set) var speed = 6.0
    /// Height of the feet above the ground.
    public private(set) var y = 0.0
    private var up = 0.0, reachedMinimum = false, dives = false
    private var holdsDown = false
    public var isInAir: Bool { y > 0 }
    public var ducks: Bool { phase == .running && holdsDown && y == 0 }
    public private(set) var distance = 0.0
    public private(set) var obstacles: [Obstacle] = []
    public private(set) var best: Int
    /// Seconds since it started, since it last landed, and since it ended.
    public private(set) var time = 0.0, sinceLanding = 9.0, sinceOver = 0.0
    private var flash = 0.0, hundreds = 0, dark = 0.0, nights = 0
    /// 0 is day and 1 is night.
    public private(set) var night = 0.0
    private var made = 0, seed: UInt64
    /// What should be heard since the last time somebody asked.
    private var sounds: [Sound] = []

    public init(best: Int = 0, seed: UInt64 = 1) { self.best = best; self.seed = seed }

    public var score: Int { Int((distance * 0.025).rounded()) }
    /// A full hundred stays and blinks.
    public var shownScore: Int { flash > 0 ? hundreds * 100 : score }
    public var blinks: Bool { flash > 0 && Int(flash / 0.25) % 2 == 1 }

    public mutating func takeSounds() -> [Sound] { defer { sounds = [] }; return sounds }

    private mutating func random() -> Double {
        seed &+= 0x9E37_79B9_7F4A_7C15
        var z = seed
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return Double((z ^ (z >> 31)) >> 11) / Double(1 << 53)
    }
    private mutating func random(_ from: Int, _ to: Int) -> Int { from + min(Int(random() * Double(to - from + 1)), to - from) }

    // MARK: Keys

    /// Starts, jumps, or starts again. Someone still hammering the key when it ends shouldn't miss how it ended.
    public mutating func jump() {
        switch phase {
        case .ready: start()
        case .running: if y == 0, !holdsDown { leap() }
        case .over: if sinceOver > 0.75 { start() }
        }
    }

    /// Letting go early makes a smaller jump, but never one that's too small for a cactus.
    public mutating func letGo() { if y > 0 { cut() } }

    /// Down on the ground ducks, and in the air it comes down fast.
    public mutating func down(_ on: Bool) {
        if on, !holdsDown, y > 0 { dives = true; up = -1 }
        if !on { dives = false }
        holdsDown = on && phase == .running
    }

    private mutating func start() {
        self = DinoGame(best: best, seed: seed)
        phase = .running
        leap()
    }

    private mutating func leap() {
        up = 10 + speed / 10
        y = 0.001
        reachedMinimum = false
        dives = false
        sounds.append(.jump)
    }

    private mutating func cut() { if reachedMinimum, up > 5 { up = 5 } }

    // MARK: Time

    public mutating func advance(_ seconds: Double) {
        // After a hiccup it goes on where it was instead of jumping ahead.
        var left = min(max(seconds, 0), 0.05)
        if phase == .over { sinceOver += left }
        while left > 0, phase == .running {
            let dt = min(left, 1.0 / 120)
            left -= dt
            step(dt)
        }
    }

    private mutating func step(_ dt: Double) {
        let frames = dt * 60
        time += dt
        sinceLanding += dt
        if y > 0 { fly(frames) }
        speed = min(speed + 0.001 * frames, 13)
        distance += speed * frames
        for i in obstacles.indices { obstacles[i].x -= (speed + obstacles[i].extra) * frames }
        obstacles.removeAll { $0.x + $0.width < 0 }
        // A moment to get going before anything comes.
        if time > 3, obstacles.last.map({ $0.x + $0.width + $0.gap < Self.width }) ?? true { add() }
        count(dt)
        if obstacles.contains(where: hits) {
            phase = .over
            sinceOver = 0
            best = max(best, score)
            sounds.append(.crash)
        }
    }

    private mutating func fly(_ frames: Double) {
        y += (up * frames - 0.5 * Self.gravity * frames * frames) * (dives ? 3 : 1)
        up -= Self.gravity * frames
        if y > 30 || dives { reachedMinimum = true }
        if y > 63 { cut() }
        if y <= 0 { y = 0; up = 0; dives = false; sinceLanding = 0 }
    }

    private mutating func count(_ dt: Double) {
        if score / 100 > hundreds {
            hundreds = score / 100
            flash = 1.5
            sounds.append(.hundred)
        }
        flash = max(flash - dt, 0)
        if score / 700 > nights { nights = score / 700; dark = 12 }
        dark = max(dark - dt, 0)
        night += ((dark > 0 ? 1 : 0) - night) * (1 - exp(-dt * 7))
    }

    private mutating func add() {
        // Birds only come once it's fast, and nothing comes three times in a row.
        var kinds: [Kind] = speed >= 8.5 ? [.small, .large, .bird] : [.small, .large]
        let last = obstacles.suffix(2).map(\.kind)
        if last.count == 2, last[0] == last[1] { kinds.removeAll { $0 == last[0] } }
        let kind = kinds[random(0, kinds.count - 1)]
        var n = random(1, 3)
        if kind == .bird || speed < (kind == .small ? 4 : 7) { n = 1 }
        let wide = Self.size(kind).width * Double(n), least = (wide * speed + (kind == .bird ? 150 : 120) * 0.6).rounded()
        let lift = kind == .bird ? [0.0, 25, 50][random(0, 2)] : 0
        let extra = kind == .bird ? (random() > 0.5 ? 0.8 : -0.8) : 0
        made += 1
        obstacles.append(Obstacle(id: made, kind: kind, count: n, x: Self.width + Self.size(kind).width, lift: lift, extra: extra, gap: least * (1 + random() * 0.5)))
    }

    // MARK: Collisions

    /// A little smaller than it looks: near misses should feel like luck, not like cheating.
    private var body: [Box] {
        let x = Self.dinoX
        if ducks { return [Box(left: x + 4, right: x + 54, bottom: 2, top: 21)] }
        return [Box(left: x + 5, right: x + 34, bottom: y + 2, top: y + 24), Box(left: x + 31, right: x + 42, bottom: y + 20, top: y + 44)]
    }

    private func hits(_ o: Obstacle) -> Bool {
        let s = Self.size(o.kind)
        let b = o.kind == .bird ? Box(left: o.x + 6, right: o.x + 40, bottom: o.lift + 9, top: o.lift + 26) : Box(left: o.x + 3, right: o.x + o.width - 3, bottom: 0, top: s.height - 3)
        return body.contains { $0.left < b.right && $0.right > b.left && $0.bottom < b.top && $0.top > b.bottom }
    }
}

/// Short square-wave tones, like old computers made.
public enum Beep {
    /// A sound file with these notes one after another.
    public static func wav(_ notes: [(hertz: Double, seconds: Double)], volume: Double = 0.12) -> Data {
        let rate = 22050
        var samples: [Int16] = []
        for note in notes {
            let n = Int(note.seconds * Double(rate))
            for i in 0..<n {
                let t = Double(i) / Double(rate), high = (t * note.hertz).truncatingRemainder(dividingBy: 1) < 0.5
                // Fades out a little, so the end doesn't click.
                let fade = min(Double(n - i) / 200, 1) * volume
                samples.append(Int16((high ? 1 : -1) * fade * 32000))
            }
        }
        var out = Data()
        func put<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { out.append(contentsOf: $0) } }
        let size = samples.count * 2
        out.append(contentsOf: Array("RIFF".utf8)); put(UInt32(36 + size)); out.append(contentsOf: Array("WAVEfmt ".utf8))
        put(UInt32(16)); put(UInt16(1)); put(UInt16(1)); put(UInt32(rate)); put(UInt32(rate * 2)); put(UInt16(2)); put(UInt16(16))
        out.append(contentsOf: Array("data".utf8)); put(UInt32(size))
        samples.forEach { put($0) }
        return out
    }
}
