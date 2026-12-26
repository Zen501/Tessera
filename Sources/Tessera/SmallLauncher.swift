import AppKit
import CoreGraphics
import NewDockKit
import SwiftUI
import TesseraCore

/// All apps in a small sheet of glass that runs down from the bar, on the left, in the middle or on the right.
@MainActor
final class SmallLauncher {
    private let panel = OverlayPanel(level: .popUpMenu)
    private let model: ShellModel, launcher: LauncherModel, state = SmallLauncherState()
    private(set) var isOpen = false
    private var area = CGRect.zero, fromTop = true, turn = 0
    var onChange: (Bool) -> Void = { _ in }
    var onFocusField: (OverlayPanel) -> Void = { _ in }
    static let room: CGFloat = 34   // for swinging past its size

    init(_ model: ShellModel, _ launcher: LauncherModel) {
        self.model = model
        self.launcher = launcher
        panel.acceptsKeys = true
        let h = PanelHostingView(rootView: SmallLauncherView(model: model, launcher: launcher, state: state))
        h.sizingOptions = []
        panel.contentView = h
        NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: panel, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if !PopMenu.shared.isOpen { self?.close() } }
        }
    }

    func owns(_ w: NSWindow?) -> Bool { w === panel }

    static func columns(_ c: Config) -> Int { Int(c.number("launcher:columns")) }
    static func size(_ c: Config) -> CGSize {
        CGSize(width: max(CGFloat(columns(c)) * (c.number("launcher:icon_size") + 30) + 28, 270), height: 440)
    }

    private func rect() -> CGRect {
        let s = Self.size(model.config), w = min(s.width, area.width - 20) + Self.room * 2, h = min(s.height, area.height - 20) + Self.room
        let x: CGFloat
        switch model.config.text("launcher:place") {
        case "left": x = area.minX + 10 - Self.room
        case "right": x = area.maxX - 10 - w + Self.room
        default: x = area.midX - w / 2
        }
        return CGRect(x: x, y: fromTop ? area.maxY - 2 - h : area.minY + 2, width: w, height: h)
    }

    /// `fromTop`: the bar is there. Otherwise it rises from below.
    func open(in area: CGRect, fromTop: Bool) {
        guard !isOpen else { return }
        isOpen = true
        turn += 1
        self.area = area
        self.fromTop = fromTop
        launcher.prepare()
        launcher.columns = Self.columns(model.config)
        state.fromTop = fromTop
        panel.setFrame(rect(), display: true)
        panel.makeKeyAndOrderFront(nil)
        onFocusField(panel)
        onChange(true)
        // One refresh in the closed position first, so there's something to animate from.
        after(0.02) { [weak self] in if let self, self.isOpen { self.state.set(true, animated: self.model.animates) } }
    }

    func close() {
        guard isOpen else { return }
        isOpen = false
        turn += 1
        let mine = turn
        onChange(false)
        state.set(false, animated: model.animates)
        after(model.animates ? FrameMotion.closeTime : 0) { [weak self] in if let self, mine == self.turn { self.panel.orderOut(nil) } }
    }

    /// Glides to its new place or size when a setting changes while it's open.
    func settingsChanged() {
        guard isOpen else { return }
        launcher.columns = Self.columns(model.config)
        let f = rect()
        guard f != panel.frame else { return }
        guard model.animates else { panel.setFrame(f, display: true); return }
        NSAnimationContext.runAnimationGroup { c in
            c.duration = 0.5
            c.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 1.1, 0.3, 1)
            panel.animator().setFrame(f, display: true)
        }
    }
}

@MainActor
final class SmallLauncherState: ObservableObject {
    @Published private(set) var wide = false
    @Published private(set) var tall = false
    @Published var fromTop = true

    /// Like a drop: first it runs down, a moment later it spreads.
    func set(_ open: Bool, animated: Bool) {
        guard animated else { wide = open; tall = open; return }
        withAnimation(open ? .spring(response: 0.5, dampingFraction: 0.72) : FrameMotion.close) { tall = open }
        after(open ? 0.06 : 0.03) { [weak self] in
            guard let self, self.tall == open else { return }
            withAnimation(open ? .spring(response: 0.62, dampingFraction: 0.66) : FrameMotion.close) { self.wide = open }
        }
    }
}

private struct SmallLauncherView: View {
    @ObservedObject var model: ShellModel
    @ObservedObject var launcher: LauncherModel
    @ObservedObject var state: SmallLauncherState
    private var look: Look { model.look }
    private var iconSize: CGFloat { model.config.number("launcher:icon_size") }
    private var columns: Int { SmallLauncher.columns(model.config) }
    private var showsGrid: Bool { launcher.query.trimmingCharacters(in: .whitespaces).isEmpty }
    private var isMoving: Bool { model.animates && ["video", "animated"].contains(model.config.text("wallpaper:kind")) }

