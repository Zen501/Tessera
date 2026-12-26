import AppKit
import CoreGraphics
import CoreText
import NewDockKit
import SwiftUI
import TesseraCore

/// What the lyrics window shows right now.
@MainActor
final class LyricsShow: ObservableObject {
    enum Stage: Equatable {
        case words(LyricPiece)
        /// Playing, but nobody sings.
        case music
        case note(symbol: String, text: String, more: String)
        /// Not allowed to look the words up yet.
        case ask
    }
    @Published private(set) var stage = Stage.music
    /// The word being sung.
    @Published private(set) var word = -1
    /// When the words last changed, for backgrounds that answer to it.
    private(set) var changed = Date.distantPast
    let shell: ShellModel, media: MediaCenter
    private let center = LyricsCenter()
    private var timer: Timer?, pieces: [LyricPiece] = [], cut = (Lyrics(plain: ""), -1, 0.0), last = 0.0, song = "", lost = 0

    init(_ shell: ShellModel, _ media: MediaCenter) { self.shell = shell; self.media = media; center.showsOwn = true }

    func start() {
        stop()
        center.start(media, on: shell.config.bool("media:lyrics"))
        timer = every(0.05) { [weak self] in self?.tick() }
        tick()
    }
    func stop() { timer?.invalidate(); timer = nil; center.leave() }

    /// The words wait: at which moment of the song, and until when. Once more, and they go on at once.
    @Published private(set) var held: (at: Double, until: TimeInterval)?
    static let pause = 3.0
    /// Whether there are words that follow the song, so holding them and jumping makes sense.
    var canAlign: Bool { center.time != nil && !pieces.isEmpty }

    /// Words that are ahead wait 3 seconds for the song to catch up. Pressed again, they go on right then.
    func hold() {
        if held != nil { goOn(); return }
        guard canAlign, let t = center.time else { return }
        held = (t + shift + Self.lead, ProcessInfo.processInfo.systemUptime + Self.pause)
    }
    /// From here on the words go with the song as it is now, and next time as well.
    private func goOn() {
        guard let h = held else { return }
        held = nil
        if let t = center.time { align(h.at, with: t) }
    }
    /// The words are behind: the next line is the one that's sung now.
    func jump() {
        held = nil
        guard canAlign, let t = center.time, let next = LyricPieces.nextLine(after: t + shift + Self.lead, in: pieces) else { return }
        align(next + 0.02, with: t)
    }
    private func align(_ words: Double, with song: Double) { move(by: words - song - Self.lead - shift) }
    /// Eyes need a moment too.
    private static let lead = 0.18

    /// Seconds the words come earlier, for a song whose times are off. Kept per song.
    var shift: Double { saved[key] ?? 0 }
    func move(by seconds: Double?) {
        var s = saved
        if s.count > 200 { s = [:] }
        s[key] = seconds.map { min(max(shift + $0, -90), 90) }
        UserDefaults.standard.set(s, forKey: "lyricsShift")
        last = 0
        objectWillChange.send()
    }
    /// New words, new times.
    static func forgetShift(_ song: String) {
        var s = UserDefaults.standard.dictionary(forKey: "lyricsShift") ?? [:]
        if s.removeValue(forKey: song) != nil { UserDefaults.standard.set(s, forKey: "lyricsShift") }
    }
    /// There's a song, but nothing to show for it.
    var lacksWords: Bool {
        if media.title.isEmpty { return false }
        switch center.state {
        case .notSupported, .none, .failed, .off: return true
        case .found(let l): return !l.isTimed && !l.isInstrumental
        case .waiting, .loading: return false
        }
    }
    private var key: String { media.artist + "|" + media.title }
    private var saved: [String: Double] { UserDefaults.standard.dictionary(forKey: "lyricsShift") as? [String: Double] ?? [:] }

    private func tick() {
        let on = shell.config.bool("media:lyrics")
        if on != center.isOn { center.start(media, on: on) }
        if song != key { song = key; last = 0; lost = 0; held = nil }
        switch center.state {
        case .off: show(.ask)
        case .loading: show(.note(symbol: "music.quarternote.3", text: "Looking for the lyrics…", more: ""))
        case .waiting: show(.note(symbol: "music.note", text: "Nothing playing", more: "Play a song and its words show up here."))
        case .notSupported: show(.note(symbol: "quote.bubble", text: "Not supported", more: "Lyrics work with Spotify, SoundCloud, Apple Music and other music players."))
        case .none: show(.note(symbol: "quote.bubble", text: "No lyrics for this song", more: ""))
        case .failed: show(.note(symbol: "wifi.exclamationmark", text: "Can't reach lrclib.net", more: ""))
        case .found(let l) where l.isInstrumental: show(.music)
        case .found(let l) where !l.isTimed: show(.note(symbol: "clock.badge.questionmark", text: "These lyrics have no times", more: "So they can't follow the music. The dashboard's Media page shows them as a list."))
        case .found(let l): follow(l)
        }
    }

