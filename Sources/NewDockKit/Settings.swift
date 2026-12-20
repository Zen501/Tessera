import SwiftUI
import UniformTypeIdentifiers

/// Everything you can change in the Settings window. Saved automatically.
@MainActor
final class TaskbarSettings: ObservableObject {
    enum ScreenEdge: String, CaseIterable, Identifiable {
        case bottom, top, left, right
        var id: String { rawValue }
        var title: String { rawValue.capitalized }
        var isVertical: Bool { self == .left || self == .right }
    }

    enum IconAlignment: String, CaseIterable, Identifiable {
        case center, start
        var id: String { rawValue }
        var title: String { self == .center ? "Center" : "Start" }
    }

    enum Theme: String, CaseIterable, Identifiable {
        case dark, light
        var id: String { rawValue }
        var title: String { rawValue.capitalized }
    }

    enum Accent: String, CaseIterable, Identifiable {
        case blue, purple, pink, red, orange, green, mono, custom
        var id: String { rawValue }
        var color: Color {
            switch self {
            case .blue:   return Color(red: 0.30, green: 0.65, blue: 1.00)
            case .purple: return Color(red: 0.62, green: 0.45, blue: 1.00)
            case .pink:   return Color(red: 1.00, green: 0.42, blue: 0.70)
            case .red:    return Color(red: 1.00, green: 0.35, blue: 0.35)
            case .orange: return Color(red: 1.00, green: 0.60, blue: 0.20)
            case .green:  return Color(red: 0.30, green: 0.85, blue: 0.45)
            case .mono:   return Color.primary
            case .custom: return Color(red: 0.5, green: 0.5, blue: 0.5)   // real value: settings.accentColor
            }
        }
    }

    /// Windhawk-style presets: one click sets a whole look.
    enum Look: String, CaseIterable, Identifiable {
        case frame, liquid, win11, win10, win7, luna, plasma, gnome, ubuntu, chromeos, aurora, neon, synthwave, dracula, catppuccin, nord, hacker, dock, minimal, glass
        var id: String { rawValue }
        var title: String {
            switch self {
            case .frame:   return "Frame"
            case .liquid:  return "Liquid Glass"
            case .win11:   return "Windows 11"
            case .win10:   return "Windows 10"
            case .win7:    return "Windows 7 Aero"
            case .luna:    return "XP Luna"
            case .plasma:  return "KDE Plasma"
            case .gnome:   return "GNOME"
            case .ubuntu:  return "Ubuntu Dock"
            case .chromeos: return "ChromeOS Shelf"
            case .aurora:  return "Aurora"
            case .synthwave: return "Synthwave"
            case .dracula: return "Dracula"
            case .catppuccin: return "Catppuccin"
            case .nord:    return "Nord"
            case .hacker:  return "Hacker"
            case .neon:    return "Neon"
            case .dock:    return "Floating Dock"
            case .minimal: return "Minimal Pill"
            case .glass:   return "Clear Glass"
            }
        }
        var subtitle: String {
            switch self {
            case .frame:   return "Part of Tessera's screen frame, with its colors"
            case .liquid:  return "Apple's macOS 26 glass, floating"
            case .win11:   return "Centered icons, rounded highlights"
            case .win10:   return "Left aligned, square, solid dark"
            case .win7:    return "Big icons, glossy Start orb"
            case .luna:    return "Classic blue bar, green Start"
            case .plasma:  return "Floating Breeze panel, launcher left"
            case .gnome:   return "Black top bar, Activities pill"
            case .ubuntu:  return "Left side dock, orange accent"
            case .chromeos: return "Floating shelf, round launcher"
            case .aurora:  return "Glowing color gradient bar"
            case .synthwave: return "80s sunset with a rainbow edge"
            case .dracula: return "Dark purple, pink accents"
            case .catppuccin: return "Soft pastel mocha"
            case .nord:    return "Calm arctic blue-grey"
            case .hacker:  return "Black and terminal green"
            case .neon:    return "Dark glass with a glowing edge"
            case .dock:    return "Floating, rounded, centered"
            case .minimal: return "Small floating pill, apps only"
            case .glass:   return "See-through light bar"
            }
        }
        /// Corner radius of hover/active highlights
        var highlightRadius: CGFloat {
            switch self {
            case .win10: return 0
            case .win7, .luna: return 4
            case .neon:  return 8
            case .plasma: return 3
            case .gnome, .chromeos, .ubuntu, .aurora, .synthwave, .catppuccin: return 12
            case .hacker: return 2
            case .dock, .minimal, .liquid: return 10
            case .frame: return 14
            default:     return 6
            }
        }
    }

    /// Which ⌘ key opens Start when tapped on its own (like the Windows key).
    enum StartKey: String, CaseIterable, Identifiable {
        case either, left, right, off
        var id: String { rawValue }
        var title: String {
            switch self {
            case .either: return "Any ⌘"
            case .left:   return "Left ⌘"
            case .right:  return "Right ⌘"
            case .off:    return "Off"
            }
        }
    }

