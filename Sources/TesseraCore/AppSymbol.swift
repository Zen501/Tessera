import Foundation

/// The SF Symbol that stands for an app in the bar.
public enum AppSymbol {
    /// The first part of a bundle ID or name that fits wins, so the special ones come first.
    private static let known: [(parts: [String], symbol: String)] = [
        (["tessera.terminal", "terminal", "iterm", "ghostty", "kitty", "alacritty", "wezterm", "warp"], "terminal"),
        (["spotify", "com.apple.music", "soundcloud", "feishin", "tidal", "deezer", "anghami", "vox", "swinsian"], "music.note"),
        (["xcode", "vscode", "cursor", "jetbrains", "sublimetext", "dev.zed", "nova", "robloxstudio"], "chevron.left.forwardslash.chevron.right"),
        (["safari", "chrome", "firefox", "brave", "edgemac", "arc", "thebrowser", "opera", "vivaldi", "zen-browser", "orion"], "globe"),
        (["discord", "whatsapp", "telegram", "slack", "messages", "mobilesms", "signal", "messenger", "teams"], "bubble.left.and.bubble.right"),
        (["facetime", "zoom", "webex"], "video"),
        (["mail", "outlook", "spark", "thunderbird"], "envelope"),
        (["roblox", "steam", "minecraft", "epicgames", "gog", "battle.net", "unity", "godot"], "gamecontroller"),
        (["photoshop", "figma", "sketch", "affinity", "pixelmator", "illustrator", "gimp", "krita", "freeform"], "paintbrush"),
        (["blender", "cinema4d", "maya"], "cube"),
        (["vlc", "iina", "quicktime", "finalcut", "premiere", "davinci", "imovie", "com.apple.tv", "netflix"], "play.rectangle"),
        (["photos", "preview", "lightroom"], "photo"),
        (["finder", "forklift", "pathfinder"], "folder"),
        (["claude", "chatgpt", "openai", "ollama", "lmstudio"], "sparkles"),
        (["obsidian", "notion", "notes", "bear", "craft", "word", "pages", "textedit", "acrobat"], "note.text"),
        (["excel", "numbers"], "tablecells"), (["powerpoint", "keynote"], "rectangle.on.rectangle.angled"),
        (["calendar", "ical", "fantastical"], "calendar"), (["reminders", "todoist", "things"], "checklist"),
        (["systempreferences", "systemsettings", "dev.tessera.tessera"], "gearshape"), (["calculator"], "plus.forwardslash.minus"),
        (["appstore"], "bag"), (["maps"], "map"), (["activitymonitor"], "waveform.path.ecg"), (["books", "kindle"], "book"), (["wireshark", "hopper", "ghidra"], "magnifyingglass"),
    ]

    public static func name(bundleID: String, app: String) -> String {
        let id = bundleID.lowercased(), title = app.lowercased()
        // Short names only count as whole words: "arc" isn't in "search".
        func fits(_ part: String, _ text: String) -> Bool {
            if part.count > 5 || part.contains(".") { return text.contains(part) }
            return text.split { !$0.isLetter && !$0.isNumber }.contains { $0 == part }
        }
        return known.first { $0.parts.contains { fits($0, id) || fits($0, title) } }?.symbol ?? "macwindow"
    }
}