    private func follow(_ l: Lyrics) {
        let most = LyricsStyle.now(shell.config).words(shell.config), speed = Double(shell.config.number("lyrics:speed")) / 100
        if cut.0 != l || cut.1 != most || cut.2 != speed { cut = (l, most, speed); pieces = LyricPieces.cut(l, words: most, speed: speed) }
        if let h = held {
            if ProcessInfo.processInfo.systemUptime >= h.until { goOn() } else { return }
        }
        guard var t = center.time else {
            // The first answer from the player takes a moment.
            lost += 1
            show(lost < 60 ? .music : .note(symbol: "timer", text: "Can't tell where the song is", more: "To follow a browser tab, turn on Allow JavaScript from Apple Events in the browser's Developer menu."))
            return
        }
        lost = 0
        t += shift + Self.lead
        // The player's answers wobble a little. Without this a word would jump back for a moment.
        if t < last, last - t < 0.4 { t = last }
        last = t
        guard let i = LyricPieces.index(at: t, in: pieces) else { show(.music); return }
        let w = pieces[i].word(at: t) ?? -1
        if stage == .words(pieces[i]) { if w != word { word = w } } else { word = w; changed = Date(); show(.words(pieces[i])) }
    }

    private func show(_ s: Stage) {
        guard s != stage else { return }
        withAnimation(shell.animates ? .spring(response: 0.42, dampingFraction: 0.78) : nil) { stage = s }
    }
}

/// How the window looks.
enum LyricsStyle: String, CaseIterable {
    case storm, neon, karaoke, cover, glass, retro, paper, clear

    static func now(_ c: Config) -> LyricsStyle { LyricsStyle(rawValue: c.text("lyrics:style")) ?? .storm }
    static let names: [String: String] = ["storm": "Storm", "neon": "Neon", "karaoke": "Karaoke", "cover": "Album cover", "glass": "Glass", "retro": "Old computer", "paper": "Paper", "clear": "Only words"]
    static let wordNames: [String: String] = ["auto": "What suits the style", "1": "One word", "2": "Two words", "3": "Three words", "4": "Four words", "line": "The whole line"]
    var name: String { Self.names[rawValue] ?? rawValue }

    func words(_ c: Config) -> Int {
        let t = c.text("lyrics:words")
        if t == "auto" { return self == .karaoke || self == .glass ? 0 : self == .cover || self == .paper ? 4 : 2 }
        return Int(t) ?? 0
    }
    func capitals(_ c: Config) -> Bool {
        let t = c.text("lyrics:capitals")
        return t == "auto" ? [.storm, .neon, .retro, .clear].contains(self) : t == "yes"
    }

    func font(_ size: CGFloat) -> NSFont {
        func design(_ d: NSFontDescriptor.SystemDesign, _ w: NSFont.Weight) -> NSFont {
            let f = NSFont.systemFont(ofSize: size, weight: w)
            return f.fontDescriptor.withDesign(d).flatMap { NSFont(descriptor: $0, size: size) } ?? f
        }
        switch self {
        case .storm, .clear: return NSFont.systemFont(ofSize: size, weight: .black, width: .condensed)
        case .neon: return design(.rounded, .heavy)
        case .glass: return design(.rounded, .bold)
        case .karaoke, .cover: return NSFont.systemFont(ofSize: size, weight: .heavy)
        case .retro: return NSFont.monospacedSystemFont(ofSize: size, weight: .bold)
        case .paper: return design(.serif, .black)
        }
    }

