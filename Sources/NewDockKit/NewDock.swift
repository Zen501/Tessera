import AppKit
import Combine
import SwiftUI

/// Runs a shell command (used for `defaults`, `killall`, `pmset`, `osascript`).
func runShell(_ command: String, wait: Bool = false) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/bin/zsh")
    p.arguments = ["-c", command]
    try? p.run()
    if wait { p.waitUntilExit() }
}

/// Space the host keeps for itself. The taskbar stays below it.
@MainActor
enum HostSpace {
    static var top: (() -> CGFloat)?
    /// Colors for the Frame style.
    static var color: (() -> NSColor)?
    static var accent: (() -> NSColor)?
    static var isLight: (() -> Bool)?
    /// The bar never slides away for a full-screen app.
    static var alwaysVisible = false
    /// Something fills the whole display: the bar leaves, and doesn't come back at the screen edge.
    static var covered = false
    /// Open apps on the left, the others on the right.
    static var openFirst = false
    /// Brings a window of a running app to where you are. Returns false if it has none.
    static var focus: ((pid_t) -> Bool)?
    static var closeWindows: ((pid_t) -> Void)?
}

/// What's playing, for the rest of Tessera.
@MainActor
public final class MediaCenter: ObservableObject {
    @Published public fileprivate(set) var title = ""
    @Published public fileprivate(set) var artist = ""
    @Published public fileprivate(set) var source = ""
    @Published public fileprivate(set) var isPlaying = false
    @Published public fileprivate(set) var artwork: NSImage?
    @Published public fileprivate(set) var icon: NSImage?
    @Published public fileprivate(set) var count = 0
    @Published public fileprivate(set) var selected = 0
    public fileprivate(set) var previous: () -> Void = {}, playPause: () -> Void = {}, next: () -> Void = {}
    public fileprivate(set) var select: (Int) -> Void = { _ in }
    /// How far into the song it is and how long it lasts, in seconds. nil when the player doesn't say.
    public fileprivate(set) var position: (@escaping @MainActor ((at: Double, of: Double)?) -> Void) -> Void = { $0(nil) }
    fileprivate var sub: AnyCancellable?

    /// Music that the host plays itself. It comes before everything else while it plays.
    public struct Own {
        public var title: String, artist: String, source: String, isPlaying: Bool, artwork: NSImage?
        public init(title: String, artist: String, source: String, isPlaying: Bool, artwork: NSImage?) { self.title = title; self.artist = artist; self.source = source; self.isPlaying = isPlaying; self.artwork = artwork }
    }
    public struct Remote {
        public var previous: () -> Void, playPause: () -> Void, next: () -> Void, position: () -> (at: Double, of: Double)?
        public init(previous: @escaping () -> Void, playPause: @escaping () -> Void, next: @escaping () -> Void, position: @escaping () -> (at: Double, of: Double)?) { self.previous = previous; self.playPause = playPause; self.next = next; self.position = position }
    }
    fileprivate var own: Own?, remote: Remote?, update: () -> Void = {}
    /// The host's music is what's shown now.
    @Published public fileprivate(set) var isOwn = false
    public func use(_ own: Own?, _ remote: Remote?) { self.own = own; self.remote = remote; update() }
}

/// NewDock as a part of Tessera: the taskbar, Start menu, Quick Settings and ^ monitor.
/// This replaces the standalone app's delegate. Everything else in this module is NewDock's own code.
@MainActor
public final class NewDock {
    public enum Edge: Sendable { case bottom, top, left, right }

    /// A search result the host adds to the Start menu.
    public struct Extra: Identifiable {
        public let id: String, title: String, detail: String, symbol: String
        /// Shown large, and what Return picks.
        public let first: Bool
        public let run: @MainActor () -> Void
        public init(id: String, title: String, detail: String, symbol: String, first: Bool = false, run: @escaping @MainActor () -> Void) {
            self.id = id; self.title = title; self.detail = detail; self.symbol = symbol; self.first = first; self.run = run
        }
    }

    private let model: DockModel
    private let settings: TaskbarSettings
    private let status = SystemStatus()
    private let telemetry = Telemetry()
    private let input = InputSourceMonitor()
    private let quickState = QuickSettingsState()

