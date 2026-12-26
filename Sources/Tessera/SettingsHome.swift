import AppKit
import CoreGraphics
import NewDockKit
import SwiftUI
import TesseraCore

extension Look {
    /// Settings can have a color of its own: its background is a very dark (or very light) version of it.
    static func settings(_ look: Look, _ c: Config) -> Look {
        guard let color = parseColors(c.text("settings:color")).first else { return look }
        func mix(_ a: Int, _ b: Int, _ part: Double) -> Int {
            func one(_ shift: Int) -> Int {
                let x = Double((a >> shift) & 255), y = Double((b >> shift) & 255)
                let sum: Double = x * (1 - part) + y * part
                return Int(sum.rounded()) << shift
            }
            return one(16) | one(8) | one(0)
        }
        var l = look
        let light = look.theme.isLight
        l.theme = Theme(Palette(background: mix(light ? 0xF7F7FA : 0x121318, color, light ? 0.09 : 0.12), accent: color, second: mix(color, 0xFFFFFF, 0.3)))
        return l
    }
}

/// Who's sitting here. The name and the picture are your own.
struct Profile {
    @MainActor static func name(_ model: ShellModel) -> String {
        let own = model.config.text("settings:name")
        if !own.isEmpty { return own }
        let full = NSFullUserName()
        return full.split(separator: " ").first.map(String.init) ?? NSUserName()
    }
    static func greeting(_ d: Date) -> String {
        switch Calendar.current.component(.hour, from: d) {
        case 5..<12: return "Good morning, %@"
        case 12..<17: return "Good afternoon, %@"
        default: return "Good evening, %@"
        }
    }
    @MainActor static func choose(_ model: ShellModel, _ picture: FetchPictureModel? = nil) { (picture ?? model.facePicture).choose { model.notify($0, $1, symbol: "exclamationmark.triangle.fill") } }
    @MainActor static func menu(_ model: ShellModel, _ picture: FetchPictureModel) -> [MenuEntry] {
        var all = [MenuEntry("Choose a photo…", symbol: "photo") { choose(model, picture) }]
        if picture.picture != nil { all.append(MenuEntry("Remove the photo", symbol: "trash") { picture.remove() }) }
        return all
    }
}

/// Your photo in a circle. Click it to choose one.
struct Face: View {
    @ObservedObject var model: ShellModel
    @ObservedObject var picture: FetchPictureModel
    let look: Look
    let size: CGFloat
    @StateObject private var over = Local(false)

    var body: some View {
        Button { Profile.choose(model, picture) } label: {
            ZStack {
                Circle().fill(look.accent.opacity(0.2))
                if let p = picture.picture { PictureView(picture: p, plays: model.animates).frame(width: size, height: size).clipShape(Circle()) }
                else { Image(systemName: "person.fill").font(.system(size: size * 0.46, weight: .medium)).foregroundStyle(look.accent) }
                Circle().fill(Color.black.opacity(over.value ? 0.45 : 0))
                Image(systemName: "camera.fill").font(.system(size: size * 0.24, weight: .semibold)).foregroundStyle(Color.white).opacity(over.value ? 1 : 0).scaleEffect(over.value ? 1 : 0.5)
            }
            .frame(width: size, height: size).overlay(Circle().strokeBorder(look.text.opacity(0.28), lineWidth: max(size / 50, 1)).allowsHitTesting(false)).contentShape(Circle())
        }
        .buttonStyle(SoftPress()).help(L("Click or drop a picture to use your own photo")).accessibilityLabel(L("Choose a photo…"))
        .onHover { over.value = $0 }.animation(model.animates ? FrameMotion.open : nil, value: over.value)
        .dropDestination(for: URL.self) { urls, _ in
            guard let u = urls.first(where: \.isFileURL) else { return false }
            picture.keep(u) { model.notify($0, $1, symbol: "exclamationmark.triangle.fill") }
            return true
        }
        .popMenu { Profile.menu(model, picture) }
        .onAppear { picture.refresh() }
    }
}

