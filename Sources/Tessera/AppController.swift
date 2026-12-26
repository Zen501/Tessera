import AppKit
import ApplicationServices
import CoreGraphics
import Darwin
import NewDockKit
import SwiftUI
import TerminalCore
import TesseraCore
import UniformTypeIdentifiers

@MainActor
final class AppController: NSObject, NSApplicationDelegate {
    private let store = ConfigStore()
    private let model = ShellModel()
    private lazy var devTools: DevTools = {
        let d = DevTools(model)
        d.usable = { [weak self] in self.map { $0.layout(of: $0.activeScreen).usable } ?? .zero }
        d.media = { [weak self] in self?.newDock.media }
        d.watchMedia = { [weak self] on in if on { self?.newDock.startMedia(for: "lyrics") } else { self?.newDock.stopMedia(for: "lyrics") } }
        return d
    }()
    private var usedTools = false
    private let launcher = LauncherModel()
    private let windows = WindowManager()
    private var input: InputTap!
    private lazy var newDock = NewDock()
    private let backdrop = Backdrop()
    private lazy var widgets = WidgetBoard(model: model)

    private var bars: [UInt32: OverlayPanel] = [:]
    /// Which kind of bar each display has, so a bar is only rebuilt when that changes and its animations can finish.
    private var barKinds: [UInt32: String] = [:]
    private let frame = ScreenFrame()
    private var strips: [UInt32: HoverStrip] = [:]
    private lazy var smallLauncher: SmallLauncher = {
        let l = SmallLauncher(model, launcher)
        l.onChange = { [weak self] in self?.clearBar.launcherIsOpen = $0 }
        l.onFocusField = { [weak self] in self?.focusSearchField(in: $0) }
        return l
    }()
    private lazy var clearBar = ClearBarState(newDock.media)
    private lazy var sideMenu: SideMenu = {
        let m = SideMenu(model, newDock.media)
        m.watch = { [weak self] on in if on { self?.newDock.startMedia(for: "side") } else { self?.newDock.stopMedia(for: "side") } }
        return m
    }()
    private lazy var dockHost = DockHost(model: model, launcher: launcher)
    private var dockStrips: [UInt32: HoverStrip] = [:]
    /// Displays given over entirely to a game, a video or a full-screen window.
    private var covered: Set<UInt32> = []
    nonisolated static let terminalID = "dev.tessera.terminal", browserID = "dev.tessera.browser"
    /// Tessera's own apps, which can stay real windows on the infinite desktop.
    nonisolated static let ownIDs: Set<String> = [terminalID, browserID]
    private let library = WallpaperLibrary()
    private lazy var strip = WallpaperStripModel(library: library)
    private var wallpapers: Drawer!
    private lazy var lockScreen = LockScreen(model: model)
    private let idle = IdleWatcher()
    private let wifi = WiFiModel(), bluetooth = BluetoothModel(), audio = AudioModel()
    private var dashboard: Drawer!
    private var session: Drawer!
    private var levels: Drawer?
    private var levelsFor = "", backKeys: String?
    private var levelsStrips: [UInt32: HoverStrip] = [:]
    private var levelsUses = 0, levelsWatch: Timer?
    private var peek: Drawer?
    private let peekModel = PeekModel()
    private var peekWanted: WindowID?, peekWatch: Timer?
    private let shield = Shield()
    private let deskFetch = OverlayPanel(level: NSWindow.Level(rawValue: Backdrop.level + 1)), backPill = OverlayPanel(level: .statusBar)
    private var quick: Drawer!
    private var quickEdge: DrawerEdge?
    private var dashboardWatch: Timer?
    private let launcherPanel = OverlayPanel(level: .popUpMenu)
    private let overviewPanel = OverlayPanel(level: .popUpMenu)
    private let toastPanel = OverlayPanel(level: .statusBar)
    private let tray = ToastTray()
    private var settingsWindow: NSWindow?
    private lazy var setup = SetupWindow(model: model, dock: dockHost.dock, startIcon: { [weak self] in self?.startIcon() ?? AnyView(EmptyView()) })
    private let permissions = Permissions()
    private let cameraMotion = CameraMotion()
    private let effects = Effects()
    private let updater = Updater()
    private var leaving = false
    private var camera = CGPoint.zero
    private let mapPanel = OverlayPanel(level: .statusBar)
    private var mapUses = 0
    private var hearsKeys = false

    private var running = false
    private var barHidden = false
    private var refreshQueued = false
    private var signals: [DispatchSourceSignal] = []

    // MARK: Start and stop

    func applicationDidFinishLaunching(_ notification: Notification) {
        if RemoteControl.request(["version"]) != nil {
            // Already running: opening the app again shows Settings there instead of starting a second copy.
            _ = RemoteControl.request(["dispatch", "settings"])
            exit(0)
        }
        connectModel()
        MainMenu.install(settings: { [weak self] in self?.openSettings() }, leave: { [weak self] in self?.perform(.toggleDesktop) })
        store.onChange = { [weak self] in self?.apply($0) }
        store.load()
        RemoteControl.startServer { [weak self] in self?.answer($0) ?? "" }

        for number in [SIGTERM, SIGINT, SIGHUP] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { MainActor.assumeIsolated { NSApp.terminate(nil) } }
            source.resume()
            signals.append(source)
        }