    @MainActor func ink(_ look: Look) -> Color {
        switch self {
        case .storm: return Color(red: 0.72, green: 0.89, blue: 1)
        case .neon: return Color(red: 1, green: 0.93, blue: 0.99)
        case .retro: return Color(red: 0.45, green: 1, blue: 0.56)
        case .paper: return Color(red: 0.13, green: 0.11, blue: 0.1)
        case .glass: return look.text
        case .karaoke: return look.accent
        case .cover, .clear: return .white
        }
    }
    @MainActor func isDark(_ look: Look) -> Bool { self == .paper || (self == .glass && look.theme.isLight) || (self == .karaoke && look.theme.isLight) }
    var glow: Color {
        switch self {
        case .storm: return Color(red: 0.25, green: 0.62, blue: 1).opacity(0.75)
        case .neon: return Color(red: 1, green: 0.16, blue: 0.68).opacity(0.95)
        case .retro: return Color(red: 0.2, green: 1, blue: 0.4).opacity(0.55)
        case .cover, .clear: return Color.black.opacity(0.7)
        case .karaoke, .glass, .paper: return Color.clear
        }
    }
    /// Words that aren't sung yet.
    var waiting: Double { self == .karaoke ? 0.3 : 0.42 }
}

// MARK: - The window

@MainActor
final class LyricsWindow {
    static let standard = CGSize(width: 388, height: 218), least = CGSize(width: 188, height: 118)
    private let panel = OverlayPanel(level: .floating)
    private let show: LyricsShow
    private let model: ShellModel
    var isOpen: Bool { panel.isVisible }
    /// Opened and closed: the song only has to be watched in between.
    var onChange: (Bool) -> Void = { _ in }

    init(_ model: ShellModel, _ media: MediaCenter) {
        self.model = model
        show = LyricsShow(model, media)
        // Said out loud, it also takes clicks where almost nothing is drawn.
        panel.ignoresMouseEvents = false
        panel.title = L("Lyrics")
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        let host = PanelHostingView(rootView: LyricsWindowView(model: model, show: show, media: media, close: { [weak self] in self?.close() }))
        host.sizingOptions = []
        panel.contentView = host
    }

    func open() {
        if !panel.isVisible { panel.setFrame(place(), display: true) }
        restyle()
        onChange(true)
        show.start()
        panel.orderFrontRegardless()
    }
    func close() {
        guard panel.isVisible else { return }
        UserDefaults.standard.set(NSStringFromRect(panel.frame), forKey: "lyricsFrame")
        show.stop()
        panel.orderOut(nil)
        onChange(false)
    }
    func restyle() { panel.level = model.level(onTop: model.config.bool("lyrics:top")) }

    /// Where it was last time, unless that screen is gone.
    private func place() -> CGRect {
        let saved = NSRectFromString(UserDefaults.standard.string(forKey: "lyricsFrame") ?? "")
        if saved.width >= Self.least.width, saved.height >= Self.least.height, NSScreen.screens.contains(where: { $0.frame.contains(CGPoint(x: saved.midX, y: saved.midY)) }) { return saved }
        let s = NSScreen.main?.visibleFrame ?? .zero
        return CGRect(x: s.maxX - Self.standard.width - 40, y: s.minY + 110, width: Self.standard.width, height: Self.standard.height)
    }
}

/// Pulls its window bigger from the corner at the bottom right.
private struct ResizeCorner: NSViewRepresentable {
    final class Corner: NSView {
        private var from: (mouse: CGPoint, frame: CGRect)?
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { from = window.map { (NSEvent.mouseLocation, $0.frame) } }
        override func mouseUp(with event: NSEvent) { from = nil }
        override func mouseDragged(with event: NSEvent) {
            guard let w = window, let f = from else { return }
            let m = NSEvent.mouseLocation, limit = (w.screen ?? NSScreen.main)?.frame.size ?? CGSize(width: 1400, height: 900)
            let width = min(max(f.frame.width + m.x - f.mouse.x, LyricsWindow.least.width), limit.width)
            let height = min(max(f.frame.height - m.y + f.mouse.y, LyricsWindow.least.height), limit.height)
            w.setFrame(CGRect(x: f.frame.minX, y: f.frame.maxY - height, width: width, height: height), display: true)
        }
    }
    func makeNSView(context: Context) -> Corner { Corner(frame: .zero) }
    func updateNSView(_ v: Corner, context: Context) {}
}

private struct LyricsWindowView: View {
    @ObservedObject var model: ShellModel
    @ObservedObject var show: LyricsShow
    @ObservedObject var media: MediaCenter
    let close: () -> Void
    @StateObject private var hovering = Local(false)
    private var look: Look { model.look }
    private var style: LyricsStyle { LyricsStyle.now(model.config) }
    /// How much of what's behind shows, from 0 to 1.
    private var clearness: Double { style == .clear ? 1 : Double(model.config.number("lyrics:see_through")) / 100 }
    private var wordsClearness: Double { Double(model.config.number("lyrics:words_see_through")) / 100 }
    /// Without a background, letters need something to stand out against whatever is there.
    private var glow: Color { clearness < 0.45 || [.storm, .neon, .retro, .cover, .clear].contains(style) ? style.glow : style.isDark(look) ? Color.white.opacity(0.85) : Color.black.opacity(0.65) }
    /// Room around the window for its glow.
    static let margin: CGFloat = 14

