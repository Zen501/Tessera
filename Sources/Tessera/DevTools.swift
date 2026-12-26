import AppKit
import CoreGraphics
import NewDockKit
import SwiftUI
import TesseraCore
import TesseraProbe

/// The windows behind Settings > Developer. Nothing here runs until one of them is opened.
@MainActor
final class DevTools {
    private let model: ShellModel
    private var menu: PlainWindow?, tasksWindow: PlainWindow?, chip: PlainWindow?
    private var tasks: TaskManagerModel?
    private lazy var processor: Processor = {
        var clocks = [UInt64](repeating: 0, count: 4)
        let n = Int(tprobe_clocks(&clocks, 4))
        return Processor.mine(clocks: clocks.prefix(n).map(Double.init))
    }()

    /// The part of the screen that Tessera's bar and frame leave free.
    var usable: () -> CGRect = { NSScreen.main?.visibleFrame ?? .zero }

    init(_ model: ShellModel) { self.model = model }

    static let all: [(id: String, name: String, detail: String, symbol: String)] = [
        ("tasks", "Task Manager", "Like the one in Windows: what's running, what it uses, and a way to end it", "chart.bar.xaxis"),
        ("cpu", "cpufetch", "What's inside your Mac's chip, like on Linux", "cpu"),
        ("lyrics", "Lyrics window", "The words of the song, big, in time with the music, in eight styles", "music.mic"),
        ("music", "Music", "Your own mp3 and mp4 files, with the name and cover you give them", "music.note.list"),
    ]

    func open(_ id: String) {
        switch id {
        // The menu floats above everything, so it would cover what it opens.
        case "tasks": menu?.close(); openTasks()
        case "cpu": menu?.close(); openChip()
        case "lyrics": menu?.close(); openLyrics()
        case "music": menu?.close(); openMusic()
        default: openMenu()
        }
    }

    private func show(_ w: PlainWindow, isNew: Bool, title: String, least: CGSize) {
        w.appearance = NSAppearance(named: model.look.theme.isLight ? .aqua : .darkAqua)
        if isNew { w.title = title; w.minSize = least; w.center() }
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }

    private func openMenu() {
        let isNew = menu == nil
        let w = menu ?? PlainWindow(size: DevMenuView.size, content: PanelHostingView(rootView: DevMenuView(model: model, open: { [weak self] in self?.open($0) }, close: { [weak self] in self?.menu?.close() })))
        menu = w
        w.level = .floating
        show(w, isNew: isNew, title: "Dev Tools", least: DevMenuView.size)
    }

    private func openChip() {
        let isNew = chip == nil
        let w = chip ?? PlainWindow(size: ChipView.size, content: PanelHostingView(rootView: ChipView(model: model, real: processor, close: { [weak self] in self?.chip?.close() })))
        chip = w
        w.level = model.level(onTop: false)
        show(w, isNew: isNew, title: "cpufetch", least: CGSize(width: 520, height: 380))
    }

    /// The music that NewDock knows about, and a way to say that somebody's watching it.
    var media: () -> MediaCenter? = { nil }
    var watchMedia: (Bool) -> Void = { _ in }
    private var lyrics: LyricsWindow?, music: MusicWindow?

    private func openMusic() {
        let w = music ?? MusicWindow(model)
        music = w
        w.open()
    }

    private func openLyrics() {
        guard let m = media() else { return }
        let w = lyrics ?? LyricsWindow(model, m)
        lyrics = w
        w.onChange = { [weak self] in self?.watchMedia($0) }
        w.open()
    }