    /// How the Start menu opens and closes.
    enum StartAnimation: String, CaseIterable, Identifiable {
        case windows, slide, fade, zoom, bounce, off
        var id: String { rawValue }
        var title: String {
            switch self {
            case .windows: return "Windows (rise)"
            case .slide:   return "Slide"
            case .fade:    return "Fade"
            case .zoom:    return "Zoom"
            case .bounce:  return "Bounce"
            case .off:     return "Off"
            }
        }
    }

    /// Where running (unpinned) apps go on the taskbar.
    enum RunningOrder: String, CaseIterable, Identifiable {
        case recentRight, recentLeft, launchOrder
        var id: String { rawValue }
        var title: String {
            switch self {
            case .recentRight: return "App in use on the right"
            case .recentLeft:  return "App in use on the left"
            case .launchOrder: return "In the order opened"
            }
        }
    }

    @Published var runningOrder: RunningOrder { didSet { save() } }
    @Published var customAccentHex: String { didSet { save() } }
    @Published var barColorHex: String? { didSet { save() } }
    @Published var cpuColorHex: String { didSet { save() } }
    @Published var ramColorHex: String { didSet { save() } }
    @Published var showMonitorButton: Bool { didSet { save() } }
    @Published var showLanguage: Bool { didSet { save() } }
    @Published var languageAsCode: Bool { didSet { save() } }
    @Published var languageClickSwitches: Bool { didSet { save() } }
    @Published var showScriptsButton: Bool { didSet { save() } }
    @Published var terminalApp: TerminalApp { didSet { save() } }
    @Published var scripts: [ScriptShortcut] { didSet { save() } }
    @Published var rainbowEdge: Bool { didSet { save() } }
    @Published var animateRainbow: Bool { didSet { save() } }
    @Published var showCPUPill: Bool { didSet { save() } }
    @Published var showRAMPill: Bool { didSet { save() } }
    @Published var showNetPill: Bool { didSet { save() } }
    @Published var showBatteryPill: Bool { didSet { save() } }
    @Published var hideInFullscreen: Bool { didSet { save() } }
    @Published var readBrowserMedia: Bool { didSet { save() } }
    @Published var hideWhenMaximized: Bool { didSet { save() } }
    @Published var showNetwork: Bool { didSet { save() } }
    @Published var showBluetooth: Bool { didSet { save() } }
    @Published var showBattery: Bool { didSet { save() } }
    @Published var showBatteryPercent: Bool { didSet { save() } }
    @Published var autoReload: Bool { didSet { save() } }
    @Published var desktopDoubleClickStyle: Bool { didSet { save() } }
    @Published var startImageRound: Bool { didSet { save() } }
    @Published var customStartImagePath: String? { didSet { save(); loadStartImage() } }
    @Published private(set) var customStartImage: NSImage?

    @Published var startAnimation: StartAnimation { didSet { save() } }
    @Published var startKey: StartKey { didSet { save() } }
    @Published var look: Look { didSet { save() } }
    @Published var edge: ScreenEdge { didSet { save() } }
    @Published var alignment: IconAlignment { didSet { save() } }
    @Published var floating: Bool { didSet { save() } }
    @Published var iconSize: Double { didSet { save() } }
    @Published var theme: Theme { didSet { save() } }
    @Published var tint: Double { didSet { save() } }
    @Published var accent: Accent { didSet { save() } }
    @Published var showStart: Bool { didSet { save() } }
    @Published var showSearch: Bool { didSet { save() } }
    @Published var showClock: Bool { didSet { save() } }
    @Published var showDesktop: Bool { didSet { save() } }
    @Published var hideMacDock: Bool { didSet { save() } }
    @Published var liquidGlass: Bool { didSet { save() } }

    /// Liquid Glass needs macOS 26 or newer.
    static var liquidGlassSupported: Bool {
        if #available(macOS 26.0, *) { return true }
        return false
    }
    var useLiquidGlass: Bool { liquidGlass && Self.liquidGlassSupported }

    private let d = UserDefaults.standard

