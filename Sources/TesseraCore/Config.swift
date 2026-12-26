#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

public struct KeyBind: Equatable, Sendable {
    public var modifiers: Modifiers
    public var keyCode: UInt16
    public var keyName: String
    public var action: Action
    public var repeats: Bool
    public var summary: String
}

public enum MouseAction: String, Sendable { case move = "movewindow", resize = "resizewindow" }

public struct MouseBind: Equatable, Sendable {
    public var modifiers: Modifiers
    /// 0 = left, 1 = right (Hyprland's mouse:272 and mouse:273).
    public var button: Int
    public var action: MouseAction
}

public struct ScrollBind: Equatable, Sendable {
    public var modifiers: Modifiers
    public var down: Bool
    public var action: Action
}

public struct WindowRule: Sendable {
    public enum Effect: Equatable, Sendable {
        case float, tile, center, ignore
        case workspace(Int)
        case size(CGFloat, CGFloat)
    }
    public var effect: Effect
    public var classPattern: String?
    public var titlePattern: String?

    public func matches(bundleID: String, app: String, title: String) -> Bool {
        func hit(_ pattern: String, _ text: String) -> Bool {
            text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
        }
        if let c = classPattern, !hit(c, bundleID), !hit(c, app) { return false }
        if let t = titlePattern, !hit(t, title) { return false }
        return classPattern != nil || titlePattern != nil
    }
}

public struct ConfigProblem: Equatable, Sendable, CustomStringConvertible {
    public var line: Int
    public var message: String
    public var description: String { "line \(line): \(message)" }
}

/// A parsed config file. The syntax is Hyprland's: sections, `$variables`, `bind =`, `windowrule =`.
public struct Config: Sendable {
    public enum Kind: Equatable, Sendable {
        case number(ClosedRange<Double>), bool, choice([String]), text
    }

