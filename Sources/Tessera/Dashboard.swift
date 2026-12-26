import AppKit
import NewDockKit
import SwiftUI
import TesseraCore

/// The drawer at the top: five pages with a line that slides along under their names.
struct DashboardView: View {
    static let size = CGSize(width: 920, height: 492)
    @ObservedObject var model: ShellModel
    @ObservedObject var media: MediaCenter
    @ObservedObject var weather: WeatherCenter
    @ObservedObject var lyrics: LyricsCenter
    @StateObject private var picksCity = Local(false)
    @StateObject private var forward = Local(true)
    private static let tabs = [("home", "Dashboard", "square.grid.2x2.fill"), ("media", "Media", "music.note"), ("performance", "Performance", "gauge.with.dots.needle.67percent"), ("notes", "Notes", "checklist"), ("weather", "Weather", "cloud.sun.fill")]

    private var look: Look { model.look }

    var body: some View {
        VStack(spacing: 14) {
            tabs
            ZStack {
                page.id(model.dashboardTab)
                    .transition(.asymmetric(insertion: .offset(x: forward.value ? 60 : -60).combined(with: .opacity), removal: .opacity))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 20)
        .environment(\.locale, Strings.locale)
        .onAppear { weather.refresh(model.config) }
        .onChange(of: model.config.text("weather:city") + model.config.text("weather:place") + model.config.text("weather:fahrenheit")) { _, _ in weather.refresh(model.config) }
    }

    private var tabs: some View {
        GeometryReader { g in
            let w = g.size.width / CGFloat(Self.tabs.count), i = CGFloat(Self.tabs.firstIndex { $0.0 == model.dashboardTab } ?? 0)
            ZStack(alignment: .bottomLeading) {
                look.text.opacity(0.1).frame(height: 1).allowsHitTesting(false)
                HStack(spacing: 0) {
                    ForEach(Self.tabs, id: \.0) { id, name, symbol in
                        TabButton(look: look, name: name, symbol: symbol, on: id == model.dashboardTab) { go(id) }.frame(width: w, height: 60)
                            .overlay(alignment: .top) { if id == "notes" { DueDot(notes: model.notes).offset(x: 15, y: 6) } }
                    }
                }
                UnevenLine().fill(look.accent).frame(width: 84, height: 4).offset(x: w * i + w / 2 - 42).allowsHitTesting(false)
            }
        }
        .frame(height: 62)
    }

    private func go(_ id: String) {
        guard id != model.dashboardTab else { return }
        let order = Self.tabs.map(\.0)
        forward.value = (order.firstIndex(of: id) ?? 0) >= (order.firstIndex(of: model.dashboardTab) ?? 0)
        withAnimation(model.animates ? FrameMotion.open : nil) { model.dashboardTab = id }
        if id == "weather" { weather.refresh(model.config) }
    }

    @ViewBuilder
    private var page: some View {
        switch model.dashboardTab {
        case "media": mediaPage
        case "performance": performance
        case "weather": weatherPage
        case "notes": NotesPage(model: model, notes: model.notes)
        default: home
        }
    }

    /// A card that takes you to a page, wherever you click it.
    private func link<C: View>(_ id: String, _ name: String, @ViewBuilder _ content: @escaping () -> C) -> some View { CardButton(look: look, name: name, action: { go(id) }) { card { content() } } }

    private func card<C: View>(_ padding: CGFloat = 14, @ViewBuilder _ content: () -> C) -> some View {
        content().padding(padding).frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(look.surface.opacity(look.glass ? 0.4 : 0.75)))
    }

    // MARK: Home

    private var home: some View {
        HStack(spacing: 12) {
            VStack(spacing: 12) {
                HStack(spacing: 12) {
                    link("weather", "Weather") { smallWeather }.frame(width: 184)
                    card { FetchCard(model: model, pictures: model.fetchPicture) }
                }
                .frame(height: 168)
                HStack(spacing: 12) {
                    card { bigClock }.frame(width: 100)
                    card { MonthView(look: look, today: model.now, marked: model.notes.book.days) }
                    link("performance", "Performance") { bars }.frame(width: 96)
                }
            }
            link("media", "Media") { smallMedia }.frame(width: 222)
        }
    }

