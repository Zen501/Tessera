import AppKit
import ApplicationServices
import Combine
import Darwin
import LocalAuthentication
import OpenDirectory
import SwiftUI
import TesseraCore

/// Apple's own lock screen.
enum MacLock {
    private typealias Lock = @convention(c) () -> Int32
    static func now() {
        // What the Apple menu's Lock Screen does. Without it, turning the screen off locks too, if that's how the Mac is set.
        if let h = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/Current/login", RTLD_LAZY), let f = dlsym(h, "SACLockScreenImmediate") {
            _ = unsafeBitCast(f, to: Lock.self)()
        } else { Power.screenOff() }
    }

    static var isOn: Bool {
        ((CGSessionCopyCurrentDictionary() as NSDictionary?)?["CGSSessionScreenIsLocked"] as? NSNumber)?.boolValue ?? false
    }
}

/// If Tessera ends while its lock screen is up, however that happens, Apple's takes over.
/// A copy of the program waits at the other end of a pipe. The pipe closing without a word first means something went wrong.
final class LockGuard {
    static let command = "lock-guard"
    private var pipe: Pipe?

    func start() {
        guard pipe == nil, let me = Bundle.main.executableURL else { return }
        let p = Process(), line = Pipe()
        p.executableURL = me
        p.arguments = [Self.command]
        p.standardInput = line
        do { try p.run(); pipe = line } catch { NSLog("Tessera: the lock guard didn't start: \(error)") }
        // The reading end belongs to the guard alone.
        try? line.fileHandleForReading.close()
    }

    func stop() {
        guard let pipe else { return }
        try? pipe.fileHandleForWriting.write(contentsOf: Data([1]))
        try? pipe.fileHandleForWriting.close()
        self.pipe = nil
    }

    /// The other side: what the copy runs.
    static func run() -> Int32 {
        for s in [SIGINT, SIGHUP, SIGTERM] { signal(s, SIG_IGN) }
        if FileHandle.standardInput.readDataToEndOfFile().isEmpty { MacLock.now() }
        return 0
    }
}

/// Checks the password of the Mac's user with macOS itself. It's only ever in memory, and only until the answer comes.
enum Account {
    enum Answer: Sendable { case right, wrong, failed(String) }

    private static func record() throws -> ODRecord {
        let node = try ODNode(session: ODSession.default(), type: ODNodeType(kODNodeTypeAuthentication))
        return try node.record(withRecordType: kODRecordTypeUsers, name: NSUserName(), attributes: nil)
    }

    static func check(_ password: String) -> Answer {
        do {
            try record().verifyPassword(password)
            return .right
        } catch {
            let e = error as NSError
            // 5000 to 5099 are about the password itself.
            return (5000..<5100).contains(e.code) ? .wrong : .failed(e.localizedDescription)
        }
    }

    static func picture() -> NSImage? {
        guard let data = try? record().values(forAttribute: kODAttributeTypeJPEGPhoto).first as? Data else { return nil }
        return NSImage(data: data)
    }
}

/// Keys like ⌘Space and ⌘Tab belong to macOS, and have to be switched off while the screen is locked.
/// Looked up at run time, so nothing breaks if a macOS version drops it.
@MainActor
private enum SystemKeys {
    private typealias Push = @convention(c) (UInt32) -> UnsafeMutableRawPointer?
    private typealias Pop = @convention(c) (UnsafeMutableRawPointer?) -> Void
    private static var token: UnsafeMutableRawPointer?

    private static func symbol<T>(_ name: String, _ type: T.Type) -> T? {
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), name).map { unsafeBitCast($0, to: type) }
    }
    static func off() { if token == nil { token = symbol("PushSymbolicHotKeyMode", Push.self)?(1) } }
    static func on() { if let t = token { symbol("PopSymbolicHotKeyMode", Pop.self)?(t); token = nil } }
}

/// A panel that can have the keyboard even when macOS keeps another app in front, so a password
/// never ends up in whatever was open before.
private final class LockWindow: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ r: NSRect, to screen: NSScreen?) -> NSRect { r }
    // Nothing closes, hides or quits from here.
    override func performKeyEquivalent(with event: NSEvent) -> Bool { event.modifierFlags.contains(.command) ? true : super.performKeyEquivalent(with: event) }
    override func cancelOperation(_ sender: Any?) {}
}

@MainActor
final class LockState: ObservableObject {
    @Published var shown = false
    @Published var password = ""
    @Published var checking = false
    @Published var message: String?
    /// Goes up with every wrong password, which shakes the field.
    @Published var shakes = 0
    @Published var wait = 0
    @Published var offersMac = false
    @Published var picture: NSImage?
    @Published var focus = 0
    /// How full the disk is, 0...1.
    @Published var disk = 0.0
    /// Shows the fingerprint when Touch ID is listening.
    @Published var touch: LAContext?
    let dino = DinoPlay()
    var submit: () -> Void = {}
    var useMac: () -> Void = {}
}