    var body: some View {
        ZStack {
            LyricsBackground(style: style, look: look, show: show, media: media, moves: model.animates && media.isPlaying)
                .id(style.rawValue).transition(.opacity).opacity(style == .clear ? 1 : 1 - clearness)
            stage.padding(.horizontal, 20).padding(.vertical, 14).opacity((1 - wordsClearness) * (hovering.value ? 0.45 : 1))
            // Over the drawing, so every part of the window moves it. The buttons come after.
            DragHandle()
            if show.stage == .ask { ask } else if show.lacksWords { VStack { Spacer(minLength: 0); add }.padding(.bottom, 12) }
            if hovering.value { controls.transition(.opacity) }
        }
        .contentShape(Rectangle())
        .onHover { h in withAnimation(FrameMotion.move) { hovering.value = h } }
        .popMenu { menu }
        .padding(Self.margin)
        .environment(\.colorScheme, look.theme.isLight ? .light : .dark)
        .environment(\.locale, Strings.locale)
        .ignoresSafeArea()
    }

    // MARK: What's in it

    @ViewBuilder private var stage: some View {
        ZStack {
            switch show.stage {
            case .words(let p):
                BigWords(piece: p, word: show.word, style: style, look: look, glow: glow, capitals: style.capitals(model.config), moves: model.animates)
                    .id(p.id).transition(.asymmetric(insertion: .scale(scale: 0.82).combined(with: .opacity), removal: .scale(scale: 1.08).combined(with: .opacity)))
            case .music: MusicMark(color: style.ink(look), glow: glow, moves: model.animates && media.isPlaying).transition(.opacity)
            case .note(let symbol, let text, let more): note(symbol, text, more).transition(.opacity)
            case .ask: Color.clear
            }
        }
        .allowsHitTesting(false)
    }

    private func note(_ symbol: String, _ text: String, _ more: String) -> some View {
        VStack(spacing: 7) {
            Image(systemName: symbol).font(.system(size: 24, weight: .semibold))
            Text(L(text)).font(.system(size: 14, weight: .semibold))
            if !more.isEmpty { Text(L(more)).font(.system(size: 11)).opacity(0.75).multilineTextAlignment(.center) }
        }
        .minimumScaleFactor(0.6).foregroundStyle(style.ink(look)).shadow(color: glow, radius: 5)
    }

    private var ask: some View {
        VStack(spacing: 9) {
            Text(L("Tessera asks lrclib.net for the words. The song's title and artist are sent there, nothing else.")).font(.system(size: 11.5, weight: .medium)).multilineTextAlignment(.center).minimumScaleFactor(0.7).foregroundStyle(style.ink(look)).allowsHitTesting(false)
            HStack(spacing: 8) {
                PillButton(look: look, title: "Show the lyrics", filled: true) { model.setOption("media:lyrics", "true") }
                if show.lacksWords { add }
            }
        }
        .padding(.horizontal, 22)
    }

    private var add: some View { PillButton(look: look, title: "Add my own…", filled: show.stage != .ask) { model.editLyrics() } }

    // MARK: Buttons

