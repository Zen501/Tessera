import AppKit
import CoreGraphics
import NewDockKit
import SwiftUI
import TesseraCore

/// Songs and videos you saved, with names and covers of your own. In Dev Tools.
@MainActor
final class MusicWindow {
    private let model: ShellModel
    private var window: PlainWindow?
    init(_ model: ShellModel) { self.model = model }

    func open() {
        let player = model.music, isNew = window == nil
        player.load()
        let w = window ?? PlainWindow(size: MusicView.size, content: PanelHostingView(rootView: MusicView(model: model, player: player, close: { [weak self] in self?.window?.close() })))
        window = w
        if isNew {
            w.title = L("Music")
            w.minSize = CGSize(width: 700, height: 470)
            w.center()
            w.onKey = { e in
                guard !e.modifierFlags.contains(.command), !(w.firstResponder is NSTextView) else { return false }
                switch e.keyCode {
                case 49: player.playPause()
                case 123: player.seek(max(player.time - 5, 0))
                case 124: player.seek(min(player.time + 5, max(player.length - 1, 0)))
                default: return false
                }
                return true
            }
        }
        restyle()
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        // Otherwise the search field has the cursor, and the space bar types there.
        after(0.05) { [weak w] in w?.makeFirstResponder(nil) }
    }
    func restyle() {
        window?.appearance = NSAppearance(named: model.look.theme.isLight ? .aqua : .darkAqua)
        window?.level = model.level(onTop: false)
    }
    func close() { window?.close() }
}

private struct MusicView: View {
    @ObservedObject var model: ShellModel
    @ObservedObject var player: MusicPlayer
    let close: () -> Void
    static let size = CGSize(width: 880, height: 600)
    @StateObject private var search = Local("")
    @StateObject private var editing = Local<Track?>(nil)
    @StateObject private var showsLook = Local(false)
    @StateObject private var dropping = Local(false)
    private var look: Look { model.look }
    private var animates: Bool { model.animates }