    init() {
        runningOrder = RunningOrder(rawValue: d.string(forKey: "runningOrder") ?? "") ?? .recentRight
        customAccentHex = d.string(forKey: "customAccentHex") ?? "#7C5CFF"
        barColorHex = d.string(forKey: "barColorHex")
        cpuColorHex = d.string(forKey: "cpuColorHex") ?? "#FF4F8B"
        ramColorHex = d.string(forKey: "ramColorHex") ?? "#4DA3FF"
        showMonitorButton = d.object(forKey: "showMonitorButton") as? Bool ?? true
        showLanguage = d.object(forKey: "showLanguage") as? Bool ?? true
        languageAsCode = d.object(forKey: "languageAsCode") as? Bool ?? false
        languageClickSwitches = d.object(forKey: "languageClickSwitches") as? Bool ?? false
        showScriptsButton = d.object(forKey: "showScriptsButton") as? Bool ?? true
        terminalApp = TerminalApp(rawValue: d.string(forKey: "terminalApp") ?? "")
            ?? (TerminalApp.kitty.isInstalled ? .kitty : .terminal)
        if let data = d.data(forKey: "scripts"), let list = try? JSONDecoder().decode([ScriptShortcut].self, from: data) {
            scripts = list
        } else {
            scripts = ScriptShortcut.defaults
        }
        rainbowEdge = d.object(forKey: "rainbowEdge") as? Bool ?? false
        animateRainbow = d.object(forKey: "animateRainbow") as? Bool ?? true
        showCPUPill = d.object(forKey: "showCPUPill") as? Bool ?? true
        showRAMPill = d.object(forKey: "showRAMPill") as? Bool ?? true
        showNetPill = d.object(forKey: "showNetPill") as? Bool ?? true
        showBatteryPill = d.object(forKey: "showBatteryPill") as? Bool ?? true
        hideInFullscreen = d.object(forKey: "hideInFullscreen") as? Bool ?? true
        readBrowserMedia = d.object(forKey: "readBrowserMedia") as? Bool ?? true
        hideWhenMaximized = d.object(forKey: "hideWhenMaximized") as? Bool ?? false
        showNetwork = d.object(forKey: "showNetwork") as? Bool ?? true
        showBluetooth = d.object(forKey: "showBluetooth") as? Bool ?? true
        showBattery = d.object(forKey: "showBattery") as? Bool ?? true
        showBatteryPercent = d.object(forKey: "showBatteryPercent") as? Bool ?? false
        autoReload = d.object(forKey: "autoReload") as? Bool ?? true
        desktopDoubleClickStyle = d.object(forKey: "desktopDoubleClickStyle") as? Bool ?? false
        startImageRound = d.object(forKey: "startImageRound") as? Bool ?? false
        customStartImagePath = d.string(forKey: "customStartImagePath")
        startAnimation = StartAnimation(rawValue: d.string(forKey: "startAnimation") ?? "") ?? .windows
        startKey    = StartKey(rawValue: d.string(forKey: "startKey") ?? "") ?? .either
        look        = Look(rawValue: d.string(forKey: "look") ?? "") ?? .win11
        edge        = ScreenEdge(rawValue: d.string(forKey: "edge") ?? "") ?? .bottom
        alignment   = IconAlignment(rawValue: d.string(forKey: "alignment") ?? "") ?? .center
        floating    = d.object(forKey: "floating") as? Bool ?? false
        iconSize    = d.object(forKey: "iconSize") as? Double ?? 28
        theme       = Theme(rawValue: d.string(forKey: "theme") ?? "") ?? .dark
        tint        = d.object(forKey: "tint") as? Double ?? 0.15
        accent      = Accent(rawValue: d.string(forKey: "accent") ?? "") ?? .blue
        showStart   = d.object(forKey: "showStart") as? Bool ?? true
        showSearch  = d.object(forKey: "showSearch") as? Bool ?? true
        showClock   = d.object(forKey: "showClock") as? Bool ?? true
        showDesktop = d.object(forKey: "showDesktop") as? Bool ?? true
        hideMacDock = d.object(forKey: "hideMacDock") as? Bool ?? true
        liquidGlass = d.object(forKey: "liquidGlass") as? Bool ?? false
        loadStartImage()
    }

    // MARK: Custom Start logo

    private func loadStartImage() {
        customStartImage = customStartImagePath.flatMap { NSImage(contentsOfFile: $0) }
    }

