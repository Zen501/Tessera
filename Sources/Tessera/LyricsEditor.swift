import AppKit
import CoreGraphics
import NewDockKit
import SwiftUI
import TesseraCore
import UniformTypeIdentifiers

/// Lyrics you add yourself: write or paste the words, then tap along with the song to set when each line is sung.
@MainActor
final class LyricsEditor {
    private let model: ShellModel, media: MediaCenter
    private var window: PlainWindow?
    private lazy var song = LyricsSong(model, media)
    /// The song only has to be watched while the window is open.
    private let watch: (Bool) -> Void

    init(_ model: ShellModel, _ media: MediaCenter, watch: @escaping (Bool) -> Void) { self.model = model; self.media = media; self.watch = watch }

    func open() {
        let isNew = window == nil
        let w = window ?? PlainWindow(size: LyricsEditorView.size, content: PanelHostingView(rootView: LyricsEditorView(model: model, song: song, media: media, release: { [weak self] in self?.window?.makeFirstResponder(nil) }, close: { [weak self] in self?.window?.close() })))
        window = w
        if isNew {
            w.title = L("Your own lyrics")
            w.minSize = CGSize(width: 480, height: 420)
            w.center()
            w.onKey = { [weak self] in self?.song.key($0) ?? false }
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.song.stop(); self?.watch(false) } }
        }
        restyle()
        watch(true)
        song.start()
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }
    func restyle() {
        window?.appearance = NSAppearance(named: model.look.theme.isLight ? .aqua : .darkAqua)
        window?.level = .floating
    }
}

/// Counts along with the player. Apart from the rest, so a running clock doesn't redraw the list.
@MainActor
final class SongClock: ObservableObject {
    @Published fileprivate(set) var time: Double?
}

@MainActor
final class LyricsSong: ObservableObject {
    enum Page { case words, times }
    @Published private(set) var draft = LyricsDraft()
    @Published var text = "" { didSet { if text != oldValue { isChanged = true } } }
    @Published private(set) var page = Page.words
    @Published private(set) var title = ""
    @Published private(set) var artist = ""
    /// The line that's sung now, going by the times so far.
    @Published private(set) var sung: Int?
    /// Yours are saved for this song.
    @Published private(set) var hasOwn = false
    /// The player doesn't say where the song is.
    @Published private(set) var isLost = false
    /// The time that's being typed.
    @Published var typing: Int?
    let clock = SongClock()
    private let model: ShellModel, media: MediaCenter
    private var timer: Timer?, heard: (at: Double, when: TimeInterval)?, ticks = 0, wasPlaying = false, isAsking = false, misses = 0, isChanged = false

    init(_ model: ShellModel, _ media: MediaCenter) { self.model = model; self.media = media }

    private var key: String { artist + "|" + title }
    /// The song in this window is the one that's playing.
    var isHere: Bool { !title.isEmpty && media.title == title && media.artist == artist }

    func start() {
        // Half-done work on another song isn't thrown away because that song is over.
        if !isChanged || title.isEmpty { take() }
        timer?.invalidate()
        timer = every(0.1) { [weak self] in self?.tick() }
    }
    func stop() { timer?.invalidate(); timer = nil }

    /// Turns to the song that's playing.
    func take() {
        title = media.title
        artist = media.artist
        heard = nil
        misses = 0
        typing = nil
        let own = title.isEmpty ? nil : LyricsShelf.own.get(key)
        hasOwn = own != nil
        // Found ones can be put right here as well.
        let old = own ?? (title.isEmpty ? nil : LyricsShelf().get(key))
        draft = old.map { LyricsDraft($0) } ?? LyricsDraft()
        text = draft.words
        page = .words
        isChanged = false
    }

