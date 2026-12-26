import AppKit
import UniformTypeIdentifiers
import Combine
import Foundation
import NewDockKit
import SwiftUI
import TesseraCore

/// The weather for the dashboard and the lock screen. Asked for at most every fifteen minutes, and only with a city set.
@MainActor
final class WeatherCenter: ObservableObject {
    @Published private(set) var now: Weather?
    @Published private(set) var place = ""
    @Published private(set) var isLoading = false
    /// In words, when it didn't work.
    @Published private(set) var problem: String?
    /// What the search found.
    @Published private(set) var found: [Weather.Place] = []
    @Published private(set) var isSearching = false
    private var askedFor = "", askedAt = Date.distantPast, searches = 0

    func refresh(_ c: Config, again: Bool = false) {
        let city = c.text("weather:city").trimmingCharacters(in: .whitespaces), fahrenheit = c.bool("weather:fahrenheit"), key = "\(city) \(c.text("weather:place")) \(fahrenheit)"
        guard !city.isEmpty else { askedFor = ""; if now != nil || problem != nil { now = nil; problem = nil; isLoading = false }; return }
        guard again || key != askedFor || Date().timeIntervalSince(askedAt) > 900 else { return }
        if key != askedFor { now = nil }
        askedFor = key
        askedAt = Date()
        isLoading = now == nil
        problem = nil
        // Picked in the search: it's known which one of that name is meant.
        let known = Weather.Place(saved: c.text("weather:place")).flatMap { $0.name == city ? $0 : nil }
        Task { [weak self] in
            var place = known, weather: Weather?, trouble = "Can't reach the weather service"
            if place == nil, let find = Weather.placeURL(city), let (data, _) = try? await URLSession.shared.data(from: find) {
                place = Weather.place(from: data)
                if place == nil { trouble = "There's no city with this name" }
            }
            if let place, let url = Weather.url(place, fahrenheit: fahrenheit), let (data, _) = try? await URLSession.shared.data(from: url) { weather = Weather(data: data) }
            let result = weather, name = place?.name ?? city, what = trouble
            await MainActor.run {
                guard let self, self.askedFor == key else { return }
                withAnimation(FrameMotion.move) {
                    self.isLoading = false
                    if let result { self.now = result; self.place = name } else { self.askedAt = .distantPast; if self.now == nil { self.problem = what } }
                }
            }
        }
    }

    /// Called with every letter; only the last one within a moment is sent.
    func search(_ text: String) {
        searches += 1
        let mine = searches, q = text.trimmingCharacters(in: .whitespaces)
        guard q.count > 1 else { found = []; isSearching = false; return }
        isSearching = true
        after(0.3) { [weak self] in
            guard let self, mine == self.searches, let url = Weather.placeURL(q, language: Strings.code) else { return }
            Task { [weak self] in
                let hits = (try? await URLSession.shared.data(from: url)).map { Weather.places(from: $0.0) } ?? []
                await MainActor.run {
                    guard let self, mine == self.searches else { return }
                    withAnimation(FrameMotion.move) { self.found = hits; self.isSearching = false }
                }
            }
        }
    }
    func clearSearch() { searches += 1; found = []; isSearching = false }
}

/// The words of the song that's playing. Off until you ask for them, because the title goes to lrclib.net.
@MainActor
final class LyricsCenter: ObservableObject {
    enum State: Equatable { case off, waiting, loading, notSupported, none, failed, found(Lyrics) }
    @Published private(set) var state = State.off
    @Published private(set) var line: Int?
    /// The player says where it is in the song, so the words can follow.
    @Published private(set) var follows = false
    private var song = "", timer: Timer?, heard: (at: Double, when: TimeInterval)?, ticks = 0, isAsking = false, hasAsked = false, wasPlaying = false
    /// Shared, so the same song isn't looked up twice.
    private static var known: [String: State] = [:]
    private weak var media: MediaCenter?
    /// The page with the words is the open one.
    private var isShown = false
    /// Whether words may be looked up.
    private(set) var isOn = false
    /// Your own words show up even when none may be looked up.
    var showsOwn = false
    /// Goes up whenever words of your own are saved or removed, so everybody looks again.
    static var changes = 0
    private var seen = 0