    private var controls: some View {
        VStack {
            ViewThatFits(in: .horizontal) { upperRow(style: true); upperRow(style: false) }
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                Color.clear.frame(width: 26, height: 26)
                Spacer(minLength: 0)
                knob("backward.fill", "Previous") { media.previous() }
                knob(media.isPlaying ? "pause.fill" : "play.fill", media.isPlaying ? "Pause" : "Play") { media.playPause() }
                knob("forward.fill", "Next") { media.next() }
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 10, weight: .bold)).foregroundStyle(Color.white.opacity(0.9))
                    .frame(width: 26, height: 26).background(Circle().fill(Color.black.opacity(0.5)))
                    .overlay(ResizeCorner()).help(L("Pull to change the size"))
            }
        }
        .padding(9)
        .environment(\.layoutDirection, .leftToRight)
    }

    private func upperRow(style: Bool) -> some View {
        HStack(spacing: 6) {
            knob("xmark", "Close", close)
            Spacer(minLength: 0)
            if show.canAlign {
                knob(show.held == nil ? "hand.raised.fill" : "play.fill", show.held == nil ? "The words are too early: hold them for 3 seconds. Press again to go on sooner" : "Go on now", isOn: show.held != nil) { show.hold() }
                knob("text.line.first.and.arrowtriangle.forward", "The words are too late: show the next line now") { show.jump() }
            }
            if style { knob("paintpalette.fill", "Style") { PopMenu.shared.show(styles) } }
            knob("ellipsis", "More") { PopMenu.shared.show(menu) }
        }
    }

    private func knob(_ symbol: String, _ help: String, isOn: Bool = false, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Image(systemName: symbol).font(.system(size: 11, weight: .bold)).foregroundStyle(Color.white.opacity(0.95))
                .frame(width: 26, height: 26).background(Circle().fill(isOn ? look.accent : Color.black.opacity(0.5))).contentShape(Circle())
        }
        .buttonStyle(SoftPress()).help(L(help)).accessibilityLabel(L(help))
    }

    private var styles: [MenuEntry] {
        LyricsStyle.allCases.map { s in MenuEntry(s.name, on: s == style) { withAnimation(FrameMotion.move) { model.setOption("lyrics:style", s.rawValue) } } }
    }

    private var menu: [MenuEntry] {
        let c = model.config, words = c.text("lyrics:words"), capitals = style.capitals(c), top = c.bool("lyrics:top"), shift = show.shift
        let sizes = ["auto", "1", "2", "3", "4", "line"].map { w in MenuEntry(LyricsStyle.wordNames[w] ?? w, on: w == words) { model.setOption("lyrics:words", w) } }
        let speed = Int(c.number("lyrics:speed"))
        let speeds = [(70, "Slower"), (100, "Normal"), (140, "Faster"), (200, "Very fast")].map { n, name in MenuEntry(name, on: n == speed) { model.setOption("lyrics:speed", "\(n)") } }
        let times: [MenuEntry] = [
            MenuEntry("Hold the words for 3 seconds", symbol: "hand.raised") { show.hold() },
            MenuEntry("Show the next line now", symbol: "text.line.first.and.arrowtriangle.forward") { show.jump() }, .separator,
            MenuEntry("Words earlier", symbol: "gobackward") { show.move(by: 0.3) },
            MenuEntry("Words later", symbol: "goforward") { show.move(by: -0.3) },
            MenuEntry("Back to the song's own times", symbol: "arrow.uturn.backward") { show.move(by: nil) },
        ]
        let through = Int(c.number("lyrics:see_through")), words2 = Int(c.number("lyrics:words_see_through"))
        let clear = [0, 25, 50, 75, 100].map { n in MenuEntry("\(n)%", on: n == through) { withAnimation(FrameMotion.move) { model.setOption("lyrics:see_through", "\(n)") } } }
        let faint = [0, 20, 40, 60, 80].map { n in MenuEntry("\(n)%", on: n == words2) { withAnimation(FrameMotion.move) { model.setOption("lyrics:words_see_through", "\(n)") } } }
        return [
            MenuEntry("Style", symbol: "paintpalette", children: styles),
            MenuEntry("See-through background", symbol: "square.dashed", children: clear),
            MenuEntry("See-through words", symbol: "character.cursor.ibeam", children: faint),
            MenuEntry("Words at a time", symbol: "textformat.size", children: sizes),
            MenuEntry(shift == 0 ? "Timing of this song" : L("Timing of this song: %@ s", String(format: "%+.1f", shift)), symbol: "timer", children: times),
            MenuEntry("My own lyrics and times…", symbol: "square.and.pencil") { model.editLyrics() },
            MenuEntry("Speed of the words", symbol: "hare", children: speeds),
            .separator,
            MenuEntry("Capital letters", symbol: "textformat", on: capitals) { model.setOption("lyrics:capitals", capitals ? "no" : "yes") },
            MenuEntry("Always on top", symbol: "square.stack.3d.up", on: top) { model.setOption("lyrics:top", top ? "false" : "true") },
            .separator,
            MenuEntry("Close", symbol: "xmark") { close() },
        ]
    }
}

// MARK: - Words

/// The words as big as the window allows, each lighting up when it's sung.
private struct BigWords: View {
    let piece: LyricPiece
    let word: Int
    let style: LyricsStyle, look: Look, glow: Color
    let capitals: Bool, moves: Bool

