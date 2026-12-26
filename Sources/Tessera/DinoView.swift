import AppKit
import CoreGraphics
import NewDockKit
import SwiftUI
import TesseraCore

/// The game between two frames, and whether it has the keyboard.
@MainActor
final class DinoPlay: ObservableObject {
    private static let key = "dinoBest"
    @Published private(set) var playing = false
    @Published private(set) var ended = false
    var hasSound = true
    private(set) var game = DinoPlay.fresh(UserDefaults.standard.integer(forKey: DinoPlay.key))
    private var last: Date?
    private lazy var jumps = NSSound(data: Beep.wav([(523, 0.05)]))
    private lazy var cheers = NSSound(data: Beep.wav([(587, 0.08), (784, 0.16)]))
    private lazy var crashes = NSSound(data: Beep.wav([(98, 0.07), (73, 0.12)], volume: 0.2))

    private static func fresh(_ best: Int) -> DinoGame { DinoGame(best: best, seed: UInt64.random(in: 1...UInt64.max)) }

    func stop() {
        guard playing else { return }
        save()
        playing = false
        ended = false
        last = nil
        game = Self.fresh(game.best)
    }

    /// `held`: the key is still down from before. That jumps again after landing, but never starts a new game.
    func press(held: Bool = false) {
        guard !held || game.phase == .running else { return }
        if !playing { playing = true; last = nil }
        game.jump()
        if ended, game.phase == .running { ended = false; last = nil }
    }
    func letGo() { game.letGo() }

    private func save() { UserDefaults.standard.set(game.best, forKey: Self.key) }

    func frame(_ now: Date) -> DinoGame {
        guard playing else { return game }
        game.advance(last.map { now.timeIntervalSince($0) } ?? 0)
        last = now
        let heard = game.takeSounds()
        guard !heard.isEmpty else { return game }
        // Not while the view is being drawn.
        after(0) { [weak self] in self?.play(heard) }
        if heard.contains(.crash) {
            after(0.1) { [weak self] in
                guard let self, self.playing, self.game.phase == .over else { return }
                self.save()
                self.ended = true
            }
        }
        return game
    }

    private func play(_ all: [DinoGame.Sound]) {
        guard hasSound else { return }
        for s in all {
            let sound = s == .jump ? jumps : s == .hundred ? cheers : crashes
            sound?.stop()
            sound?.play()
        }
    }

    /// Returns true when the key was for the game. Any other key ends it, and goes to the password as usual.
    func key(_ e: NSEvent) -> Bool {
        guard playing else { return false }
        let down = e.type == .keyDown
        switch e.keyCode {
        case 49, 126: if down { press(held: e.isARepeat) } else { letGo() }; return true
        case 125: if !e.isARepeat || !down { game.down(down) }; return true
        case 36, 76: if down, ended { press() }; return true
        case 53: if down { stop() }; return true
        default:
            if down { stop() }
            return false
        }
    }
}

/// The dinosaur waiting in its card. Clicking it starts the game.
struct DinoCard: View {
    let look: Look
    let moves: Bool
    @ObservedObject var play: DinoPlay

    var body: some View {
        VStack(spacing: 9) {
            TimelineView(.animation(minimumInterval: 1.0 / 12, paused: !moves || play.playing)) { t in
                let clock = t.date.timeIntervalSinceReferenceDate, away = play.playing, light = look.theme.isLight
                Canvas { c, size in DinoArt(game: DinoGame(), clock: clock, light: light, away: away).draw(&c, size) }
            }
            .frame(height: 104)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .environment(\.layoutDirection, .leftToRight)
            Text(L(play.playing ? "Space jumps, ↓ ducks, esc ends it" : "Click the dinosaur to play"))
                .font(.system(size: 11, weight: .medium)).foregroundStyle(look.dim).lineLimit(1).minimumScaleFactor(0.8)
                .contentTransition(.opacity).animation(.easeOut(duration: 0.2), value: play.playing)
        }
        .contentShape(Rectangle())
        .onTapGesture { play.press() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("Dinosaur game"))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { play.press() }
    }
}