    func start(_ m: MediaCenter, on: Bool) {
        media = m
        isShown = true
        if isOn != on { song = "" }
        isOn = on
        guard on || showsOwn else { stop(); state = .off; return }
        check()
        guard timer == nil else { return }
        timer = every(0.25) { [weak self] in self?.tick() }
    }
    func stop() { timer?.invalidate(); timer = nil; song = ""; heard = nil }
    func leave() { isShown = false; stop() }
    func resume() { if isShown, let media { start(media, on: isOn) } }

    /// Where the song is, to a fraction of a second.
    var time: Double? {
        guard let media, let h = heard else { return nil }
        return h.at + (media.isPlaying ? ProcessInfo.processInfo.systemUptime - h.when : 0)
    }

    private func tick() {
        ticks += 1
        // No internet a moment ago: once more every half minute.
        if state == .failed, ticks % 120 == 0 { song = "" }
        if seen != Self.changes { seen = Self.changes; song = "" }
        check()
        guard let media, case .found(let l) = state, l.isTimed else { return }
        let now = ProcessInfo.processInfo.systemUptime
        // Asking the player costs a little, so in between it's counted.
        if media.isPlaying != wasPlaying { wasPlaying = media.isPlaying; hasAsked = false }
        if ticks % 10 == 0 || !hasAsked, !isAsking {
            hasAsked = true
            isAsking = true
            let mine = song
            media.position { [weak self] p in
                guard let self else { return }
                self.isAsking = false
                guard mine == self.song else { return }
                self.heard = p.map { ($0.at, ProcessInfo.processInfo.systemUptime - 0.03) }
                if self.follows != (p != nil) { self.follows = p != nil }
            }
        }
        guard let h = heard else { if line != nil { line = nil }; return }
        let i = l.line(at: h.at + (media.isPlaying ? now - h.when : 0) + 0.2)
        if i != line { withAnimation(FrameMotion.move) { line = i } }
    }

    private func check() {
        guard let media else { return }
        let key = media.title.isEmpty ? " " : media.source + "|" + media.artist + "|" + media.title
        guard key != song else { return }
        song = key
        line = nil
        heard = nil
        hasAsked = false
        if media.title.isEmpty { state = .waiting; return }
        if let own = LyricsShelf.own.get(media.artist + "|" + media.title) { state = .found(own); return }
        guard isOn else { state = .off; return }
        guard Lyrics.supports(source: media.source) else { state = .notSupported; return }
        if let old = Self.known[key] { state = old; return }
        if let kept = LyricsShelf().get(media.artist + "|" + media.title) { Self.known[key] = .found(kept); state = .found(kept); return }
        load(key, media.title, media.artist)
    }

    private func load(_ key: String, _ title: String, _ artist: String) {
        state = .loading
        guard let media else { return }
        media.position { [weak self] in self?.load(key, title, artist, seconds: $0?.of) }
    }

    private func load(_ key: String, _ title: String, _ artist: String, seconds: Double?) {
        guard song == key else { return }
        let asked = Lyrics.clean(title: title, artist: artist)
        Task { [weak self] in
            var found: Lyrics?, reached = false
            // First exactly, then by the title as it stands.
            for (t, a) in [(asked.title, asked.artist), (title, artist)] where found == nil {
                guard let url = Lyrics.searchURL(title: t, artist: a) else { continue }
                var r = URLRequest(url: url)
                r.setValue("Tessera (https://github.com/Zen501/Tessera)", forHTTPHeaderField: "User-Agent")
                r.timeoutInterval = 12
                if let (data, _) = try? await URLSession.shared.data(for: r) { reached = true; found = Lyrics.best(from: data, seconds: seconds.flatMap { $0 > 5 ? $0 : nil }) }
            }
            let result = found.map { State.found($0) } ?? (reached ? State.none : State.failed)
            if let found { LyricsShelf().keep(found, for: artist + "|" + title) }
            await MainActor.run {
                guard let self, self.song == key else { return }
                if result != .failed { if Self.known.count > 60 { Self.known = [:] }; Self.known[key] = result }
                withAnimation(FrameMotion.move) { self.state = result }
            }
        }
    }
}

