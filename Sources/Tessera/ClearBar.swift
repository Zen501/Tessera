import AppKit
import CoreGraphics
import NewDockKit
import QuartzCore
import SwiftUI
import TesseraCore
import TesseraProbe

/// A bar without a background: everything in the middle, and the sound of the Mac hanging along the top edge.
struct ClearBar: View {
    /// Room for the sound above the bar.
    static let sound: CGFloat = 13
    @ObservedObject var model: ShellModel
    @ObservedObject var state: ClearBarState
    @ObservedObject var media: MediaCenter
    let dock: DockModel
    let display: UInt32
    let hasNotch: Bool
    private var look: Look { model.look }
    private var seeThrough: CGFloat { model.config.number("bar:see_through") }

    var body: some View {
        ZStack(alignment: .top) {
            if model.config.bool("bar:sound") { SoundLine(color: look.text).frame(height: Self.sound).frame(maxWidth: .infinity) }
            Group {
                if hasNotch {
                    // The camera sits in the middle, so half goes on each side of it.
                    HStack(spacing: 210) {
                        HStack(spacing: 10) { left }.fixedSize().frame(maxWidth: .infinity, alignment: .trailing)
                        // Whatever has no room is left out whole. Nothing is ever cut in half.
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 9) { right(time: true, apps: 5) }.fixedSize()
                            HStack(spacing: 9) { right(time: false, apps: 5) }.fixedSize()
                            HStack(spacing: 7) { right(time: false, apps: 3) }.fixedSize()
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 16) { left; right(time: true, apps: 9) }.fixedSize()
                        HStack(spacing: 12) { left; right(time: true, apps: 5) }.fixedSize()
                        HStack(spacing: 9) { left; right(time: false, apps: 3) }.fixedSize()
                    }
                }
            }
            .padding(.top, Self.sound)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(model.animates ? FrameMotion.open : nil, value: media.title.isEmpty)
        }
        .font(.system(size: 13, weight: .medium)).foregroundStyle(look.text)
        // Keeps it readable over any wallpaper.
        .shadow(color: look.base.opacity(seeThrough > 50 ? 0.85 : 0), radius: 3, x: 0, y: 0)
        .background { if seeThrough < 100 { SeeThroughBack(look: look, amount: seeThrough, blurs: true, radius: 1) } }
        .popMenu { menu }
        .environment(\.layoutDirection, .leftToRight)
    }

    @ViewBuilder private var left: some View {
        if model.config.bool("bar:clear_workspaces") { WorkspacePill(model: model, display: display, cell: 20, vertical: false).frame(height: 28) }
        HStack(spacing: 0) {
            ForEach(BarPieces.rings(model.config), id: \.self) { id in
                let piece = BarPieces.ring(id)
                HoverButton(look: look, radius: 12, help: piece.name, action: { model.perform(.quickSettings) }) { ring(piece.symbol, value(id)).padding(.horizontal, 7).frame(height: 28) }
                    .popMenu { BarPieces.menu(model, id, BarPieces.ringsKey, BarPieces.allRings) }
                    .transition(.scale(scale: 0.4).combined(with: .opacity))
            }
        }
        .animation(model.animates ? FrameMotion.open : nil, value: model.config.text(BarPieces.ringsKey))
        if model.config.bool("bar:clear_song"), !media.title.isEmpty { ClearSong(model: model, media: media, place: state.place).transition(.scale(scale: 0.8).combined(with: .opacity)) }
    }

    @ViewBuilder private func right(time: Bool, apps: Int) -> some View {
        if !model.problems.isEmpty { tool("exclamationmark.triangle.fill", "Problems in tessera.conf", .orange) { model.perform(.settings) } }
        if model.away || model.paused {
            tool("pause.circle.fill", model.paused ? "Tiling is off. Turn on" : "Tiling is on another desktop. Use this one", look.accent) { if model.paused { model.togglePause() } else { model.useThisSpace() } }
        }
        HoverButton(look: look, radius: 12, help: "Dashboard", action: { model.perform(.dashboard) }) {
            HStack(spacing: 8) {
                Image(systemName: "square.grid.2x2.fill").font(.system(size: 14, weight: .semibold)).overlay(alignment: .topTrailing) { DueDot(notes: model.notes).offset(x: 5, y: -4) }
                if time, model.config.bool("bar:clear_time") {
                    HStack(spacing: 6) {
                        Text(verbatim: BarView.time(model.now, full: model.config.bool("bar:clock_24h"))).font(.system(size: 15, weight: .semibold)).monospacedDigit().contentTransition(.numericText())
                        Text(verbatim: "•")
                        Text(verbatim: ClearBarState.day(model.now))
                    }
                }
            }
            .padding(.horizontal, 8).frame(minWidth: 32, minHeight: 28)
        }
        if model.config.bool("bar:clear_apps") { BarApps(model: model, dock: dock, most: apps, isOpen: state.launcherIsOpen) }
        HStack(spacing: 1) {
            ForEach(BarPieces.tools(model.config), id: \.self) { id in
                let piece = BarPieces.tool(id)
                tool(piece.symbol, piece.name) { BarPieces.run(id, model) }
                    .popMenu { BarPieces.menu(model, id, BarPieces.toolsKey, BarPieces.allTools) }
                    .transition(.scale(scale: 0.4).combined(with: .opacity))
            }
        }
        .animation(model.animates ? FrameMotion.open : nil, value: model.config.text(BarPieces.toolsKey))
        if model.config.bool("bar:clear_battery"), let b = model.system.battery {
            HoverButton(look: look, radius: 12, help: "Battery", action: { model.perform(.quickSettings) }) {
                HStack(spacing: 2) {
                    if model.system.charging { Image(systemName: "bolt.fill").font(.system(size: 8, weight: .black)) }
                    Text(verbatim: "\(b)").font(.system(size: 11, weight: .bold)).monospacedDigit()
                }
                .foregroundStyle(b <= 20 && !model.system.charging ? Color.white : look.base).padding(.horizontal, 7).frame(minWidth: 32, minHeight: 18)
                .background(Capsule().fill(b <= 20 && !model.system.charging ? Color(red: 0.93, green: 0.3, blue: 0.3) : look.text)).padding(.horizontal, 3).frame(height: 28)
            }
        }
        if model.config.bool("bar:clear_weather") { ClearWeather(model: model, weather: model.weather) }
    }

    private func value(_ ring: String) -> Double {
        switch ring {
        case "memory": return model.system.memory
        case "cpu": return model.system.cpu
        case "gpu": return state.gpu
        case "disk": return state.disk
        case "battery": return Double(model.system.battery ?? 0) / 100
        default: return model.muted ? 0 : model.volume ?? 0
        }
    }

    private func ring(_ symbol: String, _ value: Double) -> some View {
        let v = min(max(value, 0), 1)
        return HStack(spacing: 6) {
            ZStack {
                Circle().stroke(look.text.opacity(0.25), lineWidth: 2.5)
                Circle().trim(from: 0, to: CGFloat(v)).stroke(v > 0.9 ? Color.orange : look.text, style: StrokeStyle(lineWidth: 2.5, lineCap: .round)).rotationEffect(.degrees(-90))
                Image(systemName: symbol).font(.system(size: 8.5, weight: .bold))
            }
            .frame(width: 19, height: 19)
            Text(verbatim: "\(Int((v * 100).rounded()))").monospacedDigit().contentTransition(.numericText()).frame(minWidth: 17, alignment: .leading)
        }
        .animation(model.animates ? .spring(response: 0.7, dampingFraction: 0.8) : nil, value: v)
    }

    private func tool(_ symbol: String, _ help: String, _ color: Color? = nil, _ run: @escaping () -> Void) -> some View {
        HoverButton(look: look, radius: 10, help: help, action: run) {
            Image(systemName: symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(color ?? look.text).frame(width: 30, height: 28).contentTransition(.symbolEffect(.replace))
        }
    }

    private var menu: [MenuEntry] {
        let c = model.config
        func flip(_ title: String, _ key: String) -> MenuEntry { MenuEntry(title, on: c.bool(key)) { model.setOption(key, c.bool(key) ? "false" : "true") } }
        let steps = [0, 25, 50, 75, 100].map { n in MenuEntry("\(n)%", on: Int(c.number("bar:see_through")) == n) { model.setOption("bar:see_through", "\(n)") } }
        return [MenuEntry("Rings", symbol: "gauge.with.dots.needle.67percent", children: BarPieces.switches(model, BarPieces.ringsKey, BarPieces.allRings)), MenuEntry("Tools", symbol: "wrench.adjustable.fill", children: BarPieces.switches(model, BarPieces.toolsKey, BarPieces.allTools)), .separator,
                flip("The sound along the edge", "bar:sound"), flip("Music", "bar:clear_song"), flip("Apps in the bar", "bar:clear_apps"), flip("Time in the bar", "bar:clear_time"), flip("Battery", "bar:clear_battery"), flip("Weather", "bar:clear_weather"),
                flip("Workspaces in the bar", "bar:clear_workspaces"), MenuEntry("See-through", symbol: "circle.lefthalf.filled", children: steps), .separator,
                MenuEntry("Bar settings…", symbol: "gearshape") { model.showSettings("panels", at: "Bar") }]
    }
}

