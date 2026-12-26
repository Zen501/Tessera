import AppKit
import Combine
import NewDockKit
import SwiftUI
import TesseraCore

enum SetupStage: Int, CaseIterable {
    case hello, language, look, menuBar, privacy, ready
    var name: String { ["Hello", "Language", "Look", "Menu bar", "Privacy", "Ready"][rawValue] }
}

@MainActor
final class SetupModel: ObservableObject {
    @Published var stage = SetupStage.hello
    @Published var leaving = false
    /// Which way the pages slide.
    var forward = true
    let permissions = Permissions()
    /// Brings the shell up behind this window, for the last page.
    var startShell: () -> Void = {}
    /// Tessera's own bar and dock are up, so this has to lie above them.
    var onReady: () -> Void = {}
    var finish: () -> Void = {}

    func go(_ step: Int) {
        guard let next = SetupStage(rawValue: stage.rawValue + step) else { if step > 0 { finish() }; return }
        jump(to: next)
    }
    /// Out of here, at any time. Without the permission there's nothing to go to, so that means quitting.
    func leave() { if permissions.canMoveWindows { finish() } else { NSApp.terminate(nil) } }
    func jump(to s: SetupStage) {
        // Nothing works without this one, so the last page has to wait for it.
        if s == .ready, !permissions.canMoveWindows { return }
        forward = s.rawValue >= stage.rawValue
        withAnimation(.spring(response: 0.55, dampingFraction: 0.86)) { stage = s }
        if s == .ready { startShell(); onReady() }
    }
}

/// The window of the first launch. It fills the screen but is a window like any other: other apps, macOS's own
/// questions and the other desktops stay within reach.
@MainActor
final class SetupWindow {
    private final class Window: NSWindow {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { true }
        override func constrainFrameRect(_ r: NSRect, to screen: NSScreen?) -> NSRect { r }
        var onEscape: () -> Void = {}
        override func cancelOperation(_ sender: Any?) { onEscape() }
    }
    private var isAbove = false
    let setup = SetupModel()
    private let model: ShellModel
    private var window: Window?
    private let wall = WallpaperView(frame: .zero)
    private var watching: [NSObjectProtocol] = []
    var isOpen: Bool { window != nil }
    var onFinish: () -> Void = {}

    private let dock: DockModel
    private let startIcon: () -> AnyView

    init(model: ShellModel, dock: DockModel, startIcon: @escaping () -> AnyView) { self.model = model; self.dock = dock; self.startIcon = startIcon }

    /// `above`: the shell is running already.
    func open(at stage: SetupStage, above: Bool = false) {
        guard window == nil, let screen = NSScreen.screens.first else { window?.makeKeyAndOrderFront(nil); return }
        setup.stage = stage
        setup.leaving = false
        setup.finish = { [weak self] in self?.close() }
        isAbove = above
        setup.onReady = { [weak self] in self?.isAbove = true; self?.raise(NSApp.isActive) }
        setup.permissions.start()
        dock.apply(model.config)
        let w = Window(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.animationBehavior = .none
        w.onEscape = { [weak self] in if self?.isAbove == true { self?.close() } }
        w.backgroundColor = model.look.theme.base
        let back = NSView(frame: CGRect(origin: .zero, size: screen.frame.size))
        back.wantsLayer = true
        w.contentView = back
        wall.frame = back.bounds
        wall.autoresizingMask = [.width, .height]
        back.addSubview(wall)
        let host = NSHostingView(rootView: SetupView(setup: setup, permissions: setup.permissions, model: model, dock: dock, startIcon: startIcon()))
        host.sizingOptions = []
        host.frame = back.bounds
        host.autoresizingMask = [.width, .height]
        back.addSubview(host)
        w.setFrame(screen.frame, display: true)
        window = w
        refresh()
        w.alphaValue = 0
        raise(true)
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { c in c.duration = 0.5; w.animator().alphaValue = 1 }
        // System Settings has to be able to come in front of this.
        let c = NotificationCenter.default
        watching = [(NSApplication.didResignActiveNotification, false), (NSApplication.didBecomeActiveNotification, true)].map { name, up in
            c.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.raise(up) } }
        }
    }

    private func raise(_ up: Bool) {
        window?.level = up && isAbove ? NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue - 1) : .normal
        if up { NSApp.presentationOptions = [.autoHideDock, .autoHideMenuBar] }
    }

    /// The look can change while this is open.
    func refresh() {
        guard let window else { return }
        let c = model.config, theme = model.look.theme
        dock.apply(c)
        window.backgroundColor = theme.base
        let paper = Wallpaper(kind: .animated(c.text("wallpaper:motion")))
        wall.transition = WallpaperTransition(name: model.animates ? "grow" : "none", seconds: 1)
        wall.show(paper, theme: theme, name: c.text("decoration:theme"))
    }

    func close() {
        guard let w = window else { return }
        window = nil
        watching.forEach(NotificationCenter.default.removeObserver)
        watching = []
        setup.permissions.stop()
        withAnimation(.easeIn(duration: 0.35)) { setup.leaving = true }
        NSAnimationContext.runAnimationGroup { c in c.duration = 0.6; w.animator().alphaValue = 0 }
        after(0.65) { w.close() }
        NSApp.presentationOptions = []
        onFinish()
    }
}

