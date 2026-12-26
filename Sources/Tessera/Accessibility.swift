import AppKit
import ApplicationServices
import ColorSync
import CoreGraphics
import Darwin
import TesseraCore

/// Functions macOS has but doesn't document. Every serious Mac tiling manager relies on the first one.
/// They're looked up at run time, so a missing one is handled instead of crashing at launch.
enum Private {
    private static func symbol<T>(_ name: String, as type: T.Type) -> T? {
        guard let p = dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) else { return nil }
        return unsafeBitCast(p, to: type)
    }

    private typealias GetWindow = @convention(c) (AXUIElement, UnsafeMutablePointer<UInt32>) -> Int32
    private typealias MainConnection = @convention(c) () -> Int32
    private typealias CurrentSpace = @convention(c) (Int32, CFString) -> UInt64

    private typealias WindowBounds = @convention(c) (Int32, UInt32, UnsafeMutablePointer<CGRect>) -> Int32
    private static let windowBounds = symbol("CGSGetWindowBounds", as: WindowBounds.self) ?? symbol("SLSGetWindowBounds", as: WindowBounds.self)

    private static let getWindow = symbol("_AXUIElementGetWindow", as: GetWindow.self)
    private static let mainConnection = symbol("CGSMainConnectionID", as: MainConnection.self)
    private static let currentSpace = symbol("CGSManagedDisplayGetCurrentSpace", as: CurrentSpace.self)

    static var canIdentifyWindows: Bool { getWindow != nil }

    static func windowID(_ element: AXUIElement) -> WindowID? {
        var id: UInt32 = 0
        guard let getWindow, getWindow(element, &id) == 0, id != 0 else { return nil }
        return id
    }

    /// Where a window is right now, straight from the window server. Takes microseconds, unlike asking the app.
    static func bounds(of id: WindowID) -> CGRect? {
        var r = CGRect.zero
        if let mainConnection, let windowBounds { return windowBounds(mainConnection(), id, &r) == 0 ? r : nil }
        let list = CGWindowListCopyWindowInfo([.optionIncludingWindow], id) as? [[String: Any]]
        return (list?.first?["kCGWindowBounds"] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0 as CFDictionary) }
    }

    /// Which Space a display is showing, or nil when that can't be determined.
    static func space(of display: UInt32) -> UInt64? {
        guard let mainConnection, let currentSpace,
              let uuid = CGDisplayCreateUUIDFromDisplayID(display)?.takeRetainedValue(),
              let name = CFUUIDCreateString(nil, uuid) else { return nil }
        let id = currentSpace(mainConnection(), name)
        return id == 0 ? nil : id
    }
}

enum AX {
    static func value(_ e: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, attribute as CFString, &v) == .success ? v : nil
    }

    static func string(_ e: AXUIElement, _ a: String) -> String? { value(e, a) as? String }
    static func bool(_ e: AXUIElement, _ a: String) -> Bool { (value(e, a) as? Bool) ?? false }

    static func element(_ e: AXUIElement, _ a: String) -> AXUIElement? {
        guard let v = value(e, a), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return (v as! AXUIElement)
    }

    static func frame(_ e: AXUIElement) -> CGRect? {
        guard let p = value(e, "AXPosition"), let s = value(e, "AXSize"),
              CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(p as! AXValue, .cgPoint, &origin), AXValueGetValue(s as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: origin, size: size)
    }

    static func set(_ e: AXUIElement, _ a: String, _ v: CFTypeRef) { AXUIElementSetAttributeValue(e, a as CFString, v) }

    static func setPosition(_ e: AXUIElement, _ p: CGPoint) {
        var p = p
        if let v = AXValueCreate(.cgPoint, &p) { set(e, "AXPosition", v) }
    }

    static func setSize(_ e: AXUIElement, _ s: CGSize) {
        var s = s
        if let v = AXValueCreate(.cgSize, &s) { set(e, "AXSize", v) }
    }

    static func canSet(_ e: AXUIElement, _ a: String) -> Bool {
        var yes = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(e, a as CFString, &yes) == .success && yes.boolValue
    }
}

/// One window as seen in a scan.
struct SeenWindow: @unchecked Sendable {
    var info: WindowInfo
    var element: AXUIElement
}

/// Talks to one app. Accessibility calls wait for the other app to answer, so each app gets its own
/// queue: one that hangs can't freeze the shell or the others.
final class AppProxy: @unchecked Sendable {
    let pid: pid_t
    let name: String
    let bundleID: String
    let element: AXUIElement
    let queue: DispatchQueue

    // Only touched on `queue`.
    private var observer: AXObserver?
    private var tileable: [WindowID: Bool] = [:]
    private var watched: Set<WindowID> = []
    private var enhancedChecked = false