        if !Private.canIdentifyWindows {
            let alert = NSAlert()
            alert.messageText = "This macOS version isn't supported yet"
            alert.informativeText = "Tessera can't identify windows here, so it won't tile them. Please report your macOS version on the project page."
            alert.runModal()
            NSApp.terminate(nil)
            return
        }
        adoptWallpaper()
        setup.setup.startShell = { [weak self] in self?.beginIfAllowed(); self?.model.checkParts() }
        setup.onFinish = { [weak self] in
            UserDefaults.standard.set(true, forKey: Self.setupKey)
            self?.beginIfAllowed()
        }
        let isNew = !UserDefaults.standard.bool(forKey: Self.setupKey)
        if !isNew { beginIfAllowed() }
        // A new build needs Accessibility again, so it goes straight to that page.
        guard isNew || !running else { return }
        if isNew { setup.open(at: .hello) } else { askAgain.open() }
    }

    private lazy var askAgain: AskAgain = {
        let a = AskAgain(model: model)
        a.onAllowed = { [weak self] in
            guard let self else { return }
            // Back again after it was taken away.
            if self.running, !self.leaving { self.hearsKeys = self.input.start(); self.queueRefresh() } else { self.beginIfAllowed() }
        }
        return a
    }()
    /// Runs while the main thread hangs, so it must not need it for anything.
    private nonisolated static func giveUp() {
        // Opens itself again, but not over and over.
        let last = UserDefaults.standard.double(forKey: "lastGiveUp"), now = Date().timeIntervalSince1970
        UserDefaults.standard.set(now, forKey: "lastGiveUp")
        if now - last > 600 {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/sh")
            p.arguments = ["-c", "while /bin/kill -0 \"$1\" 2>/dev/null; do /bin/sleep 0.3; done; exec /usr/bin/open \"$2\"", "sh", "\(getpid())", Bundle.main.bundleURL.path]
            try? p.run()
        }
        // The Dock and the menu bar first, but not forever.
        DockControl.queue.async { DockControl.restore(); MenuBarControl.restore(); _exit(1) }
        Thread.sleep(forTimeInterval: 6)
        _exit(1)
    }

    /// Writes down what Tessera is stuck in, so that it can be fixed. The file stays on this Mac.
    private nonisolated static func noteFreeze() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/sample")
        p.arguments = ["\(getpid())", "1", "-mayDie", "-file", NSHomeDirectory() + "/.config/tessera/last-freeze.txt"]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try? p.run()
    }

    /// Accessibility was switched off while Tessera runs. The mouse and the keyboard are free already.
    private func lostPermission() {
        guard !leaving else { return }
        hearsKeys = false
        closeOverlays()
        newDock.hideFlyouts()
        askAgain.open(wasLost: true)
    }
    /// Opened again while it still waits for the permission.
    private func showWaiting() { if !setup.isOpen { askAgain.open() } }

    private static let setupKey = "setupDone"
    private func beginIfAllowed() { if !running, AXIsProcessTrusted() { begin() } }

    /// Everything fades while the windows go back to their places, and the Mac gets its Dock and menu bar.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard running, !leaving else { return .terminateNow }
        leaving = true
        // First of all, so nothing can hold up the keyboard and mouse on the way out.
        input.stop()
        model.notes.save()
        closeOverlays()
        newDock.hideFlyouts()
        idle.stop()
        backdrop.sound.stop()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = model.animates ? 0.3 : 0
            for w in NSApp.windows where w.isVisible { w.animator().alphaValue = 0 }
        }
        let group = DispatchGroup()
        group.enter()
        after(0.32) { [windows] in windows.stop(then: { group.leave() }) }
        group.enter()
        DockControl.queue.async { DockControl.restore(); MenuBarControl.restore(); group.leave() }
        // macOS may be waiting for an app that doesn't answer. Leaving matters more.
        let answered = Local(false)
        group.notify(queue: .main) { MainActor.assumeIsolated { Self.leave(answered) } }
        after(5) { Self.leave(answered) }
        return .terminateLater
    }
    private static func leave(_ answered: Local<Bool>) {
        guard !answered.value else { return }
        answered.value = true
        NSApp.reply(toApplicationShouldTerminate: true)
    }

    func applicationWillTerminate(_ notification: Notification) {
        if leaving {
            newDock.stop()
            RemoteControl.stopServer()
            return
        }
        guard running else { RemoteControl.stopServer(); return }
        closeOverlays()
        model.music.save()
        SoundFeed.shared.stop()
        idle.stop()
        backdrop.sound.stop()
        windows.stop()
        newDock.stop()
        dockHost.stop()
        frame.layout([], on: false, color: .black, radius: 0, animated: false)
        backdrop.apply(store.config, on: false)
        DockControl.queue.sync { DockControl.restore(); MenuBarControl.restore() }
        RemoteControl.stopServer()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if running { if desktopOn { openSettings() } else { perform(.toggleDesktop) } } else { showWaiting() }
        return false
    }

    private func begin() {
        input = InputTap(onAction: { [weak self] in self?.perform($0) }, onPointer: { [weak self] e in
            guard let self else { return }
            if self.shield.isOpen { self.shield.pointer(e) } else { self.windows.pointer(e) }
        })
        input.onLost = { [weak self] in self?.lostPermission() }
        input.onHung = { @Sendable in AppController.giveUp() }
        input.onSlow = { @Sendable in AppController.noteFreeze() }
        hearsKeys = input.start()
        // Sent for any change in the list, so Tessera is out of the way before anybody notices.
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.apple.accessibility.api"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.input.checkSoon() }
        }
        if !hearsKeys {
            model.notify("Shortcuts aren't working", "Quit Tessera and open it again.", symbol: "exclamationmark.triangle.fill")
        }
        running = true
        AppExit.onStuck = { [weak self] app in
            guard let self, !app.isTerminated else { return }
            // Its question may be in a window on another workspace.
            _ = self.focusApp(app.processIdentifier)
            app.activate()
            self.model.notify(L("%@ is still open", app.localizedName ?? "App"), "It may be asking whether to save something. If it's stuck, right-click it and choose Force quit.", symbol: "exclamationmark.circle")
        }
        updater.restart = { NSApp.terminate(nil) }
        updater.onFound = { [weak self] r in self?.model.notify(L("Tessera %@ is here", r.version.description), "Settings > Updates shows what's new and installs it.", symbol: "arrow.down.circle.fill") }
        after(30) { [weak self] in if self?.store.config.bool("updates:check") == true { self?.updater.checkQuietly() } }
        every(3600) { [weak self] in if self?.store.config.bool("updates:check") == true { self?.updater.checkQuietly() } }
        every(20) { [weak self] in if self?.leaving == false { DockControl.queue.async { DockControl.check() } } }
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.apple.dock.prefchanged"), object: nil, queue: .main) { _ in
            DockControl.queue.asyncAfter(deadline: .now() + 0.5) { DockControl.check() }
        }
        let closedOldDock = closeStandaloneDock()
        setUpOverlays()
        connectDesktop()
        windows.onChange = { [weak self] in self?.queueRefresh() }
        windows.onOpened = { [weak self] in self?.effects.opened($0) }
        windows.onClosed = { [weak self] in self?.effects.closed($0) }
        newDock.connect(focus: { [weak self] in self?.focusApp($0) ?? false }, closeWindows: { [weak self] in self?.windows.closeAll($0) })
        dockHost.dock.closeWindows = { [weak self] in self?.windows.closeAll($0) }
        dockHost.dock.settings = { [weak self] in self?.openSettings(tab: "panels") }
        launcher.isOpen = { [weak self] path in self?.dockHost.dock.known(path)?.pid != nil }
        launcher.focus = { [weak self] path in
            guard let self, let pid = self.dockHost.dock.known(path)?.pid else { return false }
            return self.focusApp(pid)
        }
        SoundFeed.shared.onProblem = { [weak self] in
            self?.model.notify("No sound in the bar", $0 + " You can allow it in System Settings, Privacy & Security, Screen & System Audio Recording.", symbol: "waveform")
        }
        backdrop.sound.onProblem = { [weak self] in
            self?.model.notify("No sound bars", $0 + " You can allow it in System Settings, Privacy & Security, Screen & System Audio Recording.", symbol: "waveform")
        }
        cameraMotion.onMove = { [weak self] in self?.moveDesktop(to: $0) }
        windows.onCamera = { [weak self] p, glides in
            guard let self else { return }
            self.cameraMotion.style = self.animation
            self.cameraMotion.go(to: p, animated: glides)
            // Zooming out shows more than a small map could.
            if !self.windows.showsBoard { self.showMap() }
        }
        connectShield()
        connectPeek()
        windows.configure(store.config, theme: model.look.theme)
        applyDesktop()
        layoutPanels()
        windows.start(monitors: currentMonitors())
        store.watch()
        startReadings()
        every(2) { [weak self] in if self?.model.settingsTab == "privacy" || self?.setup.isOpen == true { self?.checkParts() } }
        // The old dock puts Apple's Dock back as it quits, so ours has to hide it after that.
        after(closedOldDock ? 2 : 0) { [weak self] in self?.applySystem() }
        warnAboutOtherManagers()
        startLockAndIdle()

        onNotification(.default, NSApplication.didChangeScreenParametersNotification) { [weak self] in
            // Displays report several changes in a row while they settle.
            after(0.5) { self?.screensChanged() }
        }
        // The sound and brightness keys. 0 and 1 are louder and quieter, 7 is mute, 2 and 3 are brighter and darker.
        _ = NSEvent.addGlobalMonitorForEvents(matching: .systemDefined) { [weak self] e in
            let key = e.data1 >> 16 & 0xFFFF, down = e.data1 >> 8 & 0xFF == 0xA
            guard e.subtype.rawValue == 8, down, [0, 1, 2, 3, 7].contains(key) else { return }
            MainActor.assumeIsolated { after(0.06) { self?.flashLevels() } }
        }
        onNotification(.default, .NSProcessInfoPowerStateDidChange) { [weak self] in self?.backdrop.updatePower() }
        let distributed = DistributedNotificationCenter.default()
        onNotification(distributed, Notification.Name("com.apple.screenIsLocked")) { [weak self] in self?.lockChanged(true) }
        onNotification(distributed, Notification.Name("com.apple.screenIsUnlocked")) { [weak self] in self?.lockChanged(false) }

        store.config.startup.forEach(Shell.run)
        if !UserDefaults.standard.bool(forKey: "welcomed") {
            UserDefaults.standard.set(true, forKey: "welcomed")
            model.notify("Tessera is running", "⌥Space finds apps, ⌥Q opens the terminal, ⌥1 to ⌥0 switch workspaces, ⌥← and ⌥→ change the wallpaper. Right-click the desktop to change it.", symbol: "rectangle.split.2x2")
        }
    }

    // MARK: Lock and idle

    private func startLockAndIdle() {
        lockScreen.onChange = { [weak self] on in
            guard let self else { return }
            if on { self.closeOverlays(); self.newDock.hideFlyouts(); self.newDock.startMedia(for: "lock") } else { self.newDock.stopMedia(for: "lock") }
            self.updatePause()
        }
        lockScreen.media = { [weak self] in self?.newDock.mediaView() ?? AnyView(EmptyView()) }
        lockScreen.wallpaper = { [weak self] in self?.backdrop.wallpaper(for: $0) ?? Wallpaper(kind: .animated("aurora")) }
        idle.battery = { [weak self] in (self?.model.system.battery, self?.model.system.charging ?? true) }
        idle.isLocked = { [weak self] in self?.lockScreen.isLocked == true || self?.locked == true }
        idle.isPlaying = { [weak self] in self?.gameIsOn ?? false }
        idle.lock = { [weak self] in self?.lock(automatic: true) }
        idle.onSaving = { [weak self] in self?.backdrop.isSaving = $0 }
        idle.start(store.config)
    }

    private func lock(automatic: Bool) {
        if store.config.text("lock:style") == "mac" { MacLock.now() } else { lockScreen.lock(automatic: automatic) }
    }

    // MARK: The desktop

    private var desktopOn: Bool { store.config.bool("desktop:enabled") }

    private func connectDesktop() {
        newDock.onOpenSettings = { [weak self] in self?.openSettings(tab: "dock") }
        newDock.onChange = { [weak self] in self?.dockChanged() }
        newDock.setColors(base: { [weak self] in self?.model.look.theme.base ?? .black }, accent: { [weak self] in self?.model.look.theme.accentA ?? .white },
                          isLight: { [weak self] in self?.model.look.theme.isLight ?? false })
        newDock.setResults { [weak self] in self?.startResults($0) ?? [] }
        newDock.onAddToDesktop = { [weak self] in self?.addToDesktop([$0]) }
        dockHost.dock.addToDesktop = { [weak self] in self?.addToDesktop([$0]) }
        dockHost.dock.savePins = { [weak self] in self?.setOptions([("dock:pinned", $0.joined(separator: ", "))]) }
        dockHost.dock.focus = { [weak self] in self?.focusApp($0) ?? false }
        dockHost.onFocusField = { [weak self] in self?.focusSearchField(in: $0) }
        dockHost.openAlways = { [weak self] in self?.openDock(expanded: true) }
        backdrop.icons.openInTerminal = { [weak self] in self?.openTerminal(at: $0) }
        backdrop.icons.closeWindows = { [weak self] in self?.windows.closeAll($0) }
        backdrop.icons.notify = { [weak self] in self?.model.notify($0, $1, symbol: "exclamationmark.triangle.fill") }
        backdrop.onNewWallpaper = { [weak self] in self?.readColors($0) }
        newDock.setTop { [weak self] in
            guard let self, let main = NSScreen.screens.first else { return NSScreen.screens.first?.visibleFrame.maxY ?? 0 }
            return self.ceiling(of: main)
        }
        backdrop.actions = BackdropView.Actions(
            divider: { [weak self] in self?.windows.divider(at: $0) },
            moveDivider: { [weak self] in self?.windows.moveDivider($0, to: $1) },
            endDivider: { [weak self] in self?.windows.endDivider() },
            clicked: { [weak self] in self?.effects.ripple(at: NSEvent.mouseLocation); self?.newDock.hideFlyouts(); self?.closeOverlays() },
            doubleClicked: { [weak self] in self?.newDock.desktopDoubleClicked() },
            menu: { [weak self] in self?.desktopMenu() },
            scrolled: { [weak self] in self?.windows.pan(dx: $0, dy: $1) },
            pointer: { [weak self] in self?.windows.pointer($0) })
    }

    // MARK: The infinite desktop

    private var animation: SpringStyle? {
        let c = store.config, seconds = Double(c.number("animations:duration")) / 1000
        return c.bool("animations:enabled") && seconds > 0 ? SpringStyle(named: c.text("animations:style"), duration: seconds) : nil
    }

    /// Moves icons, widgets and wallpaper. The windows are moved by WindowManager.
    private func moveDesktop(to p: CGPoint) {
        camera = p
        let main = NSScreen.screens.first?.displayID ?? 0, zoom = shield.isOpen ? shield.zoom(main) : 1
        backdrop.look(at: p, zoom: zoom)
        widgets.look(at: p, zoom: zoom)
        if windows.showsBoard { shield.look(main, at: p) }
    }

    private func showMap() {
        guard store.config.bool("desktop:infinite"), !windows.showsBoard, let screen = NSScreen.screens.first(where: { $0.displayID == windows.world.focusedMonitor }), !covered.contains(screen.displayID) else { return }
        refreshMap()
        let a = layout(of: screen).usable, size = MapView.size
        mapPanel.setFrame(CGRect(x: a.maxX - size.width - 14, y: a.minY + 14, width: size.width, height: size.height), display: true)
        if !mapPanel.isVisible { mapPanel.orderFrontRegardless() }
        model.set(\.showsMap, true)
        mapUses += 1
        hideMap(mapUses, in: 1.5)
    }

    private func hideMap(_ use: Int, in seconds: Double) {
        after(seconds) { [weak self] in
            guard let self, use == self.mapUses else { return }
            // Not while the pointer is on it.
            if self.mapPanel.frame.contains(NSEvent.mouseLocation) { self.hideMap(use, in: 0.5); return }
            self.model.set(\.showsMap, false)
            after(0.3) { if use == self.mapUses { self.mapPanel.orderOut(nil) } }
        }
    }

    private func refreshMap() {
        let world = windows.world
        guard let ws = world.activeWorkspace, let m = world.monitors.first(where: { $0.id == ws.monitor }) else { return }
        model.set(\.mapShape, m.usable.width / max(m.usable.height, 1))
        model.set(\.map, world.map(of: ws).compactMap { id, r in world.windows[id].map { MapItem(id: id, pid: $0.info.pid, title: $0.info.title.isEmpty ? $0.info.app : $0.info.title, rect: r) } })
    }

    /// `p` is in screens from where you are now: the middle of the view goes there.
    private func flyOnMap(to p: CGPoint) {
        guard let m = windows.world.monitors.first(where: { $0.id == windows.world.focusedMonitor }) else { return }
        windows.fly(dx: (p.x - 0.5) * m.usable.width, dy: (p.y - 0.5) * m.usable.height)
    }

    // MARK: How Tessera is doing

    private func checkParts() {
        let c = store.config, count = windows.world.windows.count
        let home = NSHomeDirectory() + "/Applications/Tessera Terminal.app"
        let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.terminalID) != nil || FileManager.default.fileExists(atPath: home)
        let folder = WallpaperFolder(c), idle = c.bool("idle:lock")
        let command = FileManager.default.fileExists(atPath: NSHomeDirectory() + "/.local/bin/tessera")
        model.set(\.parts, [
            PartState(name: "Windows", detail: !running ? L("Waiting for Accessibility") : model.paused ? L("Paused") : L("Looking after %@", "\(count)"), symbol: "rectangle.split.2x2", health: !running ? .bad : model.paused ? .off : .good),
            PartState(name: "Shortcuts", detail: hearsKeys ? L("%@ keys", "\(c.binds.count)") : L("Quit Tessera and open it again"), symbol: "keyboard", health: hearsKeys ? .good : .bad),
            PartState(name: "Desktop", detail: L(c.bool("desktop:infinite") ? "Infinite" : "Tiles"), symbol: "macwindow", health: desktopOn ? .good : .off),
            PartState(name: "Bar and frame", detail: L(c.text("bar:position").capitalized), symbol: "menubar.rectangle", health: c.bool("bar:enabled") ? .good : .off),
            PartState(name: "NewDock", detail: L(c.bool("taskbar:enabled") ? "Taskbar and Start menu" : "Off"), symbol: "dock.rectangle", health: c.bool("taskbar:enabled") ? .good : .off),
            PartState(name: "Wallpapers", detail: (folder.path as NSString).abbreviatingWithTildeInPath, symbol: "photo", health: FileManager.default.fileExists(atPath: folder.path) ? .good : .bad),
            PartState(name: "Lock screen", detail: idle ? L("After %@ min", Calculator.format(Double(c.number("idle:lock_minutes")))) : L("Only when you lock it"), symbol: "lock", health: idle ? .good : .off),
            PartState(name: "Terminal", detail: L(terminal ? "Installed" : "Run Install Tessera.command again"), symbol: "terminal", health: terminal ? .good : .bad),
            PartState(name: "Command line", detail: command ? "~/.local/bin/tessera" : L("Run Install Tessera.command again"), symbol: "chevron.right.square", health: command ? .good : .off),
            PartState(name: "Config file", detail: c.problems.first?.description ?? L("No problems"), symbol: "doc.text", health: c.problems.isEmpty ? .good : .bad),
        ])
    }

    private func addToDesktop(_ urls: [URL]) {
        if !store.config.bool("icons:enabled") { setOptions([("icons:enabled", "true")]) }
        backdrop.icons.add(urls)
    }

    /// Brings the app's window forward, or the next one if it's already in front. A window on another workspace
    /// comes to this one, unless you'd rather go there.
    private func focusApp(_ pid: pid_t) -> Bool {
        let world = windows.world, all = world.windows.values.filter { $0.info.pid == pid }.map(\.info.id).sorted()
        guard !all.isEmpty else { return false }
        if entersOnClick { closeOverlays(); setOptions([("desktop:infinite", "false")]) }
        let next = world.focused.flatMap { all.firstIndex(of: $0) }.map { all[($0 + 1) % all.count] }
        let shown = all.filter { id in world.windows[id].flatMap { world.workspaces[$0.workspace] }.map(world.isVisible) ?? false }
        if shown.isEmpty, store.config.bool("dock:bring_windows") {
            let latest = world.workspaces.values.flatMap(\.history).first { all.contains($0) } ?? all[0]
            windows.bringHere(latest)
            return true
        }
        goTo(next ?? shown.first ?? all[0])
        return true
    }

    /// On the infinite desktop you look at windows; to use one, you go into it.
    private var entersOnClick: Bool { store.config.bool("desktop:infinite") && store.config.text("infinite:click") == "enter" && desktopOn }

    private func goTo(_ id: WindowID) {
        guard entersOnClick else { windows.reveal(id); return }
        closeOverlays()
        setOptions([("desktop:infinite", "false")])
        windows.reveal(id)
    }

    private func connectShield() {
        shield.actions = ShieldView.Actions(
            cards: { [weak self] in self?.windows.world.board(on: $0) ?? [] },
            camera: { [weak self] in self?.windows.world.camera(on: $0) ?? .zero },
            move: { [weak self] in self?.windows.lookOnBoard($0, dx: $1, dy: $2) },
            looked: { [weak self] id in
                guard let self else { return }
                if id == NSScreen.screens.first?.displayID { self.moveDesktop(to: self.camera) } else { self.shield.look(id, at: self.windows.world.camera(on: id)) }
            },
            carry: { [weak self] in self?.windows.carryOnBoard($0, dx: $1, dy: $2) },
            lift: { [weak self] in self?.windows.liftOnBoard($0) },
            shape: { [weak self] in self?.windows.shapeOnBoard($0, $1, $2, isDone: $3) },
            focus: { [weak self] in self?.windows.focus($0) },
            homes: { [weak self] in self?.windows.world.placement().visible ?? [:] },
            enter: { [weak self] in self?.goTo($0) },
            clicked: { [weak self] in self?.closeOverlays() },
            menu: { [weak self] id in
                guard let self else { return }
                guard let id, let pid = self.windows.world.windows[id]?.info.pid else { self.desktopMenu(); return }
                let app = NSRunningApplication(processIdentifier: pid)
                PopMenu.shared.show([
                    .header(app?.localizedName ?? ""), MenuEntry("Open", symbol: "arrow.up.forward.app") { self.goTo(id) }, .separator,
                    MenuEntry("Close window", symbol: "xmark") { self.windows.close(id) },
                    MenuEntry(AppExit.title(app), symbol: "power") { AppExit.quit(app) },
                    MenuEntry("Force quit", symbol: "bolt.fill") { _ = app?.forceTerminate() },
                ])
            },
            ask: { [weak self] in
                // macOS shows its question in a window, and that would be under the board.
                self?.setOptions([("desktop:infinite", "false")])
                after(0.7) {
                    if !CGRequestScreenCaptureAccess(), let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") { NSWorkspace.shared.open(url) }
                }
            })
        windows.liveIDs = { [weak self] in self?.shield.live.ids ?? [] }
        windows.onShaped = { [weak self] in self?.shield.renew() }
        shield.live.onMoved = { [weak self] in self?.windows.movedOnBoard($0, $1) }
        shield.live.onLanded = { [weak self] in self?.windows.landed() }
        windows.onBoard = { [weak self] in self?.shield.refresh() }
        windows.boardZoom = { [weak self] in self?.shield.zoom(NSScreen.screens.first?.displayID ?? 0) ?? 1 }
        shield.onRaise = { [weak self] up in
            guard let self else { return }
            self.backdrop.isRaised = up
            self.deskFetch.level = self.deskLevel
            self.widgets.setLevel(self.deskLevel)
            self.moveDesktop(to: self.camera)
        }
    }

    /// Just over the wallpaper, wherever that is.
    private var deskLevel: NSWindow.Level { backdrop.isRaised ? Shield.level : NSWindow.Level(rawValue: Backdrop.level + 1) }

    private var boardHabits: ShieldView.Habits {
        let c = store.config, moves = c.bool("animations:enabled")
        return .init(glides: moves && c.bool("infinite:glide"), edges: c.bool("infinite:edge_scroll"), wheelZooms: c.text("infinite:wheel") == "zoom", animates: moves, live: c.bool("infinite:live_terminal"))
    }

    // MARK: The small picture next to the bar

    private func connectPeek() {
        model.peek = { [weak self] id, on in self?.pointed(at: id, on) }
        model.stopPeeking = { [weak self] in self?.closePeek() }
    }

    private func pointed(at id: WindowID, _ on: Bool) {
        guard store.config.bool("bar:previews") else { return }
        if on { peekWanted = id } else if peekWanted == id { peekWanted = nil }
        // Passing by on the way to somewhere else shouldn't count, and moving on to the next one should be quick.
        after(peek?.isOpen == true ? 0.04 : 0.3) { [weak self] in if on, self?.peekWanted == id { self?.openPeek(id) } }
    }

    private func openPeek(_ id: WindowID) {
        guard let info = windows.world.windows[id]?.info, !PopMenu.shared.isOpen, !session.isOpen, !quick.isOpen, !dashboard.isOpen,
              let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }), !covered.contains(screen.displayID) else { return }
        if peek?.edge != barSide { peek?.close(); peek = Drawer(edge: barSide, size: PeekView.size, keys: false, model: model) { PeekView(model: model, peek: peekModel) } }
        guard let peek else { return }
        peekModel.show(id, title: info.title.isEmpty ? info.app : info.title, app: info.app, pid: info.pid)
        let hole = layout(of: screen).hole, along = peek.along(NSEvent.mouseLocation, in: hole)
        if peek.isOpen { peek.slide(to: along) } else { peek.open(in: hole, along: along) }
        var away = 0
        peekWatch?.invalidate()
        peekWatch = every(0.1) { [weak self] in
            guard let self, let p = self.peek else { return }
            let near = p.frame.insetBy(dx: -8, dy: -8).contains(NSEvent.mouseLocation) || self.peekWanted != nil
            away = near ? 0 : away + 1
            if away > 2 { self.closePeek() }
        }
    }

    private func closePeek() {
        peekWanted = nil
        peekWatch?.invalidate()
        peekWatch = nil
        guard peek?.isOpen == true else { return }
        peek?.close()
        after(FrameMotion.closeTime) { [weak self] in if self?.peek?.isOpen != true { self?.peekModel.stop() } }
    }

    // MARK: Sound and brightness

    private func openLevels(on screen: NSScreen) -> Bool {
        let m = model.levels
        m.read(screen.displayID)
        let edge = levelsEdge, kind = "\(edge) \(m.count)"
        if levels == nil || levelsFor != kind {
            levels?.close()
            levelsFor = kind
            levels = Drawer(edge: edge, size: LevelsView.size(m.count), keys: false, model: model) { LevelsView(model: model, levels: m) }
        }
        guard let levels, !levels.isOpen else { return false }
        levels.open(in: layout(of: screen).hole, along: 0.5)
        return true
    }

    /// Touched the edge: it stays while the pointer is there.
    private func hoverLevels(on id: UInt32) {
        guard let screen = NSScreen.screens.first(where: { $0.displayID == id }), !session.isOpen, !quick.isOpen else { return }
        guard openLevels(on: screen) || levels?.isOpen == true else { return }
        watchLevels(id, until: nil)
    }

    /// From a button, so it waits a little longer for the pointer.
    private func showLevels() {
        let screen = activeScreen
        if levels?.isOpen != true { _ = openLevels(on: screen) }
        watchLevels(screen.displayID, until: Date().addingTimeInterval(3.5))
    }

    private func flashLevels() {
        let screen = activeScreen
        guard store.config.bool("frame:levels_on_change"), !covered.contains(screen.displayID), !bare, !lockScreen.isLocked, !session.isOpen else { return }
        if levels?.isOpen == true { model.levels.read(screen.displayID) } else { _ = openLevels(on: screen) }
        watchLevels(screen.displayID, until: Date().addingTimeInterval(1.6))
    }

    private func watchLevels(_ id: UInt32, until: Date?) {
        levelsWatch?.invalidate()
        var away = 0
        levelsWatch = every(0.15) { [weak self] in
            guard let self, let d = self.levels else { return }
            self.model.levels.read(id)
            let near = d.frame.insetBy(dx: -24, dy: -24).contains(NSEvent.mouseLocation) || NSEvent.pressedMouseButtons != 0
            away = near ? 0 : away + 1
            if away > 2, until.map({ $0 < Date() }) ?? true { d.close(); self.levelsWatch?.invalidate(); self.levelsWatch = nil }
        }
    }

    // MARK: Terminal

    private func openTerminal(at folder: URL? = nil) {
        let home = URL(fileURLWithPath: NSHomeDirectory() + "/Applications/Tessera Terminal.app")
        let found = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.terminalID) ?? (FileManager.default.fileExists(atPath: home.path) ? home : nil)
        guard let app = found else {
            model.notify("Tessera Terminal isn't installed", "Run Install Tessera.command again. Opening Apple's Terminal instead.", symbol: "terminal")
            Shell.run("open -na Terminal")
            return
        }
        let how = NSWorkspace.OpenConfiguration()
        if let folder { NSWorkspace.shared.open([folder], withApplicationAt: app, configuration: how); return }
        if !NSRunningApplication.runningApplications(withBundleIdentifier: Self.terminalID).isEmpty {
            DistributedNotificationCenter.default().postNotificationName(Notification.Name("dev.tessera.terminal.new"), object: nil, userInfo: nil, deliverImmediately: true)
        }
        NSWorkspace.shared.openApplication(at: app, configuration: how)
    }

    private func openBrowser() {
        let home = URL(fileURLWithPath: NSHomeDirectory() + "/Applications/Tessera Browser.app")
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "dev.tessera.browser") ?? (FileManager.default.fileExists(atPath: home.path) ? home : nil) else {
            model.notify("Tessera Browser isn't installed", "Run Install Tessera.command again.", symbol: "globe")
            return
        }
        NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
    }

    private var sharedColors = ""

    /// The terminal reads its colors from this file. It's in kitty's format, so kitty can include it as well.
    private func shareColors() {
        func hex(_ c: NSColor) -> Int {
            guard let c = c.usingColorSpace(.sRGB) else { return 0 }
            return Int((c.redComponent * 255).rounded()) << 16 | Int((c.greenComponent * 255).rounded()) << 8 | Int((c.blueComponent * 255).rounded())
        }
        let t = model.look.theme, text = "# Tessera's current colors. Written again whenever the theme changes.\n" + Scheme(background: hex(t.base), foreground: hex(t.text), accent: hex(t.accentA)).conf
        guard text != sharedColors else { return }
        sharedColors = text
        let file = store.url.deletingLastPathComponent().appendingPathComponent("colors.conf")
        if (try? String(contentsOf: file, encoding: .utf8)) != text { try? text.write(to: file, atomically: true, encoding: .utf8) }
    }

    // MARK: Whole looks

    private static let beforeLagoon = "beforeLagoon"
    /// What Lagoon changes, so the way back leads to exactly what you had.
    private static let lagoon = [("bar:enabled", "true"), ("bar:style", "clear"), ("bar:position", "top"), ("side:enabled", "true"), ("dashboard:edge", "bottom"),
                                 ("icons:enabled", "false"), ("widgets:enabled", "false"), ("taskbar:enabled", "false"), ("dock:enabled", "true"), ("dock:show", "hover"),
                                 ("launcher:style", "mini"), ("visualizer:show", "never"),
                                 // The endless desktop has no bars.
                                 ("desktop:infinite", "false")]

    private func useLook(_ name: String) {
        closeOverlays()
        let c = store.config, saved = UserDefaults.standard.dictionary(forKey: Self.beforeLagoon) as? [String: String]
        if name == "lagoon" {
            if saved == nil { UserDefaults.standard.set(Dictionary(uniqueKeysWithValues: Self.lagoon.map { ($0.0, c.text($0.0)) }), forKey: Self.beforeLagoon) }
            setOptions(Self.lagoon)
            return
        }
        // Out of Lagoon, everything is as it was. The other looks then change what's theirs.
        UserDefaults.standard.removeObject(forKey: Self.beforeLagoon)
        if let saved { setOptions(saved.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }) }
        else if c.bool("side:enabled") || c.text("dashboard:edge") == "bottom" { setOptions([("side:enabled", "false"), ("dashboard:edge", "top")]) }
        if saved != nil, name == "linux" { return }
        switch name {
        case "windows":
            newDock.useStyle("win11")
            setOptions([("icons:enabled", "true"), ("icons:style", "windows"), ("taskbar:enabled", "true"), ("dock:enabled", "false"), ("launcher:style", "newdock"), ("bar:enabled", "false"), ("bar:style", "islands")])
        case "mac":
            setOptions([("icons:enabled", "true"), ("icons:style", "mac"), ("taskbar:enabled", "false"), ("dock:enabled", "true"), ("dock:show", "always"), ("launcher:style", "center"),
                        ("bar:enabled", "true"), ("bar:style", "solid"), ("bar:position", "top")])
        default:
            setOptions([("icons:enabled", "true"), ("icons:style", "linux"), ("taskbar:enabled", "false"), ("dock:enabled", "true"), ("dock:show", "hover"), ("launcher:style", "drawer"),
                        ("bar:enabled", "true"), ("bar:style", "frame"), ("bar:position", "left")])
        }
    }

    /// Sums and Tessera's own commands, inside NewDock's Start menu.
    private func startResults(_ query: String) -> [NewDock.Extra] {
        var out: [NewDock.Extra] = []
        if let value = Calculator.evaluate(query) {
            let text = Calculator.format(value)
            out.append(NewDock.Extra(id: "calc", title: text, detail: L("Return to copy"), symbol: "equal.circle.fill", first: true) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            })
        }
        guard query.count > 1 else { return out }
        let hits = commands.compactMap { c in Fuzzy.score(query, c.name).map { (c, $0) } }.filter { $0.1 > 300 }.sorted { $0.1 > $1.1 }
        return out + hits.prefix(3).map { c, _ in NewDock.Extra(id: c.name, title: L(c.name), detail: "Tessera", symbol: c.symbol, run: c.run) }
    }

    private var readingColors = 0

    /// The automatic theme takes its colours from whatever is on the wall.
    private func readColors(_ kind: Wallpaper.Kind) {
        readingColors += 1
        let request = readingColors
        Wallpaper.sample(kind) { [weak self] palette in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, request == self.readingColors else { return }
                    Theme.auto = palette.map(Theme.init)
                    if self.store.config.text("decoration:theme") == "auto" { self.apply(self.store.config) }
                }
            }
        }
    }

    /// Your own picture if you chose one. If not, NewDock's Start button while you use NewDock, and otherwise Tessera's own sign.
    private func startIcon() -> AnyView {
        let usual = store.config.bool("taskbar:enabled") ? newDock.startIcon() : AnyView(SignIcon(size: 26))
        return AnyView(BarIcon(model: model, picture: model.barPicture, usual: usual, size: barSide == .top ? 24 : 30))
    }

    private func applyDesktop() {
        let c = store.config
        if c.text("bar:style") == "frame", !UserDefaults.standard.bool(forKey: "adoptedFrameStyle") {
            UserDefaults.standard.set(true, forKey: "adoptedFrameStyle")
            newDock.useFrameStyle()
        }
        newDock.alwaysVisible = c.bool("desktop:protect_bars")
        newDock.openFirst = c.bool("dock:open_first")
        newDock.isCovered = model.fillsScreen || bare || covered.contains(NSScreen.screens.first?.displayID ?? 0)
        effects.style(c, theme: model.look.theme)
        backdrop.apply(c, on: desktopOn)
        moveDesktop(to: c.bool("desktop:infinite") ? camera : .zero)
        dockHost.dock.apply(c)
        shareColors()
        if c.bool("taskbar:enabled") { newDock.start() } else { newDock.stop() }
        input.update(InputTap.Table(c, startKeys: newDock.isRunning ? newDock.startKeyCodes : nil))
    }

    private func dockChanged() {
        input.update(InputTap.Table(store.config, startKeys: newDock.isRunning ? newDock.startKeyCodes : nil))
        screensChanged()
    }

    private var systemState: [Bool] = []

    /// Hides or returns the Mac's Dock and menu bar, only when that choice changed.
    private func applySystem() {
        let c = store.config
        let dock = c.bool("desktop:hide_dock") && (desktopOn || !bare && (newDock.isRunning || c.bool("dock:enabled"))), menuBar = c.bool("desktop:hide_menu_bar") && desktopOn
        guard running, systemState != [dock, menuBar] else { return }
        systemState = [dock, menuBar]
        DockControl.queue.async { [weak self] in
            if dock { DockControl.hide() } else { DockControl.restore() }
            let allowed = !menuBar || MenuBarControl.hide()
            if !menuBar { MenuBarControl.restore() }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    if !allowed {
                        self?.model.notify("The menu bar is still showing", "Allow Tessera to control System Events in System Settings, Privacy & Security, Automation, then open Tessera again.", symbol: "menubar.rectangle")
                    }
                    after(0.6) { self?.screensChanged() }
                }
            }
        }
    }

    /// NewDock runs inside Tessera now. Two taskbars would sit on top of each other.
    private func closeStandaloneDock() -> Bool {
        let old = NSRunningApplication.runningApplications(withBundleIdentifier: "io.github.newdock")
        guard !old.isEmpty, store.config.bool("taskbar:enabled") else { return false }
        old.forEach { $0.terminate() }
        model.notify("NewDock is part of Tessera now", "I closed the separate NewDock app. Your pins, style and scripts came along.", symbol: "dock.rectangle")
        return true
    }

    private func warnAboutOtherManagers() {
        let known = ["bobko.aerospace", "com.koekeishiya.yabai", "com.amethyst.Amethyst", "com.knollsoft.Rectangle", "com.knollsoft.Hookshot"]
        guard let other = NSWorkspace.shared.runningApplications.first(where: { known.contains($0.bundleIdentifier ?? "") }) else { return }
        let name = other.localizedName ?? "Another app"
        model.notify("\(name) is also arranging windows", "Quit \(name), or the two will keep moving each other's windows.", symbol: "exclamationmark.triangle.fill")
    }

    private func desktopMenu() {
        closeOverlays()
        newDock.hideFlyouts()
        let c = store.config, icons = c.bool("icons:enabled"), folder = c.bool("icons:desktop_folder"), endless = c.bool("desktop:infinite")
        func set(_ title: String, symbol: String? = nil, colors: [NSColor] = [], _ key: String, _ value: String, also: [(String, String)] = [], on: Bool? = nil) -> MenuEntry {
            MenuEntry(title, symbol: symbol, colors: colors, on: on ?? (c.text(key) == value)) { [weak self] in self?.setOptions([(key, value)] + also) }
        }
        func act(_ title: String, _ symbol: String, _ a: Action) -> MenuEntry {
            let keys = c.binds.first { $0.action == a }.map { $0.modifiers.symbols + ($0.keyName.count == 1 ? $0.keyName.uppercased() : $0.keyName == "comma" ? "," : $0.keyName.capitalized) } ?? ""
            return MenuEntry(title, symbol: symbol, keys: keys) { [weak self] in self?.perform(a) }
        }
        let quick: [MenuEntry] = [
            MenuEntry("Wallpapers", symbol: "photo.on.rectangle.angled") { [weak self] in self?.perform(.wallpapers) },
            MenuEntry("Next wallpaper", symbol: "arrow.right.circle") { [weak self] in self?.perform(.nextWallpaper) },
            MenuEntry("Infinite desktop", symbol: "infinity", on: endless) { [weak self] in self?.perform(.toggleInfinite) },
            MenuEntry("Lock", symbol: "lock") { [weak self] in self?.perform(.lock) },
            MenuEntry("Settings", symbol: "gearshape") { [weak self] in self?.openSettings(tab: "wallpaper") },
        ]
        let view: [MenuEntry] = [
            set("Large icons", "icons:size", "large"), set("Medium icons", "icons:size", "medium"), set("Small icons", "icons:size", "small"), .separator,
            set("Windows style", "icons:style", "windows"), set("Mac style", "icons:style", "mac"), set("Linux style", "icons:style", "linux"), .separator,
            MenuEntry("Line up icons", symbol: "square.grid.3x3") { [weak self] in self?.backdrop.icons.lineUp() },
            set("Show files from the Desktop folder", "icons:desktop_folder", folder ? "false" : "true", on: folder),
            set("Show icons", "icons:enabled", icons ? "false" : "true", on: icons),
        ]
        var walls: [MenuEntry] = [act("All wallpapers…", "photo.on.rectangle.angled", .wallpapers), act("Random", "shuffle", .randomWallpaper),
                     MenuEntry("Add a picture or video…", symbol: "plus") { [weak self] in self?.chooseWallpaper() },
                     MenuEntry("Open the wallpaper folder", symbol: "folder") { [weak self] in self?.model.openWallpaperFolder() }, .separator]
        walls += Motions.all.map { n -> MenuEntry in set(n.capitalized, "wallpaper:motion", n, also: [("wallpaper:kind", "animated")], on: c.text("wallpaper:kind") == "animated" && c.text("wallpaper:motion") == n) }
        var allThemes: [(name: String, theme: Theme)] = [("auto", Theme.named("auto"))]
        allThemes += Theme.all
        allThemes.append(("custom", Theme.named("custom")))
        let themes = allThemes.map { item -> MenuEntry in
            let title = ["auto": "From the wallpaper", "custom": "Your own colors"][item.name] ?? item.name.capitalized
            return set(title, colors: [item.theme.accentA, item.theme.accentB], "decoration:theme", item.name)
        }
        let looks = [("linux", "Tessera"), ("lagoon", "Lagoon"), ("windows", "Like Windows"), ("mac", "Like a Mac")].map { name, title -> MenuEntry in MenuEntry(title, symbol: "wand.and.stars") { [weak self] in self?.useLook(name) } }
        let sides = ["left", "right", "top"].map { side -> MenuEntry in set(side.capitalized, "bar:position", side) }
        let widgetItems = WidgetBoard.sizes.map { item -> MenuEntry in
            let key = "widgets:" + item.name, on = c.bool("widgets:enabled") && c.bool(key)
            return set(item.name.capitalized, key, on ? "false" : "true", also: [("widgets:enabled", "true")], on: on)
        }
        var all: [MenuEntry] = [
            MenuEntry("View", symbol: "square.grid.2x2", children: view),
            MenuEntry("Add to the desktop", symbol: "plus.app", children: [
                MenuEntry("App…", symbol: "app.badge") { [weak self] in self?.chooseForDesktop(apps: true) },
                MenuEntry("File or folder…", symbol: "folder.badge.plus") { [weak self] in self?.chooseForDesktop(apps: false) },
            ]),
            .separator,
            MenuEntry("Wallpaper", symbol: "photo", children: walls),
            MenuEntry("Theme", symbol: "paintpalette", children: themes),
            MenuEntry("Whole look", symbol: "wand.and.stars", children: looks),
            set("Side menu", "side:enabled", c.bool("side:enabled") ? "false" : "true", on: c.bool("side:enabled")),
            MenuEntry("Bar", symbol: "sidebar.left", children: sides),
            MenuEntry("Widgets", symbol: "widget.small", children: widgetItems),
            .separator,
        ]
        let sound = c.text("visualizer:show")
        let style = c.text("visualizer:style"), alive: [(String, String)] = sound == "never" ? [("visualizer:show", "infinite")] : []
        all.append(MenuEntry("On the desktop", symbol: "waveform", children: [("bars", "Sound bars"), ("water", "Water that moves to the sound"), ("matrix", "Matrix rain"), ("fetch", "tesserafetch")].map { v, name -> MenuEntry in
            set(name, "visualizer:style", v, also: alive, on: sound != "never" && style == v)
        } + [.separator, set("Never", "visualizer:show", "never"), set("On the infinite desktop", "visualizer:show", "infinite"), set("Always", "visualizer:show", "always", on: sound == "always")]))
        if endless { all += [act(shield.isOpen ? "See everything" : "Zoom out", "minus.magnifyingglass", .overview)] + (shield.isOpen ? [MenuEntry("Real size", symbol: "1.magnifyingglass") { [weak self] in self?.shield.realSize() }] : []) + [act("Back to the start", "house", .home)] } else { all.append(act("Switch tiling layout", "rectangle.split.2x2", .setLayout(nil))) }
        all += [act("Open the terminal", "terminal", .terminal), act("Settings…", "gearshape", .settings), .separator,
                act("Show the Mac desktop", "menubar.dock.rectangle", .toggleDesktop), act("Quit Tessera", "power", .exit)]
        PopMenu.shared.show(all, quick: quick)
    }

    private func chooseForDesktop(apps: Bool) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = !apps
        panel.canChooseFiles = true
        panel.directoryURL = URL(fileURLWithPath: apps ? "/Applications" : NSHomeDirectory())
        if apps { panel.allowedContentTypes = [.applicationBundle] }
        panel.prompt = L("Add")
        panel.message = L(apps ? "Choose apps to put on the desktop" : "Choose files or folders to put on the desktop. They stay where they are.")
        panel.level = .popUpMenu
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK { addToDesktop(panel.urls) }
    }

    // MARK: Wallpapers

    /// Files you pick are copied into the wallpaper folder. That's the only place Tessera reads them from.
    private func chooseWallpaper() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.image, .movie]
        panel.prompt = L("Add")
        panel.message = L("Choose pictures or videos. Tessera copies them into its wallpaper folder.")
        panel.level = .popUpMenu
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        bringIn(panel.urls.map(\.path)) { [weak self] in if let first = $0.first { self?.useWallpaper(first) } }
    }

    private func bringIn(_ paths: [String], then: @escaping @MainActor ([String]) -> Void) {
        let folder = WallpaperFolder(store.config)
        DispatchQueue.global(qos: .userInitiated).async {
            var added: [String] = [], problem: String?
            for p in paths { do { added.append(try folder.add(p)) } catch { problem = error.localizedDescription } }
            let done = added, failed = problem
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    if let failed { self.model.notify("Couldn't copy the wallpaper", failed, symbol: "exclamationmark.triangle.fill") }
                    self.library.load(self.store.config)
                    then(done)
                }
            }
        }
    }

    private func useWallpaper(_ path: String) {
        guard let file = WallpaperFolder(store.config).file(path), Wallpaper.canShow(file) else { return }
        setOptions([("wallpaper:path", (file as NSString).abbreviatingWithTildeInPath), ("wallpaper:kind", Wallpaper.isVideo(file) ? "video" : "picture")])
    }

    /// Up to 0.5 a wallpaper could be anywhere. The one in use comes along once; after that nothing outside the folder is read.
    private func adoptWallpaper() {
        let c = store.config, kind = c.text("wallpaper:kind"), folder = WallpaperFolder(c), key = "adoptedWallpaperFolder"
        folder.create()
        let first = !UserDefaults.standard.bool(forKey: key)
        UserDefaults.standard.set(true, forKey: key)
        let old = (c.text("wallpaper:path") as NSString).expandingTildeInPath
        switch kind {
        case "mac":
            guard let screen = NSScreen.screens.first, let url = NSWorkspace.shared.desktopImageURL(for: screen), Wallpaper.canShow(url.path) else { setOptions([("wallpaper:kind", "animated")]); return }
            setOptions([("wallpaper:kind", "animated")])
            bringIn([url.path]) { [weak self] in if let f = $0.first { self?.useWallpaper(f) } }
        case "picture", "video":
            guard first, folder.file(old) == nil, Wallpaper.canShow(old), FileManager.default.fileExists(atPath: old) else { return }
            bringIn([old]) { [weak self] in if let f = $0.first { self?.useWallpaper(f) } }
        case "slideshow":
            // That already was a folder you chose for wallpapers.
            var isFolder: ObjCBool = false
            if first, !old.isEmpty, FileManager.default.fileExists(atPath: old, isDirectory: &isFolder), isFolder.boolValue { setOptions([("wallpaper:folder", (old as NSString).abbreviatingWithTildeInPath)]) }
        default: break
        }
    }

    /// The moving ones and everything in the wallpaper folder are one long row, the same as in the strip.
    private func nextWallpaper(_ step: Int = 1) {
        let c = store.config, kind = c.text("wallpaper:kind"), folder = WallpaperFolder(c)
        if kind == "slideshow" { backdrop.next(step); return }
        let files = Wallpaper.everything(in: folder), all = Motions.all + files, n = all.count
        let now: Int? = kind == "animated" ? Motions.all.firstIndex(of: c.text("wallpaper:motion")) : folder.file(c.text("wallpaper:path")).flatMap { files.firstIndex(of: $0) }.map { $0 + Motions.all.count }
        let i = ((now ?? (step > 0 ? -1 : 0)) + step + n) % n, then = (i + step + n) % n
        if i < Motions.all.count { setOptions([("wallpaper:motion", all[i]), ("wallpaper:kind", "animated")]) } else { useWallpaper(all[i]) }
        if then >= Motions.all.count, !Wallpaper.isVideo(all[then]) { backdrop.prepare([all[then]]) }
    }

    private func randomWallpaper() {
        let folder = WallpaperFolder(store.config), now = folder.file(store.config.text("wallpaper:path"))
        if let pick = Wallpaper.everything(in: folder).filter({ $0 != now }).randomElement() { useWallpaper(pick) } else { nextWallpaper() }
    }

    private func chooseWallpaperFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.message = L("Choose the folder for your wallpapers. Tessera reads pictures and videos from there and nowhere else.")
        panel.level = .popUpMenu
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        setOptions([("wallpaper:folder", (url.path as NSString).abbreviatingWithTildeInPath)])
        library.load(store.config)
    }

    private func toggleWallpapers() {
        if wallpapers.isOpen { wallpapers.close(); return }
        closeOverlays()
        newDock.hideFlyouts()
        strip.open(store.config)
        wallpapers.open(in: layout(of: activeScreen).usable, along: 0.5)
    }

    private var pausedByUser = false
    private var locked = false
    private func lockChanged(_ now: Bool) { locked = now; updatePause() }
    private func updatePause() {
        let shut = locked || lockScreen.isLocked
        input?.setLocked(shut)
        windows.setPaused(pausedByUser || shut)
        model.set(\.paused, pausedByUser)
        input?.setPaused(shut)
    }

    // MARK: Config

    private func apply(_ c: Config) {
        Strings.use(c.text("general:language"))
        let menu = PopMenu.shared
        menu.isOn = c.text("desktop:menu") == "tessera"
        menu.animates = c.bool("animations:enabled")
        menu.rightToLeft = Strings.isRightToLeft
        defer { setup.refresh() }
        if c.text("wallpaper:kind") == "mac" {
            // Changes the setting, which brings us back here with the new one.
            adoptWallpaper()
            if store.config.text("wallpaper:kind") != "mac" { return }
        }
        withAnimation(c.bool("animations:enabled") ? .easeInOut(duration: 0.4) : nil) {
            model.config = c
            model.look = Look(c)
        }
        if c.problems != model.problems, let first = c.problems.first {
            model.notify("Problem in tessera.conf", first.description, symbol: "exclamationmark.triangle.fill")
        }
        model.set(\.problems, c.problems)
        if !commands.isEmpty { showCommands() }
        guard running else { return }
        windows.configure(c, theme: model.look.theme)
        idle.apply(c)
        settingsWindow.map(dress)
        if usedTools { devTools.restyle() }
        thisMac?.restyle()
        lyricsEditor?.restyle()
        smallLauncher.settingsChanged()
        applyDesktop()
        applySystem()
        newDock.refreshColors()
        screensChanged()
    }

    // MARK: Actions

    private func connectModel() {
        PopMenu.shared.translate = { L($0) }
        PopMenu.shared.style = { [weak self] in
            let t = self?.model.look.theme ?? Theme.named("tide")
            return MenuColors(base: t.base, text: t.text, accent: t.accentA, isLight: t.isLight, glass: self?.model.look.glass ?? false)
        }
        model.openWallpaperFolder = { [weak self] in
            guard let self else { return }
            let f = WallpaperFolder(self.store.config)
            f.create()
            NSWorkspace.shared.open(URL(fileURLWithPath: f.path))
        }
        model.checkParts = { [weak self] in self?.checkParts() }
        model.perform = { [weak self] in self?.perform($0) }
        model.openTool = { [weak self] in self?.openTool($0) }
        model.setOption = { [weak self] key, value in self?.setOptions([(key, value)]) }
        model.setOptions = { [weak self] in self?.setOptions($0) }
        model.resetWidgets = { [weak self] in self?.widgets.reset() }
        model.chooseWallpaper = { [weak self] in self?.chooseWallpaper() }
        model.useWallpaper = { [weak self] in self?.useWallpaper($0) }
        model.chooseWallpaperFolder = { [weak self] in self?.chooseWallpaperFolder() }
        strip.use = { [weak self] item in
            switch item {
            case .motion(let n): self?.setOptions([("wallpaper:motion", n), ("wallpaper:kind", "animated")])
            case .file(let p): self?.useWallpaper(p)
            }
        }
        strip.prepare = { [weak self] in self?.backdrop.prepare($0) }
        strip.close = { [weak self] in self?.wallpapers.close() }
        model.placeWindow = { [weak self] id, r in
            guard let self, let m = self.windows.world.monitors.first(where: { $0.id == self.windows.world.focusedMonitor }) else { return }
            let a = m.usable
            self.windows.place(id, at: CGRect(x: a.minX + r.minX * a.width, y: a.minY + r.minY * a.height, width: r.width * a.width, height: r.height * a.height))
            self.refreshMap()
        }
        model.closeWindow = { [weak self] in self?.windows.close($0); after(0.6) { self?.refreshMap() } }
        model.useThisSpace = { [weak self] in self?.windows.useCurrentSpace() }
        model.togglePause = { [weak self] in
            guard let self else { return }
            self.pausedByUser.toggle()
            self.updatePause()
        }
        model.closeOverlays = { [weak self] in self?.closeOverlays() }
        model.overview = { [weak self] in self?.overviewContent() ?? [] }
        model.moveWindow = { [weak self] in self?.windows.move($0, toWorkspace: $1) }
        model.useLook = { [weak self] in self?.useLook($0) }
        model.reveal = { [weak self] in self?.goTo($0) }
        model.typeInDashboard = { [weak self] in self?.dashboard.takeKeys { self?.focusSearchField(in: $0) } }
        model.openSmallLauncher = { [weak self] in self?.toggleSmallLauncher() }
        model.showWeather = { [weak self] in self?.showWeather() }
        model.openBrowser = { [weak self] in self?.openBrowser() }
        model.showLevels = { [weak self] in self?.showLevels() }
        model.openThisMac = { [weak self] in self?.openThisMac() }
        model.editLyrics = { [weak self] in self?.editLyrics() }
        launcher.close = { [weak self] in self?.closeOverlays() }
        model.notes.report = { [weak self] in self?.model.notify($0, $1, symbol: "exclamationmark.triangle.fill") }
        after(3) { [weak self] in self?.model.notes.check() }
        model.notes.newDay = { [weak self] in self?.remindOfToday() }
        after(9) { [weak self] in self?.remindOfToday() }
        launcher.addTodo = { [weak self] in self?.addTodo($0) }
        launcher.findNotes = { [weak self] in self?.model.notes.book.search($0) ?? [] }
        launcher.openNote = { [weak self] id in
            guard let self else { return }
            self.model.notes.open(id)
            if !self.dashboard.isOpen || self.model.dashboardTab != "notes" { self.toggleNotes(typing: false) }
            after(0.25) { [weak self] in self?.model.notes.write() }
        }
        commands = [
            ("Tessera Settings", "gearshape", { [weak self] in self?.openSettings() }),
            ("Dashboard", "square.grid.2x2", { [weak self] in self?.perform(.dashboard) }),
            ("About this Mac", "laptopcomputer", { [weak self] in self?.model.openThisMac() }),
            ("Your own lyrics", "music.mic", { [weak self] in self?.model.editLyrics() }),
            ("Notes and to-dos", "checklist", { [weak self] in self?.perform(.notes) }),
            ("Side menu", "sidebar.left", { [weak self] in self?.perform(.toggleSideMenu) }),
            ("Style: Lagoon", "drop", { [weak self] in self?.useLook("lagoon") }),
            ("Style: Tessera", "square.grid.2x2.fill", { [weak self] in self?.useLook("linux") }),
            ("Dev Tools", "hammer", { [weak self] in self?.openTool("menu") }),
            ("Task Manager", "chart.bar.xaxis", { [weak self] in self?.openTool("tasks") }),
            ("Lyrics window", "music.mic", { [weak self] in self?.openTool("lyrics") }),
            ("Music", "music.note.list", { [weak self] in self?.openTool("music") }),
            ("Wallpapers", "photo.on.rectangle.angled", { [weak self] in self?.toggleWallpapers() }),
            ("Next wallpaper", "photo", { [weak self] in self?.nextWallpaper() }),
            ("Random wallpaper", "shuffle", { [weak self] in self?.randomWallpaper() }),
            ("Wi-Fi settings", "wifi", { [weak self] in self?.openSettings(tab: "network") }),
            ("Bluetooth settings", "dot.radiowaves.left.and.right", { [weak self] in self?.openSettings(tab: "bluetooth") }),
            ("Sound settings", "speaker.wave.2", { [weak self] in self?.openSettings(tab: "audio") }),
            ("Infinite desktop on or off", "infinity", { [weak self] in self?.perform(.toggleInfinite) }),
            ("Back to the start of the desktop", "house", { [weak self] in self?.perform(.home) }),
            ("Privacy and state", "hand.raised", { [weak self] in self?.openSettings(tab: "privacy") }),
            ("Show the introduction", "hand.wave", { [weak self] in self?.perform(.setup) }),
            ("Show or hide Tessera desktop", "macwindow", { [weak self] in self?.perform(.toggleDesktop) }),
            ("Terminal", "terminal", { [weak self] in self?.openTerminal() }),
            ("Browser", "globe", { [weak self] in self?.openBrowser() }),
            ("Show the desktop", "menubar.dock.rectangle", { [weak self] in self?.perform(.showDesktop) }),
            ("Dock settings", "dock.rectangle", { [weak self] in self?.openSettings(tab: "dock") }),
            ("Show all workspaces", "square.grid.3x2", { [weak self] in self?.toggleOverview() }),
            ("Switch tiling layout", "rectangle.split.2x2", { [weak self] in self?.perform(.setLayout(nil)) }),
            ("Pause or resume tiling", "pause.circle", { [weak self] in self?.model.togglePause() }),
            ("Lock screen", "lock", { [weak self] in self?.lock(automatic: false) }),
            ("Sleep", "moon", { Power.sleep() }),
            ("Log out", "rectangle.portrait.and.arrow.right", { Power.logOut() }),
            ("Restart", "arrow.clockwise", { Power.restart() }),
            ("Shut down", "power", { Power.shutDown() }),
            ("Quit Tessera", "xmark.circle", { NSApp.terminate(nil) }),
        ]
        showCommands()
    }

    /// Unfinished tools stay out of the launcher until somebody turns them on.
    private func showCommands() {
        let tools = store.config.bool("dev:enabled")
        launcher.setCommands(commands.filter { tools || !["Dev Tools", "Task Manager", "Lyrics window", "Music"].contains($0.name) })
    }

    private var commands: [(name: String, symbol: String, run: @MainActor () -> Void)] = []

    private func setOptions(_ pairs: [(String, String)]) {
        do { try store.set(pairs) }
        catch { model.notify("Couldn't save the setting", error.localizedDescription, symbol: "exclamationmark.triangle.fill") }
    }

    private func perform(_ action: Action) {
        guard running else { if action == .settings { showWaiting() }; return }
        if windows.perform(action) { return }
        switch action {
        case .exec(let command): Shell.run(command)
        case .exit: NSApp.terminate(nil)
        case .startMenu: if newDock.isRunning, !newDock.isCovered { closeOverlays(); newDock.toggleStart() } else { openLauncher() }
        case .launcher: openLauncher()
        case .dock: if dockHost.isOpen { closeOverlays() } else { openDock(expanded: store.config.text("dock:show") == "always" || !store.config.bool("dock:enabled")) }
        case .terminal: openTerminal()
        case .toggleDesktop: closeOverlays(); newDock.hideFlyouts(); setOptions([("desktop:enabled", desktopOn ? "false" : "true")])
        case .nextWallpaper: nextWallpaper()
        case .previousWallpaper: nextWallpaper(-1)
        case .randomWallpaper: randomWallpaper()
        case .wallpapers: toggleWallpapers()
        case .overview: toggleOverview()
        case .quickSettings: toggleQuickSettings()
        case .dashboard: toggleDashboard()
        case .notes: toggleNotes()
        case .todo(let text): addTodo(text)
        case .session: toggleSession()
        case .settings: openSettings()
        case .devTools: openTool("menu")
        case .taskManager: openTool("tasks")
        case .toggleSideMenu: setOptions([("side:enabled", store.config.bool("side:enabled") ? "false" : "true")])
        case .toggleBar: barHidden.toggle(); screensChanged()
        case .reload: store.load()
        case .lock: lock(automatic: false)
        case .toggleInfinite: toggleInfinite()
        case .setup: closeOverlays(); settingsWindow?.close(); setup.open(at: .hello, above: true)
        default: break
        }
    }

    private func answer(_ words: [String]) -> String {
        func json(_ value: Any) -> String {
            (try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys])).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
        }
        if lockScreen.isLocked, words.first != "version" { return "error: the screen is locked" }
        switch words.first ?? "" {
        case "wallpaper":
            guard running else { return "error: Tessera is waiting for Accessibility permission" }
            guard words.count > 1 else { return store.config.text(store.config.text("wallpaper:kind") == "animated" ? "wallpaper:motion" : "wallpaper:path") }
            switch words[1] {
            case "next": nextWallpaper()
            case "previous", "prev": nextWallpaper(-1)
            case "random": randomWallpaper()
            case let name where Motions.all.contains(name): setOptions([("wallpaper:motion", name), ("wallpaper:kind", "animated")])
            case let path:
                // Another program could ask for this, so it doesn't get to bring in files from elsewhere.
                let folder = WallpaperFolder(store.config)
                guard let file = folder.file(path), Wallpaper.canShow(file) else { return "error: no such picture or video in \(folder.path)" }
                useWallpaper(file)
            }
            return ""
        case "version": return "Tessera \(About.version)"
        case "reload": store.load(); return store.config.problems.map(\.description).joined(separator: "\n")
        case "problems": return store.config.problems.map(\.description).joined(separator: "\n")
        case "notify":
            guard words.count > 1 else { return "error: notify needs a title" }
            model.notify(words[1], words.dropFirst(2).joined(separator: " "))
            return ""
        case "dispatch":
            guard words.count > 1 else { return "error: dispatch needs a name" }
            do {
                let action = try Action.parse(words[1], words.dropFirst(2).joined(separator: " "))
                // Programs started by Tessera can inherit its Accessibility permission, so other
                // programs must not be able to start things through it.
                if case .exec = action { return "error: exec only works from the config file" }
                guard running else { return "error: Tessera is waiting for Accessibility permission" }
                perform(action)
                return ""
            } catch { return "error: \(error)" }
        case "clients":
            let frames = windows.world.placement().visible
            return json(windows.world.windows.values.sorted { $0.info.id < $1.info.id }.map { w -> [String: Any] in
                let f = frames[w.info.id] ?? w.floatFrame
                return ["id": Int(w.info.id), "class": w.info.bundleID, "app": w.info.app, "title": w.info.title, "pid": Int(w.info.pid),
                        "workspace": w.workspace == World.specialID ? "special" : "\(w.workspace)", "floating": w.floating,
                        "focused": w.info.id == windows.world.focused, "visible": frames[w.info.id] != nil,
                        "at": [Int(f.minX), Int(f.minY)], "size": [Int(f.width), Int(f.height)]]
            })
        case "workspaces":
            return json(windows.world.workspaces.values.sorted { $0.id < $1.id }.map { ws -> [String: Any] in
                ["name": ws.id == World.specialID ? "special" : "\(ws.id)", "monitor": Int(ws.monitor), "windows": ws.windows.count,
                 "layout": ws.layoutName, "visible": windows.world.isVisible(ws)]
            })
        default: return "error: unknown command. Try: tessera help"
        }
    }

    // MARK: Panels

    private func host<V: View>(_ view: V, in panel: NSPanel) {
        let h = PanelHostingView(rootView: view)
        // The panel decides the size. Otherwise SwiftUI resizes the window to fit its content.
        h.sizingOptions = []
        panel.contentView = h
    }

    private func setUpOverlays() {
        host(LauncherView(launcher: launcher, model: model), in: launcherPanel)
        host(OverviewView(model: model), in: overviewPanel)
        host(ToastsView(model: model, tray: tray, state: tray.state), in: toastPanel)
        tray.animates = { [weak self] in self?.model.animates ?? false }
        // A window that goes away under the pointer never says that the pointer left.
        tray.onHidden = { [weak self] in self?.toastPanel.orderOut(nil); self?.model.holdsToasts = false }
        host(MapView(model: model) { [weak self] in self?.flyOnMap(to: $0) }, in: mapPanel)
        model.onToasts = { [weak self] in self?.showToasts() }
        model.music.connect(newDock.media)
        model.music.notify = { [weak self] in self?.model.notify($0, $1, symbol: $2) }
        makeDashboard()
        wallpapers = Drawer(edge: .bottom, size: WallpaperStrip.size, keys: true, model: model) { WallpaperStrip(model: model, strip: strip, library: library) }
        session = Drawer(edge: .right, size: SessionView.size, keys: true, model: model) { SessionView(model: model, picture: model.sessionPicture) { [weak self] in self?.session.close() } }
        makeQuickDrawer()
        host(DeskFetch(model: model, pictures: model.fetchPicture), in: deskFetch)
        deskFetch.ignoresMouseEvents = true
        for p in [launcherPanel, overviewPanel] {
            p.acceptsKeys = true
            NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: p, queue: .main) { _ in
                MainActor.assumeIsolated { if !PopMenu.shared.isOpen { self.model.zoomedOut = false; p.orderOut(nil) } }
            }
        }
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            if event.window === self.launcherPanel || self.smallLauncher.owns(event.window) || (self.dockHost.owns(event.window) && self.dockHost.isExpanded) { return self.launcher.key(event) ? nil : event }
            if PopMenu.shared.isOpen { return event }
            if self.wallpapers.owns(event.window) { return self.strip.key(event) ? nil : event }
            if event.keyCode == 53, event.window === self.overviewPanel || self.session.owns(event.window) || self.quick.owns(event.window) || self.dashboard.owns(event.window) { self.closeOverlays(); return nil }
            return event
        }
    }

    private var dashboardEdge: DrawerEdge { store.config.text("dashboard:edge") == "bottom" ? .bottom : .top }

    /// From above, or from below.
    private func makeDashboard() {
        guard dashboard?.edge != dashboardEdge else { return }
        if let old = dashboard {
            old.close()
            // Until it has flowed back.
            after(1) { _ = old.isOpen }
        }
        let media = newDock.media
        dashboard = Drawer(edge: dashboardEdge, size: DashboardView.size, keys: false, types: true, model: model) { DashboardView(model: model, media: media, weather: model.weather, lyrics: model.lyrics) }
        dashboard.onOpen = { [weak self] in
            guard let self else { return }
            self.newDock.startMedia(for: "dashboard")
            self.model.lyrics.resume()
            self.model.weather.refresh(self.model.config)
            self.model.fetchPicture.refresh()
        }
        dashboard.onClose = { [weak self] in
            self?.newDock.stopMedia(for: "dashboard")
            self?.model.lyrics.stop()
            self?.model.notes.save()
            self?.dashboardWatch?.invalidate()
            self?.dashboardWatch = nil
        }
    }

    /// The panel only exists on screen while there's something in it, so it never blocks clicks.
    private func showToasts() {
        if !model.toasts.isEmpty { toastPanel.orderFrontRegardless() }
        tray.show(model.toasts)
    }

    /// A Mac set to hide its menu bar lets our bar have the very top of the screen.
    private var menuBarHides: Bool { UserDefaults.standard.bool(forKey: "_HIHideMenuBar") }

    private struct ScreenLayout { var bar: CGRect; var usable: CGRect; var notch: Bool; /** Everything the frame leaves free, and the part of it that the side menu takes. */ var hole: CGRect; var side: CGRect?; /** What the frame goes around. A dock that isn't one piece with it stands inside. */ var opening: CGRect }

    /// The infinite desktop can have the whole screen to itself.
    private var fills: Bool { model.fillsScreen }
    /// On the Mac's own desktop nothing of Tessera is in the way, apart from the button back.
    private var bare: Bool { !desktopOn && !store.config.bool("desktop:keep_bars") }
    private var showsBar: Bool { store.config.bool("bar:enabled") && !barHidden && !fills && !bare }
    private var isClear: Bool { store.config.text("bar:style") == "clear" }
    private var framed: Bool { store.config.text("bar:style") == "frame" && !barHidden && !fills && !bare }

    /// The side the bar is on. If NewDock is already there, the bar takes the other side.
    private var barSide: DrawerEdge {
        if isClear { return .top }
        switch store.config.text("bar:position") {
        case "top": return .top
        case "right": return newDock.isRunning && newDock.edge == .right ? .left : .right
        default: return newDock.isRunning && newDock.edge == .left ? .right : .left
        }
    }

    private var barSize: CGFloat {
        let c = store.config, extra: CGFloat = isClear ? ClearBar.sound : ["frame", "solid"].contains(c.text("bar:style")) ? 0 : 6
        return barSide == .top ? c.number("bar:height") + extra : c.number("bar:width") + extra * 2
    }

    /// The highest point we may use: the top of the screen, or below the menu bar when that's showing.
    private func top(of screen: NSScreen) -> CGFloat { menuBarHides ? screen.frame.maxY : screen.visibleFrame.maxY }

    /// Where the top bar ends, which is where NewDock may begin.
    private func ceiling(of screen: NSScreen) -> CGFloat {
        let bar = showsBar && barSide == .top ? barSize : 0
        return min(top(of: screen) - bar, screen.frame.maxY - screen.safeAreaInsets.top)
    }

    /// In AppKit coordinates. Everything outside `usable` belongs to the frame, the bar or the dock.
    private func layout(of screen: NSScreen) -> ScreenLayout {
        let full = screen.frame, visible = screen.visibleFrame, side = barSide, bar = showsBar ? barSize : 0
        let edge = framed ? store.config.number("frame:thickness") : 0
        var left = edge, right = edge, bottom = edge, upper = full.maxY - ceiling(of: screen)
        if !(showsBar && side == .top) { upper = max(upper, full.maxY - top(of: screen) + edge) }
        if side == .left { left = max(left, bar) } else if side == .right { right = max(right, bar) }

        // NewDock lives on the main display, and counts as part of the screen's edge.
        /// How far the dock pushes things up without being a part of the frame.
        var dockLift: CGFloat = 0
        var dockBottom: CGFloat = 0
        if newDock.isRunning, !fills, !bare, screen.displayID == NSScreen.screens.first?.displayID {
            let size = newDock.reserved
            switch newDock.edge {
            case .bottom: bottom = max(bottom, size); dockBottom = size
            case .top: upper = full.maxY - ceiling(of: screen) + size
            case .left: left = max(left, size)
            case .right: right = max(right, size)
            }
        }
        if dockHost.reserved > 0, !bare, screen.displayID == NSScreen.screens.first?.displayID, !(newDock.isRunning && newDock.edge == .bottom) {
            bottom = max(bottom, dockHost.reserved)
            if framed, dockHost.merges { dockBottom = dockHost.reserved } else if framed { dockLift = dockHost.reserved - edge }
        }
        // Apple's Dock, for anyone who keeps it.
        left = max(left, visible.minX - full.minX)
        right = max(right, full.maxX - visible.maxX)
        bottom = max(bottom, visible.minY - full.minY)

        let hole = CGRect(x: full.minX + left, y: full.minY + bottom, width: max(full.width - left - right, 300), height: max(full.height - upper - bottom, 200))
        var usable = hole, menu: CGRect?
        let wide = store.config.number("side:width") + SideMenu.gap
        if store.config.bool("side:enabled"), !fills, !bare, screen.displayID == NSScreen.screens.first?.displayID, hole.width - wide > 500 {
            menu = CGRect(x: sideOnRight ? hole.maxX - wide : hole.minX, y: hole.minY + SideMenu.gap, width: wide, height: hole.height - SideMenu.gap * 2)
            if !sideOnRight { usable.origin.x += wide }
            usable.size.width -= wide
        }
        let barFrame: CGRect
        switch side {
        case .right: barFrame = CGRect(x: full.maxX - barSize, y: full.minY + dockBottom, width: barSize, height: ceiling(of: screen) - full.minY - dockBottom)
        case .top, .bottom: barFrame = CGRect(x: full.minX, y: top(of: screen) - barSize, width: full.width, height: barSize)
        case .left: barFrame = CGRect(x: full.minX, y: full.minY + dockBottom, width: barSize, height: ceiling(of: screen) - full.minY - dockBottom)
        }
        return ScreenLayout(bar: barFrame, usable: usable, notch: screen.safeAreaInsets.top > 0 && menuBarHides, hole: hole, side: menu, opening: CGRect(x: hole.minX, y: hole.minY - dockLift, width: hole.width, height: hole.height + dockLift))
    }
    private var sideOnRight: Bool { store.config.text("side:position") == "right" }
    /// Sound and brightness come from the side where neither the bar nor the menu is.
    private var levelsEdge: DrawerEdge {
        if barSide == .top { return store.config.bool("side:enabled") && sideOnRight ? .left : .right }
        return barSide == .right ? .left : .right
    }

    private func currentMonitors() -> [Monitor] {
        NSScreen.screens.map { Monitor(id: $0.displayID, frame: flipped($0.frame), usable: flipped(layout(of: $0).usable),
                                         cover: flipped(CGRect(x: $0.frame.minX, y: $0.frame.minY, width: $0.frame.width, height: $0.frame.height - $0.safeAreaInsets.top))) }
    }

    private func screensChanged() {
        guard running else { return }
        lockScreen.screensChanged()
        backdrop.apply(store.config, on: desktopOn)
        layoutPanels()
        newDock.relayout()
        windows.setMonitors(currentMonitors())
        queueRefresh()
    }

    private func layoutPanels() {
        let all = NSScreen.screens
        for (id, bar) in bars where !all.contains(where: { $0.displayID == id }) {
            bar.close()
            bars[id] = nil
            strips[id]?.place(nil)
            strips[id] = nil
            dockStrips[id]?.place(nil)
            dockStrips[id] = nil
            levelsStrips[id]?.place(nil)
            levelsStrips[id] = nil
        }
        if isClear, showsBar { if clearBar.start(model) { newDock.startMedia(for: "bar") } } else if clearBar.stop() { newDock.stopMedia(for: "bar") }
        makeDashboard()
        let layouts = all.map { (screen: $0, hole: layout(of: $0).opening) }
        frame.layout(layouts, on: framed, color: model.look.theme.base, radius: store.config.number("frame:rounding"), animated: model.animates)
        for s in all {
            let l = layout(of: s), id = s.displayID
            let isNew = bars[id] == nil, bar = bars[id] ?? OverlayPanel(level: .floating)
            bars[id] = bar
            let kind = (isClear ? "clear \(l.notch)" : barSide == .top ? "top \(l.notch)" : "side") + " \(store.config.bool("taskbar:enabled"))"
            if isNew || barKinds[id] != kind {
                barKinds[id] = kind
                if isClear { host(ClearBar(model: model, state: clearBar, media: newDock.media, dock: dockHost.dock, display: id, hasNotch: l.notch), in: bar) }
                else if barSide == .top { host(BarView(model: model, display: id, hasNotch: l.notch, startIcon: startIcon()), in: bar) }
                else { host(SideBarView(model: model, display: id, startIcon: startIcon()), in: bar) }
            }
            bar.setFrame(l.bar, display: true)
            if isNew, model.animates {
                bar.alphaValue = 0
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.7
                    bar.animator().alphaValue = 1
                }
            }
            let isCovered = covered.contains(id), c = store.config
            let strip = strips[id] ?? HoverStrip { [weak self] in self?.openDashboard(on: id) }
            strips[id] = strip
            // From below only while nothing else is always there. The dock keeps the part next to it.
            let below = dashboardEdge == .bottom, floor = l.usable.minY - s.frame.minY, calm = floor < 15
            let reach = below ? CGRect(x: l.usable.midX - 210, y: s.frame.minY, width: 420, height: max(floor, 3)) : full(s, l)
            strip.place(!isCovered && !bare && c.bool("frame:dashboard_hover") && (below ? calm : fills || framed && barSide != .top) ? reach : nil)

            let low = dockStrips[id] ?? HoverStrip { [weak self] in self?.openDock(expanded: false, on: id) }
            dockStrips[id] = low
            // NewDock or the Mac's Dock may be there already.
            let hovers = fills ? c.text("infinite:bar") == "hover" : c.bool("dock:enabled") && c.text("dock:show") == "hover"
            let free = !bare && !(newDock.isRunning && !fills && newDock.edge == .bottom && id == all.first?.displayID) && s.visibleFrame.minY - s.frame.minY < 5
            var edge = CGRect(x: l.usable.midX - 260, y: s.frame.minY, width: 520, height: max(min(floor, 14), 3))
            if below, calm, c.bool("frame:dashboard_hover") {
                // Away from the side menu, so the pointer doesn't cross it.
                let room = max(min(l.usable.width / 2 - 230, 420), 80)
                edge.origin.x = sideOnRight ? l.usable.midX - 230 - room : l.usable.midX + 230
                edge.size.width = room
            }
            low.place(!isCovered && hovers && free ? edge : nil)

            let side = levelsStrips[id] ?? HoverStrip { [weak self] in self?.hoverLevels(on: id) }
            levelsStrips[id] = side
            let onLeft = levelsEdge == .left, reach2 = max(min(onLeft ? l.hole.minX - s.frame.minX : s.frame.maxX - l.hole.maxX, 12), 3)
            let takenByDock = newDock.isRunning && !fills && newDock.edge == (onLeft ? .left : .right) && id == all.first?.displayID
            side.place(!isCovered && !bare && !takenByDock && c.bool("frame:levels_hover") ? CGRect(x: onLeft ? s.frame.minX : s.frame.maxX - reach2, y: l.usable.midY - 170, width: reach2, height: 340) : nil)
        }
        if let main = all.first {
            dockHost.placeBar(main.frame, visible: !bare && !covered.contains(main.displayID))
            sideMenu.show(covered.contains(main.displayID) ? nil : layout(of: main).side, onRight: sideOnRight)
        }
        showPanels()

        guard let main = all.first else { return }
        let area = layout(of: main).usable
        let corner = ToastsView.size
        toastPanel.setFrame(CGRect(x: area.maxX - corner.width, y: area.maxY - corner.height, width: corner.width, height: corner.height), display: true)
        // Catches anything announced before there was a place to show it.
        showToasts()
        let alive = Backdrop.isAlive(store.config) && store.config.text("visualizer:style") == "fetch" && !covered.contains(main.displayID)
        if alive {
            let size = DeskFetch.size
            deskFetch.setFrame(CGRect(x: area.midX - size.width / 2, y: area.minY + 26, width: size.width, height: size.height), display: true)
            model.fetchPicture.refresh()
        }
        set(deskFetch, visible: alive)
        if bare {
            let keys = store.config.binds.last { $0.action == .toggleDesktop }.map { $0.modifiers.symbols + $0.keyName.uppercased() } ?? "", v = main.visibleFrame, size = BackPill.size
            if keys != backKeys { backKeys = keys; host(BackPill(model: model, keys: keys), in: backPill) }
            backPill.setFrame(CGRect(x: v.midX - size.width / 2, y: v.minY + 6, width: size.width, height: size.height), display: true)
        }
        set(backPill, visible: bare)
        // Over the endless desktop there are only windows, unless you want the rest there too.
        let plain = bare || (store.config.bool("desktop:infinite") && desktopOn && !store.config.bool("infinite:extras"))
        let c = plain ? store.config.with("icons:enabled", "false").with("widgets:enabled", "false") : store.config
        widgets.layout(c, in: area, level: deskLevel)
        func local(_ r: CGRect) -> CGRect { CGRect(x: r.minX - main.frame.minX, y: main.frame.maxY - r.maxY, width: r.width, height: r.height) }
        backdrop.icons.apply(c, theme: model.look.theme, size: main.frame.size, area: local(area),
                             blocked: widgets.frames.map { local($0).insetBy(dx: -6, dy: -6) }, scale: main.backingScaleFactor)
        shield.toFront()
    }

    /// The middle of the frame's top edge.
    private func full(_ s: NSScreen, _ l: ScreenLayout) -> CGRect {
        let height = max(s.frame.maxY - l.usable.maxY, 4)
        return CGRect(x: l.usable.midX - 300, y: l.usable.maxY, width: 600, height: min(height, 40))
    }

    private func showPanels() {
        let mine = windows.isAway || windows.isPaused ? [] : windows.world.coveredMonitors
        let now = windows.isPaused ? [] : mine.union(windows.covering.keys)
        if now != covered { coverChanged(now) }
        for (id, bar) in bars { set(bar, visible: showsBar && !covered.contains(id)) }
        shield.place(entersOnClick && !windows.isPaused && !windows.isAway ? NSScreen.screens.filter { !covered.contains($0.displayID) } : [], model: model, habits: boardHabits, fliesBack: !entersOnClick && !windows.isPaused && !windows.isAway)
    }

    private var gameIsOn = false

    /// Everything of ours leaves a display that something else fills, and comes back afterwards.
    private func coverChanged(_ now: Set<UInt32>) {
        let before = covered, main = NSScreen.screens.first?.displayID ?? 0
        covered = now
        for id in now.subtracting(before) { frame.leave(id, animated: model.animates) }
        for id in before.subtracting(now) { frame.comeBack(id) }
        if !now.subtracting(before).isEmpty { closeOverlays() }
        newDock.isCovered = now.contains(main) || fills || bare
        toastPanel.alphaValue = now.contains(main) ? 0 : 1
        gameIsOn = windows.covering.values.contains { Self.isGame($0) }
        input.setCovered(!now.isEmpty, game: gameIsOn && store.config.bool("desktop:game_mode"))
        layoutPanels()
    }

    /// Apps say in their Info.plist whether they're a game. A few popular ones don't.
    private static func isGame(_ pid: pid_t) -> Bool {
        guard let app = NSRunningApplication(processIdentifier: pid) else { return false }
        let id = app.bundleIdentifier?.lowercased() ?? "", path = (app.bundleURL ?? app.executableURL)?.path.lowercased() ?? ""
        if let url = app.bundleURL, let kind = Bundle(url: url)?.object(forInfoDictionaryKey: "LSApplicationCategoryType") as? String, kind.contains("games") { return true }
        return id == "com.roblox.robloxplayer" || path.contains("/steamapps/") || path.contains("minecraft") || (id.isEmpty && app.localizedName == "java")
    }

    private func set(_ p: NSPanel, visible: Bool) {
        if visible, !p.isVisible { p.orderFrontRegardless() } else if !visible, p.isVisible { p.orderOut(nil) }
    }

    /// The display the user is working on.
    private var activeScreen: NSScreen {
        let pointer = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.displayID == windows.world.focusedMonitor }
            ?? NSScreen.screens.first { $0.frame.contains(pointer) } ?? NSScreen.screens[0]
    }

    private func closeOverlays() {
        launcherPanel.orderOut(nil)
        if model.zoomedOut, model.animates {
            // It comes back to its real size while it fades.
            model.zoomedOut = false
            after(0.25) { [weak self] in if self?.model.zoomedOut == false { self?.overviewPanel.orderOut(nil) } }
        } else { model.zoomedOut = false; overviewPanel.orderOut(nil) }
        PopMenu.shared.close()
        guard running else { return }
        dashboard.close()
        session.close()
        quick.close()
        wallpapers.close()
        dockHost.close()
        if smallLauncher.isOpen { smallLauncher.close() }
        levels?.close()
        closePeek()
    }

    private func openDock(expanded: Bool, on display: UInt32? = nil) {
        guard let screen = NSScreen.screens.first(where: { $0.displayID == display }) ?? Optional(activeScreen) else { return }
        // Touching the edge again must not close what the keyboard opened.
        if !dockHost.isOpen { closeOverlays(); newDock.hideFlyouts() }
        dockHost.open(in: layout(of: screen).usable, expanded: expanded)
    }

    private func toggleSmallLauncher() {
        if smallLauncher.isOpen { smallLauncher.close(); return }
        closeOverlays()
        newDock.hideFlyouts()
        smallLauncher.open(in: layout(of: activeScreen).usable, fromTop: barSide == .top)
    }

    private func openLauncher() {
        switch store.config.text("launcher:style") {
        case "newdock" where newDock.isRunning && !newDock.isCovered: closeOverlays(); newDock.toggleStart()
        case "mini": toggleSmallLauncher()
        case "drawer": if dockHost.isOpen, dockHost.isExpanded { closeOverlays() } else { openDock(expanded: true) }
        default: toggleLauncher()
        }
    }

    private func makeQuickDrawer() {
        guard quickEdge != barSide else { return }
        quick?.close()
        quickEdge = barSide
        quick = Drawer(edge: barSide, size: QuickSettingsView.size, keys: true, model: model) { QuickSettingsView(model: model) }
    }

    private func openDashboard(on display: UInt32) {
        guard !dashboard.isOpen, let screen = NSScreen.screens.first(where: { $0.displayID == display }) else { return }
        closeOverlays()
        dashboard.open(in: layout(of: screen).usable, along: 0.5)
        // Closes once the pointer has been in it and left. Opened by keyboard, it stays until then.
        var entered = false, away = 0
        dashboardWatch = every(0.1) { [weak self] in
            guard let self else { return }
            // Including the strip of frame behind it.
            let f = self.dashboard.frame, below: CGFloat = self.dashboard.edge == .bottom ? 80 : 40
            let near = CGRect(x: f.minX - 50, y: f.minY - below, width: f.width + 100, height: f.height + 120)
            if PopMenu.shared.isOpen || self.dashboard.isTyping { entered = true; away = 0; return }
            if near.contains(NSEvent.mouseLocation) || NSEvent.pressedMouseButtons != 0 { entered = true; away = 0; return }
            // Slipping off the edge for a moment isn't leaving.
            away += 1
            if entered, away > 7 { self.dashboard.close() }
        }
    }

    private func toggleDashboard() { if dashboard.isOpen { dashboard.close() } else { openDashboard(on: activeScreen.displayID) } }

    private func showWeather() {
        if dashboard.isOpen, model.dashboardTab == "weather" { dashboard.close(); return }
        model.dashboardTab = "weather"
        openDashboard(on: activeScreen.displayID)
    }

    private func toggleNotes(typing: Bool = true) {
        if dashboard.isOpen, model.dashboardTab == "notes" { dashboard.close(); return }
        model.dashboardTab = "notes"
        openDashboard(on: activeScreen.displayID)
        // Once it's out, so the cursor doesn't pull at it on the way.
        guard typing else { return }
        after(0.2) { [weak self] in if self?.dashboard.isOpen == true, self?.model.dashboardTab == "notes" { self?.model.typeInDashboard() } }
    }

    /// Once a day, what has to be done by today.
    private func remindOfToday() {
        let today = Day(), key = "notesRemindedOn", due = model.notes.book.due(today: today)
        guard running, store.config.bool("notes:remind"), !due.isEmpty, UserDefaults.standard.string(forKey: key) != today.description else { return }
        UserDefaults.standard.set(today.description, forKey: key)
        model.notify("For today", due.prefix(3).joined(separator: "\n") + (due.count > 3 ? "\n+\(due.count - 3)" : ""), symbol: "calendar.badge.exclamationmark")
    }

    private func addTodo(_ text: String) {
        guard model.notes.book.add(text) > 0 else { return }
        let new = model.notes.book.todos[0]
        model.notify("Added to your to-dos", new.text + (new.day.map { "\n" + DayBox.words($0, Day()) } ?? ""), symbol: "checkmark.circle")
    }

    private func toggleSession() {
        if session.isOpen { session.close(); return }
        closeOverlays()
        model.sessionPicture.refresh()
        session.open(in: layout(of: activeScreen).hole, along: 0.5)
    }

    private func toggleLauncher() {
        if launcherPanel.isVisible { closeOverlays(); return }
        closeOverlays()
        launcher.prepare()
        let a = layout(of: activeScreen).usable
        let size = CGSize(width: min(680, a.width - 40), height: min(540, a.height - 40))
        launcherPanel.setFrame(CGRect(x: a.midX - size.width / 2, y: a.midY - size.height / 2 + a.height * 0.04, width: size.width, height: size.height), display: true)
        launcherPanel.makeKeyAndOrderFront(nil)
        focusSearchField(in: launcherPanel)
    }

    /// Puts the cursor in the search box. On the first opening SwiftUI needs a moment to create it.
    private func focusSearchField(in panel: OverlayPanel, attempts: Int = 5) {
        func find(_ view: NSView?) -> NSTextField? {
            guard let view else { return nil }
            if let field = view as? NSTextField, field.isEditable { return field }
            for child in view.subviews { if let field = find(child) { return field } }
            return nil
        }
        guard panel.isVisible else { return }
        if let field = find(panel.contentView) { panel.makeFirstResponder(field) }
        else if attempts > 0 { after(0.03) { [weak self] in self?.focusSearchField(in: panel, attempts: attempts - 1) } }
    }

    private func toggleQuickSettings() {
        if quick.isOpen { quick.close(); return }
        closeOverlays()
        makeQuickDrawer()
        quick.open(in: layout(of: activeScreen).hole, along: barSide == .top ? 1 : 0)
    }

    private func toggleOverview() {
        if shield.isOpen { closeOverlays(); shield.seeEverything(); return }
        if overviewPanel.isVisible { closeOverlays(); return }
        closeOverlays()
        if store.config.bool("desktop:infinite") { refreshMap(); model.set(\.showsMap, false); mapPanel.orderOut(nil); model.zoomedOut = true }
        overviewPanel.setFrame(activeScreen.frame, display: true)
        overviewPanel.makeKeyAndOrderFront(nil)
    }

    private func window<V: View>(title: String, content: V) -> NSWindow {
        let w = NSWindow(contentViewController: NSHostingController(rootView: content))
        w.title = title
        w.styleMask = [.titled, .closable]
        w.isReleasedWhenClosed = false
        return w
    }

    private func present(_ w: NSWindow) {
        NSApp.activate(ignoringOtherApps: true)
        w.level = .floating
        w.center()
        w.makeKeyAndOrderFront(nil)
    }

    private var thisMac: ThisMac?, lyricsEditor: LyricsEditor?
    /// Settings and the lyrics window float, so these don't open under them.
    private func openThisMac() {
        closeOverlays()
        newDock.hideFlyouts()
        settingsWindow?.close()
        let t = thisMac ?? ThisMac(model)
        thisMac = t
        t.open()
    }
    private func editLyrics() {
        closeOverlays()
        newDock.hideFlyouts()
        settingsWindow?.close()
        let e = lyricsEditor ?? LyricsEditor(model, newDock.media) { [weak self] on in if on { self?.newDock.startMedia(for: "editor") } else { self?.newDock.stopMedia(for: "editor") } }
        lyricsEditor = e
        e.open()
    }

    /// While they're off, the way to them is the switch that turns them on.
    private func openTool(_ id: String) {
        guard store.config.bool("dev:enabled") else { openSettings(tab: "developer"); return }
        closeOverlays()
        newDock.hideFlyouts()
        // It floats, so it would cover the tool.
        settingsWindow?.close()
        usedTools = true
        devTools.open(id)
    }

    private func openSettings(tab: String? = nil) {
        closeOverlays()
        newDock.hideFlyouts()
        if let tab { model.settingsTab = tab }
        let isNew = settingsWindow == nil
        let w = settingsWindow ?? PlainWindow(size: SettingsView.size, content: PanelHostingView(rootView: SettingsView(model: model, library: library, configPath: store.url.path, dock: newDock.settingsView(), wifi: wifi, bluetooth: bluetooth, audio: audio, permissions: permissions, updater: updater, close: { [weak self] in self?.settingsWindow?.close() })))
        settingsWindow = w
        if isNew {
            w.title = "Tessera Settings"
            w.minSize = CGSize(width: 860, height: 540)
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.wifi.stop(); self?.bluetooth.stop(); self?.audio.stop(); self?.permissions.stop(); self?.model.settingsTab = "home" }
            }
        } else if !w.isVisible {
            // Closing the window stopped its page from looking for devices.
            switch model.settingsTab {
            case "network": wifi.start()
            case "bluetooth": bluetooth.start()
            case "audio": audio.start()
            case "privacy": permissions.start()
            case "about": checkParts()
            default: break
            }
        }
        dress(w)
        if w.isVisible { NSApp.activate(ignoringOtherApps: true); w.makeKeyAndOrderFront(nil) } else { present(w) }
    }

    /// Menus and text fields in the window follow the theme too.
    private func dress(_ w: NSWindow) {
        w.appearance = NSAppearance(named: model.look.theme.isLight ? .aqua : .darkAqua)
    }

    // MARK: Feeding the views

    private func queueRefresh() {
        guard !refreshQueued else { return }
        refreshQueued = true
        DispatchQueue.main.async { MainActor.assumeIsolated { self.refreshQueued = false; self.refresh() } }
    }

    private func refresh() {
        let world = windows.world, always = Int(store.config.number("bar:workspaces"))
        var lists: [UInt32: [WorkspaceItem]] = [:]
        for m in world.monitors {
            var ids = Set(world.workspaces.values.filter { $0.id > 0 && $0.monitor == m.id && !$0.windows.isEmpty }.map(\.id))
            ids.insert(m.workspace)
            // Empty numbered workspaces open on whichever display is focused, so the first display lists them.
            if m.id == world.monitors.first?.id { ids.formUnion((1...always).filter { n in world.workspaces[n].map { $0.monitor == m.id } ?? true }) }
            lists[m.id] = ids.sorted().map { n in
                let inside = world.workspaces[n]?.windows ?? []
                var apps: [BarApp] = []
                for w in inside {
                    guard let i = world.windows[w]?.info, apps.count < (world.windows.count > 10 ? 2 : 4), !apps.contains(where: { $0.pid == i.pid }) else { continue }
                    apps.append(BarApp(id: w, pid: i.pid, name: i.app, symbol: AppSymbol.name(bundleID: i.bundleID, app: i.app)))
                }
                return WorkspaceItem(id: n, active: n == m.workspace, occupied: !inside.isEmpty, apps: apps)
            }
        }
        model.set(\.workspaces, lists)
        let focused = world.focused.flatMap { world.windows[$0] }
        model.set(\.title, focused.map { $0.info.title.isEmpty ? $0.info.app : $0.info.title } ?? "")
        model.set(\.focusedPid, focused?.info.pid)
        model.set(\.focusedWindow, focused?.info.id)
        model.set(\.focusedSymbol, focused.map { AppSymbol.name(bundleID: $0.info.bundleID, app: $0.info.app) } ?? "macwindow")
        model.set(\.layoutName, world.activeWorkspace?.layoutName ?? "dwindle")
        model.set(\.away, windows.isAway)
        if model.showsMap || model.zoomedOut { refreshMap() }

        showPanels()
    }

    private func overviewContent() -> [(id: Int, active: Bool, windows: [MiniWindow])] {
        let world = windows.world
        let visible = Set(world.monitors.map(\.workspace))
        let occupied = world.workspaces.values.filter { $0.id > 0 && !$0.windows.isEmpty }.map(\.id)
        let ids = Set(occupied).union(visible)
        // One empty card at the end, to drag a window into.
        let free = (1...99).first { !ids.contains($0) }
        return ids.union(free.map { [$0] } ?? []).sorted().map { id in
            guard let ws = world.workspaces[id], let m = world.monitors.first(where: { $0.id == ws.monitor }) else { return (id, false, []) }
            let frames = world.frames(of: ws)
            // On the infinite desktop, windows outside the screen count too.
            let all = world.settings.infinite ? frames.values.reduce(m.usable) { $0.union($1) } : m.usable
            let minis = ws.windows.compactMap { w -> MiniWindow? in
                guard let f = frames[w], let info = world.windows[w]?.info else { return nil }
                return MiniWindow(id: w, title: info.title.isEmpty ? info.app : info.title, pid: info.pid,
                                  rect: CGRect(x: (f.minX - all.minX) / all.width, y: (f.minY - all.minY) / all.height,
                                               width: f.width / all.width, height: f.height / all.height))
            }
            return (id, visible.contains(id), minis)
        }
    }

    private func toggleInfinite() {
        let on = !store.config.bool("desktop:infinite")
        setOptions([("desktop:infinite", on ? "true" : "false")])
        if on {
            model.notify("Infinite desktop", entersOnClick ? "Turn the mouse wheel or pinch to make apps bigger or smaller. Click one to go into it, drag it somewhere else, or drag an empty place to move around. ⌥I leaves." : "Drag an empty place or scroll on the desktop to move around, or hold ⌥ and scroll anywhere. ⌥O brings you back to the start.", symbol: "infinity")
            showMap()
        }
    }

    private func startReadings() {
        let reader = SystemReader(), queue = DispatchQueue(label: "dev.tessera.readings", qos: .utility)
        let read: @MainActor () -> Void = { [weak self] in
            queue.async {
                let sample = reader.read(), volume = Volume.level, muted = Volume.muted
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard let m = self?.model else { return }
                        m.set(\.system, sample)
                        m.cpuHistory = Array(m.cpuHistory.dropFirst()) + [sample.cpu]
                        m.set(\.volume, volume)
                        m.set(\.muted, muted)
                    }
                }
            }
        }
        read()
        every(2, read)
        every(1) { [weak self] in
            guard let self else { return }
            let now = Date()
            if !Calendar.current.isDate(now, equalTo: self.model.now, toGranularity: .minute) { self.model.now = now }
        }
    }
}