// MARK: - Handwriting

/// A greeting written with one pen. The strokes are drawn in the order a hand would write them.
struct Handwriting: Shape {
    let strokes: [[CGFloat]]
    let size: CGSize

    func path(in r: CGRect) -> Path {
        let k = min(r.width / size.width, r.height / size.height), x0 = r.midX - size.width * k / 2, y0 = r.midY - size.height * k / 2
        return Path { p in
            for s in strokes {
                func at(_ i: Int) -> CGPoint { CGPoint(x: x0 + s[i] * k, y: y0 + s[i + 1] * k) }
                p.move(to: at(0))
                for i in stride(from: 2, to: s.count, by: 6) { p.addCurve(to: at(i + 4), control1: at(i), control2: at(i + 2)) }
            }
        }
    }

    static let hello = Handwriting(strokes: [[
        4, 98, 24, 88, 51, 48, 51, 21, 51, 5, 38, 4, 34, 20, 29, 42, 28, 76, 26, 104,
        29, 82, 40, 64, 51, 64, 62, 64, 58, 80, 57, 91, 56, 102, 63, 106, 71, 101,
        86, 92, 101, 86, 101, 73, 101, 61, 86, 60, 81, 74, 75, 92, 83, 106, 97, 105, 108, 104, 116, 96, 123, 86,
        138, 64, 150, 40, 150, 19, 150, 4, 138, 4, 134, 19, 128, 44, 125, 70, 127, 88, 129, 104, 141, 109, 151, 96,
        166, 74, 181, 42, 181, 19, 181, 4, 169, 4, 165, 19, 159, 44, 156, 70, 158, 88, 160, 104, 171, 108, 181, 98,
        189, 88, 194, 66, 212, 64, 198, 63, 189, 76, 191, 89, 193, 104, 208, 108, 218, 100, 231, 89, 230, 68, 216, 64, 207, 62, 207, 76, 220, 77, 230, 78, 238, 74, 246, 68,
    ]], size: CGSize(width: 250, height: 112))

    static let marhaba = Handwriting(strokes: [
        [182, 74, 188, 54, 214, 54, 214, 72, 214, 88, 192, 88, 182, 74, 176, 68, 170, 78, 162, 76, 155, 74, 154, 66, 153, 58, 158, 84, 144, 106, 116, 107],
        [74, 56, 82, 44, 96, 46, 116, 56, 96, 56, 82, 64, 70, 72, 60, 78, 50, 78, 47, 58, 47, 74, 38, 76, 26, 76, 12, 76, 8, 68, 7, 54, 6, 38, 5, 22, 4, 6],
        [47, 98, 47, 98, 47.5, 98, 47.5, 98.5],
    ], size: CGSize(width: 218, height: 112))
}

private struct Hello: View {
    let look: Look
    let animates: Bool
    let next: () -> Void
    @StateObject private var word = Local(0)
    @StateObject private var drawn = Local(CGFloat(0))
    @StateObject private var shown = Local(1.0)
    @StateObject private var offers = Local(false)
    @StateObject private var alive = Local(true)
    private static let words = [Handwriting.hello, Handwriting.marhaba]

    var body: some View {
        VStack(spacing: 46) {
            let script = Self.words[word.value]
            script.trim(from: 0, to: drawn.value)
                .stroke(look.sweep, style: StrokeStyle(lineWidth: 17, lineCap: .round, lineJoin: .round))
                .frame(width: 620, height: 280)
                // Handwriting isn't mirrored for languages that read from the right.
                .environment(\.layoutDirection, .leftToRight)
                .shadow(color: look.accent.opacity(0.45), radius: 22, x: 0, y: 0)
                .opacity(shown.value)
                .accessibilityLabel(word.value == 0 ? "Hello" : "مرحبا")
            BigButton(look: look, title: "Get started", action: next)
                .opacity(offers.value ? 1 : 0).offset(y: offers.value ? 0 : 16)
        }
        .onAppear { write() }
        .onDisappear { alive.value = false }
    }

