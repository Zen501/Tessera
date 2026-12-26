import AppKit
import CoreGraphics
import NewDockKit
import SwiftUI
import TesseraCore

/// A menu as tall as the screen, on the side you choose: a small terminal, the music or video that plays, and its lyrics.
@MainActor
final class SideMenu {
    /// Between the menu and the edges of the screen.
    static let gap: CGFloat = 10
    private let panel = OverlayPanel(level: .floating)
    private let model: ShellModel, state = SideState()
    private var place: (frame: CGRect, onRight: Bool)?
    private var turn = 0
    /// Somebody looks at the music now, or no longer.
    var watch: (Bool) -> Void = { _ in }

    init(_ model: ShellModel, _ media: MediaCenter) {
        self.model = model
        state.media = media
        let h = PanelHostingView(rootView: SideMenuView(model: model, state: state, media: media, lyrics: state.lyrics, place: state.place, player: model.music, command: state.command))
        h.sizingOptions = []
        panel.contentView = h
    }

    /// nil lets it flow out.
    func show(_ frame: CGRect?, onRight: Bool) {
        guard let frame else {
            guard place != nil else { return }
            place = nil
            leave { [weak self] in self?.panel.orderOut(nil) }
            state.stop()
            watch(false)
            return
        }
        let old = place
        place = (frame, onRight)
        if old == nil {
            panel.setFrame(frame, display: true)
            state.onRight = onRight
            panel.orderFrontRegardless()
            watch(true)
            state.start(model)
            enter()
        } else if let old, old.onRight != onRight {
            // Out on one side, in on the other.
            leave { [weak self] in
                guard let self, let p = self.place else { return }
                self.state.onRight = p.onRight
                self.panel.setFrame(p.frame, display: true)
                self.enter()
            }
        } else if old?.frame != frame {
            if model.animates, state.shown {
                NSAnimationContext.runAnimationGroup { c in
                    c.duration = 0.34
                    c.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1)
                    panel.animator().setFrame(frame, display: true)
                }
            } else { panel.setFrame(frame, display: true) }
        }
        state.settingsChanged(model)
    }

    private func enter() {
        turn += 1
        let mine = turn
        // One refresh in the closed position first, so there's something to animate from.
        after(0.03) { [weak self] in
            guard let self, mine == self.turn else { return }
            withAnimation(self.model.animates ? .spring(response: 0.62, dampingFraction: 0.74) : nil) { self.state.shown = true }
        }
    }
    private func leave(_ then: @escaping @MainActor () -> Void) {
        turn += 1
        let mine = turn
        withAnimation(model.animates ? .spring(response: 0.38, dampingFraction: 0.95) : nil) { state.shown = false }
        after(model.animates ? 0.36 : 0) { [weak self] in if mine == self?.turn { then() } }
    }
}

@MainActor
final class SideState: ObservableObject {
    @Published var shown = false
    @Published var onRight = false
    let lyrics = LyricsCenter(), place = SongPlace(), command = CommandCard()
    fileprivate(set) weak var media: MediaCenter?

    init() { lyrics.showsOwn = true }

    fileprivate func start(_ model: ShellModel) {
        guard let media else { return }
        lyrics.start(media, on: model.config.bool("media:lyrics"))
        place.start(media)
        model.fetchPicture.refresh()
        settingsChanged(model)
    }
    fileprivate func settingsChanged(_ model: ShellModel) {
        let c = model.config
        if let media, lyrics.isOn != c.bool("media:lyrics") { lyrics.start(media, on: c.bool("media:lyrics")) }
        command.run(c.text("side:terminal") == "command" ? c.text("side:command") : "", every: Double(c.number("side:command_seconds")))
    }
    fileprivate func stop() { lyrics.stop(); place.stop(); command.run("", every: 0) }
}

/// Asks the player now and then where it is, and counts in between.
@MainActor
final class SongPlace: ObservableObject {
    /// 0...1. nil when the player doesn't say.
    @Published private(set) var part: Double?
    private weak var media: MediaCenter?
    private var timer: Timer?, heard: (at: Double, of: Double, when: TimeInterval)?, ticks = 0, song = "", wasPlaying = false, isAsking = false

