import AppKit
import CoreGraphics
import Foundation

/// Asks other apps something, in a small program of its own and never on the main thread: an app that's busy, or
/// macOS asking you for permission, can take as long as it likes without anything of ours standing still.
enum AppScript {
    /// One question at a time.
    private static let queue = DispatchQueue(label: "io.github.newdock.scripts", qos: .utility)

    /// Runs `work` where waiting is fine, then hands its answer to the main thread.
    static func later<T>(_ work: @escaping () -> T, then done: @escaping @MainActor (T) -> Void) {
        let job = Carrier((work, done))
        queue.async {
            let answer = Carrier(job.value.0())
            DispatchQueue.main.async { MainActor.assumeIsolated { job.value.1(answer.value) } }
        }
    }

    /// nil when it went wrong or took too long. Only from inside `later`.
    static func run(_ source: String, seconds: Double = 20) -> String? {
        let p = Process(), into = Pipe(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-"]
        p.standardInput = into
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        into.fileHandleForWriting.write(Data(source.utf8))
        try? into.fileHandleForWriting.close()
        let slow = Carrier(p)
        let stop = DispatchWorkItem { if slow.value.isRunning { slow.value.terminate() } }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + seconds, execute: stop)
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        stop.cancel()
        guard p.terminationStatus == 0 else { return nil }
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .newlines)
    }

    /// Takes a value from one thread to the next. Nobody uses it on both at once.
    private final class Carrier<T>: @unchecked Sendable {
        let value: T
        init(_ value: T) { self.value = value }
    }
}

/// How to control a media session.
enum MediaControl: Equatable {
    case mediaKeys                                   // system / unknown player
    case app(String)                                 // "Spotify", "Music"
    case tab(browser: String, kind: BrowserMedia.Kind, window: Int, tab: Int)
}

enum MediaAction { case playPause, next, previous }

struct NowPlayingInfo: Equatable {
    var title: String
    var artist: String
    var isPlaying: Bool?           // nil = unknown
    var artwork: NSImage?
    var appIcon: NSImage?
    var source: String? = nil      // "YouTube · Chrome", "Spotify"…
    var artworkURL: URL? = nil     // e.g. YouTube thumbnail
    var control: MediaControl = .mediaKeys

    /// Stable identity, used to keep the same session selected between refreshes.
    var key: String {
        switch control {
        case .mediaKeys:                     return "system"
        case .app(let name):                 return "app:" + name
        case .tab(let b, _, let w, let t):   return "tab:\(b):\(w):\(t)"
        }
    }

    static func == (a: NowPlayingInfo, b: NowPlayingInfo) -> Bool {
        a.title == b.title && a.artist == b.artist && a.isPlaying == b.isPlaying
            && a.source == b.source && a.key == b.key && (a.artwork == nil) == (b.artwork == nil)
    }
}

enum NowPlaying {
    private typealias GetInfoFn = @convention(c) (DispatchQueue, @escaping @convention(block) (CFDictionary?) -> Void) -> Void