    /// Writes a word, waits, lets it fade, and goes on to the next.
    private func write() {
        guard animates else { drawn.value = 1; offers.value = true; return }
        drawn.value = 0
        shown.value = 1
        let time = word.value == 0 ? 2.9 : 2.3
        after(0.35) { withAnimation(.timingCurve(0.45, 0.05, 0.35, 1, duration: time)) { drawn.value = 1 } }
        after(time + 0.2) { withAnimation(.spring(response: 0.6, dampingFraction: 0.8)) { offers.value = true } }
        after(time + 2.4) { withAnimation(.easeInOut(duration: 0.6)) { shown.value = 0 } }
        after(time + 3.1) {
            guard alive.value else { return }
            word.value = (word.value + 1) % Self.words.count
            write()
        }
    }
}

struct BigButton: View {
    let look: Look
    let title: String
    var filled = true
    var enabled = true
    let action: () -> Void
    @StateObject private var hover = Local(false)

    var body: some View {
        Button(action: action) {
            Text(L(title)).font(.system(size: 15, weight: .semibold)).foregroundStyle(filled ? look.onAccent : look.text)
                .padding(.horizontal, 30).frame(height: 46)
                .background(Capsule().fill(filled ? look.accent : look.text.opacity(hover.value ? 0.18 : 0.1)))
                .scaleEffect(hover.value && enabled ? 1.04 : 1)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain).disabled(!enabled).opacity(enabled ? 1 : 0.4)
        .onHover { h in withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { hover.value = h } }
    }
}

// MARK: - The pages

struct SetupView: View {
    @ObservedObject var setup: SetupModel
    @ObservedObject var permissions: Permissions
    @ObservedObject var model: ShellModel
    let dock: DockModel
    let startIcon: AnyView
    @StateObject private var arrived = Local(false)
    private var look: Look { model.look }