    private func openTasks() {
        let isNew = tasksWindow == nil, t = tasks ?? TaskManagerModel(model, processor: processor)
        tasks = t
        let w = tasksWindow ?? PlainWindow(size: TaskManagerView.size, content: PanelHostingView(rootView: TaskManagerView(tasks: t, shell: model, close: { [weak self] in self?.tasksWindow?.close() })))
        tasksWindow = w
        if isNew {
            w.onKey = { [weak t] in t?.key($0) ?? false }
            // The Dock is hidden, so there'd be no way back from there. This way ⌃⇧⎋ and the launcher bring it back.
            t.minimize = { [weak self, weak w] in
                w?.orderOut(nil)
                self?.model.notify("The Task Manager is still running", "⌃⇧⎋ brings it back.", symbol: "chart.bar.xaxis")
            }
            t.zoom = { [weak self, weak w] in
                guard let self, let w else { return }
                let full = self.usable().insetBy(dx: 6, dy: 6), isFull = abs(w.frame.width - full.width) < 4 && abs(w.frame.height - full.height) < 4
                if !isFull { self.before = w.frame }
                w.setFrame(isFull ? self.before ?? CGRect(x: full.midX - TaskManagerView.size.width / 2, y: full.midY - TaskManagerView.size.height / 2, width: TaskManagerView.size.width, height: TaskManagerView.size.height) : full, display: true, animate: self.model.animates)
            }
            t.focusSearch = { [weak w] in
                guard let w, let v = w.contentView, let field = Self.field(in: v) else { return }
                w.makeFirstResponder(field)
            }
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.tasks?.stop() } }
            t.leaveSearch = { [weak w] in w?.makeFirstResponder(nil) }
        }
        restyle()
        if t.isStopped {
            t.page = TaskManagerModel.Page(rawValue: model.config.text("dev:task_page")) ?? .processes
            t.start()
        }
        show(w, isNew: isNew, title: "Task Manager", least: CGSize(width: 780, height: 480))
        // Otherwise the search field has the cursor, and the arrow keys never reach the list.
        after(0.05) { [weak t] in t?.leaveSearch() }
    }

    static func field(in v: NSView) -> NSTextField? {
        if let f = v as? NSTextField, f.isEditable { return f }
        for s in v.subviews { if let f = field(in: s) { return f } }
        return nil
    }

    private var speed = "", before: CGRect?
    /// After a change in the settings.
    func restyle() {
        guard model.config.bool("dev:enabled") else { closeAll(); return }
        for w in [menu, tasksWindow, chip] { w?.appearance = NSAppearance(named: model.look.theme.isLight ? .aqua : .darkAqua) }
        lyrics?.restyle()
        music?.restyle()
        tasksWindow?.level = model.level(onTop: model.config.bool("dev:task_top"))
        chip?.level = model.level(onTop: false)
        tasks?.flexChanged()
        let now = model.config.text("dev:task_speed")
        if now != speed, tasks?.isStopped == false || tasksWindow?.isVisible == true { tasks?.start() }
        speed = now
    }

    func closeAll() { lyrics?.close(); music?.close(); if model.music.track != nil { model.music.stop() }; for w in [menu, tasksWindow, chip] where w?.isVisible == true { w?.close() } }
}

/// Which tool to open.
private struct DevMenuView: View {
    @ObservedObject var model: ShellModel
    let open: (String) -> Void
    let close: () -> Void
    static let size = CGSize(width: 480, height: 512)
    private var look: Look { model.look }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "hammer.fill").font(.system(size: 15, weight: .bold)).foregroundStyle(look.accent)
                Text(L("Dev Tools")).font(.system(size: 18, weight: .semibold))
                UnfinishedBadge(look: look)
                Spacer(minLength: 0)
                HoverButton(look: look, radius: 10, help: "Close", action: close) { Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).foregroundStyle(look.dim).frame(width: 34, height: 32) }
            }
            .background(DragHandle())
            ForEach(DevTools.all, id: \.id) { t in
                HoverButton(look: look, radius: 16, help: t.name, action: { open(t.id) }) {
                    HStack(spacing: 14) {
                        Image(systemName: t.symbol).font(.system(size: 20, weight: .semibold)).foregroundStyle(look.sweep).frame(width: 48, height: 48).background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(look.accent.opacity(0.13)))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(L(t.name)).font(.system(size: 14.5, weight: .semibold))
                            Text(L(t.detail)).font(.system(size: 12)).foregroundStyle(look.dim).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(look.dim)
                    }
                    .padding(14).background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(look.text.opacity(0.06)))
                }
            }
            Spacer(minLength: 0)
            Text(L("⌃⇧⎋ opens the Task Manager from anywhere.")).font(.system(size: 11.5)).foregroundStyle(look.dim)
        }
        .padding(18)
        .modifier(DevWindow(look: look))
    }
}