    /// Every option, with its default and what it accepts.
    public static let options: [String: (value: String, kind: Kind)] = [
        "general:language": ("auto", .choice(["auto", "en", "ar"])),
        "general:gaps_in": ("5", .number(0...60)),
        "general:gaps_out": ("10", .number(0...120)),
        "general:border_size": ("2", .number(0...12)),
        "general:border_style": ("gradient", .choice(["gradient", "solid", "rainbow"])),
        "general:border_colors": ("", .text),
        "general:layout": ("dwindle", .choice(["dwindle", "master"])),
        "general:resize_on_border": ("true", .bool),
        "decoration:rounding": ("12", .number(0...40)),
        "decoration:theme": ("auto", .choice(["auto", "tide", "petal", "ember", "orchid", "moss", "paper", "blossom", "custom"])),
        "decoration:custom_background": ("#FFF4F1", .text),
        "decoration:custom_accent": ("#7A4A44", .text),
        "decoration:custom_accent2": ("#C98A7D", .text),
        "decoration:glass": ("false", .bool),
        "decoration:border_spin": ("true", .bool),
        "animations:enabled": ("true", .bool),
        "animations:duration": ("260", .number(0...1000)),
        "animations:style": ("smooth", .choice(["smooth", "snappy", "bouncy"])),
        "input:follow_mouse": ("false", .bool),
        "input:tap_command": ("false", .bool),
        "desktop:enabled": ("true", .bool),
        "desktop:infinite": ("false", .bool),
        "infinite:fill": ("true", .bool),
        "infinite:bar": ("none", .choice(["always", "hover", "none"])),
        "infinite:click": ("enter", .choice(["enter", "stay"])),
        "infinite:extras": ("false", .bool),
        "infinite:live_terminal": ("true", .bool),
        "infinite:wheel": ("zoom", .choice(["zoom", "move"])),
        "infinite:glide": ("true", .bool),
        "infinite:edge_scroll": ("true", .bool),
        "visualizer:show": ("infinite", .choice(["never", "infinite", "always"])),
        "visualizer:style": ("bars", .choice(["bars", "water", "matrix", "fetch"])),
        "visualizer:bars": ("64", .number(8...200)),
        "visualizer:height": ("130", .number(30...500)),
        "effects:windows": ("true", .bool),
        "effects:ripple": ("true", .bool),
        "effects:glow": ("14", .number(0...40)),
        "desktop:keep_bars": ("false", .bool),
        "desktop:menu": ("tessera", .choice(["tessera", "mac"])),
        "desktop:protect_bars": ("true", .bool),
        "desktop:hide_menu_bar": ("true", .bool),
        "desktop:hide_dock": ("true", .bool),
        "desktop:fullscreen_hides_bars": ("true", .bool),
        "desktop:native_fullscreen": ("true", .bool),
        "desktop:game_mode": ("true", .bool),
        "icons:enabled": ("true", .bool),
        "icons:style": ("windows", .choice(["windows", "mac", "linux"])),
        "icons:size": ("medium", .choice(["small", "medium", "large"])),
        "icons:desktop_folder": ("false", .bool),
        "dock:enabled": ("true", .bool),
        "dock:show": ("always", .choice(["hover", "always"])),
        "dock:open_first": ("true", .bool),
        "dock:bring_windows": ("true", .bool),
        "dock:icon_size": ("46", .number(28...80)),
        "dock:magnify": ("true", .bool),
        "dock:style": ("classic", .choice(["classic", "glass", "pill", "water", "tiles", "line", "clear"])),
        "dock:attached": ("auto", .choice(["auto", "yes", "no"])),
        "dock:see_through": ("0", .number(0...100)),
        "dock:blur": ("60", .number(0...100)),
        "dock:pinned": ("com.apple.finder, com.apple.Safari, dev.tessera.terminal, com.apple.systempreferences", .text),
        "launcher:style": ("drawer", .choice(["drawer", "newdock", "center", "mini"])),
        "launcher:place": ("middle", .choice(["left", "middle", "right"])),
        "launcher:see_through": ("30", .number(0...100)),
        "launcher:blur": ("70", .number(0...100)),
        "launcher:icon_size": ("40", .number(28...64)),
        "launcher:columns": ("5", .number(3...8)),
        "launcher:names": ("true", .bool),
        "wallpaper:kind": ("animated", .choice(["animated", "picture", "video", "slideshow", "mac"])),
        "wallpaper:motion": ("aurora", .choice(["aurora", "waves", "stars", "tiles"])),
        "wallpaper:path": ("", .text),
        "wallpaper:fit": ("fill", .choice(["fill", "fit", "stretch"])),
        "wallpaper:dim": ("0", .number(0...0.9)),
        "wallpaper:blur": ("0", .number(0...80)),
        "wallpaper:minutes": ("10", .number(1...1440)),
        "wallpaper:folder": ("~/Pictures/Tessera Wallpapers", .text),
        "wallpaper:transition": ("grow", .choice(["grow", "outer", "wipe", "wave", "slide", "fade", "random", "none"])),
        "wallpaper:transition_duration": ("0.9", .number(0.1...5)),
        "wallpaper:transition_angle": ("30", .number(0...360)),
        "idle:dim": ("true", .bool),
        "idle:dim_minutes": ("3", .number(0.5...240)),
        "idle:dim_level": ("0.1", .number(0...1)),
        "idle:lock": ("true", .bool),
        "idle:lock_minutes": ("5", .number(0.5...240)),
        "idle:screen_off": ("true", .bool),
        "idle:screen_off_minutes": ("10", .number(1...240)),
        "idle:wait_for_video": ("true", .bool),
        "lock:style": ("tessera", .choice(["tessera", "mac"])),
        "lock:grace": ("4", .number(0...60)),
        "lock:background": ("wallpaper", .choice(["wallpaper", "solid"])),
        "lock:typed": ("symbols", .choice(["symbols", "dots", "hidden"])),
        "lock:symbols": ("dot, heart, star, flower, diamond", .text),
        "lock:touch_id": ("true", .bool),
        "lock:media": ("true", .bool),
        "lock:game": ("true", .bool),
        "lock:game_sound": ("true", .bool),
        "lock:notifications": ("true", .bool),
        "battery:dim": ("true", .bool),
        "battery:dim_level": ("0.75", .number(0.2...1)),
        "battery:faster": ("true", .bool),
        "battery:saver_below": ("20", .number(0...100)),
        "weather:city": ("", .text),
        "weather:place": ("", .text),
        "media:lyrics": ("false", .bool),
        "weather:fahrenheit": ("false", .bool),
        "master:mfact": ("0.55", .number(0.1...0.9)),
        "bar:enabled": ("true", .bool),
        "bar:height": ("34", .number(24...60)),
        "bar:style": ("frame", .choice(["frame", "islands", "floating", "solid", "clear"])),
        "bar:sound": ("true", .bool),
        "bar:clear_workspaces": ("false", .bool),
        "bar:clear_apps": ("true", .bool),
        "bar:clear_time": ("true", .bool),
        "bar:clear_rings": ("memory, cpu, gpu, disk", .text),
        "bar:clear_tools": ("picture, color, notes, shortcuts, levels, settings", .text),
        "bar:clear_song": ("true", .bool),
        "bar:clear_battery": ("true", .bool),
        "bar:clear_weather": ("true", .bool),
        "bar:see_through": ("100", .number(0...100)),
        "bar:position": ("left", .choice(["left", "right", "top"])),
        "bar:width": ("46", .number(36...80)),
        "frame:thickness": ("10", .number(4...40)),
        "frame:rounding": ("25", .number(0...60)),
        "frame:dashboard_hover": ("true", .bool),
        "frame:levels_hover": ("true", .bool),
        "frame:levels_on_change": ("true", .bool),
        "bar:clock_24h": ("true", .bool),
        "bar:icons": ("symbols", .choice(["symbols", "color", "numbers"])),
        "notes:remind": ("true", .bool),
        "dev:enabled": ("false", .bool),
        "dev:task_page": ("processes", .choice(["processes", "performance", "history", "startup", "users", "details", "services"])),
        "dev:task_speed": ("normal", .choice(["high", "normal", "low", "paused"])),
        "dev:task_top": ("false", .bool),
        "dev:task_groups": ("true", .bool),
        "dev:task_compact": ("false", .bool),
        "dev:cpu_look": ("picture", .choice(["picture", "fancy", "retro"])),
        "dev:task_look": ("windows", .choice(["windows", "tessera"])),
        "dashboard:edge": ("top", .choice(["top", "bottom"])),
        "side:enabled": ("false", .bool),
        "side:position": ("left", .choice(["left", "right"])),
        "side:width": ("300", .number(240...460)),
        "side:see_through": ("30", .number(0...100)),
        "side:blur": ("60", .number(0...100)),
        "side:terminal": ("fetch", .choice(["fetch", "command", "none"])),
        "side:command": ("", .text),
        "side:command_seconds": ("30", .number(2...3600)),
        "side:name": ("", .text),
        "side:media": ("true", .bool),
        "side:lyrics": ("true", .bool),
        "music:see_through": ("20", .number(0...95)),
        "music:blur": ("60", .number(0...100)),
        "settings:color": ("", .text),
        "settings:name": ("", .text),
        "settings:stars": ("true", .bool),
        "settings:see_through": ("25", .number(0...90)),
        "settings:blur": ("true", .bool),
        "about:name": ("", .text),
        "about:drawing": ("false", .bool),
        "about:see_through": ("0", .number(0...90)),
        "lyrics:style": ("storm", .choice(["storm", "neon", "karaoke", "cover", "glass", "retro", "paper", "clear"])),
        "lyrics:words": ("auto", .choice(["auto", "1", "2", "3", "4", "line"])),
        "lyrics:capitals": ("auto", .choice(["auto", "yes", "no"])),
        "lyrics:top": ("true", .bool),
        "lyrics:speed": ("100", .number(50...250)),
        "lyrics:see_through": ("0", .number(0...100)),
        "lyrics:words_see_through": ("0", .number(0...90)),
        "flex:cpu": ("", .text),
        "flex:gpu": ("", .text),
        "flex:disk": ("", .text),
        "flex:disk_size": ("0", .number(0...99_999)),
        "flex:memory": ("0", .number(0...99_999)),
        "bar:logo_round": ("false", .bool),
        "bar:previews": ("true", .bool),
        "bar:workspaces": ("5", .number(1...10)),
        "updates:check": ("true", .bool),
        "taskbar:enabled": ("false", .bool),
        "widgets:enabled": ("true", .bool),
        "widgets:clock": ("true", .bool),
        "widgets:system": ("true", .bool),
        "widgets:calendar": ("true", .bool),
        "widgets:note": ("false", .bool),
        "widgets:position": ("topright", .choice(["topleft", "topright", "bottomleft", "bottomright"])),
    ]