/// The rings and tools that can be in the clear bar. You choose which, and in which order.
@MainActor
enum BarPieces {
    typealias Piece = (id: String, name: String, symbol: String)
    static let ringsKey = "bar:clear_rings", toolsKey = "bar:clear_tools"
    static let allRings: [Piece] = [("memory", "Memory", "memorychip"), ("cpu", "CPU", "cpu"), ("gpu", "GPU", "cube.fill"), ("disk", "Disk", "internaldrive"), ("battery", "Battery", "bolt.fill"), ("volume", "Volume", "speaker.wave.2.fill")]
    static let allTools: [Piece] = [
        ("picture", "Picture of a part of the screen", "viewfinder"), ("color", "Copy a color from the screen", "eyedropper"), ("notes", "Notes and to-dos", "square.and.pencil"), ("shortcuts", "Shortcuts", "keyboard"),
        ("levels", "Sound and brightness", "sun.max.fill"), ("settings", "Settings", "gearshape.fill"), ("wallpapers", "Wallpapers", "photo.fill"), ("lock", "Lock", "lock.fill"), ("terminal", "Terminal", "terminal.fill"),
        ("browser", "Browser", "globe"), ("side", "Side menu", "sidebar.left"), ("infinite", "Infinite desktop", "infinity"), ("power", "Power menu", "power"),
    ]
    static func rings(_ c: Config) -> [String] { Picked.list(c.text(ringsKey), all: allRings.map(\.id)) }
    static func tools(_ c: Config) -> [String] { Picked.list(c.text(toolsKey), all: allTools.map(\.id)) }
    static func ring(_ id: String) -> Piece { allRings.first { $0.id == id } ?? allRings[0] }
    static func tool(_ id: String) -> Piece { allTools.first { $0.id == id } ?? allTools[0] }