struct UnfinishedBadge: View {
    let look: Look
    var body: some View {
        Text(L("Not finished")).font(.system(size: 10.5, weight: .bold)).foregroundStyle(look.accent).padding(.horizontal, 8).frame(height: 20).background(Capsule().fill(look.accent.opacity(0.15)))
    }
}

struct DevWindow: ViewModifier {
    let look: Look
    func body(content: Content) -> some View {
        content.frame(maxWidth: .infinity, maxHeight: .infinity)
            .foregroundStyle(look.text).background(look.base)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(look.text.opacity(0.14), lineWidth: 1).allowsHitTesting(false))
            .tint(look.accent)
            .environment(\.colorScheme, look.theme.isLight ? .light : .dark)
            .environment(\.layoutDirection, Strings.isRightToLeft ? .rightToLeft : .leftToRight)
            .environment(\.locale, Strings.locale)
            .ignoresSafeArea()
    }
}

/// cpufetch in a window that looks like a terminal.
private struct ChipView: View {
    @ObservedObject var model: ShellModel
    let real: Processor
    private var processor: Processor { real.renamed(Flex(model.config).cpu) }
    let close: () -> Void
    static let size = CGSize(width: 800, height: 500)
    private var look: Look { model.look }
    /// nil for the picture.
    private var style: Processor.Look? { Processor.Look(rawValue: model.config.text("dev:cpu_look")) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "cpu").font(.system(size: 14, weight: .bold)).foregroundStyle(look.accent)
                Text(verbatim: "cpufetch").font(.system(size: 13, weight: .semibold, design: .monospaced))
                if Flex(model.config).isOn { FlexBadge(look: look) }
                Spacer(minLength: 8)
                TaskButton(look: look, title: "Picture", isFilled: style == nil) { model.setOption("dev:cpu_look", "picture") }
                TaskButton(look: look, title: "Fancy", isFilled: style == .fancy) { model.setOption("dev:cpu_look", "fancy") }
                TaskButton(look: look, title: "Retro", isFilled: style == .retro) { model.setOption("dev:cpu_look", "retro") }
                TaskButton(look: look, title: "Copy", symbol: "doc.on.doc") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(processor.text(style ?? .fancy, colors: false), forType: .string)
                }
                HoverButton(look: look, radius: 10, help: "Close", action: close) { Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).foregroundStyle(look.dim).frame(width: 34, height: 32) }
            }
            .padding(.leading, 18).padding(.trailing, 10).frame(height: 52).background(DragHandle())
            Group { if let style { letters(processor.lines(style)) } else { picture } }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(look.surface.opacity(0.4))).padding(.horizontal, 10)
            Text(L("In the terminal: %@", "tesserafetch --cpu")).font(.system(size: 11.5)).foregroundStyle(look.dim).frame(height: 36)
        }
        .modifier(DevWindow(look: look))
    }

    private var picture: some View {
        HStack(spacing: 26) {
            ChipPlace(model: model, processor: processor, own: model.chipPicture(processor.name)).id(processor.name)
                .transition(.scale(scale: 0.85).combined(with: .opacity))
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(processor.name).font(.system(size: 24, weight: .semibold)).lineLimit(2).padding(.bottom, 6)
                    ForEach(Array(processor.facts.dropFirst().enumerated()), id: \.offset) { _, f in fact(f.name, f.value) }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 20)
            }
        }
        .padding(.horizontal, 26)
        .animation(model.animates ? FrameMotion.open : nil, value: processor.name)
    }

    private func fact(_ name: String, _ value: String) -> some View {
        let isHead = name.hasPrefix("CPU ")
        return HStack(alignment: .top, spacing: 10) {
            Text(verbatim: name.trimmingCharacters(in: .whitespaces)).foregroundStyle(isHead ? look.accent : look.dim).frame(width: 140, alignment: .leading)
            Text(value).monospacedDigit().foregroundStyle(isHead ? look.accent : look.text).textSelection(.enabled)
        }
        .font(.system(size: 13, weight: isHead ? .semibold : .regular)).padding(.top, isHead ? 8 : 0)
    }

    /// A terminal reads from left to right in every language.
    private func letters(_ lines: [[Processor.Piece]]) -> some View {
            ScrollView([.horizontal, .vertical], showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                        HStack(spacing: 0) {
                            ForEach(Array(line.enumerated()), id: \.offset) { _, p in Text(verbatim: p.text).foregroundStyle(paint(p.paint)) }
                            if line.isEmpty { Text(verbatim: " ") }
                        }
                        .frame(height: 16)
                    }
                }
                .font(.system(size: 13, weight: .medium, design: .monospaced)).fixedSize().textSelection(.enabled).padding(22)
            }
            .environment(\.layoutDirection, .leftToRight)
    }

    private func paint(_ p: Processor.Paint) -> Color {
        switch p {
        case .plain: return look.dim
        case .package: return look.text.opacity(0.55)
        case .first, .label: return look.accent
        case .second: return Color(nsColor: look.theme.accentB)
        case .value: return look.text
        }
    }
}