    public private(set) var values: [String: String] = [:]
    public private(set) var binds: [KeyBind] = []
    public private(set) var mouseBinds: [MouseBind] = []
    public private(set) var scrollBinds: [ScrollBind] = []
    public private(set) var rules: [WindowRule] = []
    public private(set) var startup: [String] = []
    public private(set) var problems: [ConfigProblem] = []

    public func text(_ key: String) -> String { values[key] ?? Self.options[key]?.value ?? "" }
    public func number(_ key: String) -> CGFloat { CGFloat(Double(text(key)) ?? 0) }
    public func bool(_ key: String) -> Bool { Self.parseBool(text(key)) ?? false }
    /// The same settings with one of them different, for a moment when something else matters more.
    public func with(_ key: String, _ value: String) -> Config { var c = self; c.values[key] = value; return c }
    static func parseBool(_ s: String) -> Bool? {
        switch s.lowercased() {
        case "true", "yes", "on", "1": return true
        case "false", "no", "off", "0": return false
        default: return nil
        }
    }

    static func stripComment(_ line: Substring) -> String {
        // '##' is a literal '#', as in Hyprland.
        var out = "", chars = Array(line)[...]
        while let c = chars.popFirst() {
            if c == "#" {
                if chars.first == "#" { out.append("#"); chars.removeFirst(); continue }
                break
            }
            out.append(c)
        }
        return out.trimmingCharacters(in: .whitespaces)
    }