    private static let getInfo: GetInfoFn? = {
        guard let h = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_LAZY),
              let sym = dlsym(h, "MRMediaRemoteGetNowPlayingInfo") else { return nil }
        return unsafeBitCast(sym, to: GetInfoFn.self)
    }()

    /// Every media session we can find: system Now Playing, Music / Spotify, and every music tab
    /// in your browsers (so you can switch between them).
    /// `shown` is the key of the session you see. It's asked whether it's playing, or the first one if it's gone.
    @MainActor static func fetchSessions(includeBrowsers: Bool, shown: String?, _ done: @escaping @MainActor ([NowPlayingInfo]) -> Void) {
        guard let getInfo else { AppScript.later({ collect(system: nil, includeBrowsers, shown) }, then: done); return }
        getInfo(DispatchQueue.main) { dict in
            let d = (dict as NSDictionary?) as? [String: Any] ?? [:]
            let title = d["kMRMediaRemoteNowPlayingInfoTitle"] as? String ?? ""
            let artist = d["kMRMediaRemoteNowPlayingInfoArtist"] as? String ?? ""
            let rate = d["kMRMediaRemoteNowPlayingInfoPlaybackRate"] as? Double ?? 0
            let art = d["kMRMediaRemoteNowPlayingInfoArtworkData"] as? Data
            Task { @MainActor in
                let system = title.isEmpty ? nil
                    : NowPlayingInfo(title: title, artist: artist, isPlaying: rate > 0,
                                     artwork: art.flatMap { NSImage(data: $0) }, appIcon: nil, source: "Now Playing")
                AppScript.later({ collect(system: system, includeBrowsers, shown) }, then: done)
            }
        }
    }

    private static func collect(system: NowPlayingInfo?, _ includeBrowsers: Bool, _ shown: String?) -> [NowPlayingInfo] {
        let apps = playerApps()
        var list: [NowPlayingInfo] = []
        list += apps.filter { $0.isPlaying == true }
        if includeBrowsers { list += BrowserMedia.sessions() }
        list += apps.filter { $0.isPlaying != true }
        // The system session is usually one of the above; only add it if it's something else.
        if let system, !list.contains(where: { $0.title == system.title }) { list.insert(system, at: 0) }
        // Works when JavaScript from Apple Events is on.
        let i = list.firstIndex { $0.key == shown } ?? 0
        if list.indices.contains(i), case .tab = list[i].control { list[i].isPlaying = BrowserMedia.playState(of: list[i]) }
        return list
    }

    /// Asks Spotify and Music (only if they're already open).
    private static func playerApps() -> [NowPlayingInfo] {
        let players = [("com.spotify.client", "Spotify"), ("com.apple.Music", "Music")]
        var result: [NowPlayingInfo] = []
        for (bundleID, name) in players {
            guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else { continue }
            let source = """
            tell application "\(name)"
                if player state is playing or player state is paused then
                    return (name of current track) & "||" & (artist of current track) & "||" & (player state as string)
                end if
            end tell
            """
            guard let out = AppScript.run(source) else { continue }
            let parts = out.components(separatedBy: "||")
            guard parts.count == 3, !parts[0].isEmpty else { continue }
            result.append(NowPlayingInfo(title: parts[0], artist: parts[1], isPlaying: parts[2] == "playing",
                                         artwork: nil, appIcon: app.icon, source: name, control: .app(name)))
        }
        return result
    }

    /// Plays/pauses/skips the given session. Answers false if a browser tab couldn't be controlled
    /// directly (JavaScript from Apple Events is off); media keys are used instead.
    @MainActor static func perform(_ action: MediaAction, on info: NowPlayingInfo?, _ done: @escaping @MainActor (Bool) -> Void) {
        switch info?.control ?? .mediaKeys {
        case .mediaKeys:
            pressKey(action)
            done(true)
        case .app(let name):
            let verb: String
            switch action {
            case .playPause: verb = "playpause"
            case .next:      verb = "next track"
            case .previous:  verb = "previous track"
            }
            AppScript.later({ AppScript.run("tell application \"\(name)\" to \(verb)", seconds: 5) != nil }) { worked in
                if !worked { pressKey(action) }
                done(true)
            }
        case .tab(let browser, let kind, let w, let t):
            let js: String
            switch action {
            case .playPause: js = BrowserMedia.jsToggle
            case .next:      js = BrowserMedia.jsNext
            case .previous:  js = BrowserMedia.jsPrevious
            }
            AppScript.later({ BrowserMedia.runJS(js, browser: browser, kind: kind, window: w, tab: t) != nil }) { worked in
                if !worked { pressKey(action) }
                done(worked)
            }
        }
    }

    /// Asked in tenths of a second: whole numbers look the same in every language.
    @MainActor static func position(of info: NowPlayingInfo?, _ done: @escaping @MainActor ((at: Double, of: Double)?) -> Void) {
        let ask: () -> String?
        switch info?.control {
        case .app(let name):
            let length = name == "Spotify" ? "(duration of current track) / 100" : "(duration of current track) * 10"
            ask = { AppScript.run("tell application \"\(name)\" to return ((round (player position * 10)) as string) & \"||\" & ((round (\(length))) as string)") }
        case .tab(let browser, let kind, let w, let t): ask = { BrowserMedia.runJS(BrowserMedia.jsPosition, browser: browser, kind: kind, window: w, tab: t) }
        default: done(nil); return
        }
        AppScript.later(ask) { out in
            let p = (out ?? "").components(separatedBy: "||").compactMap(Double.init)
            done(p.count == 2 && p[0] >= 0 ? (p[0] / 10, p[1] / 10) : nil)
        }
    }

    private static func pressKey(_ action: MediaAction) {
        switch action {
        case .playPause: MediaKeys.press(MediaKeys.playPause)
        case .next:      MediaKeys.press(MediaKeys.next)
        case .previous:  MediaKeys.press(MediaKeys.previous)
        }
    }
}