    private func tick() {
        ticks += 1
        // Opened before anything was playing.
        if title.isEmpty, !media.title.isEmpty { let typed = text; take(); if !typed.isEmpty { text = typed } }
        guard isHere else {
            heard = nil
            if clock.time != nil { clock.time = nil }
            if sung != nil { sung = nil }
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        if media.isPlaying != wasPlaying { wasPlaying = media.isPlaying; ticks = 0 }
        if ticks % 15 == 0, !isAsking {
            isAsking = true
            let mine = key
            media.position { [weak self] p in
                guard let self else { return }
                self.isAsking = false
                guard mine == self.key, self.isHere else { return }
                self.misses = p == nil ? self.misses + 1 : 0
                if self.isLost != (self.misses > 2) { self.isLost = self.misses > 2 }
                guard let p else { self.heard = nil; return }
                self.heard = (p.at, ProcessInfo.processInfo.systemUptime - 0.03)
            }
        }
        let t = heard.map { $0.at + (media.isPlaying ? now - $0.when : 0) }
        if clock.time != t { clock.time = t }
        let line = t.flatMap { t in draft.rows.filter { $0.time.map { $0 <= t } ?? false }.max { ($0.time ?? 0) < ($1.time ?? 0) }?.id }
        if line != sung { withAnimation(model.animates ? FrameMotion.move : nil) { sung = line } }
    }

    // MARK: What the buttons do

    func show(_ p: Page) {
        typing = nil
        if p == .times { draft.set(text) } else { text = draft.words }
        withAnimation(model.animates ? FrameMotion.open : nil) { page = p }
    }
    var canStamp: Bool { heard != nil && draft.next < draft.rows.count }
    /// This line starts now.
    func stamp() {
        guard let h = heard, isHere else { return }
        let t = h.at + (media.isPlaying ? ProcessInfo.processInfo.systemUptime - h.when : 0)
        change { $0.stamp(t) }
    }
    func back() { change { $0.back() } }
    func pick(_ i: Int) { typing = nil; change { $0.pick(i) } }
    func nudge(_ i: Int, by seconds: Double) { change { d in if let t = d.rows[i].time { d.set(t + seconds, at: i) } } }
    func type(_ s: String, at i: Int) {
        typing = nil
        if s.trimmingCharacters(in: .whitespaces).isEmpty { change { $0.set(nil, at: i) } } else if let t = LyricsDraft.seconds(s) { change { $0.set(t, at: i) } }
    }
    func clear() { change { $0.clearTimes() } }
    private func change(_ body: (inout LyricsDraft) -> Void) {
        var d = draft
        body(&d)
        guard d != draft else { return }
        isChanged = true
        withAnimation(model.animates ? FrameMotion.move : nil) { draft = d }
    }

    func key(_ e: NSEvent) -> Bool {
        guard page == .times, typing == nil, !e.modifierFlags.contains(.command) else { return false }
        switch e.keyCode {
        // Held down, a key repeats, and every line would get the same time.
        case 49: if !e.isARepeat { stamp() }
        case 51: if !e.isARepeat { back() }
        case 125: if let i = draft.rows.first(where: { $0.id > draft.next && !$0.isBreak })?.id { pick(i) }
        case 126: if let i = draft.rows.last(where: { $0.id < draft.next && !$0.isBreak })?.id { pick(i) }
        default: return false
        }
        return true
    }

    func openFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText, UTType(filenameExtension: "lrc") ?? .plainText]
        panel.message = L("Choose a text file or an .lrc file")
        panel.level = .popUpMenu
        guard panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url), data.count < 1 << 20, let s = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16) else { return }
        text = s
    }

    func save() -> Bool {
        if page == .words { draft.set(text) }
        guard !title.isEmpty, !draft.isEmpty else { return false }
        guard LyricsShelf.own.keep(draft.lyrics(), for: key) else {
            model.notify("The lyrics couldn't be saved", "Is the disk full?", symbol: "exclamationmark.triangle.fill")
            return false
        }
        // These times are yours, so what was set for the ones from before doesn't count.
        LyricsShow.forgetShift(key)
        LyricsCenter.changes += 1
        hasOwn = true
        isChanged = false
        model.notify("Your lyrics are saved", title, symbol: "checkmark.circle.fill")
        return true
    }
    func removeOwn() {
        LyricsShelf.own.remove(key)
        LyricsCenter.changes += 1
        isChanged = false
        take()
    }
}

private struct LyricsEditorView: View {
    @ObservedObject var model: ShellModel
    @ObservedObject var song: LyricsSong
    @ObservedObject var media: MediaCenter
    let release: () -> Void
    let close: () -> Void
    static let size = CGSize(width: 620, height: 640)
    @StateObject private var typed = Local("")
    private var look: Look { model.look }