    static func run(_ id: String, _ model: ShellModel) {
        switch id {
        case "picture": BarTools.picture(model)
        case "color": BarTools.color(model)
        case "notes": model.perform(.notes)
        case "shortcuts": model.showSettings("keys")
        case "levels": model.showLevels()
        case "wallpapers": model.perform(.wallpapers)
        case "lock": model.perform(.lock)
        case "terminal": model.perform(.terminal)
        case "browser": model.openBrowser()
        case "side": model.perform(.toggleSideMenu)
        case "infinite": model.perform(.toggleInfinite)
        case "power": model.perform(.session)
        default: model.perform(.settings)
        }
    }

    /// All of them, with a mark on those that show.
    static func switches(_ model: ShellModel, _ key: String, _ all: [Piece]) -> [MenuEntry] {
        let now = Picked.list(model.config.text(key), all: all.map(\.id))
        return all.map { p in MenuEntry(p.name, symbol: p.symbol, on: now.contains(p.id)) { model.setOption(key, Picked.text(Picked.toggle(p.id, in: now))) } }
    }

    /// For one of them.
    static func menu(_ model: ShellModel, _ id: String, _ key: String, _ all: [Piece]) -> [MenuEntry] {
        let now = Picked.list(model.config.text(key), all: all.map(\.id))
        func save(_ l: [String]) { model.setOption(key, Picked.text(l)) }
        let others = all.filter { $0.id != id }.map { p in MenuEntry(p.name, symbol: p.symbol) { save(Picked.change(id, to: p.id, in: now)) } }
        return [
            MenuEntry("Change to", symbol: "arrow.triangle.2.circlepath", children: others),
            MenuEntry("Hide", symbol: "eye.slash") { save(Picked.toggle(id, in: now)) }, .separator,
            MenuEntry("Move left", symbol: "arrow.left") { save(Picked.move(id, by: -1, in: now)) },
            MenuEntry("Move right", symbol: "arrow.right") { save(Picked.move(id, by: 1, in: now)) }, .separator,
            MenuEntry("Show or hide", symbol: "checklist", children: switches(model, key, all)),
            MenuEntry("Bar settings…", symbol: "gearshape") { model.showSettings("panels", at: "Bar") },
        ]
    }
}