    @ViewBuilder
    private var smallWeather: some View {
        if let w = weather.now {
            HStack(spacing: 12) {
                Image(systemName: w.summary.symbol + ".fill").font(.system(size: 40, weight: .medium)).foregroundStyle(look.sweep)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(Int(w.temperature.rounded()))°").font(.system(size: 32, weight: .bold, design: .rounded))
                    Text(L(w.summary.name)).font(.system(size: 12, weight: .medium)).foregroundStyle(look.dim).lineLimit(2)
                }
            }
        } else {
            VStack(spacing: 8) {
                Image(systemName: "cloud.sun.fill").font(.system(size: 34)).foregroundStyle(look.sweep)
                Text(L("Set your city for the weather")).font(.system(size: 12, weight: .medium)).foregroundStyle(look.dim).multilineTextAlignment(.center)
                Text(L("City…")).font(.system(size: 12, weight: .semibold)).foregroundStyle(look.onAccent).padding(.horizontal, 14).frame(height: 28).background(Capsule().fill(look.accent))
            }
        }
    }

    private var bigClock: some View {
        let parts = BarView.time(model.now, full: model.config.bool("bar:clock_24h")).split(separator: ":").map(String.init)
        return VStack(spacing: -4) {
            Text(parts.first ?? "")
            Text("•••").font(.system(size: 13, weight: .heavy)).foregroundStyle(look.accent).padding(.vertical, 8)
            Text(String((parts.last ?? "").prefix(2)))
        }
        .font(.system(size: 44, weight: .bold, design: .rounded)).foregroundStyle(look.sweep).monospacedDigit()
        .contentTransition(.numericText()).animation(FrameMotion.move, value: model.now)
    }

    /// CPU, memory and battery as tall bars.
    private var bars: some View {
        HStack(spacing: 12) {
            tall("cpu", model.system.cpu)
            tall("memorychip", model.system.memory)
            if let b = model.system.battery { tall("battery.100", Double(b) / 100) }
        }
    }

    private func tall(_ symbol: String, _ value: Double) -> some View {
        VStack(spacing: 8) {
            GeometryReader { g in
                ZStack(alignment: .bottom) {
                    Capsule().fill(look.text.opacity(0.1))
                    Capsule().fill(look.sweep).frame(height: max(g.size.height * CGFloat(min(max(value, 0), 1)), 8))
                }
            }
            .frame(width: 8)
            Image(systemName: symbol).font(.system(size: 10, weight: .bold)).foregroundStyle(look.accent)
        }
        .animation(FrameMotion.move, value: value)
        .accessibilityElement(children: .ignore).accessibilityLabel("\(symbol) \(Int(value * 100)) percent")
    }

    // MARK: Media

    private var smallMedia: some View {
        VStack(spacing: 12) {
            Cover(look: look, media: media, size: 138, moves: model.animates)
            names(15)
            MediaButtons(look: look, media: media, size: 44)
        }
    }

    private func names(_ size: CGFloat) -> some View {
        VStack(spacing: 3) {
            Text(media.title.isEmpty ? L("Nothing playing") : media.title).font(.system(size: size, weight: .bold)).lineLimit(1)
            if !media.artist.isEmpty { Text(media.artist).font(.system(size: size * 0.78, weight: .medium)).foregroundStyle(look.accent).lineLimit(1) }
            if !media.source.isEmpty { Text(media.source).font(.system(size: size * 0.7)).foregroundStyle(look.dim).lineLimit(1) }
        }
        .multilineTextAlignment(.center)
        .contentTransition(.opacity).animation(FrameMotion.move, value: media.title)
    }

    private var showsLyrics: Bool { model.config.bool("media:lyrics") }

    private var mediaPage: some View {
        HStack(spacing: 12) {
            card { Cover(look: look, media: media, size: showsLyrics ? 196 : 250, moves: model.animates) }.frame(width: showsLyrics ? 226 : 330)
            card(20) {
                VStack(spacing: showsLyrics ? 14 : 22) {
                    if !showsLyrics { Spacer(minLength: 0) }
                    names(showsLyrics ? 17 : 22)
                    HStack(spacing: 18) {
                        MediaButtons(look: look, media: media, size: showsLyrics ? 46 : 58)
                        lyricsButton
                    }
                    if showsLyrics { LyricsView(look: look, lyrics: lyrics, animates: model.animates, add: model.editLyrics).transition(.opacity.combined(with: .offset(y: 30))) } else { Spacer(minLength: 0) }
                    if media.count > 1 { sources }
                }
            }
        }
        .animation(model.animates ? FrameMotion.move : nil, value: showsLyrics)
        .onAppear { lyrics.start(media, on: showsLyrics) }
        .onChange(of: showsLyrics) { _, on in lyrics.start(media, on: on) }
        .onDisappear { lyrics.leave() }
    }

    private var lyricsButton: some View {
        HoverButton(look: look, radius: 18, help: showsLyrics ? "Hide the lyrics" : "Show the lyrics. The title and the artist are sent to lrclib.net to find them.", action: { model.setOption("media:lyrics", showsLyrics ? "false" : "true") }) {
            Image(systemName: showsLyrics ? "quote.bubble.fill" : "quote.bubble").font(.system(size: 19, weight: .semibold)).foregroundStyle(showsLyrics ? look.onAccent : look.accent)
                .frame(width: 54, height: 46).background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(showsLyrics ? look.accent : look.accent.opacity(0.14)))
        }
    }

    private var sources: some View {
        HStack(spacing: 0) {
            ForEach(0..<media.count, id: \.self) { i in
                Button { media.select(i) } label: { Capsule().fill(i == media.selected ? look.accent : look.text.opacity(0.2)).frame(width: i == media.selected ? 30 : 12, height: 12).padding(.horizontal, 7).padding(.vertical, 10).contentShape(Rectangle()) }.buttonStyle(.plain)
            }
        }
        .animation(FrameMotion.move, value: media.selected)
    }

    // MARK: Performance

    private var performance: some View {
        HStack(spacing: 12) {
            card { gauge("CPU", "cpu", model.system.cpu) }
            card { gauge("Memory", "memorychip", model.system.memory) }
            VStack(spacing: 12) {
                HStack(spacing: 12) {
                    card { smallGauge("Disk", "internaldrive", About.disk) }
                    if let b = model.system.battery { card { smallGauge(model.system.charging ? "Charging" : "Battery", model.system.charging ? "bolt.fill" : "battery.75percent", Double(b) / 100) } }
                }
                card {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(L("Last minute")).foregroundStyle(look.dim)
                            Spacer()
                            Label(BarView.speed(model.system.download) + "/s", systemImage: "arrow.down")
                            Label(BarView.speed(model.system.upload) + "/s", systemImage: "arrow.up")
                        }
                        .font(.system(size: 12, weight: .semibold)).monospacedDigit()
                        ZStack {
                            SparkArea(values: model.cpuHistory).fill(LinearGradient(colors: [look.accent.opacity(0.4), look.accent.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                            Sparkline(values: model.cpuHistory).stroke(look.sweep, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                        }
                    }
                }
            }
            .frame(width: 350)
        }
    }

    /// Three quarters of a circle, open at the bottom.
    private func arc(_ value: Double, _ line: CGFloat) -> some View {
        ZStack {
            Circle().trim(from: 0, to: 0.75).stroke(look.text.opacity(0.1), style: StrokeStyle(lineWidth: line, lineCap: .round))
            Circle().trim(from: 0, to: 0.75 * CGFloat(min(max(value, 0.005), 1))).stroke(look.sweep, style: StrokeStyle(lineWidth: line, lineCap: .round))
                .shadow(color: look.accent.opacity(0.55), radius: 9, x: 0, y: 0)
        }
        .rotationEffect(.degrees(135))
        .animation(FrameMotion.move, value: value)
    }

    private func gauge(_ name: String, _ symbol: String, _ value: Double) -> some View {
        VStack(spacing: 14) {
            ZStack {
                arc(value, 15)
                VStack(spacing: 2) {
                    Text("\(Int((value * 100).rounded()))%").font(.system(size: 38, weight: .bold, design: .rounded)).monospacedDigit().contentTransition(.numericText())
                    Image(systemName: symbol).font(.system(size: 16, weight: .semibold)).foregroundStyle(look.accent)
                }
            }
            .frame(width: 178, height: 178)
            Text(L(name)).font(.system(size: 15, weight: .bold))
        }
        .animation(FrameMotion.move, value: value)
        .accessibilityElement(children: .combine)
    }

    private func smallGauge(_ name: String, _ symbol: String, _ value: Double) -> some View {
        VStack(spacing: 8) {
            ZStack {
                arc(value, 9)
                Image(systemName: symbol).font(.system(size: 17, weight: .semibold)).foregroundStyle(look.accent)
            }
            .frame(width: 78, height: 78)
            Text("\(Int((value * 100).rounded()))%").font(.system(size: 16, weight: .bold, design: .rounded)).monospacedDigit()
            Text(L(name)).font(.system(size: 11, weight: .medium)).foregroundStyle(look.dim)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Weather

    private var city: String { model.config.text("weather:city") }

    @ViewBuilder
    private var weatherPage: some View {
        if city.isEmpty || picksCity.value {
            card(24) { CityPicker(model: model, weather: weather, isFirst: city.isEmpty) { withAnimation(FrameMotion.move) { picksCity.value = false } } }
                .transition(.opacity.combined(with: .scale(scale: 0.97)))
        } else if let w = weather.now {
            VStack(spacing: 12) {
                card(20) {
                    HStack(spacing: 24) {
                        Image(systemName: w.summary.symbol + ".fill").font(.system(size: 78, weight: .medium)).foregroundStyle(look.sweep)
                        VStack(alignment: .leading, spacing: 2) {
                            HoverButton(look: look, radius: 10, help: "Change the city", action: { withAnimation(FrameMotion.move) { picksCity.value = true } }) {
                                HStack(spacing: 6) {
                                    Text(weather.place).font(.system(size: 17, weight: .bold)).lineLimit(1)
                                    Image(systemName: "pencil").font(.system(size: 12, weight: .bold)).foregroundStyle(look.accent)
                                }
                                .padding(.horizontal, 10).frame(height: 36)
                            }
                            .padding(.leading, -10)
                            Text("\(Int(w.temperature.rounded()))°").font(.system(size: 64, weight: .bold, design: .rounded)).contentTransition(.numericText())
                            Text(L(w.summary.name)).font(.system(size: 14, weight: .medium)).foregroundStyle(look.dim)
                        }
                        Spacer()
                        VStack(alignment: .leading, spacing: 12) {
                            small("thermometer.medium", L("Feels like %@°", "\(Int(w.feelsLike.rounded()))"))
                            if let h = w.humidity { small("humidity.fill", L("Humidity %@%", "\(Int(h))")) }
                            if let v = w.wind { small("wind", L("Wind %@ km/h", "\(Int(v.rounded()))")) }
                            PillButton(look: look, title: model.config.bool("weather:fahrenheit") ? "Show °C" : "Show °F") { model.setOption("weather:fahrenheit", model.config.bool("weather:fahrenheit") ? "false" : "true") }
                        }
                    }
                }
                week(w).frame(height: 146)
            }
        } else {
            card {
                VStack(spacing: 14) {
                    Image(systemName: weather.problem == nil ? "cloud.sun.fill" : "wifi.exclamationmark").font(.system(size: 44)).foregroundStyle(look.sweep)
                    Text(L(weather.problem ?? "Looking at the sky…")).font(.system(size: 14, weight: .medium)).foregroundStyle(look.dim)
                    if weather.problem != nil {
                        HStack {
                            PillButton(look: look, title: "Try again", filled: true) { weather.refresh(model.config, again: true) }
                            PillButton(look: look, title: "Change the city") { withAnimation(FrameMotion.move) { picksCity.value = true } }
                        }
                    }
                }
            }
        }
    }

    private func week(_ w: Weather) -> some View {
        HStack(spacing: 10) {
            ForEach(w.days, id: \.date) { d in
                card(10) {
                    VStack(spacing: 8) {
                        Text(d.date, format: .dateTime.weekday(.abbreviated)).font(.system(size: 13, weight: .bold)).foregroundStyle(look.accent)
                        Image(systemName: Weather.summary(d.code).symbol + ".fill").font(.system(size: 24)).frame(height: 28)
                        Text("\(Int(d.high.rounded()))°").font(.system(size: 15, weight: .bold, design: .rounded))
                        Text("\(Int(d.low.rounded()))°").font(.system(size: 13, weight: .medium)).foregroundStyle(look.dim)
                    }
                }
            }
        }
    }

    private func small(_ symbol: String, _ text: String) -> some View {
        Label { Text(text) } icon: { Image(systemName: symbol).foregroundStyle(look.accent).frame(width: 20) }.font(.system(size: 14, weight: .medium))
    }
}

/// Reacts the moment you press, not when you let go, and the whole field counts.
private struct TabButton: View {
    let look: Look
    let name: String
    let symbol: String
    let on: Bool
    let action: () -> Void
    @StateObject private var hover = Local(false)

    var body: some View {
        VStack(spacing: 5) {
            Image(systemName: symbol).font(.system(size: 18, weight: .semibold)).scaleEffect(on || hover.value ? 1.12 : 1)
            Text(L(name)).font(.system(size: 13, weight: .semibold))
        }
        .foregroundStyle(on ? look.accent : hover.value ? look.text : look.dim)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(look.accent.opacity(hover.value ? 0.14 : 0)).padding(.horizontal, 6).padding(.bottom, 5))
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { _ in action() })
        .onHover { h in withAnimation(.easeOut(duration: 0.14)) { hover.value = h } }
        .accessibilityElement(children: .ignore).accessibilityLabel(L(name)).accessibilityAddTraits(.isButton).accessibilityAction { action() }
    }
}

private struct CardButton<Content: View>: View {
    let look: Look
    let name: String
    let action: () -> Void
    @ViewBuilder let content: () -> Content
    @StateObject private var hover = Local(false)

    var body: some View {
        content()
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(look.accent.opacity(hover.value ? 0.7 : 0), lineWidth: 2).allowsHitTesting(false))
            .scaleEffect(hover.value ? 1.012 : 1)
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            // Buttons inside come first.
            .onTapGesture(perform: action)
            .onHover { h in withAnimation(FrameMotion.move) { hover.value = h } }
            .help(L(name)).accessibilityAddTraits(.isButton).accessibilityAction { action() }
    }
}