    /// Pick any image (PNG, JPG, SVG, HEIC…) to use as the Start button.
    func chooseStartImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.message = "Choose a logo for the Start button"
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }

        // Keep our own copy so it still works if you move or delete the original.
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("NewDock", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let ext = url.pathExtension.isEmpty ? "png" : url.pathExtension
        let dest = dir.appendingPathComponent("start-logo-\(Int(Date().timeIntervalSince1970)).\(ext)")
        if (try? FileManager.default.copyItem(at: url, to: dest)) != nil {
            customStartImagePath = dest.path
        } else {
            customStartImagePath = url.path
        }
    }

    /// The preset after the current one (used by double-clicking the desktop).
    func applyNextLook() {
        let all = Look.allCases
        let i = all.firstIndex(of: look) ?? 0
        let next = all[(i + 1) % all.count]
        if next == .liquid && !Self.liquidGlassSupported {
            apply(all[(i + 2) % all.count])
        } else {
            apply(next)
        }
    }

    private func save() {
        d.set(startAnimation.rawValue, forKey: "startAnimation")
        d.set(runningOrder.rawValue, forKey: "runningOrder")
        d.set(customAccentHex, forKey: "customAccentHex")
        d.set(barColorHex, forKey: "barColorHex")
        d.set(cpuColorHex, forKey: "cpuColorHex")
        d.set(ramColorHex, forKey: "ramColorHex")
        d.set(showMonitorButton, forKey: "showMonitorButton")
        d.set(showLanguage, forKey: "showLanguage")
        d.set(languageAsCode, forKey: "languageAsCode")
        d.set(languageClickSwitches, forKey: "languageClickSwitches")
        d.set(showScriptsButton, forKey: "showScriptsButton")
        d.set(terminalApp.rawValue, forKey: "terminalApp")
        d.set(try? JSONEncoder().encode(scripts), forKey: "scripts")
        d.set(rainbowEdge, forKey: "rainbowEdge")
        d.set(animateRainbow, forKey: "animateRainbow")
        d.set(showCPUPill, forKey: "showCPUPill")
        d.set(showRAMPill, forKey: "showRAMPill")
        d.set(showNetPill, forKey: "showNetPill")
        d.set(showBatteryPill, forKey: "showBatteryPill")
        d.set(hideInFullscreen, forKey: "hideInFullscreen")
        d.set(readBrowserMedia, forKey: "readBrowserMedia")
        d.set(hideWhenMaximized, forKey: "hideWhenMaximized")
        d.set(showNetwork, forKey: "showNetwork")
        d.set(showBluetooth, forKey: "showBluetooth")
        d.set(showBattery, forKey: "showBattery")
        d.set(showBatteryPercent, forKey: "showBatteryPercent")
        d.set(autoReload, forKey: "autoReload")
        d.set(desktopDoubleClickStyle, forKey: "desktopDoubleClickStyle")
        d.set(startImageRound, forKey: "startImageRound")
        d.set(customStartImagePath, forKey: "customStartImagePath")
        d.set(startKey.rawValue, forKey: "startKey")
        d.set(look.rawValue, forKey: "look")
        d.set(edge.rawValue, forKey: "edge")
        d.set(alignment.rawValue, forKey: "alignment")
        d.set(floating, forKey: "floating")
        d.set(iconSize, forKey: "iconSize")
        d.set(theme.rawValue, forKey: "theme")
        d.set(tint, forKey: "tint")
        d.set(accent.rawValue, forKey: "accent")
        d.set(showStart, forKey: "showStart")
        d.set(showSearch, forKey: "showSearch")
        d.set(showClock, forKey: "showClock")
        d.set(showDesktop, forKey: "showDesktop")
        d.set(hideMacDock, forKey: "hideMacDock")
        d.set(liquidGlass, forKey: "liquidGlass")
    }

    func reset() {
        apply(.win11)
        hideMacDock = true
    }

    /// Applies a preset. You can still tweak everything afterwards.
    func apply(_ preset: Look) {
        look = preset
        edge = .bottom
        liquidGlass = (preset == .liquid)
        barColorHex = nil
        rainbowEdge = (preset == .neon || preset == .synthwave)
        switch preset {
        case .frame:
            alignment = .center; floating = false; iconSize = 28; theme = .dark; tint = 0
            showStart = true; showSearch = true; showClock = true; showDesktop = false
        case .synthwave:
            alignment = .center; floating = true; iconSize = 30; theme = .dark; tint = 0.25
            accent = .custom; customAccentHex = "#FF3CAC"
            showStart = true; showSearch = true; showClock = true; showDesktop = false
        case .dracula:
            alignment = .center; floating = true; iconSize = 28; theme = .dark; tint = 0.8
            barColorHex = "#282A36"; accent = .custom; customAccentHex = "#FF79C6"
            showStart = true; showSearch = true; showClock = true; showDesktop = true
        case .catppuccin:
            alignment = .center; floating = true; iconSize = 30; theme = .dark; tint = 0.75
            barColorHex = "#1E1E2E"; accent = .custom; customAccentHex = "#CBA6F7"
            showStart = true; showSearch = true; showClock = true; showDesktop = false
        case .nord:
            alignment = .start; floating = false; iconSize = 28; theme = .dark; tint = 0.8
            barColorHex = "#2E3440"; accent = .custom; customAccentHex = "#88C0D0"
            showStart = true; showSearch = true; showClock = true; showDesktop = true
        case .hacker:
            alignment = .start; floating = false; iconSize = 24; theme = .dark; tint = 0.92
            barColorHex = "#050805"; accent = .custom; customAccentHex = "#39FF14"
            showStart = true; showSearch = false; showClock = true; showDesktop = true
        case .plasma:
            alignment = .start; floating = true; iconSize = 28; theme = .dark; tint = 0.55
            barColorHex = "#20262C"; accent = .custom; customAccentHex = "#3DAEE9"
            showStart = true; showSearch = false; showClock = true; showDesktop = true
        case .gnome:
            edge = .top; alignment = .center; floating = false; iconSize = 20; theme = .dark; tint = 0.92
            barColorHex = "#000000"; accent = .mono
            showStart = true; showSearch = false; showClock = true; showDesktop = false
        case .ubuntu:
            edge = .left; alignment = .start; floating = false; iconSize = 34; theme = .dark; tint = 0.6
            barColorHex = "#1D1D1D"; accent = .custom; customAccentHex = "#E95420"
            showStart = true; showSearch = false; showClock = true; showDesktop = false
        case .chromeos:
            alignment = .center; floating = true; iconSize = 30; theme = .dark; tint = 0.35
            accent = .custom; customAccentHex = "#8AB4F8"
            showStart = true; showSearch = false; showClock = true; showDesktop = false
        case .aurora:
            alignment = .center; floating = true; iconSize = 30; theme = .dark; tint = 0.2
            accent = .custom; customAccentHex = "#B26BFF"
            showStart = true; showSearch = true; showClock = true; showDesktop = false
        case .liquid:
            alignment = .center; floating = true; iconSize = 34; theme = .dark; tint = 0
            accent = .blue; showStart = true; showSearch = false; showClock = true; showDesktop = false
        case .win11:
            alignment = .center; floating = false; iconSize = 28; theme = .dark; tint = 0.15
            accent = .blue; showStart = true; showSearch = true; showClock = true; showDesktop = true
        case .win10:
            alignment = .start; floating = false; iconSize = 26; theme = .dark; tint = 0.6
            accent = .blue; showStart = true; showSearch = true; showClock = true; showDesktop = true
        case .win7:
            alignment = .start; floating = false; iconSize = 34; theme = .dark; tint = 0.05
            accent = .blue; showStart = true; showSearch = false; showClock = true; showDesktop = true
        case .luna:
            alignment = .start; floating = false; iconSize = 28; theme = .dark; tint = 0
            accent = .green; showStart = true; showSearch = false; showClock = true; showDesktop = true
        case .neon:
            alignment = .center; floating = true; iconSize = 30; theme = .dark; tint = 0.55
            accent = .pink; showStart = true; showSearch = true; showClock = true; showDesktop = false
        case .dock:
            alignment = .center; floating = true; iconSize = 38; theme = .dark; tint = 0.1
            accent = .mono; showStart = true; showSearch = false; showClock = false; showDesktop = false
        case .minimal:
            alignment = .center; floating = true; iconSize = 22; theme = .dark; tint = 0.35
            accent = .mono; showStart = false; showSearch = false; showClock = false; showDesktop = false
        case .glass:
            alignment = .center; floating = false; iconSize = 28; theme = .light; tint = 0
            accent = .blue; showStart = true; showSearch = true; showClock = true; showDesktop = true
        }
    }

    // Colors
    var accentColor: Color {
        if look == .frame, let host = HostSpace.accent?() { return Color(nsColor: host) }
        return accent == .custom ? (Color(hex: customAccentHex) ?? .blue) : accent.color
    }
    /// Accent that's never "mono" (for things that need a real color).
    var vividAccent: Color { accent == .mono ? Color(red: 0.30, green: 0.65, blue: 1.00) : accentColor }
    var barColor: Color? { barColorHex.flatMap { Color(hex: $0) } }
    var cpuColor: Color { Color(hex: cpuColorHex) ?? .pink }
    var ramColor: Color { Color(hex: ramColorHex) ?? .blue }

    /// Two-way bindings for ColorPickers.
    var customAccentBinding: Binding<Color> {
        Binding(get: { self.accentColor },
                set: { self.customAccentHex = $0.hexString; self.accent = .custom })
    }
    var barColorBinding: Binding<Color> {
        Binding(get: { self.barColor ?? (self.isDark ? .black : .white) },
                set: { self.barColorHex = $0.hexString; if self.tint < 0.35 { self.tint = 0.55 } })
    }
    var cpuColorBinding: Binding<Color> {
        Binding(get: { self.cpuColor }, set: { self.cpuColorHex = $0.hexString })
    }
    var ramColorBinding: Binding<Color> {
        Binding(get: { self.ramColor }, set: { self.ramColorHex = $0.hexString })
    }

    // Derived sizes
    var icon: CGFloat { CGFloat(iconSize) }
    var button: CGFloat { CGFloat(iconSize) + 12 }
    var thickness: CGFloat { CGFloat(iconSize) + 20 }
    var isDark: Bool { look == .frame ? !(HostSpace.isLight?() ?? false) : theme == .dark }
    /// The bar has no background of its own; the screen frame behind it is the background.
    var isFramed: Bool { look == .frame }
}