/// What the clear bar knows beyond the rest of Tessera. One for all displays, and asleep while there's no such bar.
@MainActor
final class ClearBarState: ObservableObject {
    @Published private(set) var gpu = 0.0
    @Published private(set) var disk = 0.0
    @Published var launcherIsOpen = false
    let media: MediaCenter, place = SongPlace()
    private var timer: Timer?, turn = 0

    init(_ m: MediaCenter) { media = m }

    /// true when it wasn't on yet.
    func start(_ model: ShellModel) -> Bool {
        guard timer == nil else { return false }
        place.start(media)
        turn = 0
        timer = every(3) { [weak self, weak model] in if let model { self?.read(model) } }
        read(model)
        return true
    }
    /// true when it was still on.
    func stop() -> Bool {
        guard timer != nil else { return false }
        timer?.invalidate()
        timer = nil
        place.stop()
        return true
    }

    private func read(_ model: ShellModel) {
        if turn % 20 == 0 { disk = About.disk; model.weather.refresh(model.config) }
        turn += 1
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let now = Self.load()
            DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { if let self, abs(self.gpu - now) > 0.004 { self.gpu = now } } }
        }
    }
    private nonisolated static func load() -> Double {
        var g = tprobe_gpu()
        let ok = tprobe_read_gpu(&g)
        return ok == 1 ? min(max(g.load, 0), 1) : 0
    }

    private static let days: DateFormatter = { let d = DateFormatter(); d.locale = Strings.locale; d.dateFormat = "EEE, dd/MM"; return d }()
    static func day(_ d: Date) -> String {
        if days.locale != Strings.locale { days.locale = Strings.locale }
        return days.string(from: d)
    }
}

private struct ClearWeather: View {
    @ObservedObject var model: ShellModel
    @ObservedObject var weather: WeatherCenter
    var body: some View {
        let hasCity = !model.config.text("weather:city").trimmingCharacters(in: .whitespaces).isEmpty
        let now = hasCity ? weather.now : nil
        HoverButton(look: model.look, radius: 12, help: hasCity ? "Weather" : "Choose your city", action: { model.showWeather() }) {
            HStack(spacing: 6) {
                Image(systemName: now.map { Weather.summary($0.code, isDay: $0.isDay).symbol } ?? "cloud.sun").font(.system(size: 14, weight: .medium)).contentTransition(.symbolEffect(.replace))
                // Without a city there's nothing to say yet. A click opens the place to choose one.
                Text(verbatim: now.map(degrees) ?? (hasCity ? "–°" : "?")).fontWeight(.semibold).monospacedDigit().contentTransition(.numericText())
            }
            .padding(.horizontal, 7).frame(minWidth: 40, minHeight: 28)
        }
        .animation(model.animates ? FrameMotion.move : nil, value: now)
    }
    private func degrees(_ w: Weather) -> String { "\(Int(w.temperature.rounded()))°" + (model.config.bool("weather:fahrenheit") ? "F" : "C") }
}

/// The song: a ring that fills while it plays, its name, and a button.
private struct ClearSong: View {
    @ObservedObject var model: ShellModel
    @ObservedObject var media: MediaCenter
    @ObservedObject var place: SongPlace
    private var look: Look { model.look }