/// The clock, which makes room for the game while you play.
struct DinoStage<Clock: View>: View {
    let look: Look
    let moves: Bool
    @ObservedObject var play: DinoPlay
    @ViewBuilder let clock: () -> Clock

    var body: some View {
        ZStack {
            clock().scaleEffect(play.playing ? 0.8 : 1).opacity(play.playing ? 0 : 1)
            if play.playing { DinoField(look: look, moves: moves, play: play).transition(.scale(scale: 0.45).combined(with: .opacity)) }
        }
        .frame(maxWidth: .infinity)
        .animation(moves ? FrameMotion.open : nil, value: play.playing)
    }
}

private struct DinoField: View {
    let look: Look
    let moves: Bool
    @ObservedObject var play: DinoPlay
    @StateObject private var held = Local(false)

    var body: some View {
        let light = look.theme.isLight
        // Every refresh of the display, so it's as smooth as the display can be.
        TimelineView(.animation(minimumInterval: nil, paused: play.ended && play.game.sinceOver > 1.5)) { t in
            let g = play.frame(t.date), clock = t.date.timeIntervalSinceReferenceDate
            Canvas { c, size in DinoArt(game: g, clock: clock, light: light, away: false).draw(&c, size) }
                .overlay(alignment: .topTrailing) { score(g, DinoArt.ink(g.night, light)).padding(.top, 9).padding(.trailing, 13) }
                .overlay { if play.ended { over(DinoArt.ink(g.night, light), DinoArt.paper(g.night, light)).transition(.scale(scale: 0.7).combined(with: .opacity)) } }
        }
        .animation(moves ? FrameMotion.open : nil, value: play.ended)
        .aspectRatio(CGFloat(DinoGame.width / DinoGame.height), contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .environment(\.layoutDirection, .leftToRight)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { _ in if !held.value { held.value = true; play.press() } }
            .onEnded { _ in held.value = false; play.letGo() })
    }

    private func over(_ ink: Color, _ paper: Color) -> some View {
        VStack(spacing: 9) {
            Text(L("GAME OVER")).font(.system(size: 17, weight: .heavy, design: .monospaced)).kerning(Strings.isRightToLeft ? 0 : 7).foregroundStyle(ink)
            Image(systemName: "arrow.counterclockwise").font(.system(size: 14, weight: .black)).foregroundStyle(paper)
                .frame(width: 38, height: 30).background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(ink))
        }
        .offset(y: -6)
    }

    private func score(_ g: DinoGame, _ ink: Color) -> some View {
        HStack(spacing: 11) {
            if g.best > 0 { Text(verbatim: "HI " + Self.digits(g.best)).opacity(0.65) }
            Text(verbatim: Self.digits(g.shownScore)).opacity(g.blinks ? 0 : 1)
        }
        .font(.system(size: 13, weight: .bold, design: .monospaced)).foregroundStyle(ink)
    }

    private static func digits(_ n: Int) -> String { String(repeating: "0", count: max(5 - String(n).count, 0)) + String(n) }
}

/// Pictures made of squares, a letter for each: # is the body, + the lighter parts, o the eye.
private struct Sprite {
    let body: Path, light: Path, eye: Path
    static let dot: CGFloat = 2

    init(_ rows: [String]) {
        // Side by side squares become one bar, and all bars one shape, so no seams show between them.
        func collect(_ letter: Character) -> Path {
            var p = Path()
            for (y, row) in rows.enumerated() {
                var from: Int?
                for (x, c) in (row + " ").enumerated() {
                    if c == letter { from = from ?? x } else if let f = from {
                        p.addRect(CGRect(x: CGFloat(f) * Self.dot, y: CGFloat(y - rows.count) * Self.dot, width: CGFloat(x - f) * Self.dot, height: Self.dot))
                        from = nil
                    }
                }
            }
            return p
        }
        body = collect("#"); light = collect("+"); eye = collect("o")
    }