    var body: some View {
        ZStack {
            // The real bar, frame and dock: you're inside Tessera from the first moment, and see every choice at once.
            LiveShell(model: model, dock: dock, startIcon: startIcon, shown: arrived.value && setup.stage != .hello)
            Color.black.opacity(setup.leaving ? 0 : setup.stage == .hello ? 0.12 : 0.22).allowsHitTesting(false)
            if setup.stage == .hello {
                Hello(look: look, animates: model.animates) { setup.go(1) }.transition(.opacity)
            } else {
                VStack(spacing: 0) {
                    StageBar(look: look, stage: setup.stage) { setup.jump(to: $0) }.padding(.leading, 40).padding(.trailing, 62).padding(.top, 30)
                    ZStack {
                        page.id(setup.stage)
                            .transition(.asymmetric(insertion: .offset(x: slide * 70).combined(with: .opacity), removal: .offset(x: slide * -70).combined(with: .opacity)))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.horizontal, 44)
                    buttons.padding(.horizontal, 36).padding(.bottom, 30)
                }
                .frame(width: 880, height: 640)
                .overlay(alignment: .topTrailing) {
                    HoverButton(look: look, radius: 17, help: permissions.canMoveWindows ? "Close" : "Quit Tessera", action: { setup.leave() }) {
                        Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).foregroundStyle(look.dim).frame(width: 40, height: 40)
                    }
                    .padding(10)
                }
                .background(RoundedRectangle(cornerRadius: 40, style: .continuous).fill(look.base.opacity(look.glass ? 0.45 : 0.8)))
                .background(RoundedRectangle(cornerRadius: 40, style: .continuous).fill(.ultraThinMaterial))
                .overlay(RoundedRectangle(cornerRadius: 40, style: .continuous).strokeBorder(look.shine, lineWidth: 1))
                .shadow(color: Color.black.opacity(0.4), radius: 50, x: 0, y: 24)
                .scaleEffect(setup.leaving ? 0.9 : 1).opacity(setup.leaving ? 0 : 1)
                .transition(.opacity.combined(with: .scale(scale: 0.86)))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { after(0.4) { withAnimation(FrameMotion.open) { arrived.value = true } } }
        .foregroundStyle(look.text).tint(look.accent)
        .environment(\.colorScheme, look.theme.isLight ? .light : .dark)
        .environment(\.layoutDirection, Strings.isRightToLeft ? .rightToLeft : .leftToRight)
    }

    private var slide: CGFloat { (setup.forward ? 1 : -1) * (Strings.isRightToLeft ? -1 : 1) }

    private var buttons: some View {
        HStack(spacing: 14) {
            BigButton(look: look, title: "Back", filled: false) { setup.go(-1) }
            Spacer()
            if setup.stage == .privacy, !permissions.canMoveWindows {
                Text(L("Turn on Accessibility to go on")).font(.system(size: 12)).foregroundStyle(look.dim)
            }
            BigButton(look: look, title: setup.stage == .ready ? "Open the desktop" : "Continue", enabled: setup.stage != .privacy || permissions.canMoveWindows) { setup.go(1) }
                .keyboardShortcut(.defaultAction)
        }
    }

    @ViewBuilder
    private var page: some View {
        switch setup.stage {
        case .hello: EmptyView()
        case .language: language
        case .look: looks
        case .menuBar: menuBar
        case .privacy: privacy
        case .ready: ready
        }
    }

    private func title(_ t: String, _ detail: String) -> some View {
        VStack(spacing: 7) {
            Text(L(t)).font(.system(size: 27, weight: .bold))
            Text(L(detail)).font(.system(size: 13)).foregroundStyle(look.dim).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Language

    private var language: some View {
        VStack(spacing: 30) {
            title("Choose a language", "You can change it later in Settings, General.")
            HStack(spacing: 18) {
                ForEach(Strings.languages, id: \.code) { l in
                    Choice(look: look, on: Strings.code == l.code, name: l.name, action: { model.setOption("general:language", l.code) }) {
                        (l.code == "ar" ? Handwriting.marhaba : Handwriting.hello)
                            .stroke(look.sweep, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                            .padding(22)
                    }
                    .frame(width: 250, height: 170)
                }
            }
        }
    }

    // MARK: Look

    private var chosenLook: String {
        let c = model.config
        if !c.bool("bar:enabled") { return "windows" }
        return c.text("bar:style") == "frame" ? "linux" : "mac"
    }

    private var looks: some View {
        VStack(spacing: 20) {
            title("Make it yours", "Every part can be changed later.")
            HStack(spacing: 14) {
                ForEach([("linux", "Tessera"), ("windows", "Like Windows"), ("mac", "Like a Mac")], id: \.0) { id, name in
                    Choice(look: look, on: chosenLook == id, name: name, action: { model.useLook(id) }) { LookSketch(look: look, kind: id) }
                        .frame(height: 148)
                }
            }
            HStack(spacing: 14) {
                ForEach(Motions.all, id: \.self) { name in
                    Choice(look: look, on: model.config.text("wallpaper:motion") == name, name: nil, action: { model.setOptions([("wallpaper:motion", name), ("wallpaper:kind", "animated")]) }) {
                        MotionThumbnail(name: name, look: look)
                    }
                    .frame(height: 66)
                }
            }
            HStack(spacing: 24) {
                HStack(spacing: 9) {
                    ForEach(Theme.all, id: \.name) { item in
                        let on = model.config.text("decoration:theme") == item.name
                        Button { model.setOption("decoration:theme", item.name) } label: {
                            Circle().fill(LinearGradient(colors: [Color(nsColor: item.theme.accentA), Color(nsColor: item.theme.accentB)], startPoint: .topLeading, endPoint: .bottomTrailing))
                                .frame(width: 28, height: 28).padding(4)
                                .overlay(Circle().strokeBorder(look.text, lineWidth: on ? 2 : 0))
                                .scaleEffect(on ? 1.1 : 1)
                        }
                        .buttonStyle(.plain).accessibilityLabel(item.name)
                    }
                }
                Spacer()
                Switch(look: look, options: [("false", "Solid"), ("true", "Liquid Glass")], value: model.config.bool("decoration:glass") ? "true" : "false") { model.setOption("decoration:glass", $0) }
                Switch(look: look, options: [("false", "Tiles"), ("true", "Infinite desktop")], value: model.config.bool("desktop:infinite") ? "true" : "false") { model.setOption("desktop:infinite", $0) }
            }
            .animation(.spring(response: 0.35, dampingFraction: 0.75), value: model.config.text("decoration:theme"))
        }
    }

    // MARK: Menu bar

    private var menuBar: some View {
        VStack(spacing: 22) {
            title("Give Tessera the top of the screen", "Tessera has its own bar. With the Mac's menu bar tucked away, it still slides in when you touch the top edge.")
            HStack(alignment: .top, spacing: 26) {
                VStack(alignment: .leading, spacing: 12) {
                    step(1, "Open System Settings and choose Menu Bar")
                    step(2, "Set “Automatically hide and show the menu bar” to Always")
                    step(3, "Turn off “Show menu bar background”")
                    Text(L("This setting stays when you quit Tessera. If you skip it, Tessera hides the menu bar itself and puts it back when you quit."))
                        .font(.system(size: 11)).foregroundStyle(look.dim).fixedSize(horizontal: false, vertical: true)
                }
                .frame(width: 330, alignment: .leading)
                MenuBarSketch(look: look, done: permissions.menuBarHides, animates: model.animates)
            }
            HStack(spacing: 16) {
                BigButton(look: look, title: "Open Menu Bar settings", filled: !permissions.menuBarHides) { permissions.openMenuBarSettings() }
                Badge(look: look, good: permissions.menuBarHides, text: permissions.menuBarHides ? "The menu bar hides by itself" : "The menu bar is showing")
            }
        }
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(n)").font(.system(size: 12, weight: .bold)).foregroundStyle(look.onAccent).frame(width: 24, height: 24).background(Circle().fill(look.accent))
            Text(L(text)).font(.system(size: 13, weight: .medium)).fixedSize(horizontal: false, vertical: true).padding(.top, 4)
        }
    }

    // MARK: Privacy and state

    private var privacy: some View {
        VStack(spacing: 18) {
            title("Your privacy", "Only Accessibility is needed. The others switch on one feature each, and you can say no.")
            PermissionList(look: look, permissions: permissions)
            PrivacyFacts(model: model)
        }
    }

    private var ready: some View {
        VStack(spacing: 20) {
            title("Tessera is running", "⌥Space finds apps, ⌥Q opens the terminal. Right-click the desktop to change anything.")
            StateGrid(look: look, parts: model.parts, animates: model.animates)
        }
    }
}

/// Tessera's own bar, frame and dock around the setup, before anything is allowed to run. Nothing in it reacts yet.
private struct LiveShell: View {
    @ObservedObject var model: ShellModel
    @ObservedObject var dock: DockModel
    let startIcon: AnyView
    let shown: Bool
    private var look: Look { model.look }

    var body: some View {
        let c = model.config, bar = c.bool("bar:enabled") && !model.fillsScreen, side = c.text("bar:position"), framed = look.framed && !model.fillsScreen
        let width = c.number("bar:width"), tall = c.number("bar:height"), edge = framed ? c.number("frame:thickness") : 0, dockHeight = DockRow.height(c)
        let hole = EdgeInsets(top: bar && side == "top" ? tall : edge, leading: bar && side == "left" ? width : edge, bottom: framed ? dockHeight : edge, trailing: bar && side == "right" ? width : edge)
        ZStack {
            if framed { Hole(inset: hole, radius: c.number("frame:rounding")).fill(look.base, style: FillStyle(eoFill: true)).transition(.opacity) }
            VStack(spacing: 0) {
                if bar, side == "top" { BarView(model: model, display: 0, hasNotch: false, startIcon: startIcon).frame(height: tall).transition(.move(edge: .top)) }
                Spacer(minLength: 0)
                DockRow(dock: dock, model: model, showApps: {}).padding(.horizontal, 6)
                    .panel(look, radius: 20, shown: !framed).padding(.bottom, framed ? 2 : 10)
            }
            if bar, side != "top" {
                HStack(spacing: 0) {
                    if side == "right" { Spacer() }
                    SideBarView(model: model, display: 0, startIcon: startIcon).frame(width: width).padding(.bottom, framed ? dockHeight : 0)
                    if side != "right" { Spacer() }
                }
                .transition(.move(edge: side == "right" ? .trailing : .leading))
            }
        }
        .foregroundStyle(look.text)
        .opacity(shown ? 1 : 0).scaleEffect(shown ? 1 : 1.06)
        .animation(FrameMotion.open, value: shown)
        .animation(FrameMotion.move, value: "\(bar) \(side) \(framed) \(model.fillsScreen)")
        .environment(\.layoutDirection, .leftToRight)
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    private struct Hole: Shape {
        var inset: EdgeInsets
        let radius: CGFloat
        func path(in r: CGRect) -> Path {
            var p = Path(r.insetBy(dx: -80, dy: -80))
            p.addRoundedRect(in: CGRect(x: r.minX + inset.leading, y: r.minY + inset.top, width: max(r.width - inset.leading - inset.trailing, 1), height: max(r.height - inset.top - inset.bottom, 1)), cornerSize: CGSize(width: radius, height: radius), style: .continuous)
            return p
        }
    }
}

/// Where you are in the setup. The lit part slides from one stage to the next.
private struct StageBar: View {
    let look: Look
    let stage: SetupStage
    let go: (SetupStage) -> Void
    private var stages: [SetupStage] { SetupStage.allCases.filter { $0 != .hello } }

    var body: some View {
        GeometryReader { g in
            let w = g.size.width / CGFloat(stages.count), i = CGFloat(stage.rawValue - 1)
            ZStack(alignment: .leading) {
                Capsule().fill(look.text.opacity(0.09))
                // Everything behind you stays lightly filled.
                Capsule().fill(look.accent.opacity(0.22)).frame(width: w * (i + 1))
                Capsule().fill(look.sweep).frame(width: w).offset(x: w * i * (Strings.isRightToLeft ? -1 : 1))
                HStack(spacing: 0) {
                    ForEach(stages, id: \.rawValue) { s in
                        Button { if s.rawValue < stage.rawValue { go(s) } } label: {
                            HStack(spacing: 6) {
                                if s.rawValue < stage.rawValue { Image(systemName: "checkmark").font(.system(size: 10, weight: .heavy)).foregroundStyle(look.accent).transition(.scale(scale: 0.2).combined(with: .opacity)) }
                                Text(L(s.name)).font(.system(size: 12, weight: .semibold)).foregroundStyle(s == stage ? look.onAccent : s.rawValue < stage.rawValue ? look.text : look.dim)
                            }
                            .frame(width: w, height: 34).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .frame(height: 34)
        .accessibilityElement(children: .contain)
    }
}

/// A card to choose, with a picture in it.
private struct Choice<Picture: View>: View {
    let look: Look
    let on: Bool
    let name: String?
    let action: () -> Void
    @ViewBuilder let picture: () -> Picture
    @StateObject private var hover = Local(false)

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                picture().environment(\.layoutDirection, .leftToRight).frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(look.surface.opacity(0.6))
                    .clipShape(RoundedRectangle(cornerRadius: on ? 24 : 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: on ? 24 : 16, style: .continuous).strokeBorder(on ? look.accent : look.text.opacity(0.1), lineWidth: on ? 3 : 1))
                if let name { Text(L(name)).font(.system(size: 13, weight: .semibold)).foregroundStyle(on ? look.accent : look.text) }
            }
            .scaleEffect(hover.value ? 1.02 : 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(L(name ?? "Wallpaper"))
        .onHover { hover.value = $0 }
        .animation(.spring(response: 0.35, dampingFraction: 0.75), value: on)
        .animation(.easeOut(duration: 0.15), value: hover.value)
    }
}

/// A few words side by side, of which one is chosen.
private struct Switch: View {
    let look: Look
    let options: [(value: String, name: String)]
    let value: String
    let choose: (String) -> Void

    var body: some View {
        HStack(spacing: 4) {
            ForEach(options, id: \.value) { o in
                Button { choose(o.value) } label: {
                    Text(L(o.name)).font(.system(size: 12, weight: .semibold)).foregroundStyle(o.value == value ? look.onAccent : look.text)
                        .padding(.horizontal, 16).frame(height: 30)
                        .background(Capsule().fill(o.value == value ? look.accent : .clear))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3).background(Capsule().fill(look.text.opacity(0.09)))
        .animation(.easeOut(duration: 0.2), value: value)
    }
}

/// A tiny desktop in each style.
private struct LookSketch: View {
    let look: Look
    let kind: String

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            ZStack(alignment: .topLeading) {
                LinearGradient(colors: [look.accent.opacity(0.35), Color(nsColor: look.theme.accentB).opacity(0.25)], startPoint: .topLeading, endPoint: .bottomTrailing)
                switch kind {
                case "windows":
                    ForEach(0..<3, id: \.self) { i in square(10).offset(x: 10, y: 12 + CGFloat(i) * 18) }
                    window(w * 0.5, h * 0.5).offset(x: w * 0.3, y: h * 0.16)
                    look.base.opacity(0.9).frame(width: w, height: 16).offset(y: h - 16)
                    HStack(spacing: 4) { ForEach(0..<5, id: \.self) { _ in square(8) } }.frame(width: w).offset(y: h - 12)
                case "mac":
                    look.base.opacity(0.75).frame(width: w, height: 9)
                    window(w * 0.5, h * 0.48).offset(x: w * 0.24, y: h * 0.2)
                    HStack(spacing: 4) { ForEach(0..<6, id: \.self) { _ in square(9) } }.padding(4)
                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(look.base.opacity(0.75))).frame(width: w).offset(y: h - 23)
                default:
                    RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(look.base, lineWidth: 7)
                    look.base.frame(width: 17, height: h)
                    VStack(spacing: 5) { ForEach(0..<4, id: \.self) { i in Circle().fill(i == 0 ? look.accent : look.text.opacity(0.4)).frame(width: 6, height: 6) } }.offset(x: 5, y: 14)
                    window(w * 0.42, h - 30).offset(x: 25, y: 15)
                    window(w * 0.36, h / 2 - 18).offset(x: 31 + w * 0.42, y: 15)
                    window(w * 0.36, h / 2 - 18).offset(x: 31 + w * 0.42, y: h / 2 + 3)
                }
            }
        }
    }

    private func square(_ s: CGFloat) -> some View { RoundedRectangle(cornerRadius: s * 0.3, style: .continuous).fill(look.text.opacity(0.75)).frame(width: s, height: s) }
    private func window(_ w: CGFloat, _ h: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 5, style: .continuous).fill(look.base.opacity(0.82))
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(look.accent.opacity(0.7), lineWidth: 1))
            .frame(width: max(w, 1), height: max(h, 1))
    }
}

/// What to look for in System Settings, drawn in Tessera's colours. The three places light up in turn.
private struct MenuBarSketch: View {
    let look: Look
    let done: Bool
    let animates: Bool
    @StateObject private var turn = Local(0)
    @StateObject private var alive = Local(true)

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "switch.2").font(.system(size: 11, weight: .bold)).frame(width: 22, height: 22).background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.black.opacity(0.55)))
                Text(L("Menu Bar")).font(.system(size: 13, weight: .semibold))
                Spacer()
            }
            .foregroundStyle(Color.white).padding(.horizontal, 8).frame(width: 190, height: 34)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color(nsColor: Theme.color(0x0A52D6))))
            .modifier(Spot(look: look, on: spot(0)))
            VStack(spacing: 0) {
                row("Automatically hide and show the menu bar") {
                    HStack(spacing: 5) { Text(L("Always")); Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .bold)) }.font(.system(size: 12, weight: .medium))
                }
                .modifier(Spot(look: look, on: spot(1)))
                look.text.opacity(0.1).frame(height: 1).padding(.horizontal, 12)
                row("Show menu bar background") {
                    Capsule().fill(look.text.opacity(0.25)).frame(width: 34, height: 18).overlay(alignment: .leading) { Capsule().fill(Color.white).frame(width: 20, height: 14).padding(2) }
                }
                .modifier(Spot(look: look, on: spot(2)))
            }
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(look.surface.opacity(0.8)))
        }
        .frame(maxWidth: .infinity)
        .accessibilityHidden(true)
        .onAppear { if animates { next() } }
        .onDisappear { alive.value = false }
    }

    private func spot(_ i: Int) -> Bool { !done && turn.value == i }
    private func next() {
        after(1.3) {
            guard alive.value else { return }
            withAnimation(.easeInOut(duration: 0.35)) { turn.value = (turn.value + 1) % 3 }
            next()
        }
    }

    private func row<C: View>(_ name: String, @ViewBuilder _ control: () -> C) -> some View {
        HStack {
            Text(L(name)).font(.system(size: 12, weight: .medium)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 10)
            control()
        }
        .padding(.horizontal, 12).frame(height: 44)
    }

    private struct Spot: ViewModifier {
        let look: Look
        let on: Bool
        func body(content: Content) -> some View {
            content.overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(look.accent, lineWidth: 2).padding(-2).opacity(on ? 1 : 0))
        }
    }
}