/// The line under the chosen page: flat below, round on top.
private struct UnevenLine: Shape {
    func path(in r: CGRect) -> Path {
        Path { p in
            let k = min(r.height, r.width / 2)
            p.move(to: CGPoint(x: r.minX, y: r.maxY))
            p.addCurve(to: CGPoint(x: r.minX + k, y: r.minY), control1: CGPoint(x: r.minX, y: r.minY + k * 0.4), control2: CGPoint(x: r.minX + k * 0.4, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX - k, y: r.minY))
            p.addCurve(to: CGPoint(x: r.maxX, y: r.maxY), control1: CGPoint(x: r.maxX - k * 0.4, y: r.minY), control2: CGPoint(x: r.maxX, y: r.minY + k * 0.4))
            p.closeSubpath()
        }
    }
}

private struct SparkArea: Shape {
    var values: [Double]
    func path(in r: CGRect) -> Path {
        var p = Sparkline(values: values).path(in: r)
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
        p.closeSubpath()
        return p
    }
}

/// The cover of what's playing, round, in a ring of bars that moves while it plays.
private struct Cover: View {
    let look: Look
    @ObservedObject var media: MediaCenter
    let size: CGFloat
    let moves: Bool

    var body: some View {
        ZStack {
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !(moves && media.isPlaying))) { t in
                Burst(time: media.isPlaying && moves ? t.date.timeIntervalSinceReferenceDate : 0, live: media.isPlaying)
                    .stroke(look.sweep, style: StrokeStyle(lineWidth: size * 0.016, lineCap: .round))
            }
            .frame(width: size, height: size)
            ZStack {
                look.text.opacity(0.1)
                if let a = media.artwork ?? media.icon { Image(nsImage: a).resizable().scaledToFill() }
                else { Image(systemName: "music.note").font(.system(size: size * 0.24, weight: .medium)).foregroundStyle(look.dim) }
            }
            .frame(width: size * 0.74, height: size * 0.74).clipShape(Circle())
            .scaleEffect(media.isPlaying ? 1 : 0.94)
            .animation(FrameMotion.open, value: media.isPlaying)
        }
        .accessibilityHidden(true)
    }
}