/// Reads music / video titles from browser tabs (YouTube, YouTube Music, Spotify Web, SoundCloud…)
/// and controls them. Chrome, Edge, Brave, Arc, Vivaldi, Opera and Safari use AppleScript
/// (macOS asks once per browser). Firefox has no AppleScript, so its window title is read instead
/// (needs Screen Recording permission).
enum BrowserMedia {
    enum Kind: Equatable { case chromium, safari }

    static let browsers: [(id: String, name: String, kind: Kind)] = [
        ("com.google.Chrome", "Google Chrome", .chromium),
        ("com.microsoft.edgemac", "Microsoft Edge", .chromium),
        ("com.brave.Browser", "Brave Browser", .chromium),
        ("company.thebrowser.Browser", "Arc", .chromium),
        ("com.vivaldi.Vivaldi", "Vivaldi", .chromium),
        ("com.operasoftware.Opera", "Opera", .chromium),
        ("com.apple.Safari", "Safari", .safari),
    ]
    static let firefoxID = "org.mozilla.firefox"

    struct Tab {
        let url: String
        let title: String
        let browser: String        // app name for AppleScript
        let kind: Kind?            // nil = Firefox (can't control)
        let window: Int
        let index: Int
        let icon: NSImage?
    }

    /// Sites checked in this order (music sites before plain YouTube).
    private static let sites: [(match: String, name: String)] = [
        ("music.youtube.com", "YouTube Music"),
        ("open.spotify.com", "Spotify"),
        ("soundcloud.com", "SoundCloud"),
        ("music.apple.com", "Apple Music"),
        ("deezer.com", "Deezer"),
        ("tidal.com", "TIDAL"),
        ("music.amazon", "Amazon Music"),
        ("anghami.com", "Anghami"),
        ("youtube.com/watch", "YouTube"),
        ("youtu.be", "YouTube"),
        ("twitch.tv", "Twitch"),
    ]

    // MARK: JavaScript (single quotes only, so it fits inside an AppleScript string)

    static let jsToggle = "(function(){var ms=Array.prototype.slice.call(document.querySelectorAll('video,audio'));var m=ms.filter(function(x){return !x.paused})[0]||ms[0];if(!m){var b=document.querySelector('[data-testid=control-button-playpause],.play-pause-button,.playControl,#play-pause-button');if(b){b.click();return 'clicked'}return 'none'}if(m.paused){m.play()}else{m.pause()}return m.paused?'paused':'playing'})()"
    static let jsNext = "(function(){var l=['.ytp-next-button','.next-button','[data-testid=control-button-skip-forward]','.skipControl__next','[aria-label*=Next]'];for(var i=0;i<l.length;i++){var b=document.querySelector(l[i]);if(b){b.click();return 'ok'}}var m=document.querySelector('video,audio');if(m&&m.duration){m.currentTime=m.duration-0.1;return 'seek'}return 'none'})()"
    static let jsPrevious = "(function(){var l=['.ytp-prev-button','.previous-button','[data-testid=control-button-skip-back]','.skipControl__previous','[aria-label*=Previous]'];for(var i=0;i<l.length;i++){var b=document.querySelector(l[i]);if(b&&b.offsetParent){b.click();return 'ok'}}var m=document.querySelector('video,audio');if(m){m.currentTime=0;return 'seek'}return 'none'})()"
    static let jsState = "(function(){var ms=Array.prototype.slice.call(document.querySelectorAll('video,audio'));if(!ms.length)return 'none';return ms.some(function(x){return !x.paused})?'playing':'paused'})()"