    private var taskbar: TaskbarPanel?
    private var startMenu: StartMenuPanel?
    private var quickSettings: QuickSettingsPanel?
    private var monitorPanel: SystemMonitorPanel?
    private var timers: [Timer] = []
    private var settingsSub: AnyCancellable?
    private var peeking = false

    /// The bar moved, changed size, or the Start key changed.
    public var onChange: (() -> Void)?
    public var onOpenSettings: (() -> Void)?

    public init() {
        Self.importStandaloneSettings()
        model = DockModel()
        settings = TaskbarSettings()
    }

    /// Where the bar may start from the top of the main display, in AppKit coordinates.
    public func setTop(_ top: @escaping () -> CGFloat) { HostSpace.top = top }

    public func setColors(base: @escaping () -> NSColor, accent: @escaping () -> NSColor, isLight: @escaping () -> Bool) {
        HostSpace.color = base
        HostSpace.accent = accent
        HostSpace.isLight = isLight
    }

    public func setResults(_ results: @escaping (String) -> [Extra]) { model.extraResults = results }

    public var alwaysVisible: Bool {
        get { HostSpace.alwaysVisible }
        set { HostSpace.alwaysVisible = newValue; checkFullscreen() }
    }

    public var isCovered: Bool {
        get { HostSpace.covered }
        set {
            guard newValue != HostSpace.covered else { return }
            HostSpace.covered = newValue
            if newValue { hideFlyouts() }
            checkFullscreen()
        }
    }

    /// Switches to one of NewDock's styles by name, such as "win11", at the bottom of the screen.
    public func useStyle(_ name: String) {
        guard let look = TaskbarSettings.Look(rawValue: name) else { return }
        settings.apply(look)
    }

    /// Puts an app or file on the host's desktop.
    public var onAddToDesktop: ((URL) -> Void)? { didSet { model.addToDesktop = onAddToDesktop } }

    /// The bar is drawn as a piece of the screen frame.
    public var isFramed: Bool { settings.isFramed }

    /// Switches to the Frame style and leaves everything else as it was: edge, icon size, pins, tray.
    public func useFrameStyle() {
        settings.look = .frame
        settings.floating = false
    }

    /// Draws everything again after the host's colors changed.
    public func refreshColors() { settings.objectWillChange.send() }

    /// The Start button's picture: the style's own, or the logo you chose.
    public func startIcon() -> AnyView { AnyView(StartGlyph(settings: settings, vertical: true)) }
    public var customIcon: NSImage? { settings.customStartImage }

    /// Now Playing for the dashboard. Only looks for music between `startMedia` and `stopMedia`.
    public private(set) lazy var media: MediaCenter = {
        let m = MediaCenter(), state = quickState
        m.previous = { [weak m] in if let m, m.isOwn { m.remote?.previous() } else { state.media(.previous) } }
        m.playPause = { [weak m] in if let m, m.isOwn { m.remote?.playPause() } else { state.media(.playPause) } }
        m.next = { [weak m] in if let m, m.isOwn { m.remote?.next() } else { state.media(.next) } }
        // The quick settings switch by a number of steps.
        m.select = { state.select($0 - state.selected) }
        m.position = { [weak m] done in if let m, m.isOwn { done(m.remote?.position()) } else { NowPlaying.position(of: state.nowPlaying, done) } }
        m.update = { [weak m] in
            guard let m else { return }
            let now = state.nowPlaying
            // Paused, it makes room for whatever else is playing.
            let mine = m.own.map { $0.isPlaying || now?.isPlaying != true } == true ? m.own : nil
            if m.isOwn != (mine != nil) { m.isOwn = mine != nil }
            if let o = mine {
                if m.title != o.title { m.title = o.title }
                if m.artist != o.artist { m.artist = o.artist }
                if m.source != o.source { m.source = o.source }
                if m.isPlaying != o.isPlaying { m.isPlaying = o.isPlaying }
                if m.artwork !== o.artwork { m.artwork = o.artwork }
                if m.icon != nil { m.icon = nil }
                if m.count != 1 { m.count = 1 }
                if m.selected != 0 { m.selected = 0 }
                return
            }
            if m.title != now?.title ?? "" { m.title = now?.title ?? "" }
            if m.artist != now?.artist ?? "" { m.artist = now?.artist ?? "" }
            if m.source != now?.source ?? "" { m.source = now?.source ?? "" }
            if m.isPlaying != (now?.isPlaying ?? false) { m.isPlaying = now?.isPlaying ?? false }
            if m.artwork !== now?.artwork { m.artwork = now?.artwork }
            if m.icon !== now?.appIcon { m.icon = now?.appIcon }
            if m.count != state.sessions.count { m.count = state.sessions.count }
            if m.selected != state.selected { m.selected = state.selected }
        }
        // The news comes just before the change, so the values are read one turn later.
        m.sub = state.objectWillChange.receive(on: DispatchQueue.main).sink { [weak m] _ in MainActor.assumeIsolated { m?.update() } }
        return m
    }()