private struct Burst: Shape {
    let time: Double
    let live: Bool
    func path(in r: CGRect) -> Path {
        Path { p in
            let c = CGPoint(x: r.midX, y: r.midY), inner = r.width * 0.4, room = r.width * 0.095
            for i in 0..<72 {
                let angle = Double(i) / 72 * 2 * .pi, a = sin(time * 2.1 + Double(i) * 0.7), b = sin(time * 3.3 - Double(i) * 1.9)
                let long = live ? CGFloat(0.25 + 0.75 * abs(a * b)) : 0.12
                let x = CGFloat(cos(angle)), y = CGFloat(sin(angle))
                p.move(to: CGPoint(x: c.x + x * inner, y: c.y + y * inner))
                p.addLine(to: CGPoint(x: c.x + x * (inner + room * long), y: c.y + y * (inner + room * long)))
            }
        }
    }
}

struct MediaButtons: View {
    let look: Look
    @ObservedObject var media: MediaCenter
    let size: CGFloat

    var body: some View {
        HStack(spacing: size * 0.35) {
            button("backward.fill", "Previous", false, media.previous)
            button(media.isPlaying ? "pause.fill" : "play.fill", media.isPlaying ? "Pause music" : "Play", true, media.playPause)
            button("forward.fill", "Next", false, media.next)
        }
    }

