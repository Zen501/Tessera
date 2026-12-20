import AppKit
import Combine
import CoreGraphics
import SwiftUI
import TesseraCore
import UniformTypeIdentifiers

struct WorkspaceItem: Identifiable, Equatable {
    var id: Int
    var active: Bool
    var occupied: Bool
    var apps: [BarApp] = []
}

/// One app in a workspace, as the bar shows it.
struct BarApp: Identifiable, Equatable {
    /// The window to go to.
    var id: WindowID
    var pid: pid_t
    var name: String
    var symbol: String
}

struct MiniWindow: Identifiable, Equatable {
    var id: WindowID
    var title: String
    var pid: pid_t
    /// 0...1 within the display.
    var rect: CGRect
}

struct Toast: Identifiable, Equatable {
    let id = UUID()
    var title: String
    var message: String
    var symbol = "bell.fill"
}

/// Everything the views show. They read from here and send actions back through `perform`.
@MainActor
final class ShellModel: ObservableObject {
    @Published var look = Look()
    @Published var config = Config()
    @Published var problems: [ConfigProblem] = []
    @Published var workspaces: [UInt32: [WorkspaceItem]] = [:]
    @Published var title = ""
    @Published var focusedPid: pid_t?
    @Published var focusedWindow: WindowID?
    @Published var focusedSymbol = "macwindow"
    /// The pointer came to something in the bar that stands for this window, or left it.
    var peek: (WindowID, Bool) -> Void = { _, _ in }
    var stopPeeking: () -> Void = {}
    /// Puts the cursor in the dashboard's text field.
    var typeInDashboard: () -> Void = {}
    @Published var layoutName = "dwindle"
    @Published var system = SystemSample()
    @Published var cpuHistory: [Double] = Array(repeating: 0, count: 40)
    @Published var volume: Double?
    @Published var muted = false
    @Published var toasts: [Toast] = [] { didSet { onToasts?() } }
    /// The last messages, for the lock screen.
    @Published private(set) var history: [Toast] = []
    /// The infinite desktop, for the little map.
    @Published var map: [MapItem] = []
    @Published var mapShape: CGFloat = 1.6
    @Published var showsMap = false
    @Published var zoomedOut = false
    var placeWindow: (WindowID, CGRect) -> Void = { _, _ in }
    var closeWindow: (WindowID) -> Void = { _ in }
    /// How each part of Tessera is doing. Only kept up to date while somebody looks.
    @Published var parts: [PartState] = []
    @Published var away = false
    @Published var paused = false
    @Published var now = Date()
    @Published var settingsTab = "home"
    @Published var note = UserDefaults.standard.string(forKey: "note") ?? "" { didSet { UserDefaults.standard.set(note, forKey: "note") } }

    var onToasts: (() -> Void)?
    var animates: Bool { config.bool("animations:enabled") }
    /// The infinite desktop with nothing but the wallpaper around it.
    var fillsScreen: Bool { config.bool("desktop:infinite") && config.bool("infinite:fill") && config.bool("desktop:enabled") }
    let weather = WeatherCenter()
    let fetchPicture = FetchPictureModel(.fetch), sessionPicture = FetchPictureModel(.session)
    let lyrics = LyricsCenter()
    let levels = LevelsModel()

    var perform: (Action) -> Void = { _ in }
    var setOption: (String, String) -> Void = { _, _ in }
    var setOptions: ([(String, String)]) -> Void = { _ in }
    var resetWidgets: () -> Void = {}
    var chooseWallpaper: () -> Void = {}
    var useWallpaper: (String) -> Void = { _ in }
    var chooseWallpaperFolder: () -> Void = {}
    var openWallpaperFolder: () -> Void = {}
    var checkParts: () -> Void = {}
    var useThisSpace: () -> Void = {}
    var togglePause: () -> Void = {}
    var closeOverlays: () -> Void = {}
    /// Workspace number to its windows, for the overview.
    var overview: () -> [(id: Int, active: Bool, windows: [MiniWindow])] = { [] }
    var moveWindow: (WindowID, Int) -> Void = { _, _ in }
    var reveal: (WindowID) -> Void = { _ in }
    /// Sets icons, dock and bar together: windows, mac or linux.
    var useLook: (String) -> Void = { _ in }

    private var icons: [String: NSImage] = [:]

    func icon(path: String?, pid: pid_t? = nil) -> NSImage {
        let key = path ?? "pid\(pid ?? 0)"
        if let cached = icons[key] { return cached }
        let image: NSImage
        if let path { image = NSWorkspace.shared.icon(forFile: path) }
        else if let pid, let i = NSRunningApplication(processIdentifier: pid)?.icon { image = i }
        else { image = NSWorkspace.shared.icon(for: .applicationBundle) }
        if icons.count > 400 { icons.removeAll() }
        icons[key] = image
        return image
    }

    func notify(_ title: String, _ message: String, symbol: String = "bell.fill") {
        let toast = Toast(title: title, message: message, symbol: symbol)
        toasts = Array((toasts + [toast]).suffix(4))
        history = Array((history + [toast]).suffix(20))
        after(5) { [weak self] in self?.dismiss(toast) }
    }

    func dismiss(_ toast: Toast) { toasts.removeAll { $0.id == toast.id } }

    /// Publishes only real changes, so views aren't redrawn on every scan.
    func set<T: Equatable>(_ path: ReferenceWritableKeyPath<ShellModel, T>, _ value: T) {
        if self[keyPath: path] != value { self[keyPath: path] = value }
    }
}
