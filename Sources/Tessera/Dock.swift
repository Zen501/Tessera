import AppKit
import Combine
import NewDockKit
import SwiftUI
import TesseraCore

/// The apps in Tessera's own dock: open ones on the left, pinned ones that aren't open on the right.
@MainActor
final class DockModel: ObservableObject {
    struct App: Identifiable, Equatable {
        var id: String      // bundle ID, or the path for apps without one
        var name: String
        var path: String
        var pid: pid_t?
        var pinned: Bool
    }

    @Published private(set) var apps: [App] = []
    /// The search field and the app list are open.
    @Published var expanded = false
    @Published var launching: String?
    private var pinned: [String] = []
    private var openFirst = true
    /// How many apps come before the line between open and not open. 0 shows no line.
    var openCount: Int { openFirst ? apps.prefix { $0.pid != nil }.count : 0 }
    var showsLine: Bool { openCount > 0 && openCount < apps.count }

    var savePins: ([String]) -> Void = { _ in }
    /// Brings a window of a running app forward. Returns false if it has none.
    var focus: (pid_t) -> Bool = { _ in false }
    var addToDesktop: (URL) -> Void = { _ in }
    var closeWindows: (pid_t) -> Void = { _ in }
    var settings: () -> Void = {}

    init() {
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            onNotification(center, name) { [weak self] in self?.refresh() }
        }
    }

    func apply(_ c: Config) {
        pinned = c.text("dock:pinned").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        openFirst = c.bool("dock:open_first")
        refresh()
    }

    private func refresh() {
        let running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && !$0.isTerminated && $0.bundleIdentifier != Bundle.main.bundleIdentifier }
        var out: [App] = []
        for id in pinned {
            let app = running.first { $0.bundleIdentifier == id }
            guard let path = app?.bundleURL?.path ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)?.path else { continue }
            out.append(App(id: id, name: DesktopIcons.name(path), path: path, pid: app?.processIdentifier, pinned: true))
        }
        for app in running {
            let id = app.bundleIdentifier ?? app.bundleURL?.path ?? "\(app.processIdentifier)"
            guard let path = app.bundleURL?.path, !out.contains(where: { $0.id == id }) else { continue }
            out.append(App(id: id, name: app.localizedName ?? DesktopIcons.name(path), path: path, pid: app.processIdentifier, pinned: false))
        }
        if openFirst { out = out.filter { $0.pid != nil } + out.filter { $0.pid == nil } }
        if out != apps { apps = out }
    }

    func open(_ a: App) {
        if let pid = a.pid, focus(pid) { return }
        if a.pid == nil {
            launching = a.id
            after(0.9) { [weak self] in if self?.launching == a.id { self?.launching = nil } }
        }
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: a.path), configuration: NSWorkspace.OpenConfiguration())
    }

    func togglePin(_ a: App) { savePins(a.pinned ? pinned.filter { $0 != a.id } : pinned + [a.id]) }

    /// The running app behind an icon, and only if it's still that app: numbers of closed programs are used again.
    private func process(_ a: App) -> NSRunningApplication? {
        guard let pid = a.pid, let p = NSRunningApplication(processIdentifier: pid), !p.isTerminated,
              let path = p.bundleURL?.path, real(path) == real(a.path) else { return nil }
        return p
    }

    /// Some of Apple's apps, like Safari, run from another place than the one they're shown in.
    private var reals: [String: String] = [:]
    private func real(_ path: String) -> String {
        if let r = reals[path] { return r }
        var r = URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().path
        for start in ["/System/Volumes/Preboot/Cryptexes/App", "/System/Cryptexes/App"] where r.hasPrefix(start + "/") { r = String(r.dropFirst(start.count)) }
        if r.hasPrefix("/System/Applications/Safari") { r = String(r.dropFirst(7)) }
        reals[path] = r
        return r
    }

    /// The app in the row that is the one at `path`, and not just one with the same name or maker.
    func known(_ path: String) -> App? { apps.first { $0.path == path } ?? apps.first { real($0.path) == real(path) } }

    /// Apps dropped on the row stay in it, in front of the one they were dropped on.
    func pin(_ urls: [URL], before target: String? = nil) -> Bool {
        let ids = urls.filter { $0.pathExtension == "app" }.compactMap { Bundle(url: $0)?.bundleIdentifier }.filter { $0 != target }
        guard !ids.isEmpty else { return false }
        var all = pinned.filter { !ids.contains($0) }
        all.insert(contentsOf: ids, at: target.flatMap { all.firstIndex(of: $0) } ?? all.count)
        savePins(all)
        return true
    }

    /// The right-click menu of an app, here and in the launcher.
    func menu(_ app: App, open: @escaping () -> Void) -> [MenuEntry] {
        let url = URL(fileURLWithPath: app.path), running = process(app)
        var menu: [MenuEntry] = [
            .header(app.name),
            MenuEntry("Open", symbol: "arrow.up.forward.app") { open() },
            MenuEntry(app.pinned ? "Unpin" : "Keep in the bar", symbol: app.pinned ? "pin.slash" : "pin") { self.togglePin(app) },
            MenuEntry("Add to Desktop", symbol: "plus.app") { self.addToDesktop(url) },
            MenuEntry("Show in Finder", symbol: "folder") { NSWorkspace.shared.activateFileViewerSelecting([url]) },
        ]
        if let running {
            let pid = running.processIdentifier
            menu += [.separator, MenuEntry("Close windows", symbol: "macwindow.badge.minus") { self.closeWindows(pid) },
                     MenuEntry(AppExit.title(running), symbol: "xmark") { AppExit.quit(running) }, MenuEntry("Force quit", symbol: "bolt.fill") { _ = running.forceTerminate() }]
        }
        return menu
    }
    /// For apps that aren't in the row.
    func app(at path: String) -> App {
        known(path) ?? App(id: Bundle(path: path)?.bundleIdentifier ?? path, name: DesktopIcons.name(path), path: path, pid: nil, pinned: false)
    }
}