    /// Players that keep their sound out of the page still show the time in it.
    static let jsPosition = "(function(){var ms=Array.prototype.slice.call(document.querySelectorAll('video,audio'));var m=ms.filter(function(x){return !x.paused})[0]||ms[0];if(m&&m.duration&&isFinite(m.duration))return Math.round(m.currentTime*10)+'||'+Math.round(m.duration*10);function t(s){var e=document.querySelector(s);return e?e.textContent.trim():''}function n(x){return x.replace('-','').split(':').reduce(function(p,c){return p*60+(parseInt(c,10)||0)},0)*10}var a=t('[data-testid=playback-position]')||t('.playbackTimeline__timePassed span:last-child');var b=t('[data-testid=playback-duration]')||t('.playbackTimeline__duration span:last-child');return a?n(a)+'||'+n(b):'none'})()"

    /// Runs JavaScript in one tab. Needs "Allow JavaScript from Apple Events" in the browser.
    static func runJS(_ js: String, browser: String, kind: Kind, window: Int, tab: Int) -> String? {
        let source: String
        switch kind {
        case .chromium:
            source = "tell application \"\(browser)\" to execute tab \(tab) of window \(window) javascript \"\(js)\""
        case .safari:
            source = "tell application \"Safari\" to do JavaScript \"\(js)\" in tab \(tab) of window \(window)"
        }
        return AppScript.run(source)
    }

    /// All music tabs, best first.
    static func sessions() -> [NowPlayingInfo] {
        let tabs = allTabs()
        var result: [NowPlayingInfo] = []
        var used = Set<String>()
        for site in sites {
            for tab in tabs where tab.url.contains(site.match) && !isIdle(tab, site: site.name) {
                let id = "\(tab.browser):\(tab.window):\(tab.index)"
                guard used.insert(id).inserted else { continue }
                result.append(info(from: tab, site: site.name))
            }
        }
        return result
    }

    /// Asks the tab whether its media is playing (nil if JavaScript isn't allowed).
    static func playState(of info: NowPlayingInfo) -> Bool? {
        guard case .tab(let b, let kind, let w, let t) = info.control,
              let out = runJS(jsState, browser: b, kind: kind, window: w, tab: t) else { return nil }
        return out == "playing" ? true : (out == "paused" ? false : nil)
    }

    /// Triggers the macOS permission prompts now (for browsers that are open).
    @MainActor static func requestAccess() {
        func isOpen(_ id: String) -> Bool {
            !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty
        }
        var names: [String] = browsers.filter { isOpen($0.id) }.map { $0.name }
        if isOpen("com.spotify.client") { names.append("Spotify") }
        if isOpen("com.apple.Music") { names.append("Music") }
        let all = names
        AppScript.later({ for name in all { _ = AppScript.run("tell application \"\(name)\" to count windows", seconds: 120) } }, then: { _ in })
        if isOpen(firefoxID), !CGPreflightScreenCaptureAccess() {
            CGRequestScreenCaptureAccess()
        }
    }

    // MARK: Reading tabs

