import AppKit
import SwiftUI
import CoreAudio
import AudioToolbox
import CoreWLAN

// MARK: - System controls

/// Output volume + mute of the current speakers/headphones (CoreAudio).
enum SystemVolume {
    private static func outputDevice() -> AudioDeviceID? {
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        return status == noErr && device != kAudioObjectUnknown ? device : nil
    }

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioDevicePropertyScopeOutput,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    static func get() -> Float? {
        guard let device = outputDevice() else { return nil }
        var addr = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
        guard AudioObjectHasProperty(device, &addr) else { return nil }
        var volume = Float32(0)
        var size = UInt32(MemoryLayout<Float32>.size)
        return AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &volume) == noErr ? volume : nil
    }

    static func set(_ value: Float) {
        guard let device = outputDevice() else { return }
        var addr = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
        var volume = Float32(max(0, min(1, value)))
        _ = AudioObjectSetPropertyData(device, &addr, 0, nil, UInt32(MemoryLayout<Float32>.size), &volume)
    }

    static func isMuted() -> Bool {
        guard let device = outputDevice() else { return false }
        var addr = address(kAudioDevicePropertyMute)
        guard AudioObjectHasProperty(device, &addr) else { return false }
        var muted = UInt32(0)
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &muted) == noErr && muted != 0
    }

    static func setMuted(_ muted: Bool) {
        guard let device = outputDevice() else { return }
        var addr = address(kAudioDevicePropertyMute)
        var value = UInt32(muted ? 1 : 0)
        _ = AudioObjectSetPropertyData(device, &addr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value)
    }
}

/// Built-in display brightness. Uses Apple's DisplayServices (works on Apple Silicon and Intel
/// built-in screens). External monitors usually don't support this.
enum DisplayBrightness {
    private typealias GetFn = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetFn = @convention(c) (CGDirectDisplayID, Float) -> Int32

    private static let handle = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)
    private static let getFn: GetFn? = handle.flatMap { dlsym($0, "DisplayServicesGetBrightness") }
        .map { unsafeBitCast($0, to: GetFn.self) }
    private static let setFn: SetFn? = handle.flatMap { dlsym($0, "DisplayServicesSetBrightness") }
        .map { unsafeBitCast($0, to: SetFn.self) }

    private static var display: CGDirectDisplayID {
        var ids = [CGDirectDisplayID](repeating: 0, count: 8)
        var count: UInt32 = 0
        if CGGetOnlineDisplayList(8, &ids, &count) == .success {
            for id in ids.prefix(Int(count)) where CGDisplayIsBuiltin(id) != 0 { return id }
        }
        return CGMainDisplayID()
    }

    static func get(_ id: CGDirectDisplayID) -> Float? {
        guard let getFn else { return nil }
        var value: Float = 0
        return getFn(id, &value) == 0 ? value : nil
    }

    static func set(_ value: Float, _ id: CGDirectDisplayID) { _ = setFn?(id, max(0, min(1, value))) }

    static func get() -> Float? {
        guard let getFn else { return nil }
        var value: Float = 0
        return getFn(display, &value) == 0 ? value : nil
    }

    static func set(_ value: Float) {
        _ = setFn?(display, max(0, min(1, value)))
    }
}

enum WiFiControl {
    static var interface: CWInterface? { CWWiFiClient.shared().interface() }
    static var isOn: Bool { interface?.powerOn() ?? false }
    /// Network name (macOS only gives this if Location Services is allowed).
    static var networkName: String? { interface?.ssid() }

    static func setOn(_ on: Bool) {
        guard let iface = interface else { return }
        do {
            try iface.setPower(on)
        } catch {
            runShell("networksetup -setairportpower \(iface.interfaceName ?? "en0") \(on ? "on" : "off")")
        }
    }
}

enum BluetoothControl {
    private typealias SetFn = @convention(c) (Int32) -> Void
    private static let setFn: SetFn? = {
        guard let h = dlopen("/System/Library/Frameworks/IOBluetooth.framework/IOBluetooth", RTLD_LAZY),
              let sym = dlsym(h, "IOBluetoothPreferenceSetControllerPowerState") else { return nil }
        return unsafeBitCast(sym, to: SetFn.self)
    }()