    func start(_ m: MediaCenter) { media = m; ticks = 0; timer?.invalidate(); timer = every(0.5) { [weak self] in self?.tick() } }
    func stop() { timer?.invalidate(); timer = nil }

    private func tick() {
        guard let media else { return }
        let key = media.artist + "|" + media.title, now = ProcessInfo.processInfo.systemUptime
        if key != song { song = key; heard = nil; ticks = 0; if part != nil { part = nil } }
        if media.isPlaying != wasPlaying { wasPlaying = media.isPlaying; ticks = 0 }
        guard !media.title.isEmpty else { return }
        // Tessera's own player costs nothing to ask.
        if ticks % (media.isOwn ? 1 : 10) == 0, !isAsking {
            isAsking = true
            media.position { [weak self] p in
                guard let self else { return }
                self.isAsking = false
                guard key == self.song else { return }
                self.heard = p.flatMap { $0.of > 0 ? ($0.at, $0.of, ProcessInfo.processInfo.systemUptime) : nil }
            }
        }
        ticks += 1
        let new = heard.map { min(max(($0.at + (media.isPlaying ? now - $0.when : 0)) / $0.of, 0), 1) }
        if new != part { part = new }
    }
}

/// What a command of yours prints, again and again.
@MainActor
final class CommandCard: ObservableObject {
    @Published private(set) var text = ""
    private var command = "", seconds = 0.0, timer: Timer?, isRunning = false

    fileprivate func run(_ c: String, every s: Double) {
        guard c != command || s != seconds else { return }
        if c != command { text = "" }
        command = c
        seconds = s
        timer?.invalidate()
        timer = nil
        guard !c.isEmpty else { return }
        timer = Tessera.every(max(s, 2)) { [weak self] in self?.ask() }
        ask()
    }

    private func ask() {
        guard !isRunning else { return }
        isRunning = true
        let c = command
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let out = Self.output(c)
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.isRunning = false
                    // Changed in the meantime.
                    guard c == self.command else { if !self.command.isEmpty { self.ask() }; return }
                    if out != self.text { withAnimation(FrameMotion.move) { self.text = out } }
                }
            }
        }
    }

    /// Never longer than ten seconds, and never more than fits.
    private nonisolated static func output(_ command: String) -> String {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = ["-lc", command]
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = pipe
        p.standardError = pipe
        do { try p.run() } catch { return error.localizedDescription }
        let stop = DispatchWorkItem { if p.isRunning { p.terminate() } }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 10, execute: stop)
        var data = Data()
        while true {
            let more = pipe.fileHandleForReading.availableData
            if more.isEmpty { break }
            data.append(more)
            if data.count > 64_000 { p.terminate(); break }
        }
        stop.cancel()
        return PlainOutput.text(String(decoding: data, as: UTF8.self), lines: 14, width: 60)
    }
}

private struct SideMenuView: View {
    @ObservedObject var model: ShellModel
    @ObservedObject var state: SideState
    @ObservedObject var media: MediaCenter
    @ObservedObject var lyrics: LyricsCenter
    @ObservedObject var place: SongPlace
    @ObservedObject var player: MusicPlayer
    @ObservedObject var command: CommandCard
    private var look: Look { model.look }
    private var radius: CGFloat { 24 }

    /// Words, and only then a place for them.
    private var words: Lyrics? {
        guard model.config.bool("side:lyrics"), case .found(let l) = lyrics.state, !l.isInstrumental, !l.lines.isEmpty else { return nil }
        return l
    }
    /// The wallpaper behind it moves, so the glass has to look again and again.
    private var isMoving: Bool { model.animates && ["video", "animated"].contains(model.config.text("wallpaper:kind")) }