    var body: some View {
        let name = media.artist.isEmpty ? media.title : media.title + " - " + media.artist
        HStack(spacing: 8) {
            HoverButton(look: look, radius: 12, help: "Next", action: { media.next() }) {
                HStack(spacing: 8) {
                    ZStack {
                        Circle().fill(look.text.opacity(0.25))
                        Pie(part: CGFloat(place.part ?? 0)).fill(look.text)
                        Image(systemName: "music.note").font(.system(size: 9, weight: .black)).foregroundStyle(look.base).shadow(color: look.text, radius: 1)
                    }
                    .frame(width: 21, height: 21).animation(model.animates ? .linear(duration: 0.5) : nil, value: place.part)
                    RunningText(text: name, width: 128, runs: model.animates && media.isPlaying)
                }
                .padding(.horizontal, 6).frame(height: 28)
            }
            Button { media.playPause() } label: {
                Image(systemName: media.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 10, weight: .black)).foregroundStyle(look.base).contentTransition(.symbolEffect(.replace))
                    .frame(width: 23, height: 23).background(RoundedRectangle(cornerRadius: media.isPlaying ? 12 : 8, style: .continuous).fill(look.text)).padding(3).contentShape(Rectangle())
            }
            .buttonStyle(SoftPress()).help(L(media.isPlaying ? "Pause" : "Play"))
            .animation(model.animates ? FrameMotion.open : nil, value: media.isPlaying)
        }
    }
}

private struct Pie: Shape {
    var part: CGFloat
    var animatableData: CGFloat { get { part } set { part = newValue } }
    func path(in r: CGRect) -> Path {
        var p = Path()
        guard part > 0.002 else { return p }
        if part > 0.998 { p.addEllipse(in: r); return p }
        let middle = CGPoint(x: r.midX, y: r.midY)
        p.move(to: middle)
        p.addArc(center: middle, radius: r.width / 2, startAngle: .degrees(-90), endAngle: .degrees(-90 + 360 * Double(part)), clockwise: false)
        p.closeSubpath()
        return p
    }
}

/// One line that walks past when it's longer than its place.
private struct RunningText: View {
    let text: String
    let width: CGFloat
    let runs: Bool
    @StateObject private var length = Local<CGFloat>(0)

    var body: some View {
        let far = length.value + 34, isLong = length.value > width
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !runs || !isLong)) { t in
            let walked = CGFloat(t.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: Double(max(far, 1)) / 26)) * 26
            HStack(spacing: 34) {
                line.background(GeometryReader { g in Color.clear.onAppear { length.value = g.size.width }.onChange(of: text) { _, _ in after(0.05) { length.value = g.size.width } } })
                if isLong { line }
            }
            .offset(x: runs && isLong ? -walked : 0)
        }
        .frame(width: width, alignment: .leading).clipped()
        .mask { LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: isLong ? 0.86 : 1), .init(color: isLong ? .clear : .black, location: 1)], startPoint: .leading, endPoint: .trailing) }
        .id(text)
    }
    private var line: some View { Text(verbatim: text).lineLimit(1).fixedSize() }
}

/// The tools in the bar.
@MainActor
enum BarTools {
    private static var picker: NSColorSampler?

    static func picture(_ model: ShellModel) {
        // Without the permission macOS would only show the wallpaper. Apple's own app always may.
        guard CGPreflightScreenCaptureAccess() else { applesOwn(); return }
        DispatchQueue.global(qos: .userInitiated).async {
            let before = DispatchQueue.main.sync { NSPasteboard.general.changeCount }
            Shell.tool("/usr/sbin/screencapture", ["-i", "-c"])
            DispatchQueue.main.async { MainActor.assumeIsolated { if NSPasteboard.general.changeCount != before { model.notify("Copied", "The picture is ready to paste.", symbol: "viewfinder") } } }
        }
    }
    private static func applesOwn() {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.screenshot.launcher") else { Shell.run("open -a Screenshot"); return }
        NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
    }
    static func color(_ model: ShellModel) {
        let p = NSColorSampler()
        picker = p
        p.show { color in
            MainActor.assumeIsolated {
                picker = nil
                guard let c = color?.usingColorSpace(.sRGB) else { return }
                let hex = String(format: "#%02X%02X%02X", Int((c.redComponent * 255).rounded()), Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded()))
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(hex, forType: .string)
                model.notify(hex, "The color is copied.", symbol: "eyedropper")
            }
        }
    }
}