    var body: some View {
        ZStack {
            VStack(spacing: 14) {
                header
                HStack(alignment: .top, spacing: 16) {
                    MusicStage(model: model, player: player, clock: player.clock) { edit($0) }.frame(width: 288)
                    list
                }
            }
            .padding(16)
            .blur(radius: editing.value == nil ? 0 : 5).allowsHitTesting(editing.value == nil)
            if let t = editing.value {
                look.base.opacity(0.45).contentShape(Rectangle()).onTapGesture { edit(nil) }.transition(.opacity)
                TrackEditor(model: model, player: player, track: t) { edit(nil) }.transition(.scale(scale: 0.8).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(look.text)
        .background(SeeThroughBack(look: look, amount: model.config.number("music:see_through"), blurs: true, frost: Double(model.config.number("music:blur")) / 100))
        .overlay(alignment: .bottom) { MusicWater(look: look, player: player, clock: player.clock, animates: animates) }
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(dropping.value ? look.accent : look.text.opacity(0.14), lineWidth: dropping.value ? 3 : 1).allowsHitTesting(false))
        .animation(FrameMotion.move, value: dropping.value)
        .dropDestination(for: URL.self) { urls, _ in player.add(urls); return true } isTargeted: { dropping.value = $0 }
        .tint(look.accent)
        .environment(\.colorScheme, look.theme.isLight ? .light : .dark)
        .environment(\.layoutDirection, Strings.isRightToLeft ? .rightToLeft : .leftToRight)
        .environment(\.locale, Strings.locale)
        .ignoresSafeArea()
    }

    private func edit(_ t: Track?) { withAnimation(animates ? FrameMotion.open : nil) { editing.value = t } }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "music.note.list").font(.system(size: 16, weight: .semibold)).foregroundStyle(look.accent).frame(width: 38, height: 38).background(Circle().fill(look.accent.opacity(0.15)))
            Text(L("Music")).font(.system(size: 18, weight: .semibold))
            if player.adding > 0 { ProgressView().controlSize(.small) }
            Spacer(minLength: 8)
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .semibold)).foregroundStyle(look.dim)
                TextField("", text: $search.value, prompt: Text(L("Search")).foregroundColor(look.dim)).textFieldStyle(.plain).font(.system(size: 13))
            }
            .padding(.horizontal, 12).frame(width: 190, height: 34).background(Capsule().fill(look.text.opacity(0.08)))
            PillButton(look: look, title: "Add files…", filled: true) { player.chooseFiles() }
            HoverButton(look: look, radius: 10, selected: showsLook.value, help: "See-through", action: { withAnimation(animates ? FrameMotion.open : nil) { showsLook.value.toggle() } }) {
                Image(systemName: "circle.lefthalf.filled").font(.system(size: 14, weight: .semibold)).foregroundStyle(look.dim).frame(width: 34, height: 34)
            }
            HoverButton(look: look, radius: 10, help: "Close", action: close) { Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).foregroundStyle(look.dim).frame(width: 34, height: 34) }
        }
        .background(DragHandle())
    }

    private var list: some View {
        let shown = player.library.found(search.value)
        return VStack(spacing: 10) {
            if showsLook.value {
                MusicLook(model: model, look: look).padding(12).background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(look.text.opacity(0.07)))
                    .transition(.opacity.combined(with: .offset(y: -20)))
            }
            if player.library.tracks.isEmpty { empty } else if shown.isEmpty {
                Text(L("Nothing found")).font(.system(size: 14, weight: .medium)).foregroundStyle(look.dim).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 4) {
                        ForEach(shown) { t in
                            TrackRow(model: model, player: player, track: t, isCurrent: t.id == player.current) { edit(t) }
                                .transition(.scale(scale: 0.9).combined(with: .opacity))
                        }
                    }
                    .padding(.bottom, 24)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var empty: some View {
        VStack(spacing: 12) {
            Image(systemName: "square.and.arrow.down.on.square").font(.system(size: 42, weight: .light)).foregroundStyle(look.sweep)
            Text(L("Drop mp3 or mp4 files here")).font(.system(size: 17, weight: .semibold))
            Text(L("Tessera saves a copy of each. Then you can give it another name and cover.")).font(.system(size: 12.5)).foregroundStyle(look.dim).multilineTextAlignment(.center).frame(maxWidth: 300)
            PillButton(look: look, title: "Add files…", filled: true) { player.chooseFiles() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(look.text.opacity(0.05)))
    }
}

/// The two sliders for the window's background.
struct MusicLook: View {
    @ObservedObject var model: ShellModel
    let look: Look
    var body: some View {
        VStack(spacing: 8) {
            line("See-through", "music:see_through", 95)
            line("Blur", "music:blur", 100)
        }
    }
    private func line(_ name: String, _ key: String, _ most: Double) -> some View {
        HStack {
            Text(L(name)).font(.system(size: 13, weight: .medium))
            Spacer(minLength: 8)
            OptionSlider(look: look, name: name, value: Double(model.config.number(key)), range: 0...most, step: 5, show: { "\(Int($0))%" }) { model.setOption(key, Calculator.format($0)) }
        }
    }
}

private struct MusicWater: View {
    let look: Look
    @ObservedObject var player: MusicPlayer
    @ObservedObject var clock: PlayClock
    let animates: Bool
    var body: some View {
        WaterFill(look: look, level: player.track == nil ? 0 : 0.12 + clock.part * 0.8, moves: animates && player.isPlaying, height: 9, strength: 0.1)
            .frame(height: 190).animation(.easeInOut(duration: 0.8), value: player.current)
    }
}

/// A cover, or a drop of the theme's color if there's none.
struct TrackCover: View {
    let look: Look
    @ObservedObject var player: MusicPlayer
    let track: Track
    let size: CGFloat

    var body: some View {
        ZStack {
            look.accent.opacity(0.18)
            if let c = player.covers[track.id] { Image(nsImage: c).resizable().scaledToFill().transition(.opacity) }
            else { Image(systemName: track.isVideo ? "film" : "music.note").font(.system(size: size * 0.32, weight: .medium)).foregroundStyle(look.accent) }
        }
        .frame(width: size, height: size).clipShape(RoundedRectangle(cornerRadius: size * 0.2, style: .continuous))
        .onAppear { player.needCover(track) }
    }
}

private struct TrackRow: View {
    @ObservedObject var model: ShellModel
    @ObservedObject var player: MusicPlayer
    let track: Track
    let isCurrent: Bool
    let edit: () -> Void
    @StateObject private var over = Local(false)
    private var look: Look { model.look }

    var body: some View {
        Button { if isCurrent { player.playPause() } else { player.play(track) } } label: {
            HStack(spacing: 12) {
                TrackCover(look: look, player: player, track: track, size: 44)
                    .overlay { if over.value || isCurrent { badge.transition(.scale(scale: 0.5).combined(with: .opacity)) } }
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: track.title).font(.system(size: 14, weight: isCurrent ? .bold : .semibold)).foregroundStyle(isCurrent ? look.accent : look.text).lineLimit(1)
                    if !track.artist.isEmpty { Text(verbatim: track.artist).font(.system(size: 12)).foregroundStyle(look.dim).lineLimit(1) }
                }
                Spacer(minLength: 8)
                if track.isVideo { Text(verbatim: "MP4").font(.system(size: 10, weight: .bold)).foregroundStyle(look.accent).padding(.horizontal, 7).frame(height: 18).background(Capsule().fill(look.accent.opacity(0.15))) }
                Text(verbatim: MusicLibrary.clock(track.seconds)).font(.system(size: 12, weight: .medium)).monospacedDigit().foregroundStyle(look.dim)
            }
            .padding(.leading, 8).padding(.trailing, 48).frame(height: 60).contentShape(Rectangle())
        }
        .buttonStyle(SoftPress())
        .overlay(alignment: .trailing) {
            HoverButton(look: look, radius: 10, help: "Change name and cover", action: edit) { Image(systemName: "pencil").font(.system(size: 13, weight: .semibold)).foregroundStyle(look.dim).frame(width: 34, height: 34) }.padding(.trailing, 8)
        }
        .background(RoundedRectangle(cornerRadius: 15, style: .continuous).fill(isCurrent ? look.accent.opacity(0.16) : look.text.opacity(over.value ? 0.09 : 0.045)))
        .onHover { h in withAnimation(model.animates ? FrameMotion.open : nil) { over.value = h } }
        .popMenu {[
            MenuEntry("Play", symbol: "play.fill") { player.play(track) },
            MenuEntry("Change name and cover…", symbol: "pencil") { edit() },
            MenuEntry("Change the cover…", symbol: "photo") { player.chooseCover(track.id) },
            .separator,
            MenuEntry("Save a copy…", symbol: "square.and.arrow.down") { player.export(track) },
            MenuEntry("Show in Finder", symbol: "folder") { player.reveal(track) },
            .separator,
            MenuEntry("Move to the Trash", symbol: "trash") { player.remove(track.id) },
        ]}
    }

    private var badge: some View {
        Image(systemName: isCurrent && player.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 13, weight: .bold)).foregroundStyle(look.onAccent).frame(width: 28, height: 28).background(Circle().fill(look.accent))
    }
}