    private func button(_ symbol: String, _ name: String, _ main: Bool, _ action: @escaping () -> Void) -> some View {
        HoverButton(look: look, radius: size * 0.4, help: name, action: action) {
            Image(systemName: symbol).font(.system(size: size * 0.4, weight: .bold)).foregroundStyle(main ? look.onAccent : look.text)
                .frame(width: main ? size * 1.5 : size, height: size)
                .background(RoundedRectangle(cornerRadius: media.isPlaying && main ? size * 0.3 : size * 0.5, style: .continuous).fill(main ? AnyShapeStyle(look.sweep) : AnyShapeStyle(look.text.opacity(0.08))))
        }
        .animation(FrameMotion.open, value: media.isPlaying)
    }
}

/// Finds your city while you type.
private struct CityPicker: View {
    @ObservedObject var model: ShellModel
    @ObservedObject var weather: WeatherCenter
    let isFirst: Bool
    let done: () -> Void
    @StateObject private var typed = Local("")
    private var look: Look { model.look }

    var body: some View {
        VStack(spacing: 16) {
            HStack {
                Text(L("Where are you?")).font(.system(size: 20, weight: .bold))
                Spacer()
                if !isFirst { PillButton(look: look, title: "Cancel") { finish() } }
            }
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(look.accent)
                TextField("", text: Binding(get: { typed.value }, set: { typed.value = $0; weather.search($0) }), prompt: Text(L("Type your city")).foregroundColor(look.dim))
                    .textFieldStyle(.plain).autocorrectionDisabled().onSubmit { if let p = weather.found.first { use(p) } }
                if weather.isSearching { ProgressView().controlSize(.small) }
            }
            .font(.system(size: 16)).padding(.horizontal, 18).frame(height: 46).background(Capsule().fill(look.surface))
            if typed.value.trimmingCharacters(in: .whitespaces).count < 2 {
                VStack(spacing: 12) {
                    if let near = Weather.guess() {
                        PillButton(look: look, title: L("Use %@", near), filled: true) { model.setOptions([("weather:city", near), ("weather:place", "")]); finish() }
                    }
                    Text(L("The weather comes from open-meteo.com. Only the place is sent, rounded to about 10 km.")).font(.system(size: 11)).foregroundStyle(look.dim)
                }
                .padding(.top, 10)
            } else if weather.found.isEmpty, !weather.isSearching {
                Text(L("There's no city with this name")).font(.system(size: 13)).foregroundStyle(look.dim).padding(.top, 10)
            } else {
                VStack(spacing: 4) {
                    ForEach(Array(weather.found.prefix(5).enumerated()), id: \.offset) { i, p in
                        HoverButton(look: look, radius: 14, selected: i == 0, help: p.name, action: { use(p) }) {
                            HStack(spacing: 12) {
                                Image(systemName: "mappin.circle.fill").font(.system(size: 17)).foregroundStyle(look.accent)
                                Text(p.name).font(.system(size: 14, weight: .semibold))
                                Text(p.detail).font(.system(size: 12)).foregroundStyle(look.dim).lineLimit(1)
                                Spacer()
                            }
                            .padding(.horizontal, 14).frame(height: 38)
                        }
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .onAppear { weather.clearSearch(); after(0.1) { model.typeInDashboard() } }
    }

    private func use(_ p: Weather.Place) { model.setOptions([("weather:city", p.name), ("weather:place", p.saved)]); finish() }
    private func finish() { weather.clearSearch(); done() }
}

/// The words, with the line that's being sung in the middle.
struct LyricsView: View {
    let look: Look
    @ObservedObject var lyrics: LyricsCenter
    let animates: Bool
    let add: () -> Void
    var size: CGFloat = 16, side: CGFloat = 24

    var body: some View {
        switch lyrics.state {
        case .off, .loading: note("music.quarternote.3", "Looking for the lyrics…")
        case .waiting: note("music.note", "Nothing playing")
        case .notSupported: note("quote.bubble", "Not supported", "Lyrics work with Spotify, SoundCloud, Apple Music and other music players.", adds: true)
        case .none: note("quote.bubble", "No lyrics for this song", adds: true)
        case .failed: note("wifi.exclamationmark", "Can't reach lrclib.net", adds: true)
        case .found(let l): if l.isInstrumental { note("pianokeys", "Instrumental") } else { words(l) }
        }
    }

    private func note(_ symbol: String, _ text: String, _ more: String = "", adds: Bool = false) -> some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 30, weight: .medium)).foregroundStyle(look.accent)
            Text(L(text)).font(.system(size: 15, weight: .semibold))
            if !more.isEmpty { Text(L(more)).font(.system(size: 12)).foregroundStyle(look.dim).multilineTextAlignment(.center) }
            if adds { PillButton(look: look, title: "Add my own…", action: add) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func words(_ l: Lyrics) -> some View {
        VStack(spacing: 6) {
            ScrollViewReader { proxy in
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 9) {
                        ForEach(l.lines) { line in
                            let now = line.id == lyrics.line
                            Text(line.text.isEmpty ? "♪" : line.text)
                                .font(.system(size: size, weight: now ? .bold : .medium, design: .rounded))
                                .foregroundStyle(now ? look.accent : look.text.opacity(lyrics.follows ? 0.42 : 0.85))
                                .scaleEffect(now ? 1.08 : 1)
                                .multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.horizontal, side)
                                .id(line.id)
                        }
                    }
                    .padding(.vertical, lyrics.follows ? 90 : 10)
                }
                .onChange(of: lyrics.line) { _, i in
                    if let i { withAnimation(animates ? .spring(response: 0.6, dampingFraction: 0.85) : nil) { proxy.scrollTo(i, anchor: .center) } }
                }
            }
            if l.isTimed, !lyrics.follows {
                Text(L("To follow a browser tab, turn on Allow JavaScript from Apple Events in the browser's Developer menu.")).font(.system(size: 10)).foregroundStyle(look.dim).lineLimit(1)
            }
        }
    }
}