/// The row of icons. They swell under the pointer, and the row makes room for them.
struct DockRow: View {
    @ObservedObject var dock: DockModel
    @ObservedObject var model: ShellModel
    let showApps: () -> Void
    @StateObject private var pointer = Local<CGFloat?>(nil)
    private var look: Look { model.look }
    private var base: CGFloat { model.config.number("dock:icon_size") }

    static func width(_ count: Int, _ c: Config) -> CGFloat { CGFloat(count + 1) * (c.number("dock:icon_size") + gap) + 24 }
    static func height(_ c: Config) -> CGFloat { c.number("dock:icon_size") + 20 }
    static let gap: CGFloat = 8

    private func steps(_ key: String) -> [MenuEntry] { [0, 15, 30, 45, 60, 75, 90, 100].map { n in MenuEntry("\(n)%", on: Int(model.config.number(key)) == n) { model.setOption(key, "\(n)") } } }

    /// How big an icon is, from how far the pointer is from its place in the resting row.
    private func scale(_ index: Int, _ width: CGFloat) -> CGFloat {
        guard model.config.bool("dock:magnify"), let x = pointer.value else { return 1 }
        let pitch = base + Self.gap, rest = width / 2 + (CGFloat(index) - CGFloat(dock.apps.count) / 2) * pitch
        let d = (x - rest) / (pitch * 1.25)
        return 1 + 0.42 * exp(-d * d)
    }