    /// Called on the main thread whenever something about an app's windows changes.
    nonisolated(unsafe) static var onEvent: (() -> Void)?
    /// A window is being moved or resized.
    nonisolated(unsafe) static var onMotion: (() -> Void)?

    init(_ app: NSRunningApplication) {
        pid = app.processIdentifier
        name = app.localizedName ?? "App"
        bundleID = app.bundleIdentifier ?? ""
        element = AXUIElementCreateApplication(pid)
        queue = DispatchQueue(label: "dev.tessera.app.\(pid)", qos: .userInteractive)
        AXUIElementSetMessagingTimeout(element, 0.5)
    }

    private static let callback: AXObserverCallback = { _, _, name, _ in
        let name = name as String, motion = name == "AXWindowMoved" || name == "AXWindowResized"
        DispatchQueue.main.async { if motion { AppProxy.onMotion?() } else { AppProxy.onEvent?() } }
    }

    private func startObserving() {
        var o: AXObserver?
        guard AXObserverCreate(pid, Self.callback, &o) == .success, let o else { return }
        var accepted = false
        for n in ["AXWindowCreated", "AXFocusedWindowChanged", "AXWindowMiniaturized", "AXWindowDeminiaturized", "AXWindowMoved", "AXWindowResized"] {
            if AXObserverAddNotification(o, element, n as CFString, nil) == .success { accepted = true }
        }
        // An app that's still launching refuses; the next scan tries again.
        guard accepted else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(o), .commonModes)
        observer = o
    }

    func stop() {
        queue.async { [self] in
            if let observer { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes) }
            observer = nil
        }
    }

    struct Snapshot: @unchecked Sendable {
        var windows: [SeenWindow] = []
        var focused: WindowID?
        /// In a macOS full-screen Space of their own.
        var fullScreen: [SeenWindow] = []
    }

    /// Must run on `queue`. Returns nil if the app didn't answer, in which case the last answer still stands.
    func snapshot(onScreen: [WindowID: CGRect]) -> Snapshot? {
        if observer == nil { startObserving() }
        var raw: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(element, "AXWindows" as CFString, &raw)
        // Without the permission nothing is known, which isn't the same as no windows.
        if error == .cannotComplete || error == .apiDisabled { return nil }
        var out = Snapshot()
        for e in (raw as? [AXUIElement]) ?? [] {
            guard let id = Private.windowID(e), let frame = onScreen[id], frame.width > 60 && frame.height > 40 || AppController.ownIDs.contains(bundleID) else { continue }
            let subrole = AX.string(e, "AXSubrole") ?? ""
            guard ["AXStandardWindow", "AXDialog", "AXFloatingWindow", "AXSystemDialog"].contains(subrole) else { continue }
            if AX.bool(e, "AXMinimized") { continue }
            if AX.bool(e, "AXFullScreen") {
                out.fullScreen.append(SeenWindow(info: WindowInfo(id: id, pid: pid, app: name, bundleID: bundleID, title: "", frame: frame, tileable: true), element: e))
                continue
            }
            let tiles = tileable[id] ?? (subrole == "AXStandardWindow" && AX.canSet(e, "AXSize")
                && (AX.element(e, "AXZoomButton") != nil || AppController.ownIDs.contains(bundleID)))
            tileable[id] = tiles
            if let observer, watched.insert(id).inserted {
                AXObserverAddNotification(observer, e, "AXUIElementDestroyed" as CFString, nil)
            }
            let info = WindowInfo(id: id, pid: pid, app: name, bundleID: bundleID,
                                  title: AX.string(e, "AXTitle") ?? "", frame: frame, tileable: tiles)
            out.windows.append(SeenWindow(info: info, element: e))
        }
        out.focused = AX.element(element, "AXFocusedWindow").flatMap(Private.windowID)
        let seen = Set(out.windows.map(\.info.id))
        tileable = tileable.filter { seen.contains($0.key) }
        watched.formIntersection(seen)
        return out
    }

    /// Must run on `queue`. Returns where the window really ended up when settling.
    func place(_ e: AXUIElement, at r: CGRect, step: Mover.Step) -> CGRect? {
        if !enhancedChecked {
            // Assistive mode makes Chrome and Electron animate every move by themselves, which fights ours.
            enhancedChecked = true
            if AX.bool(element, "AXEnhancedUserInterface") { AX.set(element, "AXEnhancedUserInterface", kCFBooleanFalse) }
        }
        switch step {
        case .move:
            AX.setPosition(e, r.origin)
            return nil
        case .resize:
            AX.setPosition(e, r.origin)
            AX.setSize(e, r.size)
            return nil
        case .settle:
            // macOS limits the size to what fits at the current position, hence size, position, size.
            AX.setSize(e, r.size)
            AX.setPosition(e, r.origin)
            AX.setSize(e, r.size)
            return AX.frame(e)
        }
    }
}