    static var canToggle: Bool { setFn != nil }
    static func setOn(_ on: Bool) { setFn?(on ? 1 : 0) }
}

/// Presses the keyboard's media keys, so play/pause/next work for any player.
enum MediaKeys {
    static let playPause: Int32 = 16
    static let next: Int32 = 17
    static let previous: Int32 = 18

    static func press(_ key: Int32) {
        for down in [true, false] {
            let flags = NSEvent.ModifierFlags(rawValue: down ? 0xa00 : 0xb00)
            let data1 = (Int(key) << 16) | ((down ? 0xa : 0xb) << 8)
            guard let event = NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: flags,
                                                 timestamp: 0, windowNumber: 0, context: nil,
                                                 subtype: 8, data1: data1, data2: -1) else { continue }
            event.cgEvent?.post(tap: .cghidEventTap)
        }
    }
}

// MARK: - Now Playing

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
    @MainActor static func fetchSessions(includeBrowsers: Bool, _ done: @escaping @MainActor ([NowPlayingInfo]) -> Void) {
        guard let getInfo else { done(collect(system: nil, includeBrowsers)); return }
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
                done(collect(system: system, includeBrowsers))
            }
        }
    }

    @MainActor private static func collect(system: NowPlayingInfo?, _ includeBrowsers: Bool) -> [NowPlayingInfo] {
        let apps = playerApps()
        var list: [NowPlayingInfo] = []
        list += apps.filter { $0.isPlaying == true }
        if includeBrowsers { list += BrowserMedia.sessions() }
        list += apps.filter { $0.isPlaying != true }
        // The system session is usually one of the above; only add it if it's something else.
        if let system, !list.contains(where: { $0.title == system.title }) { list.insert(system, at: 0) }
        return list
    }

    /// Asks Spotify and Music (only if they're already open).
    @MainActor private static func playerApps() -> [NowPlayingInfo] {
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
            guard let out = runScript(source)?.stringValue else { continue }
            let parts = out.components(separatedBy: "||")
            guard parts.count == 3, !parts[0].isEmpty else { continue }
            result.append(NowPlayingInfo(title: parts[0], artist: parts[1], isPlaying: parts[2] == "playing",
                                         artwork: nil, appIcon: app.icon, source: name, control: .app(name)))
        }
        return result
    }

    @MainActor static func runScript(_ source: String) -> NSAppleEventDescriptor? {
        var error: NSDictionary?
        let result = NSAppleScript(source: source)?.executeAndReturnError(&error)
        return error == nil ? result : nil
    }

    /// Plays/pauses/skips the given session. Returns false if a browser tab couldn't be controlled
    /// directly (JavaScript from Apple Events is off); media keys are used instead.
    @MainActor @discardableResult
    static func perform(_ action: MediaAction, on info: NowPlayingInfo?) -> Bool {
        switch info?.control ?? .mediaKeys {
        case .mediaKeys:
            pressKey(action)
            return true
        case .app(let name):
            let verb: String
            switch action {
            case .playPause: verb = "playpause"
            case .next:      verb = "next track"
            case .previous:  verb = "previous track"
            }
            if runScript("tell application \"\(name)\" to \(verb)") == nil { pressKey(action) }
            return true
        case .tab(let browser, let kind, let w, let t):
            let js: String
            switch action {
            case .playPause: js = BrowserMedia.jsToggle
            case .next:      js = BrowserMedia.jsNext
            case .previous:  js = BrowserMedia.jsPrevious
            }
            if BrowserMedia.runJS(js, browser: browser, kind: kind, window: w, tab: t) != nil { return true }
            pressKey(action)
            return false
        }
    }

    /// Asked in tenths of a second: whole numbers look the same in every language.
    @MainActor static func position(of info: NowPlayingInfo?) -> (at: Double, of: Double)? {
        let out: String?
        switch info?.control {
        case .app(let name):
            let length = name == "Spotify" ? "(duration of current track) / 100" : "(duration of current track) * 10"
            out = runScript("tell application \"\(name)\" to return ((round (player position * 10)) as string) & \"||\" & ((round (\(length))) as string)")?.stringValue
        case .tab(let browser, let kind, let w, let t): out = BrowserMedia.runJS(BrowserMedia.jsPosition, browser: browser, kind: kind, window: w, tab: t)
        default: out = nil
        }
        let p = (out ?? "").components(separatedBy: "||").compactMap(Double.init)
        return p.count == 2 && p[0] >= 0 ? (p[0] / 10, p[1] / 10) : nil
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
    @MainActor static func runJS(_ js: String, browser: String, kind: Kind, window: Int, tab: Int) -> String? {
        let source: String
        switch kind {
        case .chromium:
            source = "tell application \"\(browser)\" to execute tab \(tab) of window \(window) javascript \"\(js)\""
        case .safari:
            source = "tell application \"Safari\" to do JavaScript \"\(js)\" in tab \(tab) of window \(window)"
        }
        return NowPlaying.runScript(source)?.stringValue
    }

    /// All music tabs, best first.
    @MainActor static func sessions() -> [NowPlayingInfo] {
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
    @MainActor static func playState(of info: NowPlayingInfo) -> Bool? {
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
        for name in names {
            _ = NowPlaying.runScript("tell application \"\(name)\" to count windows")
        }
        if isOpen(firefoxID), !CGPreflightScreenCaptureAccess() {
            CGRequestScreenCaptureAccess()
        }
    }

    // MARK: Reading tabs

    @MainActor private static func allTabs() -> [Tab] {
        var tabs: [Tab] = []
        for b in browsers {
            guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: b.id).first else { continue }
            let titleRef = b.kind == .safari ? "name of t" : "title of t"
            let source = """
            tell application "\(b.name)"
                set out to ""
                repeat with i from 1 to (count of windows)
                    repeat with j from 1 to (count of tabs of window i)
                        try
                            set t to tab j of window i
                            set out to out & i & "|||" & j & "|||" & (URL of t) & "|||" & (\(titleRef)) & linefeed
                        end try
                    end repeat
                end repeat
                return out
            end tell
            """
            guard let out = NowPlaying.runScript(source)?.stringValue else { continue }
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

// MARK: - State

@MainActor
final class QuickSettingsState: ObservableObject {
    @Published var volume: Float = 0.5
    @Published var muted = false
    @Published var hasVolume = true
    @Published var brightness: Float = 0.5
    @Published var hasBrightness = false
    @Published var wifiOn = false
    @Published var wifiName: String?

    /// All media sessions found (Music, Spotify, every music tab…) and which one is shown.
    @Published private(set) var sessions: [NowPlayingInfo] = []
    @Published private(set) var selected = 0
    /// Shown when a background tab can't be controlled directly.
    @Published private(set) var browserHint: String?

    var nowPlaying: NowPlayingInfo? { sessions.indices.contains(selected) ? sessions[selected] : nil }

    /// Read music from browser tabs too (Settings → Now Playing)
    var readBrowsers = true

    private var timer: Timer?
    private var ticks = 0
    private var holdUntil = Date.distantPast   // don't fight the slider while you drag it
    private var artworkCache: [URL: NSImage] = [:]
    private var selectedKey: String?

    func start() {
        refresh()
        refreshMedia()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func tick() {
        ticks += 1
        if Date() > holdUntil { refresh() }
        if ticks % 2 == 0 { refreshMedia() }
    }

    func refresh() {
        if let v = SystemVolume.get() {
            if !hasVolume { hasVolume = true }
            if abs(v - volume) > 0.005 { volume = v }
        } else if hasVolume {
            hasVolume = false
        }
        let m = SystemVolume.isMuted()
        if m != muted { muted = m }

        if let b = DisplayBrightness.get() {
            if !hasBrightness { hasBrightness = true }
            if abs(b - brightness) > 0.005 { brightness = b }
        } else if hasBrightness {
            hasBrightness = false
        }

        let on = WiFiControl.isOn
        if on != wifiOn { wifiOn = on }
        let name = WiFiControl.networkName
        if name != wifiName { wifiName = name }
    }

    func refreshMedia() {
        NowPlaying.fetchSessions(includeBrowsers: readBrowsers) { [weak self] found in
            guard let self else { return }
            var list = found
            for i in list.indices {
                if let url = list[i].artworkURL, list[i].artwork == nil {
                    if let cached = self.artworkCache[url] { list[i].artwork = cached } else { self.loadArtwork(url) }
                }
            }
            // Keep showing the same session if it's still there
            var index = 0
            if let key = self.selectedKey, let i = list.firstIndex(where: { $0.key == key }) { index = i }
            // Ask the shown tab if it's playing (works when JavaScript from Apple Events is on)
            if list.indices.contains(index), case .tab = list[index].control {
                list[index].isPlaying = BrowserMedia.playState(of: list[index])
            }
            if list != self.sessions { self.sessions = list }
            if index != self.selected { self.selected = index }
            self.selectedKey = self.nowPlaying?.key
        }
    }

    func select(_ offset: Int) {
        guard !sessions.isEmpty else { return }
        selected = (selected + offset + sessions.count) % sessions.count
        selectedKey = nowPlaying?.key
        refreshMedia()
    }

    /// Downloads a thumbnail (e.g. YouTube) once and caches it.
    private func loadArtwork(_ url: URL) {
        Task { [weak self] in
            guard let (data, _) = try? await URLSession.shared.data(from: url),
                  let image = NSImage(data: data) else { return }
            await MainActor.run {
                guard let self else { return }
                self.artworkCache[url] = image
                if let i = self.sessions.firstIndex(where: { $0.artworkURL == url }) {
                    self.sessions[i].artwork = image
                }
            }
        }
    }

    func setVolume(_ v: Float) {
        holdUntil = Date().addingTimeInterval(1.2)
        volume = v
        SystemVolume.set(v)
        if v > 0 && muted { muted = false; SystemVolume.setMuted(false) }
    }

    func toggleMute() {
        muted.toggle()
        SystemVolume.setMuted(muted)
    }

    func setBrightness(_ b: Float) {
        holdUntil = Date().addingTimeInterval(1.2)
        brightness = b
        DisplayBrightness.set(b)
    }

    func toggleWiFi() {
        holdUntil = Date().addingTimeInterval(2)
        wifiOn.toggle()
        WiFiControl.setOn(wifiOn)
    }

    func toggleBluetooth(_ status: SystemStatus) {
        BluetoothControl.setOn(!status.bluetoothOn)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { status.refresh() }
    }

    func media(_ action: MediaAction) {
        let info = nowPlaying
        if !NowPlaying.perform(action, on: info), case .tab(let browser, let kind, _, _)? = info?.control {
            let menu = kind == .safari
                ? "Safari ▸ Settings ▸ Advanced ▸ Show features for web developers, then Develop ▸ Allow JavaScript from Apple Events"
                : "\(browser) ▸ View ▸ Developer ▸ Allow JavaScript from Apple Events"
            browserHint = "To control background tabs, turn on: \(menu)"
        } else {
            browserHint = nil
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.refreshMedia() }
    }
}

/// Windows-style Quick Settings flyout, opened from the tray.
final class QuickSettingsPanel: FlyoutPanel {
    static let width: CGFloat = 360
    private let state: QuickSettingsState

    init(model: DockModel, settings: TaskbarSettings, status: SystemStatus, state: QuickSettingsState) {
        self.state = state
        super.init(settings: settings)
        setContent(QuickSettingsView(state: state, status: status, settings: settings, model: model,
                                     close: { [weak self] in self?.hide() }))
    }

    override func willOpen() { state.start() }
    override func didClose() { state.stop() }

    override func placement(anchor: NSRect, size: NSSize) -> NSPoint {
        trayPlacement(settings, anchor: anchor, size: size)
    }
}

// MARK: - Views

struct QuickSettingsView: View {
    @ObservedObject var state: QuickSettingsState
    @ObservedObject var status: SystemStatus
    @ObservedObject var settings: TaskbarSettings
    @ObservedObject var model: DockModel
    let close: () -> Void

    private var radius: CGFloat { settings.useLiquidGlass ? 24 : 12 }
    private var accent: Color { settings.vividAccent }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Toggle tiles
            HStack(spacing: 10) {
                QuickTile(symbol: state.wifiOn ? "wifi" : "wifi.slash",
                          title: "Wi-Fi",
                          subtitle: wifiSubtitle,
                          isOn: state.wifiOn, accent: accent,
                          action: { state.toggleWiFi() },
                          settingsAction: { SystemStatus.openSettings(.wifi) })
                QuickTile(symbol: status.bluetoothOn ? "antenna.radiowaves.left.and.right"
                                                     : "antenna.radiowaves.left.and.right.slash",
                          title: "Bluetooth",
                          subtitle: bluetoothSubtitle,
                          isOn: status.bluetoothOn, accent: accent,
                          action: { state.toggleBluetooth(status) },
                          settingsAction: { SystemStatus.openSettings(.bluetooth) })
                QuickTile(symbol: settings.isDark ? "moon.fill" : "sun.max.fill",
                          title: "Dark bar",
                          subtitle: settings.isDark ? "On" : "Off",
                          isOn: settings.isDark, accent: accent,
                          action: { settings.theme = settings.isDark ? .light : .dark },
                          settingsAction: { close(); model.onOpenSettings?() })
            }

            // Sliders
            if state.hasVolume {
                SliderRow(symbol: volumeSymbol,
                          value: Binding(get: { Double(state.muted ? 0 : state.volume) },
                                         set: { state.setVolume(Float($0)) }),
                          accent: accent,
                          symbolAction: { state.toggleMute() })
                    .help("Volume (click the speaker to mute)")
            }
            if state.hasBrightness {
                SliderRow(symbol: "sun.max.fill",
                          value: Binding(get: { Double(state.brightness) },
                                         set: { state.setBrightness(Float($0)) }),
                          accent: accent,
                          symbolAction: nil)
                    .help("Brightness")
            }

            NowPlayingCard(info: state.nowPlaying, accent: accent,
                           count: state.sessions.count, selected: state.selected,
                           onPrevious: { state.media(.previous) },
                           onPlayPause: { state.media(.playPause) },
                           onNext: { state.media(.next) },
                           onSwitch: { state.select($0) })
            if let hint = state.browserHint {
                Text(hint)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
            }

            Divider().opacity(0.4)

            // Footer
            HStack(spacing: 6) {
                if let b = status.battery {
                    Image(systemName: SystemStatus.batterySymbol(b))
                    Text("\(b.level)%" + (b.charging ? " · Charging" : (b.onAC ? " · Plugged in" : "")))
                        .font(.system(size: 11))
                }
                Spacer()
                footerButton("gearshape", help: "Taskbar settings") { close(); model.onOpenSettings?() }
                footerButton("switch.2", help: "System Settings") {
                    close()
                    model.launch(URL(fileURLWithPath: "/System/Applications/System Settings.app"))
                }
            }
            .font(.system(size: 13))
        }
        .padding(18)
        .frame(width: QuickSettingsPanel.width)
        .fixedSize(horizontal: false, vertical: true)
        .animation(.easeInOut(duration: 0.25), value: state.hasBrightness)
        .animation(.easeInOut(duration: 0.25), value: state.sessions.count)
        .background(BarBackground(cornerRadius: radius, settings: settings))
        .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
            .strokeBorder(Color.primary.opacity(settings.useLiquidGlass ? 0 : 0.12)))
        .environment(\.colorScheme, settings.isDark ? .dark : .light)
    }

    private var wifiSubtitle: String {
        guard state.wifiOn else { return "Off" }
        if let name = state.wifiName { return name }
        return status.network == .wifi ? "Connected" : "On"
    }

    private var bluetoothSubtitle: String {
        guard status.bluetoothOn else { return "Off" }
        let n = status.bluetoothConnected
        return n == 0 ? "On" : "\(n) connected"
    }

    private var volumeSymbol: String {
        if state.muted || state.volume == 0 { return "speaker.slash.fill" }
        if state.volume < 0.34 { return "speaker.wave.1.fill" }
        if state.volume < 0.67 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
    }

    private func footerButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Image(systemName: symbol)
            .frame(width: 28, height: 28)
            .background(RoundedRectangle(cornerRadius: 6)
                .fill(Color.primary.opacity(model.hoveredID == "qs:" + symbol ? 0.1 : 0)))
            .contentShape(Rectangle())
            .onHover { model.setHover("qs:" + symbol, $0) }
            .onTapGesture(perform: action)
            .help(help)
    }
}