    var body: some View {
        GeometryReader { g in
            HStack(alignment: .bottom, spacing: Self.gap) {
                slot(0, g.size.width, name: "All apps", running: false, bounce: false, action: showApps) { size in
                    Image(systemName: dock.expanded ? "chevron.down" : "square.grid.3x3.fill")
                        .font(.system(size: size * 0.42, weight: .semibold)).foregroundStyle(look.accent)
                        .frame(width: size, height: size)
                        .background(RoundedRectangle(cornerRadius: size * 0.27, style: .continuous).fill(look.surface))
                }
                ForEach(Array(dock.apps.enumerated()), id: \.element.id) { i, app in
                    slot(i + 1, g.size.width, name: app.name, running: app.pid != nil, bounce: dock.launching == app.id, action: { dock.open(app) }) { size in
                        Image(nsImage: model.icon(path: app.path)).resizable().frame(width: size, height: size)
                    }
                    .popMenu { dock.menu(app, open: { dock.open(app) }) }
                    .draggable(URL(fileURLWithPath: app.path))
                    .dropDestination(for: URL.self) { urls, _ in dock.pin(urls, before: app.id) }
                    // The line between open apps and the rest.
                    .overlay(alignment: .leading) {
                        Capsule().fill(look.text.opacity(0.22)).frame(width: 1.5, height: base * 0.7)
                            .offset(x: -Self.gap / 2 - 0.75, y: -4).opacity(dock.showsLine && i == dock.openCount ? 1 : 0)
                    }
                    .opacity(app.pid == nil && dock.showsLine ? 0.82 : 1)
                    .transition(.scale(scale: 0.3).combined(with: .opacity))
                }
            }
            .frame(width: g.size.width, height: g.size.height, alignment: .bottom)
            .contentShape(Rectangle())
            .dropDestination(for: URL.self) { urls, _ in dock.pin(urls) }
            .popMenu {[
                MenuEntry("All apps", symbol: "square.grid.3x3") { showApps() },
                MenuEntry("Look", symbol: "dock.rectangle", children: DockLook.styles.map { s in MenuEntry(s.name, on: model.config.text("dock:style") == s.id) { DockOptions.choose(model, s.id) } }),
                MenuEntry("See-through", symbol: "circle.lefthalf.filled", children: steps("dock:see_through")),
                MenuEntry("Blur", symbol: "drop", children: steps("dock:blur")),
                MenuEntry("Connected to the edge", on: DockLook(model.config, usually: look.framed).attached) { model.setOption("dock:attached", DockLook(model.config, usually: look.framed).attached ? "no" : "yes") },
                .separator,
                MenuEntry("Icons grow under the pointer", on: model.config.bool("dock:magnify")) { model.setOption("dock:magnify", model.config.bool("dock:magnify") ? "false" : "true") },
                MenuEntry("Open apps on the left", on: model.config.bool("dock:open_first")) { model.setOption("dock:open_first", model.config.bool("dock:open_first") ? "false" : "true") },
                .separator,
                MenuEntry("Settings…", symbol: "gearshape") { dock.settings() },
            ]}
            .onContinuousHover { phase in
                switch phase {
                case .active(let p): pointer.value = p.x
                case .ended: pointer.value = nil
                }
            }
            .animation(model.animates ? .spring(response: 0.22, dampingFraction: 0.8) : nil, value: pointer.value)
            .animation(model.animates ? FrameMotion.move : nil, value: dock.apps.map(\.id))
        }
        .frame(width: Self.width(dock.apps.count, model.config), height: Self.height(model.config))
    }

    /// In the style with tiles every icon has a small piece of dock of its own.
    @ViewBuilder private func tiled<V: View>(_ size: CGFloat, _ icon: (CGFloat) -> V) -> some View {
        if model.config.text("dock:style") == "tiles" {
            icon(size * 0.76).frame(width: size, height: size)
                .background(SeeThroughBack(look: look, amount: model.config.number("dock:see_through"), blurs: true, frost: Double(model.config.number("dock:blur")) / 100, radius: base * 0.28, moving: DockLook.moves(model)).clipShape(RoundedRectangle(cornerRadius: base * 0.28, style: .continuous)))
                .overlay(RoundedRectangle(cornerRadius: base * 0.28, style: .continuous).strokeBorder(look.text.opacity(0.14), lineWidth: 1).allowsHitTesting(false))
        } else { icon(size) }
    }

    private func slot<V: View>(_ index: Int, _ width: CGFloat, name: String, running: Bool, bounce: Bool, action: @escaping () -> Void, @ViewBuilder _ icon: (CGFloat) -> V) -> some View {
        let size = base * scale(index, width)
        return VStack(spacing: 4) {
            tiled(size, icon).offset(y: bounce ? -14 : 0)
                .animation(bounce ? .easeInOut(duration: 0.22).repeatCount(4, autoreverses: true) : .easeInOut(duration: 0.15), value: bounce)
            Capsule().fill(running ? look.accent : .clear).frame(width: running ? 14 : 4, height: 3)
        }
        .padding(.bottom, 5)
        .contentShape(Rectangle())
        .onTapGesture(perform: action)
        .help(name)
        .accessibilityLabel(name)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { action() }
    }
}