    var body: some View {
        let away: CGFloat = (model.config.number("side:width") + 40) * (state.onRight ? 1 : -1)
        VStack(spacing: 10) {
            if model.config.text("side:terminal") != "none" { card { SideTerminal(model: model, pictures: model.fetchPicture, command: command) }.modifier(pour(0)) }
            if model.config.bool("side:media") { music.modifier(pour(1)) }
            if words != nil {
                card(8) { LyricsView(look: look, lyrics: lyrics, animates: model.animates, add: model.editLyrics, size: 15, side: 6) }
                    .mask { LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.09), .init(color: .black, location: 0.91), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom) }
                    .frame(maxHeight: .infinity).modifier(pour(2))
                    .transition(.opacity.combined(with: .offset(y: 60)))
            } else { Spacer(minLength: 0) }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(look.text)
        .background { SeeThroughBack(look: look, amount: model.config.number("side:see_through"), blurs: true, frost: Double(model.config.number("side:blur")) / 100, radius: radius, moving: isMoving).opacity(state.shown ? 1 : 0) }
        .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(look.text.opacity(0.12), lineWidth: 1).allowsHitTesting(false))
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .offset(x: state.shown ? 0 : away)
        // The panel reaches to the edge, so it flows out of there.
        .padding(state.onRight ? .trailing : .leading, SideMenu.gap)
        .animation(model.animates ? .spring(response: 0.6, dampingFraction: 0.78) : nil, value: words == nil)
        .animation(model.animates ? .spring(response: 0.5, dampingFraction: 0.8) : nil, value: media.title)
        .popMenu { menu }
        .environment(\.colorScheme, look.theme.isLight ? .light : .dark)
        .environment(\.locale, Strings.locale)
        .environment(\.layoutDirection, .leftToRight)
    }

    private func pour(_ i: Int) -> Pour { Pour(shown: state.shown, index: i, animates: model.animates, from: state.onRight ? 40 : -40) }

    private func card<C: View>(_ padding: CGFloat = 13, @ViewBuilder _ content: () -> C) -> some View {
        content().padding(padding).frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(look.text.opacity(0.07)))
    }

    // MARK: Music or video

    private var hasVideo: Bool { media.isOwn && player.track?.isVideo == true }

    @ViewBuilder private var music: some View {
        let small = words != nil && !hasVideo
        // The same pieces either way, so they float to their new places.
        let arrange = small ? AnyLayout(HStackLayout(alignment: .center, spacing: 12)) : AnyLayout(VStackLayout(spacing: 12))
        VStack(spacing: 10) {
            arrange {
                picture(small)
                VStack(alignment: small ? .leading : .center, spacing: 3) {
                    Text(media.title.isEmpty ? L("Nothing playing") : media.title).font(.system(size: 15, weight: .bold)).lineLimit(2)
                    if !media.artist.isEmpty { Text(verbatim: media.artist).font(.system(size: 12, weight: .medium)).foregroundStyle(look.accent).lineLimit(1) }
                    if !media.source.isEmpty { Text(verbatim: media.source).font(.system(size: 10.5)).foregroundStyle(look.dim).lineLimit(1) }
                }
                .multilineTextAlignment(small ? .leading : .center).frame(maxWidth: .infinity, alignment: small ? .leading : .center)
            }
            if let part = place.part { WaterBar(look: look, part: part, moves: model.animates && media.isPlaying, seek: media.isOwn ? { player.seek($0 * player.length) } : nil).transition(.opacity) }
            MediaButtons(look: look, media: media, size: 38)
            if model.config.bool("side:lyrics"), !model.config.bool("media:lyrics"), !media.title.isEmpty, words == nil {
                PillButton(look: look, title: "Show the lyrics") { model.setOption("media:lyrics", "true") }.help(L("Asks lrclib.net with the song's title and artist"))
            }
        }
        .padding(13).frame(maxWidth: .infinity)
        .background { WaterFill(look: look, level: media.title.isEmpty ? 0 : 0.1 + (place.part ?? 0.25) * 0.82, moves: model.animates && media.isPlaying, height: 6, strength: 0.13) }
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(look.text.opacity(0.07)))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    @ViewBuilder private func picture(_ small: Bool) -> some View {
        let width = model.config.number("side:width") - 50
        if hasVideo {
            VideoView(player: player.player).frame(width: width, height: width * 9 / 16).background(Color.black).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        } else {
            let size: CGFloat = small ? 74 : min(width, 210)
            ZStack {
                look.accent.opacity(0.16)
                if let a = media.artwork ?? media.icon { Image(nsImage: a).resizable().scaledToFill() }
                else { Image(systemName: "music.note").font(.system(size: size * 0.3, weight: .medium)).foregroundStyle(look.accent) }
            }
            .frame(width: size, height: size).clipShape(RoundedRectangle(cornerRadius: small ? 16 : 24, style: .continuous))
            .scaleEffect(media.isPlaying ? 1 : 0.95).animation(model.animates ? FrameMotion.open : nil, value: media.isPlaying)
        }
    }

    // MARK: Right-click

    private var menu: [MenuEntry] {
        let c = model.config
        func set(_ title: String, _ key: String, _ value: String, _ symbol: String? = nil) -> MenuEntry { MenuEntry(title, symbol: symbol, on: c.text(key) == value) { model.setOption(key, value) } }
        func flip(_ title: String, _ key: String) -> MenuEntry { MenuEntry(title, on: c.bool(key)) { model.setOption(key, c.bool(key) ? "false" : "true") } }
        let steps = { (key: String) in [0, 15, 30, 45, 60, 75, 90, 100].map { n in MenuEntry("\(n)%", on: Int(c.number(key)) == n) { model.setOption(key, "\(n)") } } }
        return [
            set("On the left", "side:position", "left", "sidebar.left"), set("On the right", "side:position", "right", "sidebar.right"), .separator,
            MenuEntry("See-through", symbol: "circle.lefthalf.filled", children: steps("side:see_through")), MenuEntry("Blur", symbol: "drop", children: steps("side:blur")), .separator,
            set("tesserafetch", "side:terminal", "fetch", "terminal"), set("A command of mine", "side:terminal", "command", "chevron.right.square"), set("No terminal", "side:terminal", "none"), .separator,
            flip("Music", "side:media"), flip("Lyrics", "side:lyrics"), .separator,
            MenuEntry("Open the terminal", symbol: "apple.terminal") { model.perform(.terminal) },
            MenuEntry("Side menu settings…", symbol: "gearshape") { model.showSettings("panels", at: "Side menu") },
            MenuEntry("Hide", symbol: "xmark") { model.setOption("side:enabled", "false") },
        ]
    }
}