    private static let head = ["                 #### ", "                ######", "                ##o###", "                ######"]
    private static let hurtHead = ["                 #### ", "                ##o#o#", "                ###o##", "                ##o#o#"]
    private static let back = [
        "                ####  ",
        "                ####  ",
        "                ####  ",
        "        ++      ####  ",
        "     ++ ++ ++   ####  ",
        "  ++ ++++++++   ####  ",
        "  +++++++++++  #####  ",
        "   ++++++++++++#####  ",
        "#  ++##########+####  ",
        "## #################  ",
        "###################   ",
        " #################    ",
        "  ###############     ",
        "    ############      ",
    ]
    private static let still = ["    ### ##  ###       ", "    ##  ##  ##        ", "    ##  ##  ##        ", "    ### ### ###       "]
    static let stands = Sprite(head + back + still)
    static let hurt = Sprite(hurtHead + back + still)
    static let runs = [
        Sprite(head + back + ["    ###  ## ###       ", "    ##       ##       ", "    ##       ##       ", "    ###      ###      "]),
        Sprite(head + back + ["     ### ### ##       ", "      ##  ##          ", "      ##  ##          ", "      ### ###         "]),
    ]
    private static let flat = [
        "       ++  ++  ++            ",
        "   ++ ++++++++++++    ###### ",
        "#   ++++++++++++++   ########",
        "##  ###############+####o####",
        "#############################",
        " ########################### ",
        "  ######################     ",
        "   ###################       ",
        "     ###############         ",
    ]
    static let ducks = [
        Sprite(flat + ["     ###   ##   ###          ", "     ###        ###          "]),
        Sprite(flat + ["       ### ### ##            ", "       ###  ###              "]),
    ]
    static let small = [
        Sprite(["   ##   ", "   ##   ", "   ##   ", "   ## # ", "   ## ##", " # ## ##", "## ## ##", "## ## ##", "## #####", "## #### ", "## ##   ", "#####   ", " ####   ", "   ##   ", "   ##   ", "   ##   ", "   ##   "]),
        Sprite(["   ##   ", "   ##   ", " # ##   ", "## ##   ", "## ##   ", "## ## # ", "## ## ##", "##### ##", " #### ##", "   ## ##", "   #####", "   #### ", "   ##   ", "   ##   ", "   ##   ", "   ##   ", "   ##   "]),
    ]
    static let large = [
        Sprite(["    ####    ", "    ####    ", "    ####    ", "    ####    ", "    #### ## ", "    #### ###", "    #### ###", " ## #### ###", "### #### ###", "### #### ###", "### #### ###", "### ########", "### ####### ", "### ######  ",
                "########    ", " #######    ", "  ######    ", "    ####    ", "    ####    ", "    ####    ", "    ####    ", "    ####    ", "    ####    ", "    ####    ", "    ####    "]),
        Sprite(["    ####    ", "    ####    ", "    ####    ", " ## ####    ", "### ####    ", "### ####    ", "### ####    ", "### #### ## ", "### #### ###", "### #### ###", "######## ###", " ####### ###", "  ###### ###", "    ########",
                "    ####### ", "    ######  ", "    ####    ", "    ####    ", "    ####    ", "    ####    ", "    ####    ", "    ####    ", "    ####    ", "    ####    ", "    ####    "]),
    ]
    static let birds = [
        Sprite(["         ##            ", "         ###           ", "         ####          ", "    ##   #####         ", "   ###   ######        ", "  #o##   #######       ", " #####   ########      ", "####### ##########     ", "  #################### ",
                "     ################  ", "       ###########     ", "         #######       ", "                       ", "                       ", "                       ", "                       "]),
        Sprite(["                       ", "                       ", "                       ", "    ##                 ", "   ###                 ", "  #o##                 ", " #####                 ", "#######  #######       ", "  #################### ",
                "     ################  ", "       #############   ", "         ########      ", "         ######        ", "         ####          ", "         ###           ", "         ##            "]),
    ]
}