    var body: some View {
        GeometryReader { g in
            let full = CGSize(width: max(g.size.width - SmallLauncher.room * 2, 10), height: max(g.size.height - SmallLauncher.room, 10))
            let w = state.wide ? full.width : min(full.width, 150), h = state.tall ? full.height : 8
            let edge: Alignment = state.fromTop ? .top : .bottom
            ZStack(alignment: edge) {
                SeeThroughBack(look: look, amount: model.config.number("launcher:see_through"), blurs: true, frost: Double(model.config.number("launcher:blur")) / 100, radius: 24, moving: isMoving)
                    .frame(width: w, height: h)
                content.frame(width: full.width, height: full.height)
                    .mask(alignment: edge) { RoundedRectangle(cornerRadius: 24, style: .continuous).frame(width: w, height: h) }
                RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(look.text.opacity(0.14), lineWidth: 1).frame(width: w, height: h).allowsHitTesting(false)
            }
            .frame(width: g.size.width, height: g.size.height, alignment: edge)
            .opacity(state.tall ? 1 : 0)
        }
        .foregroundStyle(look.text)
        .popMenu { menu }
        .environment(\.colorScheme, look.theme.isLight ? .light : .dark)
        .environment(\.layoutDirection, Strings.isRightToLeft ? .rightToLeft : .leftToRight)
        .environment(\.locale, Strings.locale)
    }

    private var content: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").font(.system(size: 13, weight: .semibold)).foregroundStyle(look.dim)
                TextField("", text: $launcher.query, prompt: Text(L("Search")).foregroundColor(look.dim)).textFieldStyle(.plain).font(.system(size: 14)).autocorrectionDisabled()
            }
            .padding(.horizontal, 13).frame(height: 36).background(Capsule().fill(look.text.opacity(0.09)))
            ScrollViewReader { proxy in
                ScrollView(showsIndicators: false) { if showsGrid { grid } else { list } }
                    .onChange(of: launcher.selected) { _, i in if launcher.results.indices.contains(i) { withAnimation(FrameMotion.move) { proxy.scrollTo(launcher.results[i].id) } } }
            }
            .frame(maxHeight: .infinity)
            footer
        }
        .padding(14)
    }

    private var grid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: max(columns, 1)), spacing: 2) {
            ForEach(Array(launcher.results.enumerated()), id: \.element.id) { i, r in
                HoverButton(look: look, radius: 14, selected: i == launcher.selected, help: r.name, action: { launcher.run(r) }) {
                    VStack(spacing: 4) {
                        icon(r, iconSize)
                            // Open apps have a small dot, like in the dock.
                            .overlay(alignment: .bottom) { Capsule().fill(look.accent).frame(width: i < launcher.openCount ? 10 : 0, height: 3).offset(y: 5) }
                        if model.config.bool("launcher:names") { Text(verbatim: r.name).font(.system(size: 10)).lineLimit(1).padding(.top, 3) }
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 8).padding(.horizontal, 2)
                }
                .modifier(PourDown(shown: state.wide, index: i, animates: model.animates))
                .id(r.id)
            }
        }
        .padding(.bottom, 4)
    }

    private var list: some View {
        LazyVStack(spacing: 2) {
            ForEach(Array(launcher.results.enumerated()), id: \.element.id) { i, r in
                HoverButton(look: look, radius: 12, selected: i == launcher.selected, help: r.name, action: { launcher.run(r) }) {
                    HStack(spacing: 10) {
                        icon(r, 26)
                        Text(verbatim: r.name).font(.system(size: 13)).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 9).padding(.vertical, 6)
                }
                .id(r.id)
            }
        }
    }

    @ViewBuilder private func icon(_ r: LauncherResult, _ size: CGFloat) -> some View {
        switch r.icon {
        case .file(let path): Image(nsImage: model.icon(path: path)).resizable().frame(width: size, height: size)
        case .symbol(let name): Image(systemName: name).font(.system(size: size * 0.6)).foregroundStyle(look.accent).frame(width: size, height: size)
        }
    }

    /// Where it shows, and its settings.
    private var footer: some View {
        HStack(spacing: 4) {
            ForEach([("left", "On the left", "align.horizontal.left.fill"), ("middle", "In the middle", "align.horizontal.center.fill"), ("right", "On the right", "align.horizontal.right.fill")], id: \.0) { place, name, symbol in
                let on = model.config.text("launcher:place") == place
                HoverButton(look: look, radius: 10, selected: on, help: name, action: { model.setOption("launcher:place", place) }) {
                    Image(systemName: symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(on ? look.accent : look.dim).frame(width: 34, height: 28)
                }
            }
            .environment(\.layoutDirection, .leftToRight)
            Spacer(minLength: 0)
            HoverButton(look: look, radius: 10, help: "Launcher settings", action: { launcher.close(); model.showSettings("panels", at: "Small launcher") }) {
                Image(systemName: "gearshape.fill").font(.system(size: 13, weight: .semibold)).foregroundStyle(look.dim).frame(width: 34, height: 28)
            }
        }
    }

    private var menu: [MenuEntry] {
        let c = model.config
        func steps(_ key: String, _ all: [Int], _ unit: String) -> [MenuEntry] { all.map { n in MenuEntry("\(n)" + unit, on: Int(c.number(key)) == n) { model.setOption(key, "\(n)") } } }
        return [
            MenuEntry("See-through", symbol: "circle.lefthalf.filled", children: steps("launcher:see_through", [0, 15, 30, 45, 60, 75, 90, 100], "%")),
            MenuEntry("Blur", symbol: "drop", children: steps("launcher:blur", [0, 20, 40, 60, 80, 100], "%")),
            MenuEntry("Icon size", symbol: "arrow.up.left.and.arrow.down.right", children: steps("launcher:icon_size", [28, 34, 40, 48, 56, 64], "")),
            MenuEntry("Apps in a row", symbol: "square.grid.3x2", children: steps("launcher:columns", [3, 4, 5, 6, 7, 8], "")),
            MenuEntry("Names under the apps", on: c.bool("launcher:names")) { model.setOption("launcher:names", c.bool("launcher:names") ? "false" : "true") },
        ]
    }
}