/// Dock and launcher in one: the row of apps, and above it the list that grows out of it when you search.
struct DockDrawerView: View {
    @ObservedObject var state: DrawerState
    @ObservedObject var dock: DockModel
    @ObservedObject var launcher: LauncherModel
    @ObservedObject var model: ShellModel
    let showsRow: () -> Bool
    let toggleApps: () -> Void
    private var look: Look { model.look }
    private var searching: Bool { !launcher.query.trimmingCharacters(in: .whitespaces).isEmpty }
    static let width: CGFloat = 680

    /// How much of it sticks out of the edge when it's open.
    private var tall: CGFloat { 6 + (dock.expanded ? listHeight + 56 : 0) + (showsRow() ? DockRow.height(model.config) : 0) }
    private var listHeight: CGFloat { searching ? min(CGFloat(max(launcher.results.count, 1)) * 48 + 16, 400) : 400 }

    /// What's inside stays in the drop while it pours out. Once it's open, icons may grow and jump over the edge.
    private func shape(loose: Bool) -> DrawerShape {
        DrawerShape(edge: .bottom, radius: model.config.number("frame:rounding"), fillet: Drawer.fillet, depth: state.depth, spread: state.spread, loose: loose)
    }

    var body: some View {
        VStack(spacing: 0) {
            if dock.expanded {
                VStack(spacing: 0) {
                    results.frame(height: listHeight)
                    field
                }
                .frame(width: Self.width)
                .transition(.opacity)
            }
            if showsRow() { DockRow(dock: dock, model: model, showApps: toggleApps).padding(.horizontal, 10) }
        }
        .padding(.top, 6)
        .opacity(state.shown ? 1 : 0.2)
        .modifier(DockPour(model: model, state: state, dockLook: DockLook(model.config, usually: true), tall: tall, expanded: dock.expanded, loose: shape(loose: true), shape: shape(loose: false)))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .foregroundStyle(look.text)
        .clipped()
        .animation(model.animates ? FrameMotion.move : nil, value: dock.expanded)
        .animation(model.animates ? FrameMotion.move : nil, value: listHeight)
    }

    private var field: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(look.accent)
            TextField("", text: $launcher.query, prompt: Text(L("Search apps, commands, sums or the web")).foregroundColor(look.dim))
                .textFieldStyle(.plain).autocorrectionDisabled()
        }
        .font(.system(size: 15)).padding(.horizontal, 16).frame(height: 40)
        .background(Capsule().fill(look.surface))
        .padding(.horizontal, 14).padding(.vertical, 8)
    }

    private var results: some View {
        ScrollViewReader { proxy in
            ScrollView {
                if searching {
                    LazyVStack(spacing: 2) {
                        ForEach(Array(launcher.results.enumerated()), id: \.element.id) { i, r in
                            HoverButton(look: look, radius: 12, selected: i == launcher.selected, help: r.name, action: { launcher.run(r) }) {
                                HStack(spacing: 12) {
                                    icon(r, 28)
                                    Text(r.name).font(.system(size: 14, weight: .medium)).lineLimit(1)
                                    Spacer()
                                    Text(r.detail).font(.system(size: 11)).foregroundStyle(look.dim)
                                }
                                .padding(.horizontal, 12).frame(height: 44)
                            }
                            .id(r.id)
                        }
                    }
                    .padding(8)
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        if launcher.openCount > 0 { heading("Open now"); grid(0..<launcher.openCount) }
                        heading("All apps")
                        grid(launcher.openCount..<launcher.results.count)
                    }
                    .padding(12)
                }
            }
            .onChange(of: launcher.selected) { _, i in if launcher.results.indices.contains(i) { proxy.scrollTo(launcher.results[i].id) } }
        }
    }

    private func heading(_ name: String) -> some View {
        Text(L(name)).font(.system(size: 12, weight: .bold)).foregroundStyle(look.dim).padding(.leading, 8).padding(.top, 4)
    }

    private func grid(_ range: Range<Int>) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: LauncherView.columns), spacing: 4) {
            ForEach(Array(launcher.results.enumerated())[range.clamped(to: 0..<launcher.results.count)], id: \.element.id) { i, r in
                AppTile(look: look, name: r.name, isOpen: i < launcher.openCount, selected: i == launcher.selected, index: i, animates: model.animates, action: { launcher.run(r) }) { icon(r, 50) }
                    .popMenu {
                        guard case .file(let path) = r.icon else { return [] }
                        return dock.menu(dock.app(at: path), open: { launcher.run(r) })
                    }
                    .draggable(URL(fileURLWithPath: r.id))
                    .id(r.id)
            }
        }
    }

    @ViewBuilder
    private func icon(_ r: LauncherResult, _ size: CGFloat) -> some View {
        switch r.icon {
        case .file(let path): Image(nsImage: model.icon(path: path)).resizable().frame(width: size, height: size)
        case .symbol(let name): Image(systemName: name).font(.system(size: size * 0.6)).foregroundStyle(look.accent).frame(width: size, height: size)
        }
    }
}