// MARK: The sound along the edge

private struct SoundLine: NSViewRepresentable {
    let color: Color
    func makeNSView(context: Context) -> SoundLineView { SoundLineView(frame: .zero) }
    func updateNSView(_ v: SoundLineView, context: Context) { v.paint(NSColor(color).withAlphaComponent(0.6).cgColor) }
}

/// Small bars that hang from the top, loudest in the middle.
@MainActor
final class SoundLineView: NSView {
    private let shape = CAShapeLayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        shape.actions = ["path": NSNull(), "bounds": NSNull(), "position": NSNull()]
        layer?.addSublayer(shape)
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { SoundFeed.shared.remove(self) } else { SoundFeed.shared.add(self) }
    }
    override func layout() { super.layout(); shape.frame = bounds; draw([]) }
    func paint(_ c: CGColor) { shape.fillColor = c }

    var isSeen: Bool { window.map { $0.isVisible && $0.occlusionState.contains(.visible) } ?? false }

    func draw(_ sound: [Double]) {
        let w = bounds.width, h = bounds.height
        guard w > 20, h > 3 else { return }
        let pitch: CGFloat = 13, count = max(Int(w / pitch), 1), path = CGMutablePath()
        for i in 0..<count {
            // Low notes in the middle, high ones on both sides.
            let away = abs(Double(i) + 0.5 - Double(count) / 2) / (Double(count) / 2)
            let at = away * Double(max(sound.count - 1, 0)), a = Int(at), part = at - Double(a)
            var v = 0.0
            if a < sound.count { v = sound[a] * (1 - part) + sound[min(a + 1, sound.count - 1)] * part }
            let tall = 2 + (h - 3) * CGFloat(min(max(v, 0), 1))
            path.addRect(CGRect(x: CGFloat(i) * pitch + 1, y: h - tall, width: pitch - 2, height: tall))
        }
        shape.path = path
    }
}

/// Listens once for all the lines, and only while there's one to be seen.
@MainActor
final class SoundFeed {
    static let shared = SoundFeed()
    var onProblem: (String) -> Void = { _ in }
    private let tap = SoundTap(), ticker = DisplayTicker(), control = DispatchQueue(label: "dev.tessera.soundline")
    private var spectrum = Spectrum(bars: 48), views: [SoundLineView] = [], isOn = false, refused = false, quiet = 0.0, waited = 0.0

    private init() { ticker.onTick = { [weak self] in self?.tick($0) } }

    fileprivate func add(_ v: SoundLineView) {
        if !views.contains(where: { $0 === v }) { views.append(v) }
        guard !isOn, !refused else { return }
        isOn = true
        let tap = tap
        control.async { [weak self] in
            let problem = tap.start()
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    // The line stays, only flat.
                    if let problem { self.isOn = false; self.refused = true; self.onProblem(problem); return }
                    if self.isOn { self.ticker.start() }
                }
            }
        }
    }
    fileprivate func remove(_ v: SoundLineView) {
        views.removeAll { $0 === v }
        // A bar that's rebuilt is back in a moment.
        after(1) { [weak self] in if let self, self.views.isEmpty { self.stop() } }
    }
    func stop() {
        guard isOn else { return }
        isOn = false
        ticker.stop()
        let tap = tap
        control.async { tap.stop() }
    }

    private func tick(_ seconds: Double) {
        waited += seconds
        // Forty times a second is smooth for something this small. In silence five are enough.
        guard waited >= (quiet > 2 ? 0.2 : 0.024) else { return }
        let step = min(waited, 0.1)
        waited = 0
        let seen = views.filter(\.isSeen)
        guard !seen.isEmpty else { quiet = 3; return }
        spectrum.update(tap.samples(), rate: tap.rate, seconds: step)
        quiet = spectrum.isSilent ? quiet + step : 0
        if quiet > 1 { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for v in seen { v.draw(spectrum.bars) }
        CATransaction.commit()
    }
}