/// tesserafetch, or whatever a command of yours prints.
private struct SideTerminal: View {
    @ObservedObject var model: ShellModel
    @ObservedObject var pictures: FetchPictureModel
    @ObservedObject var command: CommandCard
    private var look: Look { model.look }
    private var isFetch: Bool { model.config.text("side:terminal") == "fetch" }
    private var user: String { let n = model.config.text("side:name"); return n.isEmpty ? NSUserName() : n }
    private static let memory = ByteCountFormatter.string(fromByteCount: Int64(ProcessInfo.processInfo.physicalMemory), countStyle: .memory)

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .black)).foregroundStyle(look.onAccent).frame(width: 19, height: 19).background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(look.accent))
                Text(verbatim: isFetch ? "tesserafetch" : model.config.text("side:command")).font(.system(size: 12, weight: .semibold, design: .monospaced)).lineLimit(1)
                Spacer(minLength: 0)
            }
            if isFetch { fetch } else if model.config.text("side:command").isEmpty {
                PillButton(look: look, title: "Choose a command…") { model.showSettings("panels", at: "Side menu") }
            } else {
                Text(verbatim: command.text.isEmpty ? "…" : command.text).font(.system(size: 10.5, weight: .medium, design: .monospaced)).lineLimit(14).minimumScaleFactor(0.6)
                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).contentTransition(.opacity)
            }
        }
        .onAppear { pictures.refresh() }
    }

    private var fetch: some View {
        HStack(alignment: .center, spacing: 11) {
            Button { pictures.choose { model.notify($0, $1, symbol: "exclamationmark.triangle.fill") } } label: {
                Group {
                    if let p = pictures.picture { PictureView(picture: p, plays: model.animates) } else { SignIcon(size: 62, moves: model.animates) }
                }
                .frame(width: 84, height: 84).background(look.text.opacity(0.06)).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(SoftPress()).help(L("Click to choose another picture or GIF"))
            VStack(alignment: .leading, spacing: 5) {
                Text(verbatim: user).font(.system(size: 14, weight: .bold, design: .monospaced)).foregroundStyle(look.sweep).lineLimit(1).minimumScaleFactor(0.6)
                fact("os", "macOS " + About.macOS)
                fact("mem", "\(Int(model.system.memory * 100))% / " + Self.memory)
                fact("cpu", "\(Int(model.system.cpu * 100))%")
                fact("up", About.uptime)
            }
            Spacer(minLength: 0)
        }
    }
    private func fact(_ name: String, _ value: String) -> some View {
        HStack(spacing: 0) {
            Text(verbatim: name).foregroundStyle(look.accent).frame(width: 34, alignment: .leading)
            Text(verbatim: value).lineLimit(1).minimumScaleFactor(0.7).contentTransition(.numericText())
        }
        .font(.system(size: 11, weight: .medium, design: .monospaced))
    }
}