private struct Badge: View {
    let look: Look
    let good: Bool
    let text: String
    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: good ? "checkmark.circle.fill" : "circle.dashed").foregroundStyle(good ? look.accent : look.dim)
            Text(L(text)).font(.system(size: 13, weight: .medium))
        }
        .animation(.easeOut(duration: 0.2), value: good)
    }
}

/// Used by the setup and by Settings.
struct PermissionList: View {
    let look: Look
    @ObservedObject var permissions: Permissions

    var body: some View {
        VStack(spacing: 2) {
            ForEach(permissions.items) { p in
                SettingsRow(look: look, name: p.name, detail: p.why, symbol: p.symbol) {
                    if p.answer == .yes {
                        HStack(spacing: 6) { Image(systemName: "checkmark.circle.fill").foregroundStyle(look.accent); Text(L("Allowed")).font(.system(size: 12, weight: .medium)) }
                    } else {
                        PillButton(look: look, title: p.answer == .notAsked ? "Allow…" : "Open Settings…", filled: p.required) { permissions.allow(p.id) }
                    }
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .animation(.easeOut(duration: 0.2), value: permissions.items)
    }
}

/// What Tessera does with your things, in plain words.
struct PrivacyFacts: View {
    @ObservedObject var model: ShellModel

    var body: some View {
        let city = model.config.text("weather:city")
        VStack(alignment: .leading, spacing: 7) {
            fact("photo.on.rectangle", L("Wallpapers only come from this folder: %@", (WallpaperFolder(model.config).path as NSString).abbreviatingWithTildeInPath))
            fact("key", L("The lock screen hands your password to macOS and forgets it."))
            fact("network", city.isEmpty ? L("Nothing is sent anywhere. Weather is off.") : L("Only the city “%@” is sent out, to open-meteo.com for the weather.", city))
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10)
    }

    private func fact(_ symbol: String, _ text: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 12)).foregroundStyle(model.look.accent).frame(width: 18)
            Text(text).font(.system(size: 12)).foregroundStyle(model.look.dim).lineLimit(2)
        }
    }
}