    /// How the taskbar behaves together with Tessera's windows.
    public func connect(focus: @escaping (pid_t) -> Bool, closeWindows: @escaping (pid_t) -> Void) { HostSpace.focus = focus; HostSpace.closeWindows = closeWindows }
    public var openFirst: Bool {
        get { HostSpace.openFirst }
        set { if newValue != HostSpace.openFirst { HostSpace.openFirst = newValue; model.refresh() } }
    }

    public func mediaView() -> AnyView { AnyView(MediaView(state: quickState, settings: settings)) }
    /// Everybody who watches the music says so, and it's only left alone when the last one is done.
    public func startMedia(for who: String) { mediaUsers.insert(who); quickState.readBrowsers = settings.readBrowserMedia; if quickSettings?.isOpen != true { quickState.start() } }
    public func stopMedia(for who: String) { mediaUsers.remove(who); if mediaUsers.isEmpty, quickSettings?.isOpen != true { quickState.stop() } }
    private var mediaUsers: Set<String> = [] { didSet { quickState.isWatched = !mediaUsers.isEmpty } }

    /// First run only: bring over pins, scripts, style and everything else from the NewDock app.
    private static func importStandaloneSettings() {
        let d = UserDefaults.standard
        guard !d.bool(forKey: "importedNewDock") else { return }
        d.set(true, forKey: "importedNewDock")
        guard let old = d.persistentDomain(forName: "io.github.newdock") else { return }
        let skip: Set<String> = ["SystemDockHiddenByNewDock", "OriginalDockAutohide"]
        for (key, value) in old where !skip.contains(key) && !key.hasPrefix("NS") && !key.hasPrefix("Apple") {
            d.set(value, forKey: key)
        }
    }

    // MARK: Host API

    public var isRunning: Bool { taskbar != nil }

    public var edge: Edge {
        switch settings.edge {
        case .bottom: return .bottom
        case .top: return .top
        case .left: return .left
        case .right: return .right
        }
    }

    /// How much of the screen edge the bar takes, including its gap when it floats.
    public var reserved: CGFloat { settings.thickness + (settings.floating ? 16 : 0) }

    /// Key codes of the ⌘ keys that open Start when tapped alone.
    public var startKeyCodes: Set<UInt16> { Set([55, 54].filter { settings.startKey.accepts(keyCode: $0) }) }

    public func toggleStart() { model.onToggleStart?() }
    public func settingsView() -> AnyView { AnyView(SettingsView(settings: settings)) }
    public func relayout() { taskbar?.fit() }

    /// Double-clicking the empty desktop switches style, if the user turned that on.
    public func desktopDoubleClicked() { if settings.desktopDoubleClickStyle { settings.applyNextLook() } }

    public func start() {
        guard taskbar == nil else { return }
        model.runningOrder = settings.runningOrder

        let bar = TaskbarPanel(model: model, settings: settings, status: status, telemetry: telemetry, input: input)
        bar.alphaValue = 0
        bar.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.35
            bar.animator().alphaValue = 1
        }
        taskbar = bar
        startMenu = StartMenuPanel(model: model, settings: settings)
        quickState.readBrowsers = settings.readBrowserMedia
        quickSettings = QuickSettingsPanel(model: model, settings: settings, status: status, state: quickState)
        monitorPanel = SystemMonitorPanel(model: model, settings: settings, status: status, telemetry: telemetry)

        model.onToggleStart = { [weak self] in
            guard let self, let bar = self.taskbar else { return }
            self.quickSettings?.hide()
            self.monitorPanel?.hide()
            self.startMenu?.toggle(anchor: bar.targetFrame)
        }
        model.onToggleQuickSettings = { [weak self] in
            guard let self, let bar = self.taskbar else { return }
            self.startMenu?.hide()
            self.monitorPanel?.hide()
            self.quickSettings?.toggle(anchor: bar.targetFrame)
        }
        model.onToggleMonitor = { [weak self] in
            guard let self, let bar = self.taskbar else { return }
            self.startMenu?.hide()
            self.quickSettings?.hide()
            self.monitorPanel?.toggle(anchor: bar.targetFrame)
        }
        model.onOpenSettings = { [weak self] in
            self?.hideFlyouts()
            self?.onOpenSettings?()
        }