/// On top of the list.
struct ProfileCard: View {
    @ObservedObject var model: ShellModel
    let look: Look
    var body: some View {
        HStack(spacing: 13) {
            Face(model: model, picture: model.facePicture, look: look, size: 52)
            VStack(alignment: .leading, spacing: 5) {
                Text(verbatim: Profile.name(model)).font(.system(size: 16, weight: .bold)).lineLimit(1)
                Label { Text(verbatim: "macOS " + About.macOS) } icon: { Image(systemName: "laptopcomputer") }
                    .font(.system(size: 10.5, weight: .semibold)).foregroundStyle(look.accent).padding(.horizontal, 8).frame(height: 20).background(Capsule().fill(look.accent.opacity(0.16)))
            }
            Spacer(minLength: 0)
        }
        .padding(11).background(DragHandle()).background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(look.base.opacity(0.5)))
    }
}

/// The page Settings opens on.
struct HomePage: View {
    @ObservedObject var model: ShellModel
    let look: Look
    let update: Bool
    @StateObject private var shown = Local(false)

    private struct Card: Identifiable { let id: String, name: String, detail: String, symbol: String, page: String, group: String }
    private static let cards = [
        Card(id: "theme", name: "Theme", detail: "Colors & styles", symbol: "paintpalette.fill", page: "wallpaper", group: "Colors"),
        Card(id: "wallpaper", name: "Wallpaper", detail: "Pick a new one", symbol: "photo.fill", page: "", group: ""),
        Card(id: "style", name: "Main style", detail: "Tessera or Lagoon", symbol: "drop.fill", page: "desktop", group: "Whole look"),
        Card(id: "bar", name: "Bar", detail: "Look & place", symbol: "menubar.rectangle", page: "panels", group: "Bar"),
        Card(id: "side", name: "Side menu", detail: "Terminal, music, lyrics", symbol: "sidebar.left", page: "panels", group: "Side menu"),
        Card(id: "launcher", name: "Launcher", detail: "All your apps", symbol: "magnifyingglass", page: "panels", group: "Small launcher"),
        Card(id: "lock", name: "Lock screen", detail: "Idle & lock", symbol: "lock.fill", page: "lock", group: ""),
        Card(id: "windows", name: "Windows", detail: "Tiling & gaps", symbol: "rectangle.split.2x2.fill", page: "windows", group: ""),
        Card(id: "keys", name: "Shortcuts", detail: "Every key", symbol: "keyboard.fill", page: "keys", group: ""),
    ]
    private static let tips: [(name: String, detail: String, symbol: String, page: String)] = [
        ("Make yourself at home", "Click the circle above to use your own photo.", "lightbulb", "home"),
        ("Two main styles", "Tessera has a frame around the screen. Lagoon has a bar on top and a side menu.", "drop", "desktop"),
        ("Colors from your wallpaper", "The theme follows the wallpaper, or you choose your own colors.", "paintpalette", "wallpaper"),
        ("An endless desktop", "⌥I turns the desktop into one without edges.", "infinity", "desktop"),
        ("Your own songs", "Music in Dev Tools keeps your mp3 and mp4 files, with covers and names of your own.", "music.note.list", "developer"),
    ]
    private var tip: (name: String, detail: String, symbol: String, page: String) { Self.tips[(Calendar.current.ordinality(of: .day, in: .era, for: model.now) ?? 0) % Self.tips.count] }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(spacing: 9) {
                Face(model: model, picture: model.facePicture, look: look, size: 124).padding(.bottom, 6)
                Text(L(Profile.greeting(model.now), Profile.name(model))).font(.system(size: 28, weight: .bold)).multilineTextAlignment(.center).lineLimit(2)
                Text(verbatim: Self.day(model.now) + "  •  " + BarView.time(model.now, full: model.config.bool("bar:clock_24h"))).font(.system(size: 14, weight: .medium)).monospacedDigit().foregroundStyle(look.dim)
                HStack(spacing: 9) {
                    pill("paintpalette.fill", L("Theme") + " • " + themeName) { go("wallpaper") }
                    pill("clock", L("Up %@", About.uptime)) { go("about") }
                    pill("square.grid.2x2.fill", "Tessera " + About.version) { go("about") }
                }
                .padding(.top, 5)
            }
            .frame(maxWidth: .infinity).padding(.top, 4)
            .modifier(Rise(shown: shown.value, index: 0, animates: model.animates))
            banner.modifier(Rise(shown: shown.value, index: 1, animates: model.animates))
            HStack(spacing: 10) {
                quick("Side menu", "sidebar.left", "side:enabled")
                quick("Infinite desktop", "infinity", "desktop:infinite")
                quick("Lyrics", "quote.bubble.fill", "media:lyrics")
                quick("Icons", "square.grid.3x3.fill", "icons:enabled")
                quick("Dev Tools", "hammer.fill", "dev:enabled")
            }
            .modifier(Rise(shown: shown.value, index: 2, animates: model.animates))
            Text(L("Make it yours")).font(.system(size: 17, weight: .bold)).modifier(Rise(shown: shown.value, index: 2, animates: model.animates))
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 12) {
                ForEach(Array(Self.cards.enumerated()), id: \.element.id) { i, c in card(c).modifier(Rise(shown: shown.value, index: 3 + i, animates: model.animates)) }
            }
            SettingsGroup(look: look, title: "This window") {
                SettingsRow(look: look, name: "Color", detail: "The first one follows your theme") { SettingsColors(model: model, look: look) }
                SettingsRow(look: look, name: "Name") { OptionText(look: look, value: model.config.text("settings:name"), prompt: Profile.name(model)) { model.setOption("settings:name", Flex.clean($0)) } }
                SettingsRow(look: look, name: "Photo") {
                    HStack {
                        PillButton(look: look, title: "Choose…", filled: true) { Profile.choose(model) }
                        PillButton(look: look, title: "Remove") { model.facePicture.remove() }
                    }
                }
                SettingsRow(look: look, name: "See-through") {
                    OptionSlider(look: look, name: "See-through", value: Double(model.config.number("settings:see_through")), range: 0...90, step: 5, show: { "\(Int($0))%" }) { model.setOption("settings:see_through", Calculator.format($0)) }
                }
                SettingsRow(look: look, name: "Falling stars") {
                    Toggle("", isOn: Binding(get: { model.config.bool("settings:stars") }, set: { model.setOption("settings:stars", $0 ? "true" : "false") })).labelsHidden().toggleStyle(.switch).accessibilityLabel(L("Falling stars"))
                }
            }
            MakerCard(look: look, asks: model.config.bool("updates:check"), animates: model.animates)
        }
        .onAppear { after(0.02) { shown.value = true } }
    }

    private var themeName: String {
        let t = model.config.text("decoration:theme")
        return t == "auto" ? L("Automatic") : t == "custom" ? L("Your own colors") : t.capitalized
    }
    private func go(_ page: String, _ group: String = "") {
        if page.isEmpty { model.perform(.wallpapers) } else { model.settingsTab = page; SettingsSpot.shared.go(group) }
    }

    private func pill(_ symbol: String, _ text: String, _ run: @escaping () -> Void) -> some View {
        HoverButton(look: look, radius: 14, help: text, action: run) {
            HStack(spacing: 6) { Image(systemName: symbol).font(.system(size: 11, weight: .semibold)); Text(verbatim: text).font(.system(size: 12, weight: .semibold)).lineLimit(1) }
                .padding(.horizontal, 12).frame(height: 28).background(Capsule().fill(look.text.opacity(0.09)))
        }
    }

    private var banner: some View {
        let t = update ? (name: "There's a new version", detail: "Click to see what's new.", symbol: "arrow.down.circle", page: "update") : tip
        return Button { if t.page == "home" { Profile.choose(model) } else { go(t.page) } } label: {
            HStack(spacing: 16) {
                Image(systemName: t.symbol).font(.system(size: 20, weight: .semibold)).frame(width: 50, height: 50).background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(look.onAccent.opacity(0.16)))
                VStack(alignment: .leading, spacing: 4) {
                    Text(L(t.name)).font(.system(size: 15, weight: .bold))
                    Text(L(t.detail)).font(.system(size: 12.5, weight: .medium)).opacity(0.85).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(look.onAccent).padding(17).frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(look.accent.opacity(0.92))).contentShape(Rectangle())
        }
        .buttonStyle(SoftPress())
    }

    /// On or off with one click.
    private func quick(_ name: String, _ symbol: String, _ key: String) -> some View {
        let on = model.config.bool(key)
        return HoverButton(look: look, radius: 17, selected: on, help: name, action: { model.setOption(key, on ? "false" : "true") }) {
            VStack(spacing: 7) {
                Image(systemName: symbol).font(.system(size: 17, weight: .semibold)).foregroundStyle(on ? look.onAccent : look.text).frame(width: on ? 58 : 44, height: 40)
                    .background(RoundedRectangle(cornerRadius: on ? 14 : 20, style: .continuous).fill(on ? look.accent : look.text.opacity(0.1)))
                Text(L(name)).font(.system(size: 11.5, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 11).background(RoundedRectangle(cornerRadius: 17, style: .continuous).fill(look.text.opacity(0.055)))
        }
        .animation(model.animates ? .spring(response: 0.45, dampingFraction: 0.6) : nil, value: on)
        .accessibilityLabel(L(name)).accessibilityValue(L(on ? "On" : "Off"))
    }

    private func card(_ c: Card) -> some View {
        HoverButton(look: look, radius: 16, help: c.name, action: { go(c.page, c.group) }) {
            HStack(spacing: 12) {
                Image(systemName: c.symbol).font(.system(size: 16, weight: .semibold)).foregroundStyle(look.accent).frame(width: 42, height: 42).background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(look.text.opacity(0.1)))
                VStack(alignment: .leading, spacing: 3) {
                    Text(L(c.name)).font(.system(size: 13.5, weight: .bold)).lineLimit(1)
                    Text(L(c.detail)).font(.system(size: 11.5)).foregroundStyle(look.dim).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(13).background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(look.text.opacity(0.07)))
        }
    }

    private static let days: DateFormatter = { let d = DateFormatter(); d.locale = Strings.locale; d.dateFormat = "EEEE, d MMMM"; return d }()
    private static func day(_ d: Date) -> String {
        if days.locale != Strings.locale { days.locale = Strings.locale }
        return days.string(from: d)
    }
}

/// Colors for the Settings window alone.
struct SettingsColors: View {
    @ObservedObject var model: ShellModel
    let look: Look
    @StateObject private var change = Local(0)
    private static let some = [0x5B6CFF, 0xA97BFF, 0xFF6F9F, 0xFF7A59, 0xF2B544, 0x45C486, 0x35B6D6, 0xC9CDD6]
    private var now: Int? { parseColors(model.config.text("settings:color")).first }

    var body: some View {
        HStack(spacing: 7) {
            dot(nil)
            ForEach(Self.some, id: \.self) { dot($0) }
            ColorPicker("Color", selection: Binding(get: { Color(nsColor: Theme.color(now ?? 0x5B6CFF)) }, set: { new in
                let hex = BorderColors.hex(NSColor(new))
                change.value += 1
                let mine = change.value
                // The colour panel sends every step on the way.
                after(0.25) { if change.value == mine { save(hex) } }
            }), supportsOpacity: false).labelsHidden()
        }
    }
    private func save(_ c: Int?) { model.setOption("settings:color", c.map { String(format: "#%06X", $0) } ?? "") }
    private func dot(_ c: Int?) -> some View {
        let on = c == now
        return Button { save(c) } label: {
            ZStack {
                if let c { Circle().fill(Color(nsColor: Theme.color(c))) } else { Circle().fill(model.look.sweep) }
                if on { Image(systemName: "checkmark").font(.system(size: 9, weight: .black)).foregroundStyle(Color.black.opacity(0.7)) }
            }
            .frame(width: 22, height: 22).overlay(Circle().strokeBorder(look.text.opacity(on ? 0.9 : 0.15), lineWidth: on ? 2 : 1)).padding(2).contentShape(Rectangle())
        }
        .buttonStyle(SoftPress()).accessibilityLabel(c.map { String(format: "#%06X", $0) } ?? L("Like the theme"))
    }
}

/// The group Settings glides to, such as "Side menu" on the page with the panels.
@MainActor
final class SettingsSpot: ObservableObject {
    static let shared = SettingsSpot()
    @Published private(set) var wanted = ""
    /// Lights up for a moment, so your eye finds it.
    @Published private(set) var lit = ""
    private var turn = 0

    func go(_ group: String) { if wanted != group { wanted = group } }
    fileprivate func arrive(_ proxy: ScrollViewProxy, _ animates: Bool) {
        guard !wanted.isEmpty else { return }
        let group = wanted
        turn += 1
        let mine = turn
        // Once the page is there.
        after(0.16) { [weak self] in
            guard let self, self.wanted == group || self.lit == group else { return }
            self.wanted = ""
            withAnimation(animates ? .spring(response: 0.7, dampingFraction: 0.86) : nil) { proxy.scrollTo(group, anchor: .top); self.lit = group }
            after(1.6) { [weak self] in if mine == self?.turn { withAnimation(.easeOut(duration: 0.6)) { self?.lit = "" } } }
        }
    }
}

struct GlideTo: ViewModifier {
    let proxy: ScrollViewProxy
    let animates: Bool
    @ObservedObject private var spot = SettingsSpot.shared
    init(proxy: ScrollViewProxy, animates: Bool) { self.proxy = proxy; self.animates = animates }
    func body(content: Content) -> some View {
        content.onAppear { spot.arrive(proxy, animates) }.onChange(of: spot.wanted) { _, _ in spot.arrive(proxy, animates) }
    }
}

/// Things come up from below one after the other.
private struct Rise: ViewModifier {
    let shown: Bool
    let index: Int
    let animates: Bool
    func body(content: Content) -> some View {
        content.opacity(shown ? 1 : 0).offset(y: shown ? 0 : 26)
            .animation(animates ? .spring(response: 0.6, dampingFraction: 0.76).delay(0.045 * Double(index)) : nil, value: shown)
    }
}

/// Stars, and now and then one that falls. Behind the home page.
struct FallingStars: View {
    let color: Color
    let moves: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !moves)) { t in
            let now = t.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 100_000)
            Canvas { c, size in Self.draw(&c, size, now, color) }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    /// Always the same number for the same star.
    private static func chance(_ i: Int, _ k: Int) -> Double {
        let v = sin(Double(i) * 127.1 + Double(k) * 311.7) * 43758.5453
        return v - v.rounded(.down)
    }

    private static func draw(_ c: inout GraphicsContext, _ size: CGSize, _ now: Double, _ color: Color) {
        let w = Double(size.width), h = Double(size.height)
        for i in 0..<34 {
            let drift = (chance(i, 1) + now * (0.004 + chance(i, 2) * 0.006)).truncatingRemainder(dividingBy: 1)
            let glow = 0.22 + 0.25 * sin(now * (0.6 + chance(i, 3)) + chance(i, 4) * 6), r = 0.8 + chance(i, 5) * 1.1
            c.fill(Path(ellipseIn: CGRect(x: chance(i, 0) * w, y: drift * h, width: r * 2, height: r * 2)), with: .color(color.opacity(max(glow, 0.06))))
        }
        for i in 0..<5 {
            let every = 5.0 + Double(i) * 1.9, turn = now / every + chance(i, 6), round = Int(turn), part = (turn - turn.rounded(.down)) / 0.3
            guard part < 1 else { continue }
            let long = 60.0 + chance(round, i) * 70, x = (0.15 + chance(round, i + 7) * 0.85) * w - part * h * 0.22, y = part * (h * 0.75 + long) - long * 0.3
            let head = CGPoint(x: x, y: y), tail = CGPoint(x: x + long * 0.24, y: y - long)
            var line = Path()
            line.move(to: tail)
            line.addLine(to: head)
            let light = sin(part * .pi)
            c.stroke(line, with: .linearGradient(Gradient(colors: [color.opacity(0), color.opacity(0.75 * light)]), startPoint: tail, endPoint: head), lineWidth: 1.6)
            c.fill(Path(ellipseIn: CGRect(x: head.x - 1.8, y: head.y - 1.8, width: 3.6, height: 3.6)), with: .color(color.opacity(light)))
        }
    }
}

