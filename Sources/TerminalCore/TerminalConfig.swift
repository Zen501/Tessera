import Foundation

/// The terminal's settings, in kitty's config language. Options kitty has and we don't are skipped, so an
/// existing kitty.conf works as it is.
public struct TerminalConfig: Sendable {
    public enum Kind: Sendable { case text, number(ClosedRange<Double>), bool, color, choice([String]) }

    public static let options: [String: (value: String, kind: Kind)] = [
        "theme": ("tessera", .choice(["tessera", "night", "forest", "dusk", "sand", "none"])),
        "shell": (".", .text),
        "greeting": ("fetch", .text),
        "hide_window_decorations": ("no", .text),
        "font_family": ("monospace", .text),
        "bold_font": ("auto", .text),
        "italic_font": ("auto", .text),
        "font_size": ("13", .number(6...72)),
        "line_height": ("1.0", .number(0.8...2)),
        "cursor_shape": ("beam", .choice(["block", "beam", "underline"])),
        "cursor_blink_interval": ("-1", .number(-1...10)),
        "cursor_smooth": ("yes", .bool),
        "cursor_trail": ("1", .number(0...10_000)),
        "cursor_beam_thickness": ("1.8", .number(0.5...10)),
        "scrollback_lines": ("10000", .number(-1...1_000_000)),
        "smooth_scroll": ("yes", .bool),
        "wheel_scroll_multiplier": ("1.0", .number(0.1...20)),
        "copy_on_select": ("no", .text),
        "window_padding_width": ("12", .text),
        "background_opacity": ("0.92", .number(0.1...1)),
        "background_blur": ("30", .number(0...100)),
        "tab_bar_edge": ("top", .choice(["top", "bottom"])),
        "tab_bar_style": ("pill", .text),
        "confirm_os_window_close": ("1", .number(-100...100)),
        "enable_audio_bell": ("no", .bool),
        "visual_bell": ("yes", .bool),
        "macos_option_as_alt": ("no", .text),
        "inactive_text_alpha": ("0.65", .number(0.1...1)),
        "animations": ("yes", .bool),
        "foreground": ("", .color), "background": ("", .color), "cursor": ("", .color),
        "selection_background": ("", .color),
    ]

    public struct Chord: Hashable, Sendable {
        public var mods: KeyMods
        /// A lower-case character, or a `SpecialKey` name.
        public var key: String
        public init(_ mods: KeyMods, _ key: String) { self.mods = mods; self.key = key }

        /// "cmd+shift+d", "ctrl+shift+enter", "kitty_mod+t"
        public init?(_ text: String, kittyMod: KeyMods = [.control, .shift]) {
            var mods: KeyMods = [], parts = text.lowercased().components(separatedBy: "+")
            // "cmd++" means Command and the plus key.
            if text.hasSuffix("++") { parts = Array(parts.dropLast(2)) + ["plus"] }
            guard let last = parts.popLast(), !last.isEmpty else { return nil }
            for p in parts {
                switch p {
                case "cmd", "command", "super": mods.insert(.command)
                case "ctrl", "control": mods.insert(.control)
                case "opt", "option", "alt": mods.insert(.option)
                case "shift": mods.insert(.shift)
                case "kitty_mod": mods.formUnion(kittyMod)
                default: return nil
                }
            }
            let names = ["plus": "+", "minus": "-", "equal": "=", "comma": ",", "period": ".", "slash": "/", "backslash": "\\", "semicolon": ";",
                         "apostrophe": "'", "left_bracket": "[", "right_bracket": "]", "grave_accent": "`", "space": " ", "return": "enter", "esc": "escape", "del": "delete"]
            self.init(mods, names[last] ?? last)
        }
    }

    public private(set) var values: [String: String] = [:]
    /// color0 to color255
    public private(set) var palette: [Int: Int] = [:]
    public private(set) var maps: [Chord: String] = [:]
    public private(set) var environment: [String: String] = [:]
    public private(set) var problems: [String] = []
    private var kittyMod: KeyMods = [.control, .shift]