/// In Settings > Panels.
struct SideOptions: View {
    @ObservedObject var model: ShellModel
    let look: Look
    private func pick(_ key: String, _ all: [(String, String)]) -> some View {
        HStack { ForEach(all, id: \.0) { v, name in PillButton(look: look, title: name, filled: model.config.text(key) == v) { model.setOption(key, v) } } }
    }
    private func flip(_ name: String, _ key: String, _ detail: String = "") -> some View {
        SettingsRow(look: look, name: name, detail: detail) {
            Toggle("", isOn: Binding(get: { model.config.bool(key) }, set: { model.setOption(key, $0 ? "true" : "false") })).labelsHidden().toggleStyle(.switch).accessibilityLabel(L(name))
        }
    }
    private func slide(_ name: String, _ key: String, _ range: ClosedRange<Double>, _ step: Double, _ unit: String) -> some View {
        SettingsRow(look: look, name: name) {
            OptionSlider(look: look, name: name, value: Double(model.config.number(key)), range: range, step: step, show: { "\(Int($0))" + unit }) { model.setOption(key, Calculator.format($0)) }
        }
    }

    var body: some View {
        SettingsGroup(look: look, title: "Side menu", note: "As tall as the screen: a small terminal, the music or video that plays, and its lyrics when there are some. Windows keep clear of it. Right-click it for the same options.") {
            flip("Show the side menu", "side:enabled")
            if model.config.bool("side:enabled") {
                SettingsRow(look: look, name: "Side") { pick("side:position", [("left", "Left"), ("right", "Right")]) }
                slide("Width", "side:width", 240...460, 10, "")
                slide("See-through", "side:see_through", 0...100, 5, "%")
                slide("Blur", "side:blur", 0...100, 5, "%")
                SettingsRow(look: look, name: "The small terminal shows") { pick("side:terminal", [("fetch", "tesserafetch"), ("command", "A command of mine"), ("none", "Nothing")]) }
                if model.config.text("side:terminal") == "fetch" {
                    SettingsRow(look: look, name: "Name") { OptionText(look: look, value: model.config.text("side:name"), prompt: NSUserName()) { model.setOption("side:name", Flex.clean($0)) } }
                } else if model.config.text("side:terminal") == "command" {
                    SettingsRow(look: look, name: "Command", detail: "Runs in your shell again and again, so use one that ends by itself, like cal") { OptionText(look: look, value: model.config.text("side:command"), prompt: "cal") { model.setOption("side:command", $0) } }
                    slide("Every", "side:command_seconds", 2...300, 1, " s")
                }
                flip("Music and videos", "side:media")
                flip("Lyrics", "side:lyrics", "Only there when the song has some")
                if model.config.bool("side:lyrics") { flip("Look for lyrics on lrclib.net", "media:lyrics", "Sends the song's title and artist there") }
            }
        }
    }
}