        settingsSub = settings.objectWillChange.sink { [weak self] _ in
            // The change lands right after this notification.
            Task { @MainActor in
                guard let self, self.isRunning else { return }
                self.startMenu?.hide()
                self.onChange?()
                self.taskbar?.fit()
                self.checkFullscreen()
                self.model.runningOrder = self.settings.runningOrder
                self.status.bluetoothEnabled = self.settings.showBluetooth
                self.quickState.readBrowsers = self.settings.readBrowserMedia
            }
        }

        timers = [
            Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.taskbar?.ensureVisible() }
            },
            // Hide when an app fills the screen; show again at the screen edge
            Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.checkFullscreen() }
            },
        ]
        taskbar?.fit()
    }

    public func hideFlyouts() {
        startMenu?.hide()
        quickSettings?.hide()
        monitorPanel?.hide()
    }

    public func stop() {
        timers.forEach { $0.invalidate() }
        timers = []
        settingsSub = nil
        hideFlyouts()
        taskbar?.orderOut(nil)
        taskbar = nil
        startMenu = nil
        quickSettings = nil
        monitorPanel = nil
    }

    // MARK: Auto-hide for full-screen apps

    private func checkFullscreen() {
        guard let bar = taskbar else { return }
        if HostSpace.covered { peeking = false; bar.setAutoHidden(true); return }
        guard !HostSpace.alwaysVisible, settings.hideInFullscreen, frontWindowFillsScreen() else {
            peeking = false
            bar.setAutoHidden(false)
            return
        }
        let mouse = NSEvent.mouseLocation
        if mouseAtScreenEdge(mouse) {
            peeking = true            // reveal while the mouse is at the edge…
        } else if peeking,
                  !bar.targetFrame.insetBy(dx: -24, dy: -24).contains(mouse),
                  !(startMenu?.isOpen ?? false), !(quickSettings?.isOpen ?? false),
                  !(monitorPanel?.isOpen ?? false), !PopMenu.shared.isOpen {
            peeking = false           // …and hide again when it leaves
        }
        bar.setAutoHidden(!peeking)
    }

    /// True when the frontmost app's window covers the whole screen (or the usable area, if
    /// "also hide when maximized" is on).
    private func frontWindowFillsScreen() -> Bool {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              let screen = NSScreen.screens.first,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                    kCGNullWindowID) as? [[String: Any]] else { return false }
        let full = screen.frame
        let menuBar = full.maxY - screen.visibleFrame.maxY
        let pid = Int(app.processIdentifier)

        for w in list {
            guard (w[kCGWindowOwnerPID as String] as? Int) == pid,
                  (w[kCGWindowLayer as String] as? Int) == 0,
                  let b = w[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: b as CFDictionary),
                  rect.width > 200, rect.height > 200 else { continue }
            let coversScreen = rect.width >= full.width - 1 && rect.height >= full.height - 1
            let maximized = rect.width >= full.width - 2 && rect.height >= full.height - menuBar - 30
            return coversScreen || (settings.hideWhenMaximized && maximized)
        }
        return false
    }

    private func mouseAtScreenEdge(_ p: NSPoint) -> Bool {
        guard let f = NSScreen.screens.first?.frame else { return false }
        switch settings.edge {
        case .bottom: return p.y <= f.minY + 2
        case .top:    return p.y >= f.maxY - 2
        case .left:   return p.x <= f.minX + 2
        case .right:  return p.x >= f.maxX - 2
        }
    }
}

private struct MediaView: View {
    @ObservedObject var state: QuickSettingsState
    @ObservedObject var settings: TaskbarSettings

    var body: some View {
        NowPlayingCard(info: state.nowPlaying, accent: settings.vividAccent, count: state.sessions.count, selected: state.selected,
                       onPrevious: { state.media(.previous) }, onPlayPause: { state.media(.playPause) },
                       onNext: { state.media(.next) }, onSwitch: { state.select($0) })
    }
}