/// An app in the launcher. Not a button: those don't let go of their icon when you drag it to the desktop.
struct AppTile<Icon: View>: View {
    let look: Look
    let name: String
    let isOpen: Bool, selected: Bool
    let index: Int
    let animates: Bool
    let action: () -> Void
    @ViewBuilder let icon: () -> Icon
    @StateObject private var hover = Local(false)
    @StateObject private var shown = Local(false)

    var body: some View {
        VStack(spacing: 6) {
            icon().scaleEffect(hover.value ? 1.13 : 1).shadow(color: Color.black.opacity(hover.value ? 0.35 : 0.15), radius: hover.value ? 9 : 4, x: 0, y: hover.value ? 6 : 2)
            HStack(spacing: 4) {
                if isOpen { Circle().fill(look.accent).frame(width: 5, height: 5) }
                Text(name).font(.system(size: 11, weight: .medium)).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity).padding(.vertical, 10).padding(.horizontal, 4)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(selected ? look.accent.opacity(0.22) : look.text.opacity(hover.value ? 0.1 : 0)))
        .contentShape(Rectangle())
        .onTapGesture(perform: action)
        .onHover { h in withAnimation(animates ? .spring(response: 0.28, dampingFraction: 0.65) : nil) { hover.value = h } }
        // They come in one after another, like a wave.
        .opacity(shown.value ? 1 : 0).offset(y: shown.value ? 0 : 18)
        .onAppear { withAnimation(animates ? FrameMotion.open.delay(Double(min(index, 30)) * 0.012) : nil) { shown.value = true } }
        .help(name).accessibilityLabel(name).accessibilityAddTraits(.isButton).accessibilityAction { action() }
    }
}

/// Owns the dock's panels: the drawer, and the bar for when it's always shown.
@MainActor
final class DockHost {
    let dock = DockModel()
    private let model: ShellModel
    private let launcher: LauncherModel
    private let drawer = OverlayPanel(level: .popUpMenu), bar = OverlayPanel(level: .floating)
    private let state = DrawerState()
    private var watch: Timer?
    private var menusOpen = 0
    private var barPlace: (screen: CGRect, visible: Bool)?
    private var appsChanged: AnyCancellable?, openChanged: AnyCancellable?
    private(set) var isOpen = false
    var onFocusField: (OverlayPanel) -> Void = { _ in }
    /// The infinite desktop has a setting of its own for the bar.
    private var floats: Bool { model.fillsScreen }
    private var always: Bool { floats ? model.config.text("infinite:bar") == "always" : model.config.bool("dock:enabled") && model.config.text("dock:show") == "always" }
    private static let size = CGSize(width: 1500, height: 640)