/// What's playing, big.
private struct MusicStage: View {
    @ObservedObject var model: ShellModel
    @ObservedObject var player: MusicPlayer
    @ObservedObject var clock: PlayClock
    let edit: (Track) -> Void
    private var look: Look { model.look }

    var body: some View {
        VStack(spacing: 14) {
            picture
            names
            VStack(spacing: 2) {
                WaterBar(look: look, part: clock.part, moves: model.animates && player.isPlaying, seek: player.track == nil ? nil : { player.seek($0 * player.length) })
                HStack {
                    Text(verbatim: MusicLibrary.clock(clock.time))
                    Spacer()
                    Text(verbatim: MusicLibrary.clock(clock.length))
                }
                .font(.system(size: 11, weight: .medium)).monospacedDigit().foregroundStyle(look.dim).environment(\.layoutDirection, .leftToRight)
            }
            buttons
            HStack(spacing: 8) {
                Image(systemName: "speaker.fill").font(.system(size: 11)).foregroundStyle(look.dim)
                Slider(value: Binding(get: { player.library.volume }, set: { player.setVolume($0) }), in: 0...1).controlSize(.small).accessibilityLabel(L("Volume"))
                Image(systemName: "speaker.wave.3.fill").font(.system(size: 11)).foregroundStyle(look.dim)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(look.text.opacity(0.06)))
    }

    @ViewBuilder private var picture: some View {
        ZStack {
            if let t = player.track {
                if t.isVideo {
                    VideoView(player: player.player).frame(width: 256, height: 168).background(Color.black).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous)).transition(.scale(scale: 0.86).combined(with: .opacity))
                } else {
                    TrackCover(look: look, player: player, track: t, size: 200).id(t.id).scaleEffect(player.isPlaying ? 1 : 0.92)
                        .transition(.scale(scale: 0.7).combined(with: .opacity))
                }
            } else {
                Image(systemName: "music.note").font(.system(size: 54, weight: .light)).foregroundStyle(look.sweep).frame(width: 200, height: 200)
                    .background(RoundedRectangle(cornerRadius: 40, style: .continuous).fill(look.accent.opacity(0.12)))
            }
        }
        .frame(height: 204)
        .animation(model.animates ? FrameMotion.open : nil, value: player.isPlaying)
    }

    @ViewBuilder private var names: some View {
        if let t = player.track {
            Button { edit(t) } label: {
                VStack(spacing: 3) {
                    Text(verbatim: t.title).font(.system(size: 17, weight: .bold)).lineLimit(2).multilineTextAlignment(.center)
                    Text(t.artist.isEmpty ? L("Click to change the name and cover") : t.artist).font(.system(size: 12.5, weight: .medium)).foregroundStyle(t.artist.isEmpty ? look.dim : look.accent).lineLimit(1)
                }
                .frame(maxWidth: .infinity).contentShape(Rectangle())
            }
            .buttonStyle(SoftPress()).help(L("Click to change the name and cover"))
        } else { Text(L("Nothing playing")).font(.system(size: 15, weight: .semibold)).foregroundStyle(look.dim) }
    }

    private var buttons: some View {
        HStack(spacing: 10) {
            small("shuffle", "Shuffle", player.library.shuffles) { player.toggleShuffle() }
            small("backward.fill", "Previous", false) { player.previous() }
            HoverButton(look: look, radius: 24, help: player.isPlaying ? "Pause" : "Play", action: { player.playPause() }) {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 19, weight: .bold)).foregroundStyle(look.onAccent).frame(width: 62, height: 48)
                    .background(RoundedRectangle(cornerRadius: player.isPlaying ? 16 : 24, style: .continuous).fill(look.sweep))
            }
            small("forward.fill", "Next", false) { player.next() }
            small(player.library.repeats == .one ? "repeat.1" : "repeat", "Repeat", player.library.repeats != .none) { player.stepRepeat() }
        }
        .animation(model.animates ? FrameMotion.open : nil, value: player.isPlaying)
        .environment(\.layoutDirection, .leftToRight)
    }
    private func small(_ symbol: String, _ help: String, _ isOn: Bool, _ run: @escaping () -> Void) -> some View {
        HoverButton(look: look, radius: 13, help: help, action: run) {
            Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(isOn ? look.accent : look.text).frame(width: 38, height: 38).background(Circle().fill(isOn ? look.accent.opacity(0.18) : look.text.opacity(0.06)))
        }
    }
}