struct QuickTile: View {
    let symbol: String
    let title: String
    let subtitle: String
    let isOn: Bool
    let accent: Color
    let action: () -> Void
    var settingsAction: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(isOn ? Color.white : Color.primary)
                .frame(width: 32, height: 32)
                .background(Circle().fill(isOn ? accent : Color.primary.opacity(0.12)))
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 12, weight: .semibold))
                Text(subtitle).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(isOn ? accent.opacity(0.18) : Color.primary.opacity(0.07)))
        .contentShape(Rectangle())
        .onTapGesture(perform: action)
        .popMenu { settingsAction.map { open in [MenuEntry("Open settings…", symbol: "gearshape") { open() }] } ?? [] }
        .animation(.easeOut(duration: 0.2), value: isOn)
    }
}

struct SliderRow: View {
    let symbol: String
    let value: Binding<Double>
    let accent: Color
    let symbolAction: (() -> Void)?

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .medium))
                .frame(width: 24)
                .contentShape(Rectangle())
                .onTapGesture { symbolAction?() }
            Slider(value: value, in: 0...1)
                .tint(accent)
                .controlSize(.small)
            Text("\(Int((value.wrappedValue * 100).rounded()))")
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 28, alignment: .trailing)
        }
    }
}

struct NowPlayingCard: View {
    let info: NowPlayingInfo?
    let accent: Color
    let count: Int
    let selected: Int
    let onPrevious: () -> Void
    let onPlayPause: () -> Void
    let onNext: () -> Void
    let onSwitch: (Int) -> Void

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 12) {
                artwork
                    .frame(width: 50, height: 50)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .id(info?.key ?? "none")
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
                VStack(alignment: .leading, spacing: 2) {
                    Text(info?.title ?? "Nothing playing")
                        .font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 4)
                HStack(spacing: 2) {
                    control("backward.fill", size: 12, action: onPrevious)
                    control(playSymbol, size: 16, action: onPlayPause)
                    control("forward.fill", size: 12, action: onNext)
                }
            }
            // More than one player/tab → switch between them (like Windows' media flyout)
            if count > 1 {
                HStack(spacing: 8) {
                    control("chevron.left", size: 10) { onSwitch(-1) }
                    HStack(spacing: 4) {
                        ForEach(0..<count, id: \.self) { i in
                            Capsule()
                                .fill(i == selected ? accent : Color.primary.opacity(0.25))
                                .frame(width: i == selected ? 14 : 5, height: 5)
                        }
                    }
                    control("chevron.right", size: 10) { onSwitch(1) }
                }
                .frame(height: 18)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.primary.opacity(0.07)))
        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: info)
        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: selected)
    }

    private var subtitle: String {
        guard let info else { return "Play something to see it here" }
        return [info.artist, info.source ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private var playSymbol: String {
        switch info?.isPlaying {
        case .some(true):  return "pause.fill"
        case .some(false): return "play.fill"
        case .none:        return info == nil ? "play.fill" : "playpause.fill"
        }
    }

    @ViewBuilder private var artwork: some View {
        if let art = info?.artwork {
            Image(nsImage: art).resizable().scaledToFill()
        } else if let icon = info?.appIcon {
            Image(nsImage: icon).resizable().scaledToFit().padding(4)
                .background(Color.primary.opacity(0.08))
        } else {
            ZStack {
                LinearGradient(colors: [accent.opacity(0.7), accent.opacity(0.3)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: "music.note").font(.system(size: 20, weight: .semibold)).foregroundStyle(.white)
            }
        }
    }

    private func control(_ symbol: String, size: CGFloat, action: @escaping () -> Void) -> some View {
        Image(systemName: symbol)
            .font(.system(size: size, weight: .semibold))
            .frame(width: 30, height: 30)
            .contentShape(Rectangle())
            .onTapGesture(perform: action)
    }
}