    var body: some View {
        VStack(spacing: 14) {
            header
            if !song.title.isEmpty, !song.isHere { elsewhere }
            ZStack {
                if song.page == .words { words.transition(.opacity.combined(with: .offset(x: -24))) } else { times.transition(.opacity.combined(with: .offset(x: 24))) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(18)
        .modifier(DevWindow(look: look))
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "music.mic").font(.system(size: 17, weight: .semibold)).foregroundStyle(look.accent).frame(width: 40, height: 40).background(Circle().fill(look.accent.opacity(0.14)))
            VStack(alignment: .leading, spacing: 2) {
                Text(song.title.isEmpty ? L("Your own lyrics") : song.title).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                Text(song.title.isEmpty ? L("Play the song first, so Tessera knows which one it is.") : song.artist).font(.system(size: 12)).foregroundStyle(look.dim).lineLimit(1)
            }
            Spacer(minLength: 8)
            if song.hasOwn { PillButton(look: look, title: "Remove mine") { song.removeOwn() } }
            HoverButton(look: look, radius: 10, help: "Close", action: close) { Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).foregroundStyle(look.dim).frame(width: 34, height: 32) }
        }
        .background(DragHandle())
    }

    /// The music went on to something else.
    private var elsewhere: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(look.accent)
            Text(L("Another song is playing. Go back to this one to set its times.")).font(.system(size: 12, weight: .medium)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if !media.title.isEmpty { PillButton(look: look, title: "Use the new one") { song.take() } }
        }
        .padding(12).background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(look.accent.opacity(0.12)))
    }

    // MARK: The words

    private var words: some View {
        VStack(alignment: .leading, spacing: 12) {
            ZStack(alignment: .topLeading) {
                TextEditor(text: $song.text).font(.system(size: 15)).scrollContentBackground(.hidden).padding(10)
                if song.text.isEmpty { Text(L("Paste or write the words here, one line for each line of the song.")).font(.system(size: 15)).foregroundStyle(look.dim).padding(.horizontal, 15).padding(.vertical, 10).allowsHitTesting(false) }
            }
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(look.surface.opacity(0.6)))
            Text(L("Lines that already start with their time, like [01:02.50], keep it. The words stay on this Mac.")).font(.system(size: 11.5)).foregroundStyle(look.dim).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                PillButton(look: look, title: "Open a file…") { song.openFile() }
                Spacer(minLength: 0)
                PillButton(look: look, title: "Save") { if song.save() { close() } }.disabled(isEmpty || song.title.isEmpty).opacity(isEmpty || song.title.isEmpty ? 0.4 : 1)
                PillButton(look: look, title: "Next: set the times", filled: true) { song.show(.times); after(0.05) { release() } }.disabled(isEmpty).opacity(isEmpty ? 0.4 : 1)
            }
        }
    }
    private var isEmpty: Bool { song.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    // MARK: The times

    private var times: some View {
        VStack(spacing: 12) {
            list
            if song.isLost {
                Text(L("Can't tell where the song is") + ". " + L("Click a time to type it, like 1:02.5. To follow a browser tab, turn on Allow JavaScript from Apple Events in the browser's Developer menu."))
                    .font(.system(size: 11.5)).foregroundStyle(look.dim).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                round("backward.end.fill", "Back to the start of the song") { media.previous() }
                round(media.isPlaying ? "pause.fill" : "play.fill", media.isPlaying ? "Pause" : "Play") { media.playPause() }
                ClockText(clock: song.clock, look: look)
                Button { song.stamp() } label: {
                    VStack(spacing: 2) {
                        Text(L("This line starts now")).font(.system(size: 15, weight: .bold))
                        Text(L("or press the space bar")).font(.system(size: 11, weight: .medium)).opacity(0.75)
                    }
                    .foregroundStyle(look.onAccent).frame(maxWidth: .infinity).frame(height: 54)
                    .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(look.accent)).contentShape(Rectangle())
                }
                .buttonStyle(SoftPress()).disabled(!song.canStamp).opacity(song.canStamp ? 1 : 0.4)
                round("arrow.uturn.backward", "Take the last one back") { song.back() }
            }
            .environment(\.layoutDirection, .leftToRight)
            HStack(spacing: 8) {
                PillButton(look: look, title: "Back to the words") { song.show(.words) }
                PillButton(look: look, title: "Clear the times") { song.clear() }
                Spacer(minLength: 0)
                Text(verbatim: "\(song.draft.done) / \(song.draft.all)").font(.system(size: 12, weight: .semibold)).monospacedDigit().foregroundStyle(look.dim)
                PillButton(look: look, title: "Save", filled: true) { if song.save() { close() } }
            }
        }
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                LazyVStack(spacing: 3) { ForEach(song.draft.rows) { r in if r.isBreak { Color.clear.frame(height: 12).id(r.id) } else { row(r).id(r.id) } } }.padding(8)
            }
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(look.surface.opacity(0.6)))
            .onChange(of: song.draft.next) { _, i in move(proxy, i) }
            // Once every line has its time, the list goes along with the song, to see whether it fits.
            .onChange(of: song.sung) { _, i in if song.draft.next >= song.draft.rows.count, let i { move(proxy, i) } }
        }
    }
    private func move(_ proxy: ScrollViewProxy, _ i: Int) { withAnimation(model.animates ? .spring(response: 0.5, dampingFraction: 0.85) : nil) { proxy.scrollTo(min(i, song.draft.rows.count - 1), anchor: .center) } }

    private func row(_ r: LyricsDraft.Row) -> some View {
        let isNext = r.id == song.draft.next, isSung = r.id == song.sung
        return HStack(spacing: 8) {
            time(r)
            Button { song.pick(r.id) } label: {
                Text(verbatim: r.text).font(.system(size: 14, weight: isNext || isSung ? .bold : .medium)).foregroundStyle(isSung ? look.accent : look.text.opacity(isNext || r.time != nil ? 1 : 0.6))
                    .multilineTextAlignment(.leading).frame(maxWidth: .infinity, minHeight: 34, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain).help(L("Make this the next line"))
            if r.time != nil {
                small("minus", "0.1 s earlier") { song.nudge(r.id, by: -0.1) }
                small("plus", "0.1 s later") { song.nudge(r.id, by: 0.1) }
            }
        }
        .padding(.horizontal, 8)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(isNext ? look.accent.opacity(0.2) : look.text.opacity(isSung ? 0.07 : 0)))
    }

    @ViewBuilder private func time(_ r: LyricsDraft.Row) -> some View {
        if song.typing == r.id {
            TextField("", text: $typed.value, prompt: Text(verbatim: "0:00.00").foregroundColor(look.dim)).textFieldStyle(.plain).font(.system(size: 13, weight: .semibold)).monospacedDigit()
                .padding(.horizontal, 8).frame(width: 78, height: 28).background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(look.text.opacity(0.14)))
                .onSubmit { song.type(typed.value, at: r.id); release() }
        } else {
            Button { typed.value = r.time.map(LyricsDraft.stamp) ?? ""; song.typing = r.id } label: {
                Text(verbatim: r.time.map(LyricsDraft.stamp) ?? "–:––").font(.system(size: 13, weight: .semibold)).monospacedDigit().foregroundStyle(r.time == nil ? look.dim : look.accent).frame(width: 78, height: 28).contentShape(Rectangle())
            }
            .buttonStyle(.plain).help(L("Type the time"))
        }
    }

    private func small(_ symbol: String, _ help: String, _ run: @escaping () -> Void) -> some View {
        HoverButton(look: look, radius: 8, help: help, action: run) { Image(systemName: symbol).font(.system(size: 10, weight: .bold)).foregroundStyle(look.dim).frame(width: 28, height: 28) }
    }
    private func round(_ symbol: String, _ help: String, _ run: @escaping () -> Void) -> some View {
        HoverButton(look: look, radius: 23, help: help, action: run) { Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(look.accent).frame(width: 46, height: 46).background(Circle().fill(look.accent.opacity(0.14))) }
    }
}

private struct ClockText: View {
    @ObservedObject var clock: SongClock
    let look: Look
    var body: some View { Text(verbatim: clock.time.map { String(LyricsDraft.stamp($0).dropLast()) } ?? "–:––").font(.system(size: 17, weight: .semibold)).monospacedDigit().foregroundStyle(look.text).frame(width: 74) }
}