/// A picture of your own, wherever Tessera shows it.
@MainActor
final class FetchPictureModel: ObservableObject {
    @Published private(set) var picture: AnimatedPicture?
    private var stamp = ""
    private let slot: FetchPicture, pixels: Int
    init(_ slot: FetchPicture, pixels: Int = 720) { self.slot = slot; self.pixels = pixels }

    /// Also notices a picture that was set in the terminal.
    func refresh() {
        let path = slot.current(), date = path.flatMap { (try? FileManager.default.attributesOfItem(atPath: $0))?[.modificationDate] as? Date }
        let key = "\(path ?? "") \(date?.timeIntervalSince1970 ?? 0)"
        guard key != stamp else { return }
        stamp = key
        guard let path else { picture = nil; return }
        let pixels = pixels
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let p = (try? Data(contentsOf: URL(fileURLWithPath: path))).flatMap { AnimatedPicture(data: $0, pixels: pixels) }
            DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { if self?.stamp == key { self?.picture = p } } }
        }
    }

    /// true when a picture was chosen.
    @discardableResult
    func choose(_ notify: (String, String) -> Void) -> Bool {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.message = L("Choose a PNG, JPG or GIF. Tessera keeps a copy.")
        panel.level = .popUpMenu
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        keep(url, notify)
        return true
    }

    func keep(_ url: URL, _ notify: (String, String) -> Void) {
        // SVG and the like: drawn once, and kept as a PNG.
        var path = url.path
        if !FetchPicture.types.contains(url.pathExtension.lowercased()), let drawn = Self.draw(url) { path = drawn }
        do { try slot.keep(path) } catch { notify("This picture can't be used", (error as? FetchPicture.Problem)?.description ?? error.localizedDescription) }
        refresh()
    }
    func remove() { slot.remove(); refresh() }

    private static func draw(_ url: URL) -> String? {
        guard let image = NSImage(contentsOf: url), image.size.width > 0, image.size.height > 0 else { return nil }
        let k = 512 / max(image.size.width, image.size.height), w = Int(image.size.width * k), h = Int(image.size.height * k)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: max(w, 1), pixelsHigh: max(h, 1), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                         isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0), let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        image.draw(in: CGRect(x: 0, y: 0, width: w, height: h))
        NSGraphicsContext.restoreGraphicsState()
        let path = NSTemporaryDirectory() + "tessera-picture.png"
        guard let png = rep.representation(using: .png, properties: [:]), (try? png.write(to: URL(fileURLWithPath: path))) != nil else { return nil }
        return path
    }
}

/// A picture that plays if it can move. Fills its frame.
struct PictureView: NSViewRepresentable {
    let picture: AnimatedPicture
    var plays = true
    /// false keeps all of it in sight, for a GIF with a clear background.
    var fills = true
    final class Canvas: NSView {
        let shown = CALayer()
        var key: ObjectIdentifier?, plays = true
        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            shown.contentsGravity = .resizeAspectFill
            shown.masksToBounds = true
            layer?.addSublayer(shown)
        }
        required init?(coder: NSCoder) { fatalError("not used") }
        /// Clicks belong to the button the picture is in.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            shown.frame = bounds
            CATransaction.commit()
        }
    }
    func makeNSView(context: Context) -> Canvas { Canvas(frame: .zero) }
    func updateNSView(_ v: Canvas, context: Context) {
        v.shown.contentsGravity = fills ? .resizeAspectFill : .resizeAspect
        let key = ObjectIdentifier(picture.first)
        guard v.key != key || v.plays != plays else { return }
        v.key = key
        v.plays = plays
        picture.show(in: v.shown, plays: plays)
    }
}