/// Every part of Tessera with its state. They tick off one after another.
struct StateGrid: View {
    let look: Look
    let parts: [PartState]
    let animates: Bool
    @StateObject private var lit = Local(0)

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 2), spacing: 8) {
            ForEach(Array(parts.enumerated()), id: \.element.id) { i, p in
                let on = !animates || i < lit.value
                HStack(spacing: 12) {
                    Image(systemName: p.symbol).font(.system(size: 14, weight: .medium)).foregroundStyle(look.accent).frame(width: 22)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(L(p.name)).font(.system(size: 13, weight: .semibold))
                        Text(p.detail).font(.system(size: 11)).foregroundStyle(look.dim).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: p.health == .good ? "checkmark.circle.fill" : p.health == .off ? "minus.circle" : "exclamationmark.triangle.fill")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(p.health == .good ? look.accent : p.health == .off ? look.dim : Color(nsColor: Theme.color(0xFF9F45)))
                        .scaleEffect(on ? 1 : 0.2).opacity(on ? 1 : 0)
                }
                .padding(.horizontal, 14).frame(height: 52)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(look.surface.opacity(0.7)))
                .opacity(on ? 1 : 0.45)
                .accessibilityElement(children: .combine)
            }
        }
        .onAppear { light() }
    }

    private func light() {
        guard animates, lit.value < 14 else { return }
        after(0.13) { withAnimation(.spring(response: 0.35, dampingFraction: 0.6)) { lit.value += 1 }; light() }
    }
}