    private static func allTabs() -> [Tab] {
        var tabs: [Tab] = []
        for b in browsers {
            guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: b.id).first else { continue }
            let titles = b.kind == .safari ? "name" : "title"
            let source = """
            tell application "\(b.name)"
                set out to ""
                repeat with i from 1 to (count of windows)
                    try
                        set us to URL of tabs of window i
                        set ts to \(titles) of tabs of window i
                        repeat with j from 1 to (count of us)
                            try
                                set out to out & i & "|||" & j & "|||" & (item j of us) & "|||" & (item j of ts) & linefeed
                            end try
                        end repeat
                    end try
                end repeat
                return out
            end tell
            """
            guard let out = AppScript.run(source) else { continue }
            for line in out.split(separator: "\n") {
                let parts = line.components(separatedBy: "|||")
                guard parts.count == 4, let w = Int(parts[0]), let t = Int(parts[1]) else { continue }
                tabs.append(Tab(url: parts[2], title: parts[3], browser: b.name, kind: b.kind,
                                window: w, index: t, icon: app.icon))
            }
        }
        tabs += firefoxTabs()
        return tabs
    }

    /// Firefox: active tab title from its window name (Screen Recording permission needed).
    private static func firefoxTabs() -> [Tab] {
        guard CGPreflightScreenCaptureAccess(),
              let ff = NSRunningApplication.runningApplications(withBundleIdentifier: firefoxID).first,
              let list = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        else { return [] }
        var tabs: [Tab] = []
        var n = 0
        for w in list where (w[kCGWindowOwnerPID as String] as? Int) == Int(ff.processIdentifier) {
            guard var name = w[kCGWindowName as String] as? String, !name.isEmpty else { continue }
            for suffix in [" — Mozilla Firefox", " - Mozilla Firefox", " — Firefox"] {
                if name.hasSuffix(suffix) { name = String(name.dropLast(suffix.count)) }
            }
            let url: String
            if name.contains("YouTube Music") { url = "music.youtube.com" }
            else if name.hasSuffix("- YouTube") { url = "youtube.com/watch" }
            else if name.contains("SoundCloud") { url = "soundcloud.com" }
            else if name.contains(" • ") { url = "open.spotify.com" }
            else { continue }
            n += 1
            tabs.append(Tab(url: url, title: name, browser: "Firefox", kind: nil, window: n, index: 0, icon: ff.icon))
        }
        return tabs
    }

    private static func shortName(_ name: String) -> String {
        name.replacingOccurrences(of: "Google ", with: "")
            .replacingOccurrences(of: "Microsoft ", with: "")
            .replacingOccurrences(of: " Browser", with: "")
    }

    /// Tabs that are on a music site but not playing anything (home pages, paused Spotify…).
    private static func isIdle(_ tab: Tab, site: String) -> Bool {
        let t = tab.title.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { return true }
        switch site {
        case "Spotify":       return t.contains("Spotify")
        case "YouTube Music": return t == "YouTube Music"
        case "SoundCloud":    return !(t.hasPrefix("Stream ") || t.contains(" by "))
        default:              return false
        }
    }

    // MARK: Turning a tab title into song + artist

    private static func info(from tab: Tab, site: String) -> NowPlayingInfo {
        var t = tab.title
        if let r = t.range(of: #"^\(\d+\)\s*"#, options: .regularExpression) { t.removeSubrange(r) }
        for marker in ["▶ ", "▶︎ ", "► "] { t = t.replacingOccurrences(of: marker, with: "") }
        for suffix in [" - YouTube Music", " - YouTube", " | Spotify", " - Apple Music", " on Apple Music", " | Deezer", " | TIDAL"] {
            if t.hasSuffix(suffix) { t = String(t.dropLast(suffix.count)) }
        }
        if site == "SoundCloud" {
            if let bar = t.range(of: " | ") { t = String(t[..<bar.lowerBound]) }
            if t.hasPrefix("Stream ") { t = String(t.dropFirst("Stream ".count)) }
        }

        var title = t, artist = ""
        if let r = t.range(of: " • ") {
            title = String(t[..<r.lowerBound]); artist = String(t[r.upperBound...])
        } else if let r = t.range(of: " by ", options: .backwards), site != "YouTube" {
            title = String(t[..<r.lowerBound]); artist = String(t[r.upperBound...])
        } else if let r = t.range(of: " - ") {
            artist = String(t[..<r.lowerBound]); title = String(t[r.upperBound...])
        }

        var control = MediaControl.mediaKeys
        if let kind = tab.kind {
            control = MediaControl.tab(browser: tab.browser, kind: kind, window: tab.window, tab: tab.index)
        }
        return NowPlayingInfo(title: title.trimmingCharacters(in: .whitespaces),
                              artist: artist.trimmingCharacters(in: .whitespaces),
                              isPlaying: nil, artwork: nil, appIcon: tab.icon,
                              source: "\(site) · \(shortName(tab.browser))",
                              artworkURL: youTubeThumbnail(tab.url),
                              control: control)
    }

    private static func youTubeThumbnail(_ url: String) -> URL? {
        guard url.contains("youtu"), let comps = URLComponents(string: url) else { return nil }
        var id = comps.queryItems?.first(where: { $0.name == "v" })?.value
        if id == nil, comps.host?.contains("youtu.be") == true {
            id = comps.path.split(separator: "/").first.map(String.init)
        }
        guard let id, !id.isEmpty else { return nil }
        return URL(string: "https://i.ytimg.com/vi/\(id)/mqdefault.jpg")
    }
}