struct SettingsView: View {
    @ObservedObject var settings: TaskbarSettings

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(LinearGradient(colors: [settings.vividAccent, settings.vividAccent.opacity(0.55)],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing))
                        Image(systemName: "dock.rectangle").font(.system(size: 24, weight: .semibold)).foregroundStyle(.white)
                    }
                    .frame(width: 52, height: 52)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("NewDock").font(.system(size: 16, weight: .bold))
                        Text("Version \(AppInfo.version), \(AppInfo.build)")
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                        Text("Style: \(settings.look.title)").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                DisclosureGroup("What's new in \(AppInfo.version)") {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(AppInfo.whatsNew, id: \.self) { line in
                            Label(line, systemImage: "sparkle").font(.system(size: 11))
                        }
                    }
                    .padding(.vertical, 4)
                }
            }

            Section("Style presets") {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    ForEach(TaskbarSettings.Look.allCases) { look in
                        LookCard(look: look, selected: settings.look == look)
                            .onTapGesture { settings.apply(look) }
                    }
                }
                .padding(.vertical, 4)
            }

            Section("Position") {
                Picker("Screen edge", selection: $settings.edge) {
                    ForEach(TaskbarSettings.ScreenEdge.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)

                Picker("Icons", selection: $settings.alignment) {
                    ForEach(TaskbarSettings.IconAlignment.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)

                Toggle("Floating bar (rounded, with a gap)", isOn: $settings.floating)
            }

            Section("Size") {
                Slider(value: $settings.iconSize, in: 20...44, step: 2) {
                    Text("Icon size")
                } minimumValueLabel: {
                    Image(systemName: "app").font(.system(size: 10))
                } maximumValueLabel: {
                    Image(systemName: "app").font(.system(size: 18))
                }
            }

            Section("Look") {
                Toggle("Liquid Glass", isOn: $settings.liquidGlass)
                    .disabled(!TaskbarSettings.liquidGlassSupported)
                if !TaskbarSettings.liquidGlassSupported {
                    Text("Liquid Glass needs macOS 26 or newer.").font(.caption).foregroundStyle(.secondary)
                }

                Picker("Theme", selection: $settings.theme) {
                    ForEach(TaskbarSettings.Theme.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)

                Slider(value: $settings.tint, in: 0...0.7) { Text("Darkness / tint") }

                HStack {
                    Text("Accent color")
                    Spacer()
                    ForEach(TaskbarSettings.Accent.allCases.filter { $0 != .custom }) { accent in
                        Circle()
                            .fill(accent.color)
                            .frame(width: 20, height: 20)
                            .overlay(
                                Circle().strokeBorder(Color.primary, lineWidth: settings.accent == accent ? 2 : 0)
                                    .padding(-3)
                            )
                            .padding(.horizontal, 2)
                            .contentShape(Circle())
                            .onTapGesture { settings.accent = accent }
                            .help(accent.rawValue.capitalized)
                    }
                    ColorPicker("", selection: settings.customAccentBinding, supportsOpacity: false)
                        .labelsHidden()
                        .overlay(
                            Circle().strokeBorder(Color.primary, lineWidth: settings.accent == .custom ? 2 : 0)
                                .padding(-3).allowsHitTesting(false)
                        )
                        .help("Any color")
                }

                Toggle("Rainbow edge", isOn: $settings.rainbowEdge)
                Toggle("Animate the rainbow", isOn: $settings.animateRainbow)
                    .disabled(!settings.rainbowEdge)

                HStack {
                    Text("Taskbar color")
                    Spacer()
                    ColorPicker("", selection: settings.barColorBinding, supportsOpacity: false).labelsHidden()
                    Button("Default") { settings.barColorHex = nil }
                        .disabled(settings.barColorHex == nil)
                }
                HStack {
                    Text("CPU ring")
                    ColorPicker("", selection: settings.cpuColorBinding, supportsOpacity: false).labelsHidden()
                    Spacer()
                    Text("Memory ring")
                    ColorPicker("", selection: settings.ramColorBinding, supportsOpacity: false).labelsHidden()
                }
            }

            Section("Taskbar items") {
                Toggle("Start button", isOn: $settings.showStart)
                Toggle("Search button", isOn: $settings.showSearch)
                Toggle("Clock", isOn: $settings.showClock)
                Toggle("Show desktop corner", isOn: $settings.showDesktop)
                Toggle("^ button (CPU & memory monitor)", isOn: $settings.showMonitorButton)
                Picker("Open apps", selection: $settings.runningOrder) {
                    ForEach(TaskbarSettings.RunningOrder.allCases) { Text($0.title).tag($0) }
                }
                Text("Drag apps from the Start menu or Finder onto the taskbar to pin them. Drag icons on the taskbar to reorder.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Language") {
                Toggle("Show keyboard language on the taskbar", isOn: $settings.showLanguage)
                Picker("Show as", selection: $settings.languageAsCode) {
                    Text("Letter  (A · ع)").tag(false)
                    Text("Code  (ENG · ARA)").tag(true)
                }
                .pickerStyle(.segmented)
                .disabled(!settings.showLanguage)
                Picker("Click", selection: $settings.languageClickSwitches) {
                    Text("Shows the language menu").tag(false)
                    Text("Switches to the next language").tag(true)
                }
                .disabled(!settings.showLanguage)
                Text("Right-click always shows the menu.").font(.caption).foregroundStyle(.secondary)
            }

            Section("Scripts & terminal") {
                ScriptsEditor(settings: settings)
            }

            Section("Live telemetry pills") {
                Toggle("CPU %", isOn: $settings.showCPUPill)
                Toggle("Memory used", isOn: $settings.showRAMPill)
                Toggle("Network upload / download speed", isOn: $settings.showNetPill)
                Toggle("Battery %", isOn: $settings.showBatteryPill)
                Text("Click CPU or Memory to open Activity Monitor. Click the tray or network pill for Quick Settings.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Now Playing") {
                Toggle("Read music from browser tabs", isOn: $settings.readBrowserMedia)
                Text("YouTube, YouTube Music, Spotify Web, SoundCloud, Apple Music, Deezer, TIDAL, Anghami… in Chrome, Safari, Edge, Brave, Arc, Vivaldi, Opera and Firefox.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Button("Ask for permission now") { BrowserMedia.requestAccess() }
                    Button("Open Automation settings") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                }
                .disabled(!settings.readBrowserMedia)
                Text("Open your browsers first. macOS asks once for each one. Firefox needs Screen Recording permission instead.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Auto-hide") {
                Toggle("Hide the taskbar when an app is full screen", isOn: $settings.hideInFullscreen)
                Toggle("Also hide when a window is maximized", isOn: $settings.hideWhenMaximized)
                    .disabled(!settings.hideInFullscreen)
                Text("Move the mouse to the screen edge to show it again.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("System tray") {
                Toggle("Network (Wi-Fi / Ethernet)", isOn: $settings.showNetwork)
                Toggle("Bluetooth", isOn: $settings.showBluetooth)
                Toggle("Battery", isOn: $settings.showBattery)
                Toggle("Battery percentage", isOn: $settings.showBatteryPercent)
                    .disabled(!settings.showBattery)
            }

            Section("Start button") {
                HStack(spacing: 14) {
                    StartGlyph(settings: settings, vertical: true)
                        .frame(width: 44, height: 44)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.35)))
                        .environment(\.colorScheme, .dark)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Button("Choose logo…") { settings.chooseStartImage() }
                            Button("Use default") { settings.customStartImagePath = nil }
                                .disabled(settings.customStartImagePath == nil)
                        }
                        Toggle("Round logo", isOn: $settings.startImageRound)
                            .disabled(settings.customStartImagePath == nil)
                    }
                }
                Text("Use any picture (PNG, JPG, HEIC, SVG…) as your Start button.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Animations") {
                Picker("Open animation", selection: $settings.startAnimation) {
                    ForEach(TaskbarSettings.StartAnimation.allCases) { Text($0.title).tag($0) }
                }
                Text("Used by the Start menu, Quick Settings and the ^ monitor.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Keyboard & mouse") {
                Picker("Tap to open Start", selection: $settings.startKey) {
                    ForEach(TaskbarSettings.StartKey.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Text("Press and release ⌘ by itself to open or close the Start menu, like the Windows key.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Double-click empty desktop to switch style", isOn: $settings.desktopDoubleClickStyle)
                if (settings.startKey != .off || settings.desktopDoubleClickStyle) && !CommandKeyMonitor.isTrusted {
                    HStack {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        Text("Needs Accessibility permission").font(.caption)
                        Spacer()
                        Button("Allow…") {
                            CommandKeyMonitor.requestPermission()
                            CommandKeyMonitor.openAccessibilitySettings()
                        }
                    }
                }
            }

            Section {
                Button("Reset to defaults") { settings.reset() }
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 540, maxWidth: .infinity, minHeight: 360, maxHeight: .infinity)
    }
}

/// A small preview card for a preset.
struct LookCard: View {
    let look: TaskbarSettings.Look
    let selected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            preview
                .frame(height: 46)
                .frame(maxWidth: .infinity)
                .background(
                    LinearGradient(colors: [Color(red: 0.25, green: 0.35, blue: 0.6), Color(red: 0.55, green: 0.3, blue: 0.5)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                )
                .clipShape(RoundedRectangle(cornerRadius: 6))
            Text(look.title).font(.system(size: 12, weight: .semibold))
            Text(look.subtitle).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(2)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 2))
        .contentShape(Rectangle())
    }

    @ViewBuilder private var preview: some View {
        let dots = HStack(spacing: 3) {
            ForEach(0..<5, id: \.self) { _ in
                RoundedRectangle(cornerRadius: 2).fill(.white.opacity(0.85)).frame(width: 8, height: 8)
            }
        }
        VStack {
            Spacer()
            switch look {
            case .frame:
                dots.frame(maxWidth: .infinity).frame(height: 14).background(Color(red: 0.05, green: 0.09, blue: 0.13))
            case .liquid:
                dots.padding(5)
                    .background(RoundedRectangle(cornerRadius: 8).fill(.white.opacity(0.18)))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(
                        LinearGradient(colors: [.white.opacity(0.8), .white.opacity(0.1)], startPoint: .top, endPoint: .bottom), lineWidth: 1))
                    .padding(.bottom, 4)
            case .win11:
                dots.frame(maxWidth: .infinity).frame(height: 14).background(.black.opacity(0.45))
            case .win10:
                HStack { dots; Spacer() }.padding(.leading, 4).frame(height: 14).background(.black.opacity(0.8))
            case .win7:
                HStack(spacing: 4) {
                    Circle().fill(Color(red: 0.3, green: 0.65, blue: 1)).frame(width: 11, height: 11)
                    dots; Spacer()
                }
                .padding(.leading, 4).frame(height: 16)
                .background(LinearGradient(colors: [.white.opacity(0.35), .black.opacity(0.3)], startPoint: .top, endPoint: .bottom))
            case .luna:
                HStack(spacing: 4) {
                    Capsule().fill(Color(red: 0.25, green: 0.7, blue: 0.3)).frame(width: 22, height: 12)
                    dots; Spacer()
                }
                .padding(.leading, 2).frame(height: 16)
                .background(LinearGradient(colors: [Color(red: 0.36, green: 0.58, blue: 0.98), Color(red: 0.1, green: 0.28, blue: 0.75)],
                                           startPoint: .top, endPoint: .bottom))
            case .plasma:
                HStack(spacing: 4) {
                    Circle().fill(Color(red: 0.24, green: 0.68, blue: 0.91)).frame(width: 9, height: 9)
                    dots; Spacer()
                }
                .padding(.horizontal, 5).frame(height: 14)
                .background(RoundedRectangle(cornerRadius: 3).fill(Color(red: 0.13, green: 0.15, blue: 0.17)))
                .padding(.horizontal, 6).padding(.bottom, 4)
            case .gnome:
                VStack {
                    HStack {
                        Capsule().fill(.white).frame(width: 12, height: 5)
                        Spacer()
                        Text("12:00").font(.system(size: 6, weight: .bold)).foregroundStyle(.white)
                        Spacer()
                        Circle().fill(.white.opacity(0.8)).frame(width: 5, height: 5)
                    }
                    .padding(.horizontal, 5).frame(height: 10).background(.black)
                    Spacer()
                }
            case .ubuntu:
                HStack {
                    VStack(spacing: 3) {
                        ForEach(0..<4, id: \.self) { _ in
                            RoundedRectangle(cornerRadius: 2).fill(.white.opacity(0.85)).frame(width: 8, height: 8)
                        }
                    }
                    .padding(3).frame(maxHeight: .infinity)
                    .background(Color(red: 0.11, green: 0.11, blue: 0.11).opacity(0.85))
                    Spacer()
                }
            case .chromeos:
                HStack(spacing: 4) {
                    Circle().strokeBorder(.white, lineWidth: 1.5).frame(width: 9, height: 9)
                    Spacer()
                    dots
                    Spacer()
                    Capsule().fill(.white.opacity(0.3)).frame(width: 18, height: 9)
                }
                .padding(.horizontal, 6).padding(.bottom, 4)
            case .aurora:
                dots.padding(4)
                    .background(RoundedRectangle(cornerRadius: 6).fill(
                        LinearGradient(colors: [Color(red: 0.7, green: 0.4, blue: 1), Color(red: 0.2, green: 0.8, blue: 0.9)],
                                       startPoint: .leading, endPoint: .trailing)))
                    .padding(.bottom, 4)
            case .synthwave:
                dots.padding(4)
                    .background(RoundedRectangle(cornerRadius: 6).fill(
                        LinearGradient(colors: [Color(red: 0.17, green: 0.05, blue: 0.3), Color(red: 1, green: 0.24, blue: 0.67)],
                                       startPoint: .leading, endPoint: .trailing)))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(
                        AngularGradient(colors: RainbowEdge.colors, center: .center), lineWidth: 1.5))
                    .padding(.bottom, 4)
            case .dracula, .catppuccin, .nord, .hacker:
                let palette: (Color, Color) = {
                    switch look {
                    case .dracula:    return (Color(hex: "#282A36")!, Color(hex: "#FF79C6")!)
                    case .catppuccin: return (Color(hex: "#1E1E2E")!, Color(hex: "#CBA6F7")!)
                    case .nord:       return (Color(hex: "#2E3440")!, Color(hex: "#88C0D0")!)
                    default:          return (Color(hex: "#050805")!, Color(hex: "#39FF14")!)
                    }
                }()
                HStack(spacing: 3) {
                    ForEach(0..<5, id: \.self) { i in
                        RoundedRectangle(cornerRadius: 2)
                            .fill(i == 0 ? palette.1 : Color.white.opacity(0.8))
                            .frame(width: 8, height: 8)
                    }
                }
                .padding(4)
                .background(RoundedRectangle(cornerRadius: look == .hacker ? 1 : 6).fill(palette.0))
                .overlay(RoundedRectangle(cornerRadius: look == .hacker ? 1 : 6).strokeBorder(palette.1.opacity(0.5)))
                .padding(.bottom, 4)
            case .neon:
                dots.padding(4)
                    .background(RoundedRectangle(cornerRadius: 5).fill(.black.opacity(0.7)))
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(
                        AngularGradient(colors: RainbowEdge.colors, center: .center), lineWidth: 1.5))
                    .shadow(color: Color(red: 1, green: 0.42, blue: 0.7).opacity(0.6), radius: 4)
                    .padding(.bottom, 4)
            case .dock:
                dots.padding(4).background(RoundedRectangle(cornerRadius: 5).fill(.black.opacity(0.4))).padding(.bottom, 4)
            case .minimal:
                HStack(spacing: 3) {
                    ForEach(0..<3, id: \.self) { _ in Circle().fill(.white.opacity(0.85)).frame(width: 6, height: 6) }
                }
                .padding(.horizontal, 6).padding(.vertical, 3)
                .background(Capsule().fill(.black.opacity(0.5))).padding(.bottom, 4)
            case .glass:
                dots.frame(maxWidth: .infinity).frame(height: 14).background(.white.opacity(0.35))
            }
        }
    }
}