    init(model: ShellModel, launcher: LauncherModel) {
        self.model = model
        self.launcher = launcher
        drawer.acceptsKeys = true
        let view = DockDrawerView(state: state, dock: dock, launcher: launcher, model: model,
                                  showsRow: { [weak self] in self.map { ($0.floats || $0.model.config.bool("dock:enabled")) && !$0.always } ?? false },
                                  toggleApps: { [weak self] in self?.toggleApps() })
        let h = PanelHostingView(rootView: view)
        h.sizingOptions = []
        drawer.contentView = h
        let b = PanelHostingView(rootView: DockBarView(dock: dock, model: model) { [weak self] in self?.toggleApps() })
        b.sizingOptions = []
        bar.contentView = b
        // A floating bar grows with its apps.
        appsChanged = dock.$apps.map(\.count).removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] _ in
            MainActor.assumeIsolated { if let self, self.floats, let p = self.barPlace { self.placeBar(p.screen, visible: p.visible) } }
        }
        // An app that quits leaves "Open now" at once.
        openChanged = dock.$apps.map { $0.filter { $0.pid != nil }.map(\.path) }.removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] _ in
            MainActor.assumeIsolated { if self?.isOpen == true { self?.launcher.openAppsChanged() } }
        }
        NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: drawer, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if self?.menusOpen == 0, !PopMenu.shared.isOpen { self?.close() } }
        }
        onNotification(.default, NSMenu.didBeginTrackingNotification) { [weak self] in self?.menusOpen += 1 }
        onNotification(.default, NSMenu.didEndTrackingNotification) { [weak self] in self.map { $0.menusOpen = max($0.menusOpen - 1, 0) } }
    }

    func owns(_ w: NSWindow?) -> Bool { w === drawer }
    var isExpanded: Bool { dock.expanded }

    /// What the always-shown bar takes from the bottom of the screen.
    var reserved: CGFloat { always && !floats ? barHeight : 0 }
    private var barHeight: CGFloat { DockRow.height(model.config) + (dockLook.attached ? 4 : 18) + under }
    private var dockLook: DockLook { DockLook(model.config, usually: model.look.framed && !floats) }
    /// One piece with the frame around the screen. Then the frame is the dock's background.
    var merges: Bool { model.look.framed && !floats && dockLook.attached && dockLook.isPlain }
    /// Otherwise it stands on the frame's inner edge.
    private var under: CGFloat { model.look.framed && !floats && !merges ? model.config.number("frame:thickness") : 0 }

    func placeBar(_ screen: CGRect, visible: Bool) {
        barPlace = (screen, visible)
        guard always, visible else { bar.orderOut(nil); return }
        // A floating bar is only as wide as its apps, so windows next to it stay reachable.
        let w = floats ? min(DockRow.width(dock.apps.count, model.config) + 80 + Drawer.fillet * 2, screen.width) : screen.width
        // Icons that grow under the pointer need some room above it.
        bar.setFrame(CGRect(x: screen.midX - w / 2, y: screen.minY + under, width: w, height: barHeight - under + (merges ? 0 : 30)), display: true)
        if !bar.isVisible { bar.orderFrontRegardless() }
    }

    private var hole = CGRect.zero

    func open(in hole: CGRect, expanded: Bool) {
        self.hole = hole
        if isOpen { if expanded { expand() }; return }
        isOpen = true
        if expanded { launcher.prepare() }
        dock.expanded = expanded
        let w = min(Self.size.width, hole.width), h = min(Self.size.height, hole.height)
        drawer.setFrame(CGRect(x: hole.midX - w / 2, y: hole.minY, width: w, height: h), display: true)
        drawer.alphaValue = 1
        drawer.ignoresMouseEvents = false
        if expanded { drawer.makeKeyAndOrderFront(nil); onFocusField(drawer) } else { drawer.orderFrontRegardless() }
        // One refresh in the closed position first, so there's something to animate from.
        after(0.016) { [weak self] in
            guard let self, self.isOpen else { return }
            self.state.set(true, animated: self.model.animates)
        }
        follow()
    }

    private func expand() {
        guard !dock.expanded else { return }
        launcher.prepare()
        dock.expanded = true
        drawer.makeKeyAndOrderFront(nil)
        onFocusField(drawer)
    }

    var openAlways: () -> Void = {}
    func toggleApps() {
        if !isOpen { openAlways() } else if dock.expanded { if always { close() } else { dock.expanded = false; follow() } } else { expand() }
    }

    /// Opened by the pointer or ⌥A, it closes when the pointer has been in it and left. As a launcher it stays.
    private func follow() {
        watch?.invalidate()
        var entered = false, outside = 0, carrying = false
        watch = every(0.1) { [weak self] in
            guard let self, self.isOpen else { return }
            // An app on its way to the desktop: get out of the way, and go once it has landed.
            // A right-click menu reaches far above the row. The dock waits for it, and for you to come back from it.
            if PopMenu.shared.isOpen { outside = -6; return }
            let pressed = NSEvent.pressedMouseButtons & 1 == 1
            let list = CGRect(x: self.hole.midX - DockDrawerView.width / 2 - 30, y: self.hole.minY - 200, width: DockDrawerView.width + 60, height: 780)
            if self.dock.expanded, pressed, !carrying, !list.contains(NSEvent.mouseLocation) { carrying = true; self.drawer.ignoresMouseEvents = true; self.drawer.alphaValue = 0.12 }
            if carrying {
                if !pressed { carrying = false; self.close(); after(0.3) { self.drawer.alphaValue = 1; self.drawer.ignoresMouseEvents = false } }
                return
            }
            guard !self.dock.expanded, self.menusOpen == 0 else { outside = 0; return }
            let w = DockRow.width(self.dock.apps.count, self.model.config) + 90, h = DockRow.height(self.model.config) + 40
            let near = CGRect(x: self.hole.midX - w / 2, y: self.hole.minY - 200, width: w, height: h + 200)
            if near.contains(NSEvent.mouseLocation) { entered = true; outside = 0 } else if entered { outside += 1; if outside > 2 { self.close() } }
        }
    }

    func close() {
        guard isOpen else { return }
        isOpen = false
        watch?.invalidate()
        watch = nil
        state.set(false, animated: model.animates)
        after(FrameMotion.closeTime) { [weak self] in
            guard let self, !self.isOpen else { return }
            self.drawer.orderOut(nil)
            self.dock.expanded = false
        }
    }

    func stop() { close(); bar.orderOut(nil) }
}