/// After a new version macOS wants the permission again. A small window like any other: it never covers the Mac.
@MainActor
final class AskAgain {
    private let model: ShellModel
    private let permissions = Permissions()
    private var window: PlainWindow?
    private var wait: Timer?
    var onAllowed: () -> Void = {}

    init(model: ShellModel) { self.model = model }

    func open(wasLost: Bool = false) {
        let isNew = window == nil
        let w = window ?? PlainWindow(size: AskAgainView.size, content: PanelHostingView(rootView: AskAgainView(model: model, permissions: permissions, wasLost: wasLost)))
        window = w
        w.appearance = NSAppearance(named: model.look.theme.isLight ? .aqua : .darkAqua)
        if isNew { w.title = "Tessera"; w.center() }
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        guard wait == nil else { return }
        // Just after it's switched off, macOS still says yes for a moment.
        let since = Date()
        wait = every(0.5) { [weak self] in
            guard let self, AXIsProcessTrusted(), !wasLost || Date().timeIntervalSince(since) > 3 else { return }
            self.wait?.invalidate()
            self.wait = nil
            self.window?.close()
            self.window = nil
            self.onAllowed()
        }
    }
}

private struct AskAgainView: View {
    @ObservedObject var model: ShellModel
    let permissions: Permissions
    var wasLost = false
    static let size = CGSize(width: 460, height: 400)
    private var look: Look { model.look }