/// The apps fall into place one row after the other.
private struct PourDown: ViewModifier {
    let shown: Bool
    let index: Int
    let animates: Bool
    func body(content: Content) -> some View {
        content.offset(y: shown ? 0 : -26).opacity(shown ? 1 : 0)
            .animation(animates ? .spring(response: 0.5, dampingFraction: 0.7).delay(shown ? 0.018 * Double(min(index, 24)) : 0) : nil, value: shown)
    }
}

/// The apps in the bar, small, with the way to all of them next to them.
struct BarApps: View {
    @ObservedObject var model: ShellModel
    @ObservedObject var dock: DockModel
    let most: Int
    let isOpen: Bool
    @StateObject private var over = Local<String?>(nil)
    private var look: Look { model.look }

    var body: some View {
        HStack(spacing: 1) {
            ForEach(dock.apps.prefix(most)) { app in
                Button { dock.open(app) } label: {
                    Image(nsImage: model.icon(path: app.path)).resizable().frame(width: 21, height: 21)
                        .scaleEffect(over.value == app.id ? 1.22 : 1).offset(y: dock.launching == app.id ? -4 : 0)
                        .frame(width: 28, height: 30)
                        .overlay(alignment: .bottom) { Capsule().fill(look.text).frame(width: app.pid == nil ? 0 : over.value == app.id ? 12 : 5, height: 2.5).offset(y: -0.5) }
                        .contentShape(Rectangle())
                }
                .buttonStyle(SoftPress()).help(app.name).accessibilityLabel(app.name)
                .onHover { h in if h { over.value = app.id } else if over.value == app.id { over.value = nil } }
                .popMenu { dock.menu(app, open: { dock.open(app) }) }
                .transition(.scale(scale: 0.3).combined(with: .opacity))
            }
            HoverButton(look: look, radius: 10, selected: isOpen, help: "All apps", action: { model.openSmallLauncher() }) {
                Image(systemName: "chevron.up").font(.system(size: 12, weight: .bold)).rotationEffect(.degrees(isOpen ? 180 : 0)).frame(width: 28, height: 28)
            }
        }
        .animation(model.animates ? .spring(response: 0.34, dampingFraction: 0.6) : nil, value: over.value)
        .animation(model.animates ? FrameMotion.open : nil, value: isOpen)
        .animation(model.animates ? FrameMotion.open : nil, value: dock.launching)
        .animation(model.animates ? FrameMotion.move : nil, value: dock.apps.map(\.id))
    }
}

/// In Settings > Panels.
struct SmallLauncherOptions: View {
    @ObservedObject var model: ShellModel
    let look: Look
    private func slide(_ name: String, _ key: String, _ range: ClosedRange<Double>, _ step: Double, _ unit: String) -> some View {
        SettingsRow(look: look, name: name) {
            OptionSlider(look: look, name: name, value: Double(model.config.number(key)), range: range, step: step, show: { "\(Int($0))" + unit }) { model.setOption(key, Calculator.format($0)) }
        }
    }
    var body: some View {
        SettingsGroup(look: look, title: "Small launcher", note: "The ^ next to the apps in the clear bar opens it. To have it on ⌥Space as well, choose it under Docks.") {
            SettingsRow(look: look, name: "Place") {
                HStack { ForEach([("left", "Left"), ("middle", "Middle"), ("right", "Right")], id: \.0) { v, name in PillButton(look: look, title: name, filled: model.config.text("launcher:place") == v) { model.setOption("launcher:place", v) } } }
            }
            slide("See-through", "launcher:see_through", 0...100, 5, "%")
            slide("Blur", "launcher:blur", 0...100, 5, "%")
            slide("Icon size", "launcher:icon_size", 28...64, 2, "")
            slide("Apps in a row", "launcher:columns", 3...8, 1, "")
            SettingsRow(look: look, name: "Names under the apps") {
                Toggle("", isOn: Binding(get: { model.config.bool("launcher:names") }, set: { model.setOption("launcher:names", $0 ? "true" : "false") })).labelsHidden().toggleStyle(.switch).accessibilityLabel(L("Names under the apps"))
            }
        }
    }
}