/// The row when it's always there. With the Frame style the frame itself is its background.
private struct DockBarView: View {
    @ObservedObject var dock: DockModel
    @ObservedObject var model: ShellModel
    let showApps: () -> Void

    var body: some View {
        let framed = model.look.framed && !model.fillsScreen, l = DockLook(model.config, usually: framed), merged = framed && l.attached && l.isPlain
        DockRow(dock: dock, model: model, showApps: showApps)
            .padding(.horizontal, l.attached ? 6 + Drawer.fillet : 6)
            .background { if !merged, !(l.isPlain && !l.attached) { DockBack(model: model, dockLook: l) } }
            .panel(model.look, radius: 20, shown: l.isPlain && !l.attached)
            .padding(.bottom, merged ? 2 : l.attached ? 0 : DockLook.gap)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .foregroundStyle(model.look.text)
            .animation(model.animates ? FrameMotion.open : nil, value: l)
    }
}

/// The dock and the launcher on their way out of the edge, or up from below when they float.
private struct DockPour: ViewModifier {
    @ObservedObject var model: ShellModel
    @ObservedObject var state: DrawerState
    let dockLook: DockLook
    let tall: CGFloat
    let expanded: Bool
    let loose: DrawerShape, shape: DrawerShape

    @ViewBuilder func body(content: Content) -> some View {
        if dockLook.attached {
            if dockLook.isPlain {
                content.offset(y: (1 - state.depth) * tall).padding(.horizontal, Drawer.fillet).clipShape(loose).drawerSurface(model.look, shape)
            } else {
                content.offset(y: (1 - state.depth) * tall).padding(.horizontal, Drawer.fillet).clipShape(loose)
                    .background(DockBack(model: model, dockLook: dockLook, expanded: expanded, depth: state.depth, spread: state.spread))
            }
        } else {
            content.padding(.horizontal, 6)
                .background(DockBack(model: model, dockLook: dockLook, expanded: expanded, depth: state.shown ? 1 : 0, spread: state.spread))
                .padding(.bottom, DockLook.gap)
                .offset(y: (1 - state.depth) * (tall + DockLook.gap + 12))
        }
    }
}