    var body: some View {
        GeometryReader { g in
            let texts = piece.words.map { capitals ? $0.text.uppercased() : $0.text }
            let rtl = texts.contains(where: Self.isRightToLeft)
            let row = rtl ? 1.5 : capitals ? 1.02 : 1.2
            let fit = Self.fit(texts, style, row, g.size)
            VStack(spacing: 0) {
                ForEach(Array(fit.rows.enumerated()), id: \.offset) { r in
                    HStack(spacing: fit.size * Self.space) { ForEach(Array(r.element), id: \.self) { i in one(i, texts[i], fit.size, rtl) } }
                        .frame(height: fit.size * row)
                }
            }
            .environment(\.layoutDirection, rtl ? .rightToLeft : .leftToRight)
            .frame(width: g.size.width, height: g.size.height)
            .rotationEffect(.degrees(style == .paper ? (piece.id % 2 == 0 ? -1.6 : 1.4) : 0))
        }
        .accessibilityElement(children: .ignore).accessibilityLabel(piece.text)
    }

    static let space = 0.24
    static func isRightToLeft(_ t: String) -> Bool { t.unicodeScalars.contains { (0x590...0x8FF).contains($0.value) || (0xFB1D...0xFEFC).contains($0.value) } }

    static func fit(_ texts: [String], _ style: LyricsStyle, _ row: Double, _ box: CGSize) -> LyricFit.Layout {
        let f = style.font(100)
        let widths = texts.map { Double(NSAttributedString(string: $0, attributes: [.font: f]).size().width) / 100 + 0.02 }
        return LyricFit.fit(widths: widths, space: space, height: row, width: Double(box.width), tall: Double(box.height), most: 150)
    }

    private func one(_ i: Int, _ text: String, _ size: Double, _ rtl: Bool) -> some View {
        let sung = i <= word, ink = style.ink(look)
        let next = i + 1 < piece.words.count ? piece.words[i + 1].start : min(piece.end, piece.words[i].start + 0.7)
        let label = Text(verbatim: text).font(Font(style.font(size) as CTFont))
        return ZStack {
            if style == .karaoke {
                label.foregroundColor(look.text.opacity(style.waiting))
                label.foregroundColor(ink).shadow(color: glow, radius: size * 0.08).mask {
                    Rectangle().scaleEffect(x: sung ? 1 : 0, y: 1, anchor: UnitPoint(x: rtl ? 1 : 0, y: 0.5))
                        .animation(moves ? .linear(duration: min(max(next - piece.words[i].start, 0.08), 1.2)) : nil, value: sung)
                }
            } else {
                label.foregroundColor(ink).shadow(color: sung ? glow : Color.clear, radius: size * (style == .neon ? 0.16 : 0.1))
                    .opacity(sung ? 1 : style.waiting)
                    .animation(moves ? .easeOut(duration: 0.16) : nil, value: sung)
            }
        }
        .fixedSize()
    }
}

/// Between the words: a note that breathes.
private struct MusicMark: View {
    let color: Color, glow: Color
    let moves: Bool
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20, paused: !moves)) { t in
            let x = moves ? sin(t.date.timeIntervalSinceReferenceDate * 1.7) : 0
            Image(systemName: "music.note").font(.system(size: 34, weight: .bold)).foregroundStyle(color)
                .shadow(color: glow, radius: 8).opacity(0.62 + x * 0.22).scaleEffect(1 + x * 0.05)
        }
        .accessibilityLabel(L("Only music"))
    }
}

// MARK: - Backgrounds