    var body: some View {
        VStack(spacing: 14) {
            SignIcon(size: 58)
            Text(L("Turn on Tessera again")).font(.system(size: 21, weight: .semibold))
            Text(L(wasLost ? "Accessibility was switched off, so Tessera has let go of the mouse and keyboard. Turn it on again to go on, or quit Tessera." : "This is a new version, so macOS wants you to allow it once more. Until then Tessera changes nothing on your Mac.")).font(.system(size: 13)).foregroundStyle(look.dim).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 10) {
                step("1", "Click “Open Accessibility”")
                step("2", "Turn on the switch next to Tessera")
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(14)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(look.text.opacity(0.06)))
            Text(L("Is the switch on already? Click the button again. It clears the old entry, then turn on the new one.")).font(.system(size: 11.5)).foregroundStyle(look.dim).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            HStack(spacing: 12) {
                PillButton(look: look, title: "Quit Tessera") { NSApp.terminate(nil) }
                Spacer(minLength: 0)
                PillButton(look: look, title: "Open Accessibility", filled: true) { permissions.allow("accessibility") }
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(DragHandle())
        .foregroundStyle(look.text).background(look.base)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(look.text.opacity(0.14), lineWidth: 1).allowsHitTesting(false))
        .environment(\.colorScheme, look.theme.isLight ? .light : .dark)
        .environment(\.layoutDirection, Strings.isRightToLeft ? .rightToLeft : .leftToRight)
        .ignoresSafeArea()
    }

    private func step(_ n: String, _ text: String) -> some View {
        HStack(spacing: 10) {
            Text(n).font(.system(size: 12, weight: .bold)).foregroundStyle(look.onAccent).frame(width: 24, height: 24).background(Circle().fill(look.accent))
            Text(L(text)).font(.system(size: 13, weight: .medium))
        }
    }
}