@MainActor
final class LockScreen {
    private let model: ShellModel
    private let state = LockState()
    private var windows: [LockWindow] = []
    private var rules = LockRules(now: 0, automatic: false, grace: 0)
    private let guardian = LockGuard()
    private var watch: Timer?
    private var monitor: Any?
    private var previousApp: NSRunningApplication?
    private var sawMacLock = false
    private var startPointer = CGPoint.zero
    private var askedAt = -10.0
    private(set) var isLocked = false
    var onChange: (Bool) -> Void = { _ in }
    var media: () -> AnyView = { AnyView(EmptyView()) }
    var wallpaper: (NSScreen) -> Wallpaper = { _ in Wallpaper(kind: .animated("aurora")) }

    init(model: ShellModel) {
        self.model = model
        state.submit = { [weak self] in self?.submit() }
        state.useMac = { MacLock.now() }
    }

    private var now: Double { ProcessInfo.processInfo.systemUptime }

    func lock(automatic: Bool) {
        guard !isLocked else { return }
        isLocked = true
        rules = LockRules(now: now, automatic: automatic, grace: Double(model.config.number("lock:grace")))
        startPointer = NSEvent.mouseLocation
        sawMacLock = false
        state.password = ""
        state.message = nil
        state.wait = 0
        state.checking = false
        state.offersMac = false
        state.disk = About.disk
        state.dino.hasSound = model.config.bool("lock:game_sound")
        guardian.start()
        previousApp = NSWorkspace.shared.frontmostApplication
        if state.picture == nil {
            DispatchQueue.global(qos: .utility).async {
                let p = UncheckedBox(Account.picture())
                DispatchQueue.main.async { MainActor.assumeIsolated { self.state.picture = p.value } }
            }
        }
        onChange(true)
        build()
        hold()
        SystemKeys.off()
        after(0.02) { [weak self] in self?.reveal() }
        listen()
        model.weather.refresh(model.config)
        model.fetchPicture.refresh()
        model.lockPicture.refresh()
        model.facePicture.refresh()
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .keyDown, .keyUp, .leftMouseDown]) { [weak self] e in
            MainActor.assumeIsolated { self?.touched(e) == true } ? nil : e
        }
        watch = every(0.25) { [weak self] in self?.check() }
    }

    private func reveal() {
        withAnimation(model.animates ? .spring(response: 0.6, dampingFraction: 0.82) : nil) { state.shown = true }
        state.focus += 1
    }

    /// One window per display. The main one has everything; the others only the time.
    private func build() {
        let old = windows
        windows = NSScreen.screens.enumerated().map { i, screen in
            let w = LockWindow(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            w.level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()))
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            w.isReleasedWhenClosed = false
            w.hidesOnDeactivate = false
            w.animationBehavior = .none
            w.backgroundColor = model.look.theme.base
            w.acceptsMouseMovedEvents = true
            let back = LockBackground(frame: CGRect(origin: .zero, size: screen.frame.size))
            w.contentView = back
            var paper = wallpaper(screen)
            paper.blur = 40
            back.show(model.config.text("lock:background") == "wallpaper" ? paper : nil, theme: model.look.theme)
            let host = NSHostingView(rootView: LockView(model: model, state: state, center: model.weather, lockPicture: model.lockPicture, facePicture: model.facePicture, main: i == 0, media: i == 0 && model.config.bool("lock:media") ? media() : nil))
            host.sizingOptions = []
            host.frame = back.bounds
            host.autoresizingMask = [.width, .height]
            back.addSubview(host)
            w.setFrame(screen.frame, display: true)
            // Solid at once: the desktop must not show through while the rest fades in.
            w.orderFrontRegardless()
            return w
        }
        old.forEach { $0.close() }
        windows.first?.makeKeyAndOrderFront(nil)
    }

    func screensChanged() {
        guard isLocked else { return }
        build()
        hold()
        state.focus += 1
    }

    /// Takes the keyboard, and keeps the app switcher, Force Quit and the rest away.
    private func hold() {
        windows.first?.makeKeyAndOrderFront(nil)
        if !NSApp.isActive, now - askedAt > 1 {
            askedAt = now
            NSApp.activate(ignoringOtherApps: true)
            // macOS may ignore that when nobody clicked. Accessibility gets a say as well.
            DispatchQueue.global(qos: .userInteractive).async { AX.set(AXUIElementCreateApplication(getpid()), "AXFrontmost", kCFBooleanTrue) }
        }
        let wanted: NSApplication.PresentationOptions = [.hideDock, .hideMenuBar, .disableAppleMenu, .disableProcessSwitching, .disableForceQuit, .disableSessionTermination, .disableHideApplication]
        if NSApp.presentationOptions != wanted { NSApp.presentationOptions = wanted }
    }

    /// Four times a second: is everything still as it should be?
    private func check() {
        guard isLocked else { return }
        let mac = MacLock.isOn
        if mac { sawMacLock = true; return }
        // Whoever got past Apple's lock screen has already shown who they are.
        if sawMacLock { unlock(); return }
        let lostKeys = windows.first?.isKeyWindow != true
        if lostKeys || !NSApp.isActive { hold() }
        if lostKeys { state.focus += 1 }
        for w in windows where !w.isVisible || !w.isOnActiveSpace { w.orderFrontRegardless() }
        let wait = Int(rules.wait(now: now).rounded(.up))
        if wait != state.wait {
            state.wait = wait
            if wait == 0 { state.message = nil; state.focus += 1 }
        }
    }

    /// Right after an automatic lock, moving is enough to get back. Returns true to swallow the event.
    private func touched(_ e: NSEvent) -> Bool {
        if e.type == .keyUp { return state.dino.key(e) }
        if rules.opensFreely(now: now) {
            let p = NSEvent.mouseLocation
            // A trembling desk doesn't count.
            if e.type != .mouseMoved || hypot(p.x - startPointer.x, p.y - startPointer.y) > 12 { unlock(); return true }
        } else if e.type == .keyDown, state.dino.key(e) { return true
        } else if e.type == .keyDown, e.keyCode == 53 { state.password = ""; return true }
        if state.touch == nil, e.type != .mouseMoved { listen() }
        return false
    }

    // MARK: Getting back in

    private func submit() {
        guard isLocked, !state.checking, rules.wait(now: now) == 0 else { return }
        let typed = state.password
        state.checking = true
        state.message = nil
        DispatchQueue.global(qos: .userInitiated).async {
            let answer = Account.check(typed)
            DispatchQueue.main.async { MainActor.assumeIsolated { self.answered(answer, empty: typed.isEmpty) } }
        }
    }

    private func answered(_ a: Account.Answer, empty: Bool) {
        guard isLocked else { return }
        state.checking = false
        state.password = ""
        // The field was off while checking, which took the cursor out of it.
        state.focus += 1
        switch a {
        case .right: unlock()
        case .wrong:
            if empty { return }
            rules.failed(now: now)
            state.wait = Int(rules.wait(now: now).rounded(.up))
            state.message = "That's not the password"
            state.offersMac = rules.failures >= 3
            withAnimation(.linear(duration: 0.4)) { state.shakes += 1 }
        case .failed(let why):
            // Never leave anyone stuck behind a screen that can't check passwords.
            state.message = why
            state.offersMac = true
        }
    }

    /// Touch ID, shown inside our own window.
    private func listen() {
        guard isLocked, state.touch == nil, model.config.bool("lock:touch_id") else { return }
        let c = LAContext()
        guard c.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) else { return }
        state.touch = c
        // The view that shows the fingerprint has to exist before the question is asked.
        after(0.5) { [weak self] in
            guard let self, self.isLocked, self.state.touch === c else { return }
            c.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: L("unlock Tessera")) { ok, _ in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard self.isLocked, self.state.touch === c else { return }
                        self.state.touch = nil
                        if ok { self.unlock() }
                    }
                }
            }
        }
    }

    private func unlock() {
        guard isLocked else { return }
        isLocked = false
        state.touch?.invalidate()
        state.touch = nil
        state.password = ""
        state.dino.stop()
        watch?.invalidate()
        watch = nil
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        guardian.stop()
        SystemKeys.on()
        NSApp.presentationOptions = []
        withAnimation(model.animates ? .easeIn(duration: 0.28) : nil) { state.shown = false }
        let closing = windows
        windows = []
        NSAnimationContext.runAnimationGroup { c in
            c.duration = model.animates ? 0.4 : 0
            for w in closing { w.animator().alphaValue = 0 }
        }
        after(0.45) { closing.forEach { $0.close() } }
        previousApp?.activate()
        previousApp = nil
        onChange(false)
    }
}

/// The wallpaper, blurred and tinted, or just the theme's colour.
private final class LockBackground: NSView {
    private let wallpaper = WallpaperView(frame: .zero)

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        wallpaper.frame = bounds
        wallpaper.autoresizingMask = [.width, .height]
        addSubview(wallpaper)
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    func show(_ w: Wallpaper?, theme: Theme) {
        layer?.backgroundColor = theme.base.cgColor
        guard let w else { wallpaper.isHidden = true; return }
        wallpaper.show(w, theme: theme, name: "lock")
        var still = false
        if case .picture = w.kind { still = true }
        // Pictures are blurred once, beforehand. Anything that moves is seen through frosted glass.
        if !still {
            let glass = NSVisualEffectView(frame: bounds)
            glass.material = .fullScreenUI
            glass.blendingMode = .withinWindow
            glass.state = .active
            glass.autoresizingMask = [.width, .height]
            addSubview(glass)
        }
        let veil = NSView(frame: bounds)
        veil.wantsLayer = true
        veil.autoresizingMask = [.width, .height]
        veil.layer?.backgroundColor = theme.base.withAlphaComponent(0.2).cgColor
        addSubview(veil)
    }
}