/// Another name, another cover.
private struct TrackEditor: View {
    @ObservedObject var model: ShellModel
    @ObservedObject var player: MusicPlayer
    let track: Track
    let done: () -> Void
    @StateObject private var title = Local("")
    @StateObject private var artist = Local("")
    private var look: Look { model.look }

    var body: some View {
        VStack(spacing: 16) {
            Button { player.chooseCover(track.id) } label: {
                TrackCover(look: look, player: player, track: player.library[track.id] ?? track, size: 150)
                    .overlay(alignment: .bottomTrailing) { Image(systemName: "photo.badge.plus").font(.system(size: 15, weight: .semibold)).foregroundStyle(look.onAccent).frame(width: 36, height: 36).background(Circle().fill(look.accent)).offset(x: 8, y: 8) }
            }
            .buttonStyle(SoftPress()).help(L("Click or drop a picture to change the cover"))
            .dropDestination(for: URL.self) { urls, _ in
                guard let u = urls.first(where: \.isFileURL) else { return false }
                player.setCover(track.id, u)
                return true
            }
            field("Name", $title.value)
            field("Artist", $artist.value)
            HStack(spacing: 10) {
                PillButton(look: look, title: "Cancel", action: done)
                PillButton(look: look, title: "Save", filled: true, action: save)
            }
        }
        .padding(26).frame(width: 340)
        .background(RoundedRectangle(cornerRadius: 26, style: .continuous).fill(look.base))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(look.text.opacity(0.14), lineWidth: 1).allowsHitTesting(false))
        .shadow(color: Color.black.opacity(0.35), radius: 30, x: 0, y: 14)
        .onAppear { title.value = track.title; artist.value = track.artist }
    }
    private func save() { player.rename(track.id, title: title.value, artist: artist.value); done() }
    private func field(_ name: String, _ text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(L(name)).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(look.dim)
            TextField("", text: text).textFieldStyle(.plain).font(.system(size: 14, weight: .medium)).padding(.horizontal, 12).frame(height: 38)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(look.text.opacity(0.09))).onSubmit(save)
        }
    }
}