/// Who makes Tessera, at the end of the home page.
private struct MakerCard: View {
    let look: Look
    /// Whether GitHub may be asked for the picture.
    let asks: Bool
    let animates: Bool
    @ObservedObject private var maker = Maker.shared
    @StateObject private var over = Local(false)

    var body: some View {
        VStack(spacing: 13) {
            Button { Maker.open(Maker.github) } label: {
                VStack(spacing: 8) {
                    ZStack {
                        Circle().fill(look.sweep)
                        Text(verbatim: "Z").font(.system(size: 26, weight: .heavy, design: .rounded)).foregroundStyle(look.onAccent)
                        if let p = maker.picture { Image(nsImage: p).resizable().scaledToFill().frame(width: 64, height: 64).clipShape(Circle()).transition(.opacity) }
                    }
                    .frame(width: 64, height: 64).overlay(Circle().strokeBorder(look.text.opacity(0.3), lineWidth: 1.5)).scaleEffect(over.value ? 1.08 : 1)
                    Text(verbatim: Maker.name).font(.system(size: 15, weight: .bold))
                    Text(L("Made Tessera")).font(.system(size: 11.5)).foregroundStyle(look.dim)
                }
                .padding(.horizontal, 26).contentShape(Rectangle())
            }
            .buttonStyle(SoftPress()).help("github.com/" + Maker.name).accessibilityLabel(L("%@ on GitHub", Maker.name))
            .onHover { over.value = $0 }.animation(animates ? FrameMotion.open : nil, value: over.value)
            HStack(spacing: 9) {
                link("music.note", "TikTok", Maker.tiktok)
                link("chevron.left.forwardslash.chevron.right", "GitHub", Maker.github)
            }
        }
        .frame(maxWidth: .infinity).padding(.top, 10).padding(.bottom, 4)
        .onAppear { maker.load(asks: asks) }
    }