/// Your own picture of this chip, or Tessera's drawing. Drop a picture on it to use that one from now on.
private struct ChipPlace: View {
    @ObservedObject var model: ShellModel
    let processor: Processor
    @ObservedObject var own: FetchPictureModel
    @StateObject private var drawn = Local(false)
    private var look: Look { model.look }
    /// Which chips show the drawing although they have a photo. The photo itself always stays.
    private static let key = "chipsAsDrawing"

    var body: some View {
        VStack(spacing: 14) {
            Group {
                if let p = own.picture, !drawn.value {
                    PictureView(picture: p, plays: model.animates, fills: false).frame(width: 250, height: 250)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous)).shadow(color: .black.opacity(0.35), radius: 18, x: 0, y: 8)
                } else { ChipPicture(processor: processor, animates: model.animates) }
            }
            .frame(width: 250, height: 250)
            .dropDestination(for: URL.self) { urls, _ in
                guard let u = urls.first(where: \.isFileURL) else { return false }
                own.keep(u, problem)
                show(drawing: false)
                return true
            }
            HStack(spacing: 8) {
                if own.picture != nil {
                    PillButton(look: look, title: "My photo", filled: !drawn.value) { show(drawing: false) }
                    PillButton(look: look, title: "Drawing", filled: drawn.value) { show(drawing: true) }
                }
                PillButton(look: look, title: own.picture == nil ? "Choose my photo…" : "Change…") { own.choose(problem); show(drawing: false) }
            }
            Text(L("Or drop a picture of this chip here")).font(.system(size: 11)).foregroundStyle(look.dim)
        }
        .onAppear {
            own.refresh()
            drawn.value = (UserDefaults.standard.stringArray(forKey: Self.key) ?? []).contains(processor.name)
        }
    }

    private func show(drawing: Bool) {
        var all = Set(UserDefaults.standard.stringArray(forKey: Self.key) ?? [])
        if drawing { all.insert(processor.name) } else { all.remove(processor.name) }
        UserDefaults.standard.set(Array(all), forKey: Self.key)
        withAnimation(model.animates ? FrameMotion.open : nil) { drawn.value = drawing }
    }

    private func problem(_ title: String, _ text: String) { model.notify(title, text, symbol: "exclamationmark.triangle.fill") }
}