/// tesserafetch right on the desktop, instead of the sound bars.
struct DeskFetch: View {
    static let size = CGSize(width: 560, height: 250)
    @ObservedObject var model: ShellModel
    @ObservedObject var pictures: FetchPictureModel
    private var look: Look { model.look }

    var body: some View {
        HStack(spacing: 22) {
            Group {
                if let p = pictures.picture { PictureView(picture: p, plays: model.animates).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous)) } else { DropPet(look: look, moves: model.animates).scaleEffect(1.7) }
            }
            .frame(width: 170, height: 170)
            VStack(alignment: .leading, spacing: 7) {
                Text(NSUserName() + "@" + (ProcessInfo.processInfo.hostName.split(separator: ".").first.map(String.init) ?? "mac")).foregroundStyle(look.accent).fontWeight(.bold)
                fact("os", "macOS " + About.macOS)
                fact("host", About.system("hw.model"))
                fact("kernel", "Darwin " + About.system("kern.osrelease"))
                fact("wm", "Tessera " + About.version)
                fact("uptime", About.uptime)
                fact("cpu", "\(Int(model.system.cpu * 100))%")
                fact("memory", "\(Int(model.system.memory * 100))%")
            }
            .font(.system(size: 14, weight: .medium, design: .monospaced))
            Spacer(minLength: 0)
        }
        .padding(24)
        .frame(width: Self.size.width, height: Self.size.height)
        .foregroundStyle(look.text)
        .panel(look, radius: 24)
        .environment(\.layoutDirection, .leftToRight)
        .onAppear { pictures.refresh() }
    }

    private func fact(_ name: String, _ value: String) -> some View {
        HStack(spacing: 0) { Text(name).foregroundStyle(look.accent).frame(width: 78, alignment: .leading); Text(value).lineLimit(1) }
    }
}

/// Facts in the style of neofetch, with the picture if there is one. On the dashboard and the lock screen.
struct FetchCard: View {
    @ObservedObject var model: ShellModel
    @ObservedObject var pictures: FetchPictureModel
    private var look: Look { model.look }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 10) {
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .black)).foregroundStyle(look.onAccent)
                    .frame(width: 24, height: 24).background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(look.accent))
                Text("tesserafetch").font(.system(size: 13, weight: .semibold, design: .monospaced))
                Spacer()
                Image(systemName: "apple.logo").font(.system(size: 17)).foregroundStyle(look.accent)
            }
            HStack(spacing: 12) {
                if let p = pictures.picture {
                    PictureView(picture: p, plays: model.animates).frame(width: 92, height: 92).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                VStack(alignment: .leading, spacing: 6) {
                    fact("os", "macOS " + About.macOS)
                    fact("wm", "Tessera")
                    fact("user", NSUserName())
                    fact("up", About.uptime)
                }
            }
            HStack(spacing: 9) { ForEach(Theme.all.prefix(6), id: \.name) { item in Circle().fill(Color(nsColor: item.theme.accentA)).frame(width: 13, height: 13) } }
                .frame(maxWidth: .infinity)
        }
        .environment(\.layoutDirection, .leftToRight)
        .popMenu {[
            MenuEntry("Choose a picture or GIF…", symbol: "photo") { pictures.choose { model.notify($0, $1, symbol: "exclamationmark.triangle.fill") } },
            MenuEntry("Remove the picture", symbol: "xmark") { pictures.remove() },
        ]}
        .onAppear { pictures.refresh() }
    }

    private func fact(_ name: String, _ value: String) -> some View {
        HStack(spacing: 0) {
            Text(name).foregroundStyle(look.accent).frame(width: 40, alignment: .leading)
            Text(value).lineLimit(1)
        }
        .font(.system(size: 12, weight: .medium, design: .monospaced))
    }
}