// MARK: - Color <-> hex

extension Color {
    init?(hex: String) {
        let clean = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        guard clean.count == 6, let v = UInt32(clean, radix: 16) else { return nil }
        self.init(red: Double((v >> 16) & 0xFF) / 255,
                  green: Double((v >> 8) & 0xFF) / 255,
                  blue: Double(v & 0xFF) / 255)
    }

    var hexString: String {
        let c = NSColor(self).usingColorSpace(.sRGB) ?? .white
        return String(format: "#%02X%02X%02X",
                      Int((c.redComponent * 255).rounded()),
                      Int((c.greenComponent * 255).rounded()),
                      Int((c.blueComponent * 255).rounded()))
    }
}


// MARK: - Version

enum AppInfo {
    static var version: String {
        "0.5.0"
    }
    static var build: String {
        "inside Tessera"
    }
    static let whatsNew = [
        "Simpler Start menu: Pinned, Recent (newest first), Folders and an All apps page",
        "Keyboard language indicator (A / ع or ENG / ARA) with the macOS input menu",
        "Scripts: run fastfetch or any command in Terminal, iTerm, kitty or Ghostty",
        "Animated rainbow edge for Neon and Synthwave (or any style)",
        "New styles: Synthwave, Dracula, Catppuccin, Nord and Hacker",
        "Version info here and in the menu bar",
    ]
}
