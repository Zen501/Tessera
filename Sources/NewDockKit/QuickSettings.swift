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
    private var isAsking = false

    func start() {
        refresh()
        refreshMedia()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    /// Somebody else, such as the lyrics window, still wants to know what's playing.
    var isWatched = false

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
        // An app that takes its time shouldn't be asked again before it has answered.
        guard !isAsking else { return }
        isAsking = true
        NowPlaying.fetchSessions(includeBrowsers: readBrowsers, shown: selectedKey) { [weak self] found in
            guard let self else { return }
            self.isAsking = false
            var list = found
            for i in list.indices {
                if let url = list[i].artworkURL, list[i].artwork == nil {
                    if let cached = self.artworkCache[url] { list[i].artwork = cached } else { self.loadArtwork(url) }
                }
            }
            // Keep showing the same session if it's still there
            var index = 0
            if let key = self.selectedKey, let i = list.firstIndex(where: { $0.key == key }) { index = i }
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
        NowPlaying.perform(action, on: info) { [weak self] worked in
            guard let self else { return }
            if !worked, case .tab(let browser, let kind, _, _)? = info?.control {
                let menu = kind == .safari
                    ? "Safari ▸ Settings ▸ Advanced ▸ Show features for web developers, then Develop ▸ Allow JavaScript from Apple Events"
                    : "\(browser) ▸ View ▸ Developer ▸ Allow JavaScript from Apple Events"
                self.browserHint = "To control background tabs, turn on: \(menu)"
            } else {
                self.browserHint = nil
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.refreshMedia() }
        }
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
    override func didClose() { if !state.isWatched { state.stop() } }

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