/// The column for leaving, with a friend in the middle.
struct SessionView: View {
    static let size = CGSize(width: 98, height: 496)
    @ObservedObject var model: ShellModel
    @ObservedObject var picture: FetchPictureModel
    let close: () -> Void
    private var look: Look { model.look }

    var body: some View {
        VStack(spacing: 10) {
            button("lock.fill", "Lock") { model.perform(.lock) }
            button("rectangle.portrait.and.arrow.right", "Log out", Power.logOut)
            friend
            button("moon.fill", "Sleep", Power.sleep)
            button("arrow.triangle.2.circlepath", "Restart", Power.restart)
            button("power", "Shut down", Power.shutDown)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { picture.refresh() }
    }

    private func button(_ symbol: String, _ name: String, _ action: @escaping () -> Void) -> some View { SessionButton(look: look, symbol: symbol, name: name) { close(); action() } }

    private var friend: some View {
        Button { choose() } label: {
            Group {
                if let p = picture.picture { PictureView(picture: p, plays: model.animates, fills: false) } else { DropPet(look: look, moves: model.animates) }
            }
            .allowsHitTesting(false)
            .frame(width: 82, height: 88).contentShape(Rectangle())
        }
        .buttonStyle(SoftPress())
        .help(L("Click to put your own picture or GIF here")).accessibilityLabel(L("Choose a picture or GIF…"))
        .popMenu {[
            MenuEntry("Choose a picture or GIF…", symbol: "photo") { choose() },
            MenuEntry("Remove the picture", symbol: "xmark") { picture.remove() },
        ]}
    }

    private func choose() {
        close()
        picture.choose { model.notify($0, $1, symbol: "exclamationmark.triangle.fill") }
        model.perform(.session)
    }
}

private struct SessionButton: View {
    let look: Look
    let symbol: String
    let name: String
    let action: () -> Void
    @StateObject private var hover = Local(false)

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 21, weight: .semibold)).scaleEffect(hover.value ? 0.9 : 1)
                if hover.value { Text(L(name)).font(.system(size: 9.5, weight: .semibold)).lineLimit(1).transition(.opacity.combined(with: .scale(scale: 0.6))) }
            }
            .foregroundStyle(hover.value ? look.onAccent : look.text)
            .frame(width: 70, height: 66)
            // Rounder when the pointer is on it.
            .background(RoundedRectangle(cornerRadius: hover.value ? 31 : 20, style: .continuous).fill(hover.value ? AnyShapeStyle(look.sweep) : AnyShapeStyle(look.accent.opacity(0.13))))
            .contentShape(Rectangle())
        }
        .buttonStyle(SoftPress()).help(L(name)).accessibilityLabel(L(name))
        .onHover { h in withAnimation(FrameMotion.open) { hover.value = h } }
    }
}