/// Draws the field. The dinosaur is Tessera's own: a long neck, a small head, and plates along its back.
private struct DinoArt {
    let game: DinoGame
    let clock: Double
    let light: Bool
    /// The dinosaur isn't here: it's playing on the big field.
    let away: Bool
    private static let floor: CGFloat = 140
    private static let dot = Sprite.dot

    /// Light paper and dark ink by day in a light theme. Night turns them round, and so does a dark theme.
    private static func turned(_ night: Double, _ light: Bool) -> Double { light ? night : 1 - night }
    static func ink(_ night: Double, _ light: Bool) -> Color { Color(white: 0.33 + 0.4 * turned(night, light)) }
    static func paper(_ night: Double, _ light: Bool) -> Color { Color(white: 0.97 - 0.85 * turned(night, light)) }

    func draw(_ c: inout GraphicsContext, _ size: CGSize) {
        let k = size.height / CGFloat(DinoGame.height), width = size.width / k
        c.scaleBy(x: k, y: k)
        c.fill(Path(CGRect(x: 0, y: 0, width: width, height: 150)), with: .color(Self.paper(game.night, light)))
        let ink = Self.ink(game.night, light)
        sky(c, ink)
        ground(c, ink, width)
        for o in game.obstacles { obstacle(c, o, ink) }
        if !away { dino(c, ink) }
    }

    /// A block of `w` by `h` squares.
    private func block(_ p: inout Path, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) {
        p.addRect(CGRect(x: x, y: y, width: w * Self.dot, height: h * Self.dot))
    }

    /// Where something that repeats every `span` is, moving at `rate` of the ground's speed.
    private func drift(_ start: CGFloat, _ span: CGFloat, _ rate: Double) -> CGFloat {
        let moved = CGFloat((game.distance * rate).truncatingRemainder(dividingBy: Double(span)))
        let x = start - moved
        return x < -80 ? x + span : x
    }

    private func sky(_ c: GraphicsContext, _ ink: Color) {
        if game.night > 0.01 {
            for (i, s) in ([(60, 22), (170, 58), (255, 16), (330, 44), (430, 66), (520, 26), (650, 50)] as [(CGFloat, CGFloat)]).enumerated() {
                let x = drift(s.0, 720, 0.05)
                var star = Path()
                block(&star, x + 2, s.1, 1, 3); block(&star, x, s.1 + 2, 3, 1)
                c.fill(star, with: .color(ink.opacity(game.night * (0.5 + 0.3 * sin(clock * 2 + Double(i) * 1.7)))))
            }
            let x = drift(470, 720, 0.06)
            var moon = Path()
            for (row, bar) in ([(5, 4), (3, 4), (1, 5), (1, 4), (0, 5), (0, 5), (0, 5), (0, 5), (1, 4), (1, 5), (3, 4), (5, 4)] as [(CGFloat, CGFloat)]).enumerated() { block(&moon, x + bar.0 * 2, 26 + CGFloat(row) * 2, bar.1, 1) }
            c.fill(moon, with: .color(ink.opacity(0.85 * game.night)))
        }
        for (x, y) in [(90, 40), (300, 62), (480, 30), (640, 52)] as [(CGFloat, CGFloat)] {
            // Only the outline, as if drawn with a pen.
            let left = drift(x, 740, 0.2)
            var cloud = Path()
            block(&cloud, left, y + 12, 23, 1); block(&cloud, left, y + 10, 1, 1); block(&cloud, left + 2, y + 8, 4, 1); block(&cloud, left + 10, y + 4, 1, 2)
            block(&cloud, left + 12, y + 2, 3, 1); block(&cloud, left + 18, y, 5, 1); block(&cloud, left + 28, y + 2, 1, 2); block(&cloud, left + 30, y + 6, 4, 1); block(&cloud, left + 38, y + 8, 3, 1); block(&cloud, left + 44, y + 10, 1, 1)
            c.fill(cloud, with: .color(ink.opacity(0.35)))
        }
    }