private struct LyricsBackground: View {
    let style: LyricsStyle, look: Look
    let show: LyricsShow
    @ObservedObject var media: MediaCenter
    let moves: Bool
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: style == .paper || style == .retro ? 8 : 18, style: .continuous) }

    var body: some View {
        Group {
            switch style {
            case .storm: storm
            case .neon: neon
            case .karaoke: panel(look.base, [look.accent.opacity(0.7), look.accent.opacity(0.25)])
            case .glass: glass
            case .cover: cover
            case .retro: retro
            case .paper: paper
            // Nearly nothing, but enough for the pointer to hold on to.
            case .clear: shape.fill(Color.black.opacity(0.012))
            }
        }
        .accessibilityHidden(true)
    }

    private func panel(_ fill: Color, _ edge: [Color]) -> some View {
        shape.fill(fill).overlay(shape.strokeBorder(LinearGradient(colors: edge, startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.4)).shadow(color: Color.black.opacity(0.35), radius: 8)
    }

    private var storm: some View {
        let light = Color(red: 0.62, green: 0.85, blue: 1)
        return ZStack {
            shape.fill(LinearGradient(colors: [Color(red: 0.06, green: 0.12, blue: 0.27), Color(red: 0.02, green: 0.04, blue: 0.12)], startPoint: .topLeading, endPoint: .bottomTrailing))
            TimelineView(.animation(minimumInterval: 1.0 / 24, paused: !moves)) { t in
                let now = t.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 100_000), since = t.date.timeIntervalSince(show.changed)
                // New words make it swell. It never flashes: that isn't good for everybody's eyes.
                let swell = moves && since >= 0 && since < 6 ? min(since / 0.3, 1) * exp(-since * 1.2) : 0
                Canvas { c, size in StormDrawing.draw(&c, size, now, swell) }
            }
            .clipShape(shape)
            shape.strokeBorder(light.opacity(0.9), lineWidth: 1.6)
        }
        .shadow(color: Color(red: 0.25, green: 0.6, blue: 1).opacity(0.6), radius: 9)
    }

    private var neon: some View {
        let pink = Color(red: 1, green: 0.2, blue: 0.7), blue = Color(red: 0.15, green: 0.85, blue: 1)
        return shape.fill(LinearGradient(colors: [Color(red: 0.09, green: 0.02, blue: 0.14), Color(red: 0.02, green: 0.02, blue: 0.09)], startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay(shape.strokeBorder(LinearGradient(colors: [pink, blue], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 5).blur(radius: 5).opacity(0.8).clipShape(shape))
            .overlay(shape.strokeBorder(LinearGradient(colors: [pink, blue], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 2))
            .shadow(color: pink.opacity(0.55), radius: 10)
    }

    private var glass: some View {
        shape.fill(.regularMaterial).overlay(shape.strokeBorder(look.shine, lineWidth: 1.2)).shadow(color: Color.black.opacity(0.25), radius: 8)
    }

    private var cover: some View {
        ZStack {
            shape.fill(Color(red: 0.12, green: 0.12, blue: 0.14))
            GeometryReader { g in
                ZStack {
                    if let a = media.artwork { Image(nsImage: a).resizable().scaledToFill().frame(width: g.size.width, height: g.size.height).blur(radius: 16).scaleEffect(1.2) }
                    Color.black.opacity(0.38)
                }
                .frame(width: g.size.width, height: g.size.height)
            }
            .clipShape(shape)
            shape.strokeBorder(Color.white.opacity(0.25), lineWidth: 1)
        }
        .shadow(color: Color.black.opacity(0.4), radius: 9)
    }

    private var retro: some View {
        let green = Color(red: 0.3, green: 1, blue: 0.45)
        return ZStack {
            shape.fill(Color(red: 0.01, green: 0.07, blue: 0.03))
            Canvas { c, size in StormDrawing.lines(&c, size) }.clipShape(shape)
            shape.strokeBorder(green.opacity(0.5), lineWidth: 1.4)
        }
        .shadow(color: green.opacity(0.3), radius: 8)
    }

    private var paper: some View {
        shape.fill(LinearGradient(colors: [Color(red: 0.98, green: 0.95, blue: 0.88), Color(red: 0.94, green: 0.89, blue: 0.79)], startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay(shape.strokeBorder(Color(red: 0.55, green: 0.45, blue: 0.3).opacity(0.35), lineWidth: 1)).shadow(color: Color.black.opacity(0.35), radius: 7, y: 3)
    }
}

/// Streaks of light that drift slowly over dark blue.
private enum StormDrawing {
    static func hash(_ a: Int, _ b: Int) -> Double {
        let mixed: Int = (a &* 73_856_093) ^ (b &* 19_349_663)
        var x: UInt64 = UInt64(bitPattern: Int64(mixed)) &+ 0x9E37_79B9_7F4A_7C15
        x = (x ^ (x >> 30)) &* 0xBF58_476D_1CE4_E5B9
        x = (x ^ (x >> 27)) &* 0x94D0_49BB_1331_11EB
        x = (x ^ (x >> 31)) >> 11
        return Double(x) / 9_007_199_254_740_992
    }
    /// Smooth between the steps.
    static func noise(_ seed: Int, _ x: Double) -> Double {
        let i = floor(x), f = x - i, s = f * f * (3 - 2 * f)
        let a = hash(seed, Int(i)), b = hash(seed, Int(i) + 1)
        return a + (b - a) * s
    }

    static func bolt(_ n: Int, _ size: CGSize, _ time: Double) -> Path {
        let w = Double(size.width), h = Double(size.height), steps = 22
        let from = (Double(n) + hash(n, 1)) / 6 * w * 1.2 - w * 0.1, lean = (hash(n, 2) - 0.5) * w * 0.7
        var p = Path()
        for k in 0...steps {
            let t = Double(k) / Double(steps)
            let wave = (noise(n * 31 + 7, t * 3.2 + time * 0.09) - 0.5) * w * 0.26, jag = (noise(n * 31 + 9, Double(k) * 0.9 + time * 0.16) - 0.5) * h * 0.2
            let point = CGPoint(x: from + lean * t + wave + jag, y: -0.08 * h + t * h * 1.16)
            if k == 0 { p.move(to: point) } else { p.addLine(to: point) }
        }
        return p
    }

    /// Many faint lines on top of each other look like haze, and cost less than a blur.
    static let layers: [(CGFloat, Double)] = [(40, 0.022), (30, 0.026), (21, 0.032), (14, 0.042), (8.5, 0.06), (4.5, 0.1), (2.2, 0.22), (0.9, 0.5)]

    static func draw(_ c: inout GraphicsContext, _ size: CGSize, _ time: Double, _ swell: Double) {
        let light = Color(red: 0.6, green: 0.82, blue: 1)
        for n in 0..<6 {
            let on = 0.25 + 0.75 * noise(n * 31 + 3, time * 0.22), path = bolt(n, size, time)
            let strength = min(on * (0.75 + swell * 0.6), 1.1)
            for (wide, bright) in layers {
                c.stroke(path, with: .color(light.opacity(bright * strength)), style: StrokeStyle(lineWidth: wide, lineCap: .round, lineJoin: .round))
            }
        }
    }

    /// The lines of an old screen.
    static func lines(_ c: inout GraphicsContext, _ size: CGSize) {
        var y: CGFloat = 0, p = Path()
        while y < size.height { p.addRect(CGRect(x: 0, y: y, width: size.width, height: 1)); y += 3 }
        c.fill(p, with: .color(Color.black.opacity(0.35)))
    }
}

/// Settings > Developer.
struct LyricsOptions: View {
    @ObservedObject var shell: ShellModel
    let look: Look

    var body: some View {
        SettingsGroup(look: look, title: "Lyrics window", note: "Right-click the window for the same options, and to move the words of a song earlier or later. The hand holds them for 3 seconds and the arrow shows the next line now. That's kept for each song.") {
            choice("Style", "lyrics:style", LyricsStyle.names)
            choice("Words at a time", "lyrics:words", LyricsStyle.wordNames)
            choice("Capital letters", "lyrics:capitals", ["auto": "What suits the style", "yes": "On", "no": "Off"])
            slider("Speed of the words", "lyrics:speed")
            slider("See-through background", "lyrics:see_through")
            slider("See-through words", "lyrics:words_see_through")
            SettingsRow(look: look, name: "Always on top") { flip("Always on top", "lyrics:top") }
            SettingsRow(look: look, name: "Your own lyrics", detail: "For the song that's playing: write the words and tap along to set the times") { PillButton(look: look, title: "Add or change…") { shell.editLyrics() } }
            SettingsRow(look: look, name: "Find lyrics on lrclib.net", detail: "The title and artist of what's playing are sent there") { flip("Find lyrics on lrclib.net", "media:lyrics") }
        }
    }

    private func choice(_ name: String, _ key: String, _ names: [String: String]) -> some View {
        SettingsRow(look: look, name: name) {
            Picker("", selection: Binding(get: { shell.config.text(key) }, set: { shell.setOption(key, $0) })) {
                if case .choice(let all)? = Config.options[key]?.kind { ForEach(all, id: \.self) { Text(L(names[$0] ?? $0)).tag($0) } }
            }
            .labelsHidden().fixedSize().accessibilityLabel(L(name))
        }
    }
    @ViewBuilder private func slider(_ name: String, _ key: String) -> some View {
        if case .number(let range)? = Config.options[key]?.kind {
            SettingsRow(look: look, name: name) {
                OptionSlider(look: look, name: name, value: Double(shell.config.number(key)), range: range.lowerBound...range.upperBound, step: 5, show: { "\(Int($0))%" }) { shell.setOption(key, Calculator.format($0)) }
            }
        }
    }
    private func flip(_ name: String, _ key: String) -> some View {
        Toggle("", isOn: Binding(get: { shell.config.bool(key) }, set: { shell.setOption(key, $0 ? "true" : "false") })).labelsHidden().toggleStyle(.switch).accessibilityLabel(L(name))
    }
}