    public init(_ source: String = "") {
        var sections: [(name: String, line: Int)] = []
        var variables: [String: String] = [:]

        // Swift treats CR LF as one character, so Windows line endings have to go first.
        let lines = source.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false)
        for (index, raw) in lines.enumerated() {
            let number = index + 1
            func problem(_ m: String) { problems.append(ConfigProblem(line: number, message: m)) }
            let line = Self.stripComment(raw)
            if line.isEmpty { continue }
            if line == "}" {
                if sections.popLast() == nil { problem("'}' without a section") }
                continue
            }
            if line.hasSuffix("{") {
                sections.append((line.dropLast().trimmingCharacters(in: .whitespaces).lowercased(), number))
                continue
            }
            guard let eq = line.firstIndex(of: "=") else { problem("expected 'name = value'"); continue }
            let name = line[..<eq].trimmingCharacters(in: .whitespaces)
            var value = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            // Longest names first, so $mainMod isn't eaten by $main.
            for (v, text) in variables.sorted(by: { $0.key.count > $1.key.count }) {
                value = value.replacingOccurrences(of: v, with: text)
            }
            if name.hasPrefix("$") { variables[name] = value; continue }

            switch name.lowercased() {
            case "bind", "binde": if let m = addBind(value, repeats: name.lowercased() == "binde") { problem(m) }
            case "bindm": if let m = addMouseBind(value) { problem(m) }
            case "windowrule", "windowrulev2": if let m = addRule(value) { problem(m) }
            case "exec-once": startup.append(value)
            default:
                let key = (sections.map(\.name) + [name.lowercased()]).joined(separator: ":")
                guard let option = Self.options[key] else { problem("unknown option '\(key)'"); continue }
                switch option.kind {
                case .number(let range):
                    guard let n = Double(value), range.contains(n) else {
                        problem("'\(key)' needs a number from \(Calculator.format(range.lowerBound)) to \(Calculator.format(range.upperBound))"); continue
                    }
                case .bool: guard Self.parseBool(value) != nil else { problem("'\(key)' needs true or false"); continue }
                case .choice(let all):
                    guard all.contains(value) else { problem("'\(key)' needs one of: \(all.joined(separator: ", "))"); continue }
                case .text: break
                }
                values[key] = value
            }
        }
        for s in sections { problems.append(ConfigProblem(line: s.line, message: "section '\(s.name)' is never closed")) }
    }

    private static func fields(_ s: String, max: Int) -> [String] {
        s.split(separator: ",", maxSplits: max - 1, omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private mutating func addBind(_ value: String, repeats: Bool) -> String? {
        let f = Self.fields(value, max: 4)
        guard f.count >= 3 else { return "bind needs: modifiers, key, dispatcher, argument" }
        guard let mods = Modifiers(parsing: f[0]) else { return "unknown modifier in '\(f[0])'" }
        let action: Action
        do { action = try Action.parse(f[2], f.count > 3 ? f[3] : "") } catch { return "\(error)" }
        if f[1].lowercased() == "mouse_down" || f[1].lowercased() == "mouse_up" {
            scrollBinds.append(ScrollBind(modifiers: mods, down: f[1].lowercased() == "mouse_down", action: action))
            return nil
        }
        guard let code = KeyCodes.code(for: f[1]) else { return "unknown key '\(f[1])'" }
        // A plain letter bound without modifiers would make that key impossible to type.
        let isFunctionKey = f[1].lowercased().hasPrefix("f") && f[1].count > 1
        if mods.subtracting(.shift).isEmpty, !isFunctionKey { return "'\(f[1])' needs a modifier such as ALT" }
        let summary = f.count > 3 && !f[3].isEmpty ? "\(f[2]) \(f[3])" : f[2]
        binds.removeAll { $0.modifiers == mods && $0.keyCode == code }
        binds.append(KeyBind(modifiers: mods, keyCode: code, keyName: f[1], action: action, repeats: repeats, summary: summary))
        return nil
    }

    private mutating func addMouseBind(_ value: String) -> String? {
        let f = Self.fields(value, max: 3)
        guard f.count == 3, let mods = Modifiers(parsing: f[0]), !mods.isEmpty else {
            return "bindm needs: modifiers, mouse:272, movewindow or resizewindow"
        }
        guard let button = ["mouse:272": 0, "mouse:273": 1][f[1].lowercased()] else { return "unknown mouse button '\(f[1])'" }
        guard let action = MouseAction(rawValue: f[2].lowercased()) else { return "bindm can't use '\(f[2])'" }
        mouseBinds.append(MouseBind(modifiers: mods, button: button, action: action))
        return nil
    }

    private mutating func addRule(_ value: String) -> String? {
        let f = Self.fields(value, max: 2)
        guard f.count == 2 else { return "windowrule needs: effect, class:pattern" }
        let words = f[0].split(separator: " ").map(String.init)
        let effect: WindowRule.Effect
        switch (words.first?.lowercased(), words.count) {
        case ("float", 1): effect = .float
        case ("tile", 1): effect = .tile
        case ("center", 1): effect = .center
        case ("ignore", 1): effect = .ignore
        case ("workspace", 2):
            guard case .id(let n)? = WorkspaceTarget(words[1]) else { return "bad workspace '\(words[1])'" }
            effect = .workspace(n)
        case ("size", 3):
            guard let w = Double(words[1]), let h = Double(words[2]), w >= 50, h >= 50 else { return "bad size" }
            effect = .size(CGFloat(w), CGFloat(h))
        default: return "unknown window rule '\(f[0])'"
        }
        var rule = WindowRule(effect: effect)
        // Split on ", title:" / ", class:" so commas inside a pattern survive.
        var rest = f[1]
        while !rest.isEmpty {
            let isClass = rest.hasPrefix("class:")
            guard isClass || rest.hasPrefix("title:") else { return "expected class: or title: in '\(rest)'" }
            let body = String(rest.dropFirst(6))
            let cut = body.range(of: #",\s*(class|title):"#, options: .regularExpression)
            let pattern = String(cut.map { body[..<$0.lowerBound] } ?? body[...]).trimmingCharacters(in: .whitespaces)
            guard (try? NSRegularExpression(pattern: pattern)) != nil, !pattern.isEmpty else { return "bad pattern '\(pattern)'" }
            if isClass { rule.classPattern = pattern } else { rule.titlePattern = pattern }
            rest = cut.map { String(body[body.index(after: $0.lowerBound)...]).trimmingCharacters(in: .whitespaces) } ?? ""
        }
        rules.append(rule)
        return nil
    }
}

/// Changes one option in a config file while leaving comments, order and everything else alone.
/// The settings window uses this, so hand-written configs survive being edited from the UI.
public enum ConfigWriter {
    public static func set(_ key: String, to value: String, in source: String) -> String {
        let parts = key.split(separator: ":").map(String.init)
        guard parts.count == 2 else { return source }
        let section = parts[0], name = parts[1]
        let safe = value.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "#", with: "##")
        var lines = source.components(separatedBy: "\n")
        var open: [String] = [], lastMatch: Int?, sectionEnd: Int?

        for (i, raw) in lines.enumerated() {
            let line = Config.stripComment(raw[...])
            if line == "}" {
                if open == [section] { sectionEnd = i }
                _ = open.popLast()
            } else if line.hasSuffix("{") {
                open.append(line.dropLast().trimmingCharacters(in: .whitespaces).lowercased())
            } else if open == [section], let eq = line.firstIndex(of: "="),
                      line[..<eq].trimmingCharacters(in: .whitespaces).lowercased() == name {
                lastMatch = i
            }
        }
        if let i = lastMatch {
            let old = lines[i]
            let indent = old.prefix { $0 == " " || $0 == "\t" }
            lines[i] = "\(indent)\(name) = \(safe)" + trailingComment(of: old)
        } else if let i = sectionEnd {
            lines.insert("    \(name) = \(safe)", at: i)
        } else {
            while lines.last?.isEmpty == true { lines.removeLast() }
            if !lines.isEmpty { lines.append("") }
            lines += ["\(section) {", "    \(name) = \(safe)", "}", ""]
        }
        return lines.joined(separator: "\n")
    }

    private static func trailingComment(of line: String) -> String {
        let c = Array(line)
        var i = 0
        while i < c.count {
            if c[i] == "#" {
                if i + 1 < c.count, c[i + 1] == "#" { i += 2; continue }
                return "  " + String(c[i...])
            }
            i += 1
        }
        return ""
    }
}

public enum ConfigMigration {
    /// Brings a config from 0.1 up to date without touching what the user wrote. Returns nil if there's nothing to do.
    public static func upgrade(_ source: String) -> String? {
        var text = source
        for step in [upgradeTo02, upgradeTo03, upgradeTo04, upgradeTo05, upgradeTo06, upgradeTo07, upgradeTo08, upgradeTo09, upgradeTo093, upgradeTo094] { text = step(text) ?? text }
        return text == source ? nil : text
    }

    /// 0.4 brought the terminal, desktop icons and the second dock.
    private static func upgradeTo04(_ source: String) -> String? {
        guard !has("icons", in: source) else { return nil }
        let old = Config(source)
        var lines = source.components(separatedBy: "\n")
        // Only if it still opened Apple's Terminal. Anyone who picked another one keeps it.
        if let q = old.binds.last(where: { $0.action == .exec("open -na Terminal") }),
           let i = lines.lastIndex(where: { raw in
               let line = Config.stripComment(raw[...])
               return line.hasPrefix("bind") && line.contains("exec") && (line.contains("$terminal") || line.contains("open -na Terminal"))
                   && line.components(separatedBy: ",").dropFirst().first?.trimmingCharacters(in: .whitespaces).lowercased() == q.keyName.lowercased()
           }), let cut = lines[i].range(of: "exec") {
            lines[i] = lines[i][..<cut.lowerBound] + "terminal"
        }
        return add(sectionsSince03, to: lines.joined(separator: "\n"))
    }

    /// 0.5 brought the lock screen and its timers.
    private static func upgradeTo05(_ source: String) -> String? {
        has("idle", in: source) ? nil : add(sectionsSince04, to: source)
    }

    /// 0.6 brought the infinite desktop and the one wallpaper folder.
    private static func upgradeTo06(_ source: String) -> String? {
        guard !source.contains("toggleinfinite"), !source.contains("Added by Tessera 0.6") else { return nil }
        var text = source
        if Config(source).text("wallpaper:folder").isEmpty { text = ConfigWriter.set("wallpaper:folder", to: options("wallpaper:folder"), in: text) }
        return add(sectionsSince05, to: text)
    }
    /// 0.7 brought effects, the sound bars and the bar of the infinite desktop.
    private static func upgradeTo07(_ source: String) -> String? { has("effects", in: source) ? nil : add(sectionsSince06, to: source) }
    /// 0.8 brought lyrics and the quick way back from the Mac's desktop. The infinite desktop lost its bar.
    private static func upgradeTo08(_ source: String) -> String? {
        guard !has("media", in: source) else { return nil }
        let text = Config(source).text("infinite:bar") == "always" ? ConfigWriter.set("infinite:bar", to: "none", in: source) : source
        return add(sectionsSince07, to: text)
    }
    /// 0.9 looks for updates, and has one dock instead of two.
    private static func upgradeTo09(_ source: String) -> String? {
        guard !has("updates", in: source) else { return nil }
        let old = Config(source)
        var text = source
        if old.bool("taskbar:enabled") || !has("taskbar", in: source) {
            text = ConfigWriter.set("taskbar:enabled", to: "false", in: text)
            text = ConfigWriter.set("dock:enabled", to: "true", in: text)
            // NewDock was always there, so its successor is too.
            text = ConfigWriter.set("dock:show", to: "always", in: text)
            if old.text("launcher:style") == "newdock" { text = ConfigWriter.set("launcher:style", to: "drawer", in: text) }
        }
        return add(sectionsSince08, to: text)
    }
    /// 0.9.3 brought notes to the dashboard.
    private static func upgradeTo093(_ source: String) -> String? {
        source.contains("ready to type") || source.contains("Added by Tessera 0.9.3") ? nil : add(sectionsSince092, to: source)
    }
    /// 0.9.4 brought the tools for developers.
    private static func upgradeTo094(_ source: String) -> String? {
        source.contains("Windows-like Task Manager") || source.contains("Added by Tessera 0.9.4") ? nil : add(sectionsSince093, to: source)
    }
    private static func options(_ key: String) -> String { Config.options[key]?.value ?? "" }

    /// New shortcuts must not take over keys that are already in use.
    private static func add(_ sections: String, to text: String) -> String {
        let used = Config(text).binds
        let added = sections.components(separatedBy: "\n").filter { line in
            guard let new = Config(line).binds.first else { return true }
            return !used.contains { $0.modifiers == new.modifiers && $0.keyCode == new.keyCode }
        }.joined(separator: "\n")
        return text + (text.hasSuffix("\n") ? "\n" : "\n\n") + added
    }

    private static func has(_ section: String, in source: String) -> Bool {
        source.split(separator: "\n").contains { $0.trimmingCharacters(in: .whitespaces).hasPrefix(section + " {") }
    }

    /// 0.3 brought the screen frame.
    private static func upgradeTo03(_ source: String) -> String? {
        guard !has("frame", in: source) else { return nil }
        var text = ConfigWriter.set("bar:style", to: "frame", in: source)
        if Config(source).text("decoration:theme") == "tide" { text = ConfigWriter.set("decoration:theme", to: "auto", in: text) }
        return text + (text.hasSuffix("\n") ? "\n" : "\n\n") + sectionsSince02
    }

    private static func upgradeTo02(_ source: String) -> String? {
        guard !has("wallpaper", in: source) else { return nil }
        var text = source
        let old = Config(source)
        // Only values still at the old default move to the new one.
        // NewDock took over the taskbar; its own settings replace these.
        var inTaskbar = false
        text = text.components(separatedBy: "\n").filter { raw in
            let line = Config.stripComment(raw[...])
            if line.hasSuffix("{") { inTaskbar = line.dropLast().trimmingCharacters(in: .whitespaces) == "taskbar" }
            else if line == "}" { inTaskbar = false }
            else if inTaskbar, ["icon_size", "labels", "pinned"].contains(line.prefix { $0 != "=" }.trimmingCharacters(in: .whitespaces)) { return false }
            return true
        }.joined(separator: "\n")
        if old.text("animations:duration") == "180" { text = ConfigWriter.set("animations:duration", to: "260", in: text) }
        return text + (text.hasSuffix("\n") ? "\n" : "\n\n") + sectionsSince01
    }
}