    private func ground(_ c: GraphicsContext, _ ink: Color, _ width: CGFloat) {
        var line = Path(), grit = Path()
        // The line has small bumps and dips, and a gap where they are.
        var from: CGFloat = -10
        let bumps = ([(120, 8, -2), (390, 12, -2), (560, 7, 2), (700, 10, -2)] as [(CGFloat, CGFloat, CGFloat)]).map { (x: drift($0.0, 800, 1), w: $0.1, y: $0.2) }.sorted { $0.x < $1.x }
        for b in bumps {
            if b.x > from { line.addRect(CGRect(x: from, y: 133, width: b.x - from, height: 2)) }
            block(&line, b.x, 133 + b.y, b.w, 1)
            from = b.x + b.w * Self.dot
        }
        line.addRect(CGRect(x: from, y: 133, width: max(width + 10 - from, 0), height: 2))
        for (x, y, w) in [(20, 139, 3), (74, 144, 1), (130, 138, 2), (190, 145, 4), (236, 140, 1), (300, 143, 2), (352, 138, 5), (420, 145, 1), (470, 140, 2), (530, 144, 3), (590, 138, 1), (640, 142, 4), (700, 145, 2), (756, 139, 2)] as [(CGFloat, CGFloat, CGFloat)] {
            block(&grit, drift(x, 800, 1), y, w, 1)
        }
        c.fill(line, with: .color(ink))
        c.fill(grit, with: .color(ink.opacity(0.6)))
    }

    private func put(_ s: Sprite, _ c: GraphicsContext, _ x: CGFloat, _ y: CGFloat, _ ink: Color, eye: Bool = true) {
        var c = c
        c.translateBy(x: x, y: y)
        // Paper under the lighter parts and the eye, so the ground doesn't show through.
        let paper = GraphicsContext.Shading.color(Self.paper(game.night, light))
        c.fill(s.light, with: paper)
        c.fill(s.light, with: .color(ink.opacity(0.55)))
        c.fill(s.body, with: .color(ink))
        c.fill(s.eye, with: eye ? paper : .color(ink))
    }

    private func obstacle(_ c: GraphicsContext, _ o: DinoGame.Obstacle, _ ink: Color) {
        let x = CGFloat(o.x), y = Self.floor, step = CGFloat(DinoGame.size(o.kind).width)
        switch o.kind {
        case .small: for i in 0..<o.count { put(Sprite.small[(o.id + i) % 2], c, x + CGFloat(i) * step, y, ink) }
        case .large: for i in 0..<o.count { put(Sprite.large[(o.id + i) % 2], c, x + CGFloat(i) * step, y, ink) }
        case .bird: put(Sprite.birds[Int(game.time * 6) % 2], c, x, y - CGFloat(o.lift), ink)
        }
    }

    private func dino(_ base: GraphicsContext, _ ink: Color) {
        var c = base
        // The middle of its feet is at 0, 0.
        c.translateBy(x: CGFloat(DinoGame.dinoX) + 22, y: Self.floor - CGFloat(game.y))
        // It gives a little when it lands, and wobbles once.
        let give = CGFloat(0.09 * exp(-11 * game.sinceLanding) * cos(24 * game.sinceLanding))
        c.scaleBy(x: 1 + give * 0.7, y: 1 - give)
        switch game.phase {
        case .ready:
            // Waits and blinks now and then.
            put(Sprite.stands, c, -22, 0, ink, eye: clock.truncatingRemainder(dividingBy: 3.7) > 0.16)
        case .over: put(Sprite.hurt, c, -22, 0, ink)
        case .running:
            // Twelve steps a second, eight when ducking.
            if game.ducks { put(Sprite.ducks[Int(game.time * 8) % 2], c, -22, 0, ink) }
            else { put(game.isInAir ? Sprite.stands : Sprite.runs[Int(game.time * 12) % 2], c, -22, 0, ink) }
        }
    }
}