    private func link(_ symbol: String, _ name: String, _ url: String) -> some View {
        HoverButton(look: look, radius: 13, help: name, action: { Maker.open(url) }) {
            HStack(spacing: 6) { Image(systemName: symbol).font(.system(size: 11, weight: .bold)).foregroundStyle(look.accent); Text(verbatim: name).font(.system(size: 11.5, weight: .semibold)) }
                .padding(.horizontal, 11).frame(height: 26).background(Capsule().fill(look.text.opacity(0.08)))
        }
    }
}

@MainActor
final class Maker: ObservableObject {
    static let shared = Maker()
    static let name = "Zen501", github = "https://github.com/Zen501", tiktok = "https://www.tiktok.com/@z64.t"
    @Published private(set) var picture: NSImage?
    private var isAsking = false
    private static let file = URL(fileURLWithPath: NSHomeDirectory() + "/Library/Caches/dev.tessera.shell/maker.img")

    static func open(_ link: String) { if let u = URL(string: link) { NSWorkspace.shared.open(u) } }

    /// The picture is the one on GitHub. It's kept for a week, so it isn't asked for each time.
    func load(asks: Bool) {
        if picture == nil { picture = NSImage(contentsOf: Self.file) }
        let made = (try? FileManager.default.attributesOfItem(atPath: Self.file.path))?[.modificationDate] as? Date
        guard asks, !isAsking, made.map({ Date().timeIntervalSince($0) > 604_800 }) ?? true, let url = URL(string: Self.github + ".png?size=200") else { return }
        isAsking = true
        Task { [weak self] in
            let data = (try? await URLSession.shared.data(from: url))?.0
            guard let self else { return }
            self.isAsking = false
            guard let data, data.count < 3_000_000, let p = NSImage(data: data) else { return }
            withAnimation(FrameMotion.move) { self.picture = p }
            try? FileManager.default.createDirectory(at: Self.file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: Self.file, options: .atomic)
        }
    }
}