    public static let defaultMaps: [(String, String)] = [
        ("cmd+t", "new_tab"), ("cmd+n", "new_os_window"), ("cmd+w", "close_window"), ("cmd+shift+w", "close_tab"),
        ("cmd+d", "split_right"), ("cmd+shift+d", "split_down"), ("cmd+enter", "toggle_zoom"),
        ("cmd+]", "next_window"), ("cmd+[", "previous_window"), ("cmd+shift+]", "next_tab"), ("cmd+shift+[", "previous_tab"),
        ("cmd+option+left", "neighboring_window left"), ("cmd+option+right", "neighboring_window right"),
        ("cmd+option+up", "neighboring_window up"), ("cmd+option+down", "neighboring_window down"),
        ("cmd+ctrl+left", "resize_window narrower"), ("cmd+ctrl+right", "resize_window wider"),
        ("cmd+ctrl+up", "resize_window taller"), ("cmd+ctrl+down", "resize_window shorter"),
        ("cmd+c", "copy_to_clipboard"), ("cmd+v", "paste_from_clipboard"), ("cmd+a", "select_all"), ("cmd+f", "search"),
        ("cmd+=", "change_font_size all +1"), ("cmd++", "change_font_size all +1"), ("cmd+-", "change_font_size all -1"), ("cmd+0", "change_font_size all 0"),
        ("cmd+k", "clear_terminal"), ("cmd+up", "scroll_line_up"), ("cmd+down", "scroll_line_down"),
        ("cmd+page_up", "scroll_page_up"), ("cmd+page_down", "scroll_page_down"), ("cmd+home", "scroll_home"), ("cmd+end", "scroll_end"),
        ("cmd+,", "settings"), ("cmd+ctrl+,", "load_config_file"), ("cmd+left", "send_text all \\x01"), ("cmd+right", "send_text all \\x05"),
        ("option+left", "send_text all \\x1bb"), ("option+right", "send_text all \\x1bf"),
        ("kitty_mod+t", "new_tab"), ("kitty_mod+enter", "new_window"), ("kitty_mod+w", "close_window"), ("kitty_mod+q", "close_tab"),
        ("kitty_mod+c", "copy_to_clipboard"), ("kitty_mod+v", "paste_from_clipboard"), ("kitty_mod+right", "next_tab"), ("kitty_mod+left", "previous_tab"),
        ("kitty_mod+]", "next_window"), ("kitty_mod+[", "previous_window"), ("kitty_mod+f2", "edit_config_file"), ("kitty_mod+f5", "load_config_file"),
    ] + (1...9).map { ("cmd+\($0)", "goto_tab \($0)") }

    /// `include` is asked for the text of included files.
    public init(_ source: String = "", include: (String) -> String? = { _ in nil }) {
        for (k, a) in Self.defaultMaps { if let c = Chord(k) { maps[c] = a } }
        read(source, include, 0)
    }

