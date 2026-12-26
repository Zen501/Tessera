#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

public enum WorkspaceTarget: Equatable, Sendable {
    case id(Int)
    case relative(Int)
    case previous
    case special

    public init?(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespaces).lowercased()
        if t == "previous" { self = .previous }
        else if t.hasPrefix("special") { self = .special }
        else if t.hasPrefix("e+") || t.hasPrefix("e-") || t.hasPrefix("+") || t.hasPrefix("-") {
            guard let n = Int(t.hasPrefix("e") ? String(t.dropFirst()) : t), n != 0 else { return nil }
            self = .relative(n)
        } else if let n = Int(t), (1...99).contains(n) { self = .id(n) }
        else { return nil }
    }
}

/// Everything a key, the mouse, the UI or `tessera dispatch` can ask for. Names follow Hyprland's dispatchers.
public enum Action: Equatable, Sendable {
    case exec(String)
    case killActive
    case exit
    case toggleFloating
    case fullscreen(keepBar: Bool)
    case moveFocus(Direction)
    case moveWindow(Direction)
    case swapNext
    case cycleNext(Int)
    case workspace(WorkspaceTarget)
    case moveToWorkspace(WorkspaceTarget, follow: Bool)
    case toggleSpecial
    case resizeActive(CGFloat, CGFloat)
    case toggleSplit
    case equalize
    case centerWindow
    case focusMonitor(Direction)
    case setLayout(String?)
    case launcher
    case startMenu
    case toggleDesktop
    case nextWallpaper
    case previousWallpaper
    case randomWallpaper
    case wallpapers
    case dashboard
    /// The dashboard on its notes, ready to type.
    case notes
    case todo(String)
    case session
    case overview
    case quickSettings
    case settings
    case toggleBar
    case toggleSideMenu
    case reload
    case lock
    case terminal
    case dock
    case showDesktop
    case toggleInfinite
    /// On the infinite desktop: move the view, or go back to where it began.
    case pan(CGFloat, CGFloat)
    case home
    case setup
    /// The tools behind Settings > Developer.
    case devTools
    case taskManager

    /// Shortcuts that still work inside a game. The rest go to the game: closing it by crouching would be no fun.
    public var worksInGames: Bool {
        switch self {
        case .fullscreen, .workspace, .overview, .settings, .reload, .lock, .taskManager: return true
        default: return false
        }
    }

    public enum ParseError: Error, Equatable, CustomStringConvertible {
        case unknown(String), badArgument(String, String)
        public var description: String {
            switch self {
            case .unknown(let n): return "unknown dispatcher '\(n)'"
            case .badArgument(let n, let a): return a.isEmpty ? "'\(n)' needs an argument" : "'\(n)' can't use '\(a)'"
            }
        }
    }

    public static func parse(_ name: String, _ argument: String) throws -> Action {
        let arg = argument.trimmingCharacters(in: .whitespaces)
        let bad = ParseError.badArgument(name, arg)
        func direction() throws -> Direction { guard let d = Direction(hypr: arg) else { throw bad }; return d }
        func target() throws -> WorkspaceTarget { guard let t = WorkspaceTarget(arg) else { throw bad }; return t }

        switch name.lowercased() {
        case "exec": if arg.isEmpty { throw bad }; return .exec(arg)
        case "killactive": return .killActive
        case "exit": return .exit
        case "togglefloating": return .toggleFloating
        case "fullscreen": return .fullscreen(keepBar: arg == "1")
        case "movefocus": return .moveFocus(try direction())
        case "movewindow", "swapwindow": return .moveWindow(try direction())
        case "swapnext": return .swapNext
        case "cyclenext": return .cycleNext(arg == "prev" ? -1 : 1)
        case "workspace": return .workspace(try target())
        case "movetoworkspace": return .moveToWorkspace(try target(), follow: true)
        case "movetoworkspacesilent": return .moveToWorkspace(try target(), follow: false)
        case "togglespecialworkspace": return .toggleSpecial
        case "resizeactive":
            let n = arg.split(separator: " ").compactMap { Double($0) }
            guard n.count == 2, n.allSatisfy({ $0.isFinite }) else { throw bad }
            return .resizeActive(CGFloat(n[0]), CGFloat(n[1]))
        case "togglesplit": return .toggleSplit
        case "equalize": return .equalize
        case "centerwindow": return .centerWindow
        case "focusmonitor": return .focusMonitor(try direction())
        case "layout":
            if arg.isEmpty || arg == "toggle" { return .setLayout(nil) }
            guard ["dwindle", "master"].contains(arg) else { throw bad }
            return .setLayout(arg)
        case "launcher": return .launcher
        case "startmenu": return .startMenu
        case "toggledesktop": return .toggleDesktop
        case "nextwallpaper": return .nextWallpaper
        case "previouswallpaper": return .previousWallpaper
        case "randomwallpaper": return .randomWallpaper
        case "wallpapers": return .wallpapers
        case "dashboard": return .dashboard
        case "notes": return .notes
        case "todo": if arg.isEmpty { throw bad }; return .todo(arg)
        case "session": return .session
        case "overview": return .overview
        case "quicksettings": return .quickSettings
        case "settings": return .settings
        case "togglebar": return .toggleBar
        case "togglesidemenu": return .toggleSideMenu
        case "reload": return .reload
        case "lock": return .lock
        case "terminal": return .terminal
        case "dock": return .dock
        case "showdesktop": return .showDesktop
        case "toggleinfinite": return .toggleInfinite
        case "home": return .home
        case "pan":
            let n = arg.split(separator: " ").compactMap { Double($0) }
            guard n.count == 2, n.allSatisfy({ $0.isFinite && abs($0) < 100_000 }) else { throw bad }
            return .pan(CGFloat(n[0]), CGFloat(n[1]))
        case "setup": return .setup
        case "devtools": return .devTools
        case "taskmanager": return .taskManager
        default: throw ParseError.unknown(name)
        }
    }
}