    private mutating func read(_ source: String, _ include: (String) -> String?, _ depth: Int) {
        var lines: [String] = []
        for raw in source.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            let l = raw.trimmingCharacters(in: .whitespaces)
            // kitty continues long lines with a backslash at the start of the next one.
            if l.hasPrefix("\\"), !lines.isEmpty { lines[lines.count - 1] += String(l.dropFirst()) } else { lines.append(l) }
        }
        for line in lines where !line.isEmpty && !line.hasPrefix("#") {
            let parts = line.split(maxSplits: 1, whereSeparator: { $0 == " " || $0 == "\t" })
            let name = String(parts[0])
            var value = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces) : ""
            // kitty has no comments after a value. Two spaces and "# " can't be part of one, so they're allowed here.
            if let note = value.range(of: #"\s{2,}#\s.*$"#, options: .regularExpression) { value.removeSubrange(note) }
            switch name {
            case "include":
                guard depth < 8 else { problems.append("too many nested includes"); continue }
                if let text = include(value) { read(text, include, depth + 1) } else { problems.append("can't read \(value)") }
            case "kitty_mod": if let c = Chord(value + "+x") { kittyMod = c.mods }
            case "clear_all_shortcuts": if Self.bool(value) == true { maps = [:] }
            case "map": addMap(value)
            case "env":
                let f = value.split(separator: "=", maxSplits: 1).map(String.init)
                if f.count == 2 { environment[f[0]] = f[1] } else if let k = f.first { environment[k] = nil }
            default:
                if name.hasPrefix("color"), let n = Int(name.dropFirst(5)), (0...255).contains(n) {
                    if let c = Self.color(value) { palette[n] = c } else { problems.append("\(name): '\(value)' isn't a color") }
                    continue
                }
                guard let o = Self.options[name] else { continue }   // one of kitty's that we don't have
                if let wrong = Self.check(value, o.kind) { problems.append("\(name): \(wrong)") } else { values[name] = value }
            }
        }
    }

    private static func check(_ v: String, _ k: Kind) -> String? {
        switch k {
        case .text: return nil
        case .number(let r):
            // kitty allows several numbers here, such as "0.5 ease-in-out"; the first one counts.
            guard let n = Double(v.split(separator: " ").first ?? "") else { return "'\(v)' isn't a number" }
            return r.contains(n) ? nil : "\(v) is out of range"
        case .bool: return bool(v) == nil && Double(v) == nil ? "use yes or no" : nil
        case .color: return v == "none" || v == "background" || color(v) != nil ? nil : "'\(v)' isn't a color"
        case .choice(let all): return all.contains(v) ? nil : "use one of: \(all.joined(separator: ", "))"
        }
    }

    private mutating func addMap(_ value: String) {
        var words = value.split(separator: " ").map(String.init)
        while let w = words.first, w.hasPrefix("--") { words.removeFirst() }   // kitty's conditional maps
        guard let k = words.first else { return }
        // Key sequences such as "ctrl+a>b" aren't supported.
        guard !k.dropLast().contains(">"), let chord = Chord(k, kittyMod: kittyMod) else { return }
        let action = words.dropFirst().joined(separator: " ")
        if action.isEmpty || action == "no_op" { maps[chord] = nil } else { maps[chord] = action }
    }

    static func bool(_ s: String) -> Bool? {
        switch s.lowercased() {
        case "yes", "y", "true", "titlebar-only", "titlebar-and-corners": return true
        case "no", "n", "false": return false
        default: return nil
        }
    }

    private static let names = ["black": 0, "white": 0xFFFFFF, "red": 0xFF0000, "green": 0x00FF00, "blue": 0x0000FF, "yellow": 0xFFFF00, "cyan": 0x00FFFF, "magenta": 0xFF00FF, "gray": 0xBEBEBE]
    static func color(_ s: String) -> Int? { names[s.lowercased()] ?? Terminal.parseColor(s) }

    public func text(_ k: String) -> String { values[k] ?? Self.options[k]?.value ?? "" }
    public func number(_ k: String) -> Double { Double(text(k).split(separator: " ").first ?? "") ?? 0 }
    public func bool(_ k: String) -> Bool { let t = text(k); return Self.bool(t) ?? ((Double(t) ?? 0) != 0) }
    public func color(_ k: String) -> Int? { Self.color(text(k)) }
    public func has(_ k: String) -> Bool { values[k] != nil }

    /// Changes one option in the text of a config and leaves the rest alone.
    public static func set(_ key: String, to value: String, in source: String) -> String {
        var lines = source.components(separatedBy: "\n")
        let new = "\(key) \(value.replacingOccurrences(of: "\n", with: " "))"
        func name(_ l: String) -> Substring? { l.trimmingCharacters(in: .whitespaces).split(maxSplits: 1, whereSeparator: { $0 == " " || $0 == "\t" }).first }
        // An include after the option could override it, so it has to be the last word.
        let found = lines.lastIndex { name($0).map(String.init) == key }, include = lines.lastIndex { name($0) == "include" }
        if let i = found, i > (include ?? -1) { lines[i] = new; return lines.joined(separator: "\n") }
        lines.removeAll { name($0).map(String.init) == key }
        while lines.last?.isEmpty == true { lines.removeLast() }
        return (lines + [new, ""]).joined(separator: "\n")
    }
}

public extension TerminalConfig {
    /// The shortcut for an action, for menus.
    func chord(for action: String) -> Chord? {
        maps.filter { $0.value == action }.keys.min { ($0.mods.contains(.command) ? 0 : 1, $0.mods.rawValue, $0.key) < ($1.mods.contains(.command) ? 0 : 1, $1.mods.rawValue, $1.key) }
    }
}

/// Turns "\x1b", "\e", "\n" and friends in `send_text` into what they stand for.
public func unescape(_ s: String) -> String {
    var out = "", c = Array(s)[...]
    while let x = c.popFirst() {
        guard x == "\\", let n = c.popFirst() else { out.append(x); continue }
        switch n {
        case "n": out.append("\n")
        case "r": out.append("\r")
        case "t": out.append("\t")
        case "e": out.append("\u{1B}")
        case "x":
            let h = String(c.prefix(2))
            if h.count == 2, let v = UInt8(h, radix: 16) { out.unicodeScalars.append(Unicode.Scalar(v)); c = c.dropFirst(2) } else { out.append("x") }
        default: out.append(n)
        }
    }
    return out
}
