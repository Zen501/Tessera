import AppKit
import NewDockKit
import ServiceManagement
import SwiftUI
import TesseraCore

/// The settings window: a searchable list on the left, the chosen page on the right.
struct SettingsView: View {
    @ObservedObject var model: ShellModel
    @ObservedObject var library: WallpaperLibrary
    let configPath: String
    let dock: AnyView
    @ObservedObject var wifi: WiFiModel
    @ObservedObject var bluetooth: BluetoothModel
    @ObservedObject var audio: AudioModel
    @ObservedObject var permissions: Permissions
    @ObservedObject var updater: Updater
    @StateObject private var opensAtLogin = Local(SMAppService.mainApp.status == .enabled)
    @StateObject private var search = Local("")

    let close: () -> Void
    @StateObject private var terminal = Local("")

    static let size = CGSize(width: 1080, height: 740)
    private var look: Look { Look.settings(model.look, model.config) }

    private struct Page: Identifiable { let id: String, name: String, detail: String, symbol: String, finds: [String] }

    private static let pages: [[Page]] = [
        [Page(id: "wallpaper", name: "Wallpaper & style", detail: "Pictures, transitions, colors", symbol: "paintpalette.fill",
              finds: ["Wallpaper", "Wallpaper folder", "Moving wallpaper", "Slideshow", "Transition", "Theme", "Liquid Glass", "Corner radius", "Window border", "Border colors", "Your own colors", "Effects", "Sound bars", "Matrix rain", "Animations", "Blur", "Darken", "See-through", "This settings window"])],
        [Page(id: "network", name: "Network", detail: "Wi-Fi", symbol: "wifi", finds: ["Wi-Fi", "Internet", "IP address"]),
         Page(id: "bluetooth", name: "Connected devices", detail: "Bluetooth, pairing", symbol: "dot.radiowaves.left.and.right", finds: ["Bluetooth", "Headphones", "Keyboard", "Mouse"]),
         Page(id: "audio", name: "Audio", detail: "Volume, speakers, microphone", symbol: "speaker.wave.2.fill", finds: ["Sound", "Volume", "Output", "Microphone", "Mute"])],
        [Page(id: "update", name: "Updates", detail: "New versions from GitHub", symbol: "clock.arrow.circlepath", finds: ["Check for updates", "What's new", "GitHub"]),
         Page(id: "privacy", name: "Privacy & state", detail: "Permissions, how Tessera is doing", symbol: "hand.raised.fill",
              finds: ["Accessibility", "Location", "Bluetooth permission", "Menu bar settings", "Health"])],
        [Page(id: "panels", name: "Panels", detail: "Bar, frame, docks, launcher", symbol: "menubar.dock.rectangle", finds: ["Bar", "Icon in the bar", "Logo", "Window previews", "Sound and brightness at the edge", "Screen frame", "Dashboard", "Side menu", "Small launcher", "Clear bar", "Rings in the bar", "Tools in the bar", "Tessera's dock", "Look of Tessera's dock", "The Mac's Dock", "Launcher"]),
         Page(id: "windows", name: "Windows", detail: "Tiling, gaps, focus", symbol: "rectangle.split.2x2.fill", finds: ["Layout", "Gaps", "Focus follows the mouse", "Full screen", "Game mode", "Green button"]),
         Page(id: "desktop", name: "Desktop", detail: "Icons, widgets, whole looks", symbol: "macwindow", finds: ["Infinite desktop", "Right-click menu", "Desktop icons", "Lagoon", "Main style", "Like Windows or a Mac", "Widgets", "Menu bar"]),
         Page(id: "dock", name: "NewDock", detail: "Taskbar and Start menu", symbol: "dock.rectangle", finds: ["Taskbar", "Start menu", "Pins", "Scripts", "Now Playing"])],
        [Page(id: "lock", name: "Lock screen & power", detail: "Timers, brightness, battery", symbol: "lock.fill",
              finds: ["Lock when nobody is there", "Lock after", "Dim the screen", "Turn the screen off", "Brightness on battery", "Low battery", "Touch ID", "While you type the password", "Photo on the lock screen"]),
         Page(id: "keys", name: "Shortcuts", detail: "Every key and what it does", symbol: "keyboard.fill", finds: ["Keys", "Shortcuts"]),
         Page(id: "services", name: "Services", detail: "Login, lyrics, pictures, config file", symbol: "wrench.fill", finds: ["Notes", "Open at login", "Lyrics", "Your own lyrics", "Config file", "Picture for tesserafetch", "Picture in the power menu", "Introduction"]),
         Page(id: "language", name: "Language & region", detail: "Language, weather, clock", symbol: "globe", finds: ["Language", "Weather", "City", "Fahrenheit", "24-hour clock"]),
         Page(id: "developer", name: "Developer", detail: "New tools that aren't finished", symbol: "hammer.fill", finds: ["Dev Tools", "Task Manager", "cpufetch", "Lyrics window", "Music", "Karaoke", "Flex", "Memory", "GPU"])],
    ]
    /// The first is the page Settings opens on, the second is always in sight below the list.
    private static let home = Page(id: "home", name: "Home", detail: "You, tips, make it yours", symbol: "house.fill", finds: ["Color of this window", "Your name", "Your photo", "Falling stars", "Make it yours"])
    private static let about = Page(id: "about", name: "About", detail: "System information, credits", symbol: "info", finds: ["About this Mac", "State", "Version", "macOS", "Kernel", "Chip", "Hostname", "Quit Tessera"])
    private static var all: [Page] { [home] + pages.flatMap { $0 } + [about] }

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 266).background(DragHandle())
            Capsule().fill(look.text.opacity(0.09)).frame(width: 2).padding(.vertical, 26)
            VStack(spacing: 0) {
                header
                ZStack {
                    page(model.settingsTab)
                        .id(model.settingsTab)
                        .transition(.opacity.combined(with: .offset(y: 14)))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .animation(model.animates ? FrameMotion.move : nil, value: model.settingsTab)
        }
        .background { if model.settingsTab == "home", model.config.bool("settings:stars") { FallingStars(color: look.text, moves: model.animates).transition(.opacity) } }
        .frame(minWidth: 860, maxWidth: .infinity, minHeight: 540, maxHeight: .infinity)
        .foregroundStyle(look.text)
        .background(SeeThroughBack(look: look, amount: model.config.number("settings:see_through"), blurs: model.config.bool("settings:blur")))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(look.text.opacity(0.14), lineWidth: 1).allowsHitTesting(false))
        .tint(look.accent)
        .environment(\.colorScheme, look.theme.isLight ? .light : .dark)
        .environment(\.layoutDirection, Strings.isRightToLeft ? .rightToLeft : .leftToRight)
        .environment(\.locale, Strings.locale)
        .ignoresSafeArea()
    }

    /// The page's name and the way out. Drag it to move the window.
    private var header: some View {
        HStack {
            Text(model.settingsTab == "home" ? "" : L(Self.all.first { $0.id == model.settingsTab }?.name ?? "About")).font(.system(size: 21, weight: .semibold)).allowsHitTesting(false)
            Spacer()
            HoverButton(look: look, radius: 15, help: "Close", action: close) {
                Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).foregroundStyle(look.dim).frame(width: 30, height: 30)
            }
        }
        .padding(.leading, 24).padding(.trailing, 14).frame(height: 60)
        .background(DragHandle())
    }

    // MARK: The list

    private var sidebar: some View {
        VStack(spacing: 11) {
            ProfileCard(model: model, look: look)
            HStack(spacing: 11) {
                Image(systemName: "magnifyingglass").font(.system(size: 13, weight: .semibold)).foregroundStyle(look.text)
                TextField("", text: $search.value, prompt: Text(L("Search settings")).foregroundColor(look.dim)).textFieldStyle(.plain).font(.system(size: 14)).autocorrectionDisabled()
                if !search.value.isEmpty {
                    Button { search.value = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(look.dim) }.buttonStyle(.plain).accessibilityLabel("Clear")
                }
            }
            .padding(.horizontal, 14).frame(height: 36)
            .background(Capsule().fill(look.base.opacity(1 - Double(model.config.number("settings:see_through")) / 150)))
            .overlay(Capsule().strokeBorder(look.text.opacity(0.14), lineWidth: 1).allowsHitTesting(false))
            ScrollView(showsIndicators: false) {
                if search.value.trimmingCharacters(in: .whitespaces).isEmpty {
                    VStack(spacing: 3) {
                        entry(Self.home, Self.home.name)
                        ForEach(Self.pages.flatMap { $0 }) { p in entry(p, p.name) }
                    }
                    .background(alignment: .top) { mark }
                } else { results }
            }
            entry(Self.about, Self.about.name)
        }
        .padding(12)
    }

    private var hits: [(page: Page, name: String)] {
        let q = search.value.trimmingCharacters(in: .whitespaces)
        return Self.all.flatMap { p in ([p.name] + p.finds).filter { $0.localizedCaseInsensitiveContains(q) || L($0).localizedCaseInsensitiveContains(q) }.map { (p, $0) } }
    }

    @ViewBuilder
    private var results: some View {
        let found = hits
        if found.isEmpty { Text(L("Nothing found")).font(.system(size: 13)).foregroundStyle(look.dim).padding(.top, 20) }
        VStack(spacing: 2) { ForEach(Array(found.enumerated()), id: \.offset) { _, h in entry(h.page, h.name, h.name == h.page.name ? h.page.detail : h.page.name, at: h.name) } }
    }

    /// The mark behind the open page. It flows from one to the other, and stretches a little on the way.
    @ViewBuilder private var mark: some View {
        let list = [Self.home] + Self.pages.flatMap { $0 }
        if let i = list.firstIndex(where: { $0.id == model.settingsTab }) {
            RoundedRectangle(cornerRadius: 13, style: .continuous).fill(look.text.opacity(0.14)).frame(height: 41).offset(y: CGFloat(i) * 44)
                .animation(model.animates ? .spring(response: 0.42, dampingFraction: 0.7) : nil, value: i).transition(.opacity)
        }
    }

    /// With a second line only among search results.
    private func entry(_ p: Page, _ name: String, _ detail: String = "", at spot: String = "") -> some View {
        let on = model.settingsTab == p.id
        return HoverButton(look: look, radius: 13, help: name, action: { model.settingsTab = p.id; SettingsSpot.shared.go(spot) }) {
            HStack(spacing: 13) {
                Image(systemName: p.symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(on ? look.text : look.text.opacity(0.78)).frame(width: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text(L(name)).font(.system(size: 14, weight: on ? .bold : .medium)).lineLimit(1)
                    if !detail.isEmpty { Text(L(detail)).font(.system(size: 11)).foregroundStyle(look.dim).lineLimit(1) }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 13).frame(height: detail.isEmpty ? 41 : 48)
            .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(look.text.opacity(on && (p.id == Self.about.id || !detail.isEmpty) ? 0.14 : 0)))
        }
        .overlay(alignment: .leading) { Capsule().fill(look.accent).frame(width: 4, height: on ? 22 : 0).offset(x: -7) }
        .animation(model.animates ? .spring(response: 0.5, dampingFraction: 0.74) : nil, value: on)
    }

    // MARK: Pages

    @ViewBuilder
    private func page(_ id: String) -> some View {
        switch id {
        case "wallpaper": scroll { wallpaper }
        case "network": scroll { WiFiPage(look: look, wifi: wifi) }
        case "bluetooth": scroll { BluetoothPage(look: look, bluetooth: bluetooth) }
        case "audio": scroll { AudioPage(model: model, audio: audio) }
        case "lock": scroll { lock }
        case "privacy": scroll { privacy }
        case "windows": scroll { windows }
        case "panels": scroll { panels }
        case "desktop": scroll { desktop }
        case "dock":
            VStack(alignment: .leading, spacing: 0) {
                group { toggle("Show NewDock", "taskbar:enabled", "The taskbar and Start menu") }.padding(.horizontal, 30)
                if model.config.bool("taskbar:enabled") { dock.scrollContentBackground(.hidden) } else { Spacer(minLength: 0) }
            }
        case "keys": scroll { keys }
        case "services": scroll { services }
        case "language": scroll { language }
        case "update": scroll { update }
        case "developer": scroll { developer }
        case "about": scroll(width: 560) { about }
        default: scroll(width: 760) { HomePage(model: model, look: look, update: updater.state == .available) }
        }
    }

    private func scroll<C: View>(width: CGFloat = 660, @ViewBuilder _ content: () -> C) -> some View {
        // Made here, because the reader keeps its closure for later.
        let inside = content()
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) { inside }
                    .frame(maxWidth: width, alignment: .leading)
                    .padding(.horizontal, 30).padding(.top, 6).padding(.bottom, 26)
                    .frame(maxWidth: .infinity)
            }
            .modifier(GlideTo(proxy: proxy, animates: model.animates))
        }
    }

    // MARK: Wallpaper and style

    private var kind: String { model.config.text("wallpaper:kind") }
    private var current: WallpaperItem { kind == "animated" ? .motion(model.config.text("wallpaper:motion")) : .file((model.config.text("wallpaper:path") as NSString).expandingTildeInPath) }

    @ViewBuilder
    private var wallpaper: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                PillButton(look: look, title: "Add a picture or video…", filled: true) { model.chooseWallpaper() }
                PillButton(look: look, title: "Open the folder") { model.openWallpaperFolder() }
                Spacer()
                PillButton(look: look, title: "Random") { model.perform(.randomWallpaper) }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 10) {
                ForEach(Motions.all.map { WallpaperItem.motion($0) } + library.files.map { WallpaperItem.file($0) }) { card($0) }
            }
            Text(L("⌥P opens these in a strip on the desktop. The arrow keys change the wallpaper as you go.")).font(.system(size: 11)).foregroundStyle(look.dim)
        }
        .onAppear { library.load(model.config) }
        group("Wallpaper folder", "Tessera reads pictures and videos from this folder and nowhere else. Files you add are copied into it.") {
            row((WallpaperFolder(model.config).path as NSString).abbreviatingWithTildeInPath) { PillButton(look: look, title: "Change…") { model.chooseWallpaperFolder() } }
            row("Slideshow of everything in it") { Toggle("", isOn: Binding(get: { kind == "slideshow" }, set: { model.setOption("wallpaper:kind", $0 ? "slideshow" : "animated") })).labelsHidden().toggleStyle(.switch) }
        }
        group("Change") {
            picker("Transition", "wallpaper:transition")
            slider("Duration", "wallpaper:transition_duration", 0.1, limit: 3) { String(format: "%.1f s", $0) }
            if ["wipe", "wave", "random"].contains(model.config.text("wallpaper:transition")) { slider("Direction", "wallpaper:transition_angle", 15) { "\(Int($0))°" } }
            if kind == "slideshow" { slider("Time per picture", "wallpaper:minutes", 1, limit: 120) { "\(Int($0)) min" } }
        }
        group("Picture") {
            picker("Fit", "wallpaper:fit")
            slider("Darken", "wallpaper:dim", 0.05) { "\(Int(($0 * 100).rounded()))%" }
            slider("Blur", "wallpaper:blur", 2)
            row("The Mac's own wallpaper", "Copied into the folder") { PillButton(look: look, title: "Use it") { model.setOption("wallpaper:kind", "mac") } }
        }
        group("Colors") {
            row("Theme") {
                HStack(spacing: 8) {
                    ForEach([(name: "auto", theme: Theme.named("auto"))] + Theme.all, id: \.name) { item in swatch(item.name, item.theme) }
                }
            }
            row("Your own colors", "Background and two accents. The text follows by itself") { OwnColors(model: model) }
            toggle("Liquid Glass panels", "decoration:glass")
            slider("Corner radius", "decoration:rounding", 1)
        }
        group("Window border") {
            slider("Width", "general:border_size", 1)
            picker("Style", "general:border_style")
            row("Colors") { BorderColors(model: model) }
            toggle("Spins when focus changes", "decoration:border_spin")
        }
        group("Effects") {
            toggle("Windows light up and fall apart", "effects:windows", "When they open and close")
            toggle("A ring where you click the desktop", "effects:ripple")
            slider("Light around the focused window", "effects:glow", 1) { $0 == 0 ? "Off" : "\(Int($0))" }
        }
        group("On the desktop", "Sound bars and water move to whatever your Mac is playing. macOS asks first. The sound is only measured, never kept.") {
            picker("Show", "visualizer:show")
            picker("What", "visualizer:style")
            if model.config.text("visualizer:style") == "bars" { slider("How many", "visualizer:bars", 4, limit: 160) }
            if ["bars", "water"].contains(model.config.text("visualizer:style")) { slider("Height", "visualizer:height", 10, limit: 320) }
        }
        group("Motion") {
            toggle("Animations", "animations:enabled")
            picker("Style", "animations:style")
            slider("Length", "animations:duration", 20, limit: 600) { "\(Int($0)) ms" }
        }
        group("This settings window") {
            slider("See-through", "settings:see_through", 5) { "\(Int($0))%" }
            toggle("Frosted glass behind it", "settings:blur", "Off, you see everything behind it sharp")
        }
    }

    private func card(_ item: WallpaperItem) -> some View {
        let on = item == current
        return Button { use(item) } label: {
            WallpaperThumbnail(item: item, look: look, library: library)
                .frame(maxWidth: .infinity).frame(height: 92)
                .clipShape(RoundedRectangle(cornerRadius: on ? 22 : 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: on ? 22 : 12, style: .continuous).strokeBorder(look.accent, lineWidth: on ? 3 : 0))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(item.name).accessibilityLabel(item.name)
        .animation(model.animates ? FrameMotion.move : nil, value: on)
    }

    private func use(_ item: WallpaperItem) {
        switch item {
        case .motion(let n): model.setOptions([("wallpaper:motion", n), ("wallpaper:kind", "animated")])
        case .file(let p): model.useWallpaper(p)
        }
    }

    private func swatch(_ name: String, _ theme: Theme) -> some View {
        Button { model.setOption("decoration:theme", name) } label: {
            Circle().fill(LinearGradient(colors: [Color(nsColor: theme.accentA), Color(nsColor: theme.accentB)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay { if name == "auto" { Image(systemName: "photo").font(.system(size: 10, weight: .bold)).foregroundStyle(.white) } }
                .frame(width: 24, height: 24).padding(3)
                .overlay(Circle().strokeBorder(look.text, lineWidth: model.config.text("decoration:theme") == name ? 2 : 0))
        }
        .buttonStyle(.plain).help(name == "auto" ? "From the wallpaper" : name.capitalized).accessibilityLabel(name)
    }

    // MARK: Lock and power

    @ViewBuilder
    private var lock: some View {
        let minutes: (Double) -> String = { $0 < 1 ? "\(Int($0 * 60)) s" : "\(Calculator.format($0)) min" }
        group("When nobody is there", "Counts from the last time the keyboard, mouse or trackpad was touched.") {
            toggle("Dim the screen", "idle:dim")
            if model.config.bool("idle:dim") {
                slider("Dim after", "idle:dim_minutes", 0.5, limit: 30, show: minutes)
                slider("Dim to", "idle:dim_level", 0.05) { "\(Int(($0 * 100).rounded()))%" }
            }
            toggle("Lock", "idle:lock")
            if model.config.bool("idle:lock") { slider("Lock after", "idle:lock_minutes", 0.5, limit: 60, show: minutes) }
            toggle("Turn the screen off", "idle:screen_off")
            if model.config.bool("idle:screen_off") { slider("Turn off after", "idle:screen_off_minutes", 1, limit: 120, show: minutes) }
            toggle("Stay awake for videos, calls and games", "idle:wait_for_video")
        }
        group("Lock screen", model.config.text("lock:style") == "tessera"
            ? "Tessera's lock screen keeps people out who walk by. It's drawn by an app, so it isn't as strong as Apple's. If Tessera ever stops while it's up, Apple's takes over. For a Mac with secrets on it, choose mac."
            : "Apple's own lock screen. Tessera can't change how it looks.") {
            picker("Style", "lock:style")
            row("Try it", "⌥X locks at any time") { PillButton(look: look, title: "Lock now") { model.perform(.lock) } }
            if model.config.text("lock:style") == "tessera" {
                toggle("Unlock with Touch ID", "lock:touch_id")
                slider("Moving the mouse cancels for", "lock:grace", 1, limit: 30, detail: "Only right after it locked by itself") { $0 == 0 ? "Never" : "\(Int($0)) s" }
                picker("Background", "lock:background")
                row("Photo", "Without one it shows the photo from Home, or the one of your Mac account") {
                    HStack(spacing: 10) {
                        Face(model: model, picture: model.lockPicture, look: look, size: 44)
                        PillButton(look: look, title: "Choose…", filled: true) { Profile.choose(model, model.lockPicture) }
                        PillButton(look: look, title: "Remove") { model.lockPicture.remove() }
                    }
                }
                toggle("Tessera's messages", "lock:notifications")
                toggle("Dinosaur game", "lock:game", "Space jumps, ↓ ducks. Typing your password ends it")
                if model.config.bool("lock:game") { toggle("Sounds in the game", "lock:game_sound") }
            }
        }
        if model.config.text("lock:style") == "tessera" { TypedOptions(model: model, look: look) }
        group("On battery", "macOS can also dim the screen a little on battery. If it gets too dark, turn one of the two off.") {
            toggle("Turn the brightness down", "battery:dim")
            if model.config.bool("battery:dim") { slider("To this much of it", "battery:dim_level", 0.05) { "\(Int(($0 * 100).rounded()))%" } }
            toggle("Dim and lock twice as fast", "battery:faster")
            slider("Moving wallpapers rest below", "battery:saver_below", 5) { $0 == 0 ? "Never" : "\(Int($0))%" }
            link("Low Power Mode", "Battery settings…", "com.apple.Battery-Settings.extension")
        }
    }

    // MARK: Privacy and state

    @ViewBuilder
    private var privacy: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("What macOS allows")).font(.system(size: 12, weight: .semibold)).foregroundStyle(look.dim).padding(.leading, 6)
            PermissionList(look: look, permissions: permissions)
        }
        .onAppear { permissions.start(); model.checkParts() }
        .onDisappear { permissions.stop() }
        PrivacyFacts(model: model)
        VStack(alignment: .leading, spacing: 8) {
            Text(L("How Tessera is doing")).font(.system(size: 12, weight: .semibold)).foregroundStyle(look.dim).padding(.leading, 6)
            StateGrid(look: look, parts: model.parts, animates: model.animates)
        }
        group("The Mac's menu bar", "Choose Always for “Automatically hide and show the menu bar”, and turn off “Show menu bar background”.") {
            row("Menu bar", permissions.menuBarHides ? "The menu bar hides by itself" : "The menu bar is showing") { PillButton(look: look, title: "Open Menu Bar settings") { permissions.openMenuBarSettings() } }
        }
    }

    // MARK: Windows, panels, desktop

    @ViewBuilder
    private var windows: some View {
        group("Tiling", "Drag the gap between two windows to resize both. Hold the main key and drag a window onto another: its side splits, its middle swaps, the screen edge takes a whole side.") {
            picker("Layout", "general:layout")
            slider("Gap between windows", "general:gaps_in", 1, limit: 30)
            slider("Gap at screen edges", "general:gaps_out", 1, limit: 60)
            toggle("Dragging an edge resizes the neighbours", "general:resize_on_border")
            toggle("Focus follows the mouse", "input:follow_mouse")
            toggle("Loose windows can't cover the bar or dock", "desktop:protect_bars")
        }
        group("Full screen") {
            toggle("Hide the bars and docks", "desktop:fullscreen_hides_bars")
            toggle("The green button works like on any Mac", "desktop:native_fullscreen")
            toggle("Turn off most shortcuts in games", "desktop:game_mode")
        }
    }

    @ViewBuilder
    private var panels: some View {
        group("Docks", model.config.bool("taskbar:enabled") ? "While NewDock is at the bottom, open Tessera's dock with ⌥A or ⌥Space." : "") {
            toggle("NewDock", "taskbar:enabled", "The taskbar and Start menu")
            toggle("Tessera's dock", "dock:enabled", "With the launcher in it")
            row("The Mac's own Dock") { Toggle("", isOn: Binding(get: { !model.config.bool("desktop:hide_dock") }, set: { model.setOption("desktop:hide_dock", $0 ? "false" : "true") })).labelsHidden().toggleStyle(.switch) }
            if model.config.bool("dock:enabled") {
                picker("Tessera's dock shows", "dock:show")
                slider("Icon size", "dock:icon_size", 2)
                toggle("Icons grow under the pointer", "dock:magnify")
            }
            toggle("Open apps on the left", "dock:open_first", "The ones that aren't open on the right")
            toggle("Clicking an app brings its window here", "dock:bring_windows", "Instead of going to its workspace")
            picker("⌥Space opens", "launcher:style")
        }
        if model.config.bool("dock:enabled") { DockOptions(model: model, look: look) }
        group("Bar") {
            toggle("Show the bar", "bar:enabled")
            picker("Style", "bar:style")
            if model.config.text("bar:style") == "clear" {
                toggle("The sound along the edge", "bar:sound", "What the Mac plays, as small bars")
                toggle("Apps in the bar", "bar:clear_apps", "Small icons, and a ^ that opens all apps")
                toggle("Workspaces in the bar", "bar:clear_workspaces")
                toggle("Time in the bar", "bar:clear_time", "Only where there's room for all of it")
                toggle("Music", "bar:clear_song")
                toggle("Battery", "bar:clear_battery")
                toggle("Weather", "bar:clear_weather")
                slider("See-through", "bar:see_through", 5)
            } else { picker("Position", "bar:position") }
            if model.config.text("bar:position") == "top" || model.config.text("bar:style") == "clear" { slider("Height", "bar:height", 1) } else { slider("Width", "bar:width", 1) }
            slider("Workspaces always shown", "bar:workspaces", 1)
            picker("Apps in a workspace", "bar:icons")
            toggle("Small picture of a window when you point at it", "bar:previews")
        }
        if model.config.text("bar:style") == "clear" {
            group("Rings in the bar", "Click one to show or hide it. The numbers are their order. Right-click one, here or in the bar, to move it or change it for another.") {
                PickedList(model: model, look: look, key: BarPieces.ringsKey, all: BarPieces.allRings.map { ($0.id, $0.name) }) { id, on in Image(systemName: BarPieces.ring(id).symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(on ? look.onAccent : look.text) }
            }
            group("Tools in the bar") {
                PickedList(model: model, look: look, key: BarPieces.toolsKey, all: BarPieces.allTools.map { ($0.id, $0.name) }) { id, on in Image(systemName: BarPieces.tool(id).symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(on ? look.onAccent : look.text) }
            }
        }
        group("Icon in the bar", "Any picture (PNG, JPG, HEIC, SVG, GIF…). Tessera keeps a copy. You can also right-click the icon in the bar.") {
            row("Logo") {
                HStack(spacing: 10) {
                    BarIcon(model: model, picture: model.barPicture, usual: AnyView(SignIcon(size: 30)), size: 32).frame(width: 44, height: 44)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(look.text.opacity(0.1)))
                    PillButton(look: look, title: "Choose logo…", filled: true) { BarIcon.choose(model) }
                    PillButton(look: look, title: "Use default") { model.barPicture.remove() }
                }
            }
            toggle("Round logo", "bar:logo_round")
        }
        SideOptions(model: model, look: look)
        SmallLauncherOptions(model: model, look: look)
        group("Dashboard") {
            row("Comes from") {
                HStack { ForEach([("top", "Above"), ("bottom", "Below")], id: \.0) { v, name in PillButton(look: look, title: name, filled: model.config.text("dashboard:edge") == v) { model.setOption("dashboard:edge", v) } } }
            }
            toggle("Open it by touching that edge", "frame:dashboard_hover", "In the middle")
        }
        group("Screen frame") {
            slider("Thickness", "frame:thickness", 1)
            slider("Corners", "frame:rounding", 1)
            toggle("Sound and brightness at the free side", "frame:levels_hover")
            toggle("Show them when you press the sound keys", "frame:levels_on_change")
        }
    }

    private var isLagoon: Bool { model.config.bool("side:enabled") && model.config.text("dashboard:edge") == "bottom" && model.config.text("bar:position") == "top" }

    @ViewBuilder
    private var desktop: some View {
        group("Infinite desktop", "Windows, icons and widgets lie on a desktop without edges. Drag an empty place, drag anywhere with the right button, or use two fingers to move over it. The mouse wheel or a pinch makes apps bigger or smaller, and a double click shows all of them.") {
            toggle("Infinite desktop", "desktop:infinite", "Instead of tiles")
            toggle("Only the wallpaper around it", "infinite:fill", "No frame and no bars")
            picker("Clicking an app", "infinite:click")
            picker("The mouse wheel", "infinite:wheel")
            toggle("The terminal and browser stay real windows", "infinite:live_terminal", "All other apps are pictures there")
            toggle("Icons and widgets too", "infinite:extras")
            picker("Bar with your apps", "infinite:bar")
            toggle("Keeps moving after you let go", "infinite:glide")
            toggle("Moves along at the edge while you carry a window", "infinite:edge_scroll")
            if model.config.bool("desktop:infinite") { row("Lost?") { PillButton(look: look, title: "Back to the start") { model.perform(.home) } } }
        }
        group("Whole look", "Sets the icons, dock and bar together. You can change each one afterwards.") {
            row("Main style", "Lagoon: bar on top, a clear desktop, the side menu, and the dashboard from below. Tessera brings back what you had.") {
                HStack {
                    PillButton(look: look, title: "Tessera", filled: !isLagoon) { model.useLook("linux") }
                    PillButton(look: look, title: "Lagoon", filled: isLagoon) { model.useLook("lagoon") }
                }
            }
            row("Make it") {
                HStack {
                    PillButton(look: look, title: "Like Windows") { model.useLook("windows") }
                    PillButton(look: look, title: "Like a Mac") { model.useLook("mac") }
                }
            }
        }
        group("Icons", "Drag apps, files and folders onto the desktop, or right-click an app in the launcher.") {
            toggle("Show icons", "icons:enabled")
            picker("Style", "icons:style")
            picker("Size", "icons:size")
            toggle("Also show files from the Desktop folder", "icons:desktop_folder")
        }
        group("Widgets", "Drag a widget to put it anywhere.") {
            toggle("Show widgets", "widgets:enabled")
            toggle("Clock", "widgets:clock")
            toggle("System", "widgets:system")
            toggle("Calendar", "widgets:calendar")
            toggle("Notes and to-dos", "widgets:note")
            picker("Starting corner", "widgets:position")
            row("Lost one?") { PillButton(look: look, title: "Back to the corner") { model.resetWidgets() } }
        }
        group("The Mac's own desktop", "The menu bar still slides in when you touch the top of the screen. Everything comes back when you quit Tessera.") {
            toggle("Cover it", "desktop:enabled", "⌥Z switches between the two")
            toggle("Keep the bar, frame and docks on it", "desktop:keep_bars")
            picker("Right-click menu", "desktop:menu")
            toggle("Hide the menu bar", "desktop:hide_menu_bar")
        }
    }

    // MARK: Shortcuts, general, about

    private var keys: some View {
        group("", "To change a shortcut, edit the config file. It reloads when you save it.") {
            ForEach(Array(model.config.binds.enumerated()), id: \.offset) { _, bind in
                row(bind.summary) { Text(bind.modifiers.symbols + " " + bind.keyName.capitalized).font(.system(size: 12, weight: .semibold, design: .monospaced)).foregroundStyle(look.accent) }
            }
            row("Config file") { PillButton(look: look, title: "Edit…") { openConfig() } }
        }
    }

    @ViewBuilder
    private var language: some View {
        group("Language") {
            row("Language") {
                Picker("", selection: Binding(get: { model.config.text("general:language") }, set: { model.setOption("general:language", $0) })) {
                    Text(L("Like the Mac")).tag("auto")
                    ForEach(Strings.languages, id: \.code) { Text($0.name).tag($0.code) }
                }
                .labelsHidden().fixedSize().accessibilityLabel(L("Language"))
            }
        }
        group("Weather", "Your city is sent to open-meteo.com. Empty turns it off") {
            row("City", "Easier to find in the dashboard, under Weather") { OptionText(look: look, value: model.config.text("weather:city"), prompt: "City") { model.setOptions([("weather:city", $0), ("weather:place", "")]) } }
            toggle("Fahrenheit", "weather:fahrenheit")
        }
        group("Clock") { toggle("24-hour clock", "bar:clock_24h") }
    }

    @ViewBuilder
    private var services: some View {
        group {
            row("Open at login") {
                Toggle("", isOn: Binding(get: { opensAtLogin.value }, set: { on in
                    do {
                        if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                    } catch {
                        model.notify("Couldn't change login item", error.localizedDescription, symbol: "exclamationmark.triangle.fill")
                    }
                    opensAtLogin.value = SMAppService.mainApp.status == .enabled
                })).labelsHidden().toggleStyle(.switch)
            }
            row("Tiling", model.paused ? "Paused" : "On") { PillButton(look: look, title: model.paused ? "Resume" : "Pause") { model.togglePause() } }
        }
        group("Music", "The title and the artist of the song are sent to lrclib.net to find the words.") {
            toggle("Lyrics in the dashboard", "media:lyrics")
            row("Your own lyrics", "For the song that's playing: write the words and tap along to set the times") { PillButton(look: look, title: "Add or change…") { model.editLyrics() } }
            toggle("What's playing on the lock screen", "lock:media")
        }
        group("Notes") { toggle("Remind me of what's due", "notes:remind", "Once a day, when it's there") }
        group("Config file", configPath) {
            row(model.problems.isEmpty ? "No problems" : L("Problems: %@", "\(model.problems.count)")) { PillButton(look: look, title: "Open") { openConfig() } }
            ForEach(Array(model.problems.enumerated()), id: \.offset) { _, p in SettingsRow(look: look, name: p.description, symbol: "exclamationmark.triangle.fill") { EmptyView() } }
        }
        group { row("Introduction", "The greeting and the setup from the first start") { PillButton(look: look, title: "Show again") { model.perform(.setup) } } }
        group("Picture for tesserafetch", "PNG, JPG or GIF. It also shows on the dashboard and the lock screen. In the terminal: tesserafetch --keep picture.gif") {
            row("Picture") {
                HStack {
                    PillButton(look: look, title: "Choose…", filled: true) { model.fetchPicture.choose { model.notify($0, $1, symbol: "exclamationmark.triangle.fill") } }
                    PillButton(look: look, title: "Remove") { model.fetchPicture.remove() }
                }
            }
        }
        group("Picture in the power menu", "Between Lock, Sleep and Shut down. You can also click it there.") {
            row("Picture") {
                HStack {
                    PillButton(look: look, title: "Choose…", filled: true) { model.sessionPicture.choose { model.notify($0, $1, symbol: "exclamationmark.triangle.fill") } }
                    PillButton(look: look, title: "Remove") { model.sessionPicture.remove() }
                }
            }
        }
    }

    @ViewBuilder
    private var developer: some View {
        group("Developer", "These tools are new and still change. They can make mistakes, so they're off until you turn them on here.") { toggle("Dev Tools", "dev:enabled", "Nothing of them runs until you open one") }
        if model.config.bool("dev:enabled") {
            group("Tools") {
                row("All tools") { PillButton(look: look, title: "Open Dev Tools", filled: true) { model.openTool("menu") } }
                ForEach(DevTools.all, id: \.id) { t in SettingsRow(look: look, name: t.name, detail: t.detail) { PillButton(look: look, title: "Open") { model.openTool(t.id) } } }
            }
            TaskOptions(shell: model, look: look)
            LyricsOptions(shell: model, look: look)
            group("Music") { MusicLook(model: model, look: look).padding(.vertical, 6) }
            FlexOptions(shell: model, look: look)
        }
    }

    /// Who this is, what it runs on and how it's doing.
    @ViewBuilder
    private var about: some View {
        VStack(spacing: 6) {
            SignIcon(size: 84, moves: model.animates)
            Text(verbatim: "Tessera").font(.system(size: 30, weight: .semibold)).padding(.top, 4)
            Text(verbatim: "v" + About.version).font(.system(size: 13)).foregroundStyle(look.dim).textSelection(.enabled)
            if updater.state == .available { PillButton(look: look, title: "Update…", filled: true) { model.settingsTab = "update" }.padding(.top, 6) }
        }
        .frame(maxWidth: .infinity).padding(.vertical, 22)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(look.surface.opacity(0.7)))
        .onAppear { terminal.value = About.terminal; model.checkParts() }
        group("System") {
            fact("Hostname", About.system("kern.hostname"))
            fact("Device", About.system("hw.model"))
            fact("macOS", About.macOS + " (" + About.system("kern.osversion") + ")")
            fact("Kernel", "Darwin " + About.system("kern.osrelease"))
            fact("Chip", About.system("machdep.cpu.brand_string"))
            fact("Memory", ByteCountFormatter.string(fromByteCount: Int64(ProcessInfo.processInfo.physicalMemory), countStyle: .memory))
            fact("Uptime", About.uptime)
        }
        group("Software") {
            fact("Shell", About.version)
            fact("Command line", model.parts.first { $0.name == "Command line" && $0.health == .good }?.detail ?? L("Not installed"))
            fact("Terminal", terminal.value.isEmpty ? L("Not installed") : terminal.value)
            fact("NewDock", L(model.config.bool("taskbar:enabled") ? "On" : "Off"))
        }
        ThisMacOptions(model: model, picture: model.macPicture, look: look)
        group("State") {
            fact("Tessera", L(state))
            fact("Parts working", "\(model.parts.filter { $0.health == .good }.count) / \(model.parts.filter { $0.health != .off }.count)")
            fact("Config problems", "\(model.problems.count)")
        }
        VStack(spacing: 14) {
            HStack(spacing: 10) {
                if let page = Updater.page { PillButton(look: look, title: "GitHub") { NSWorkspace.shared.open(page) } }
                PillButton(look: look, title: "Quit Tessera") { model.perform(.exit) }
            }
            Text(L("Open source, under the MIT licence. The look is inspired by Caelestia and Hyprland; no code is taken from either.")).font(.system(size: 11)).foregroundStyle(look.dim).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
    }

    private var state: String {
        if model.parts.contains(where: { $0.name == "Windows" && $0.health == .bad }) { return "Waiting for Accessibility" }
        return model.paused ? "Paused" : "Running"
    }

    // MARK: Update

    @ViewBuilder
    private var update: some View {
        HStack(spacing: 18) {
            SignIcon(size: 72)
            VStack(alignment: .leading, spacing: 4) {
                Text(updateTitle).font(.system(size: 19, weight: .bold))
                Text(updateDetail).font(.system(size: 12)).foregroundStyle(look.dim)
                if case .downloading(let p) = updater.state { ProgressView(value: min(max(p, 0), 1)).tint(look.accent).padding(.top, 4) }
            }
            Spacer(minLength: 10)
            updateButton
        }
        .padding(20)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(look.surface.opacity(0.7)))
        .animation(model.animates ? FrameMotion.move : nil, value: updateTitle)
        if let r = updater.release, updater.state != .upToDate, !r.notes.isEmpty {
            group(L("New in %@", r.version.description)) {
                // As plain text: it comes from the internet.
                Text(verbatim: r.notes).font(.system(size: 13)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(16)
            }
        }
        group("", "Tessera asks GitHub for the newest version. The download is checked against GitHub's checksum before anything changes. macOS may ask for Accessibility again after an update.") {
            toggle("Look for updates every day", "updates:check", "You only get a message. Installing takes a click")
            if let page = Updater.page {
                row("Project page", page.absoluteString) { PillButton(look: look, title: "Open") { NSWorkspace.shared.open(page) } }
                row("All versions") { PillButton(look: look, title: "Open") { NSWorkspace.shared.open(page.appendingPathComponent("releases")) } }
            }
        }
    }

    private var updateTitle: String {
        switch updater.state {
        case .idle: return "Tessera " + About.version
        case .checking: return L("Looking for updates…")
        case .upToDate: return L("You have the newest version")
        case .none: return L("There's no release yet")
        case .available: return L("Tessera %@ is here", updater.release?.version.description ?? "")
        case .downloading: return L("Downloading…")
        case .installing: return L("Installing…")
        case .failed: return L("That didn't work")
        }
    }
    private var updateDetail: String {
        switch updater.state {
        case .available: return L(updater.release?.download == nil ? "You have %@. This one has no download for the app, so its page opens instead." : "You have %@. Tessera closes and opens again by itself.", About.version)
        case .downloading(let p): return "\(Int(p * 100))%"
        case .installing: return L("Tessera opens again in a moment")
        case .failed(let why): return L(why)
        case .none: return L("New versions show up here once they're on GitHub")
        default: return updater.checked.map { L("Checked %@", $0.formatted(date: .abbreviated, time: .shortened)) } ?? L("Not checked yet")
        }
    }
    @ViewBuilder
    private var updateButton: some View {
        switch updater.state {
        case .available: PillButton(look: look, title: updater.release?.download == nil ? "Open the page" : "Install", filled: true) { updater.install() }
        case .downloading: PillButton(look: look, title: "Cancel") { updater.cancel() }
        case .checking, .installing: ProgressView().controlSize(.small)
        default: PillButton(look: look, title: "Check now", filled: true) { updater.check() }
        }
    }

    /// A slim row: a name and what it is.
    private func fact(_ name: String, _ value: String) -> some View {
        HStack(spacing: 12) {
            Text(L(name)).font(.system(size: 13))
            Spacer(minLength: 12)
            Text(value).font(.system(size: 13)).foregroundStyle(look.dim).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
        }
        .padding(.horizontal, 14).frame(height: 34)
        .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(look.surface.opacity(0.7)))
        .accessibilityElement(children: .combine)
    }

    private func openConfig() { NSWorkspace.shared.open([URL(fileURLWithPath: configPath)], withApplicationAt: URL(fileURLWithPath: "/System/Applications/TextEdit.app"), configuration: NSWorkspace.OpenConfiguration()) }

    // MARK: Building blocks

    private func group<C: View>(_ title: String = "", _ note: String = "", @ViewBuilder _ content: @escaping () -> C) -> some View { SettingsGroup(look: look, title: title, note: note, content: content) }

    private func row<C: View>(_ name: String, _ detail: String = "", @ViewBuilder _ control: @escaping () -> C) -> some View { SettingsRow(look: look, name: name, detail: detail, control: control) }

    private func link(_ name: String, _ button: String, _ pane: String) -> some View {
        row(name) { PillButton(look: look, title: button) { if let url = URL(string: "x-apple.systempreferences:" + pane) { NSWorkspace.shared.open(url) } } }
    }

    private func toggle(_ name: String, _ key: String, _ detail: String = "") -> some View {
        row(name, detail) {
            Toggle("", isOn: Binding(get: { model.config.bool(key) }, set: { model.setOption(key, $0 ? "true" : "false") })).labelsHidden().toggleStyle(.switch).accessibilityLabel(name)
        }
    }

    @ViewBuilder
    private func picker(_ name: String, _ key: String) -> some View {
        if case .choice(let all)? = Config.options[key]?.kind {
            row(name) {
                Picker("", selection: Binding(get: { model.config.text(key) }, set: { model.setOption(key, $0) })) {
                    ForEach(all, id: \.self) { Text(L(Self.label($0))).tag($0) }
                }
                .labelsHidden().fixedSize().accessibilityLabel(name)
            }
        }
    }

    private static let labels = ["auto": "From the wallpaper", "topleft": "Top left", "topright": "Top right", "bottomleft": "Bottom left", "bottomright": "Bottom right",
                                 "hover": "When I touch the bottom edge", "drawer": "Tessera's dock and launcher", "newdock": "NewDock's Start menu", "center": "A window in the middle", "mini": "The small launcher",
                                 "grow": "Grow from the pointer", "outer": "Shrink to the pointer", "mac": "Mac", "tessera": "Tessera", "infinite": "On the infinite desktop", "never": "Never", "always": "Always", "bars": "Sound bars", "water": "Water", "matrix": "Matrix rain", "fetch": "tesserafetch", "symbols": "Symbols", "color": "App icons", "numbers": "Numbers", "zoom": "Makes apps bigger or smaller", "move": "Moves around", "enter": "Goes into it", "stay": "Uses it right there"]
    private static func label(_ choice: String) -> String { labels[choice] ?? choice.capitalized }

    @ViewBuilder
    private func slider(_ name: String, _ key: String, _ step: Double, limit: Double? = nil, detail: String = "", show: @escaping (Double) -> String = { Calculator.format($0) }) -> some View {
        if case .number(let range)? = Config.options[key]?.kind {
            row(name, detail) {
                OptionSlider(look: look, name: name, value: Double(model.config.number(key)), range: range.lowerBound...(limit ?? range.upperBound), step: step, show: show) {
                    model.setOption(key, Calculator.format($0))
                }
            }
        }
    }
}

// MARK: - Network

struct WiFiPage: View {
    let look: Look
    @ObservedObject var wifi: WiFiModel
    /// The network whose password is being typed.
    @StateObject private var asking = Local<String?>(nil)
    @StateObject private var password = Local("")

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            SettingsGroup(look: look) {
                SettingsRow(look: look, name: "Wi-Fi", detail: status, symbol: wifi.isOn ? "wifi" : "wifi.slash") {
                    Toggle("", isOn: Binding(get: { wifi.isOn }, set: { wifi.turn(on: $0) })).labelsHidden().toggleStyle(.switch).disabled(!wifi.exists).accessibilityLabel("Wi-Fi")
                }
                if wifi.isOn, wifi.link.address != nil {
                    SettingsRow(look: look, name: "Address", symbol: "number") { Text(wifi.link.address ?? "").monospacedDigit().foregroundStyle(look.dim).textSelection(.enabled) }
                    SettingsRow(look: look, name: "Speed", symbol: "speedometer") { Text("\(Int(wifi.link.speed)) Mbit/s").monospacedDigit().foregroundStyle(look.dim) }
                }
            }
            if wifi.isOn, wifi.needsLocation {
                SettingsGroup(look: look, note: "macOS treats network names as a hint about where you are, so it hides them from apps without Location. Tessera has no use for your position.") {
                    SettingsRow(look: look, name: "Network names are hidden", detail: "Allow Location for Tessera to see them", symbol: "location.slash") {
                        PillButton(look: look, title: "Allow…", filled: true) { wifi.askForLocation() }
                    }
                }
            }
            if wifi.isOn, !wifi.networks.isEmpty {
                SettingsGroup(look: look, title: wifi.scanning ? "Networks, looking for more…" : "Networks") { ForEach(wifi.networks) { network($0) } }
            }
            HStack(spacing: 10) {
                if wifi.isOn { PillButton(look: look, title: wifi.scanning ? "Scanning…" : "Scan again") { wifi.scan() } }
                PillButton(look: look, title: "More in System Settings…") { if let url = URL(string: "x-apple.systempreferences:com.apple.wifi-settings-extension") { NSWorkspace.shared.open(url) } }
            }
        }
        .onAppear { wifi.start() }
        .onDisappear { wifi.stop(); password.value = "" }
    }

    private var status: String {
        if !wifi.exists { return "This Mac has no Wi-Fi" }
        if !wifi.isOn { return "Off" }
        return wifi.link.name.map { L("Connected to %@", $0) } ?? (wifi.link.address != nil ? "Connected" : "Not connected")
    }

    @ViewBuilder
    private func network(_ n: WiFiModel.Network) -> some View {
        let connected = n.name == wifi.link.name
        SettingsRow(look: look, name: n.name, detail: detail(n, connected), symbol: n.strength > 0.6 ? "wifi" : n.strength > 0.3 ? "wifi" : "wifi.exclamationmark") {
            HStack(spacing: 10) {
                if n.secure { Image(systemName: "lock.fill").font(.system(size: 10)).foregroundStyle(look.dim).accessibilityLabel("Needs a password") }
                if wifi.joining == n.name { ProgressView().controlSize(.small) }
                else if connected { PillButton(look: look, title: "Disconnect") { wifi.leave() } }
                else if asking.value != n.name { PillButton(look: look, title: "Connect") { connect(n) } }
            }
        }
        .opacity(0.55 + n.strength * 0.45)
        if asking.value == n.name, !connected {
            SettingsRow(look: look, name: "Password") {
                HStack(spacing: 10) {
                    SecureField("", text: $password.value).textFieldStyle(.roundedBorder).frame(width: 200).onSubmit { join(n) }.accessibilityLabel("Password for \(n.name)")
                    PillButton(look: look, title: "Join", filled: true) { join(n) }
                    PillButton(look: look, title: "Cancel") { asking.value = nil; password.value = "" }
                }
            }
        }
    }

    private func detail(_ n: WiFiModel.Network, _ connected: Bool) -> String {
        if let p = wifi.problem, p.name == n.name { return p.text }
        return connected ? "Connected" : n.enterprise ? "Needs a user name" : n.known ? "Saved" : n.secure ? "" : "Open"
    }

    private func connect(_ n: WiFiModel.Network) {
        if n.enterprise {
            if let url = URL(string: "x-apple.systempreferences:com.apple.wifi-settings-extension") { NSWorkspace.shared.open(url) }
        } else if n.secure, !n.known || wifi.problem?.name == n.name { asking.value = n.name; password.value = "" }
        // macOS may still have the password of a saved one. If not, the next click asks for it.
        else { wifi.join(n) }
    }

    private func join(_ n: WiFiModel.Network) {
        guard !password.value.isEmpty else { return }
        wifi.join(n, password: password.value)
        password.value = ""
        asking.value = nil
    }
}

struct BluetoothPage: View {
    let look: Look
    @ObservedObject var bluetooth: BluetoothModel

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            SettingsGroup(look: look) {
                SettingsRow(look: look, name: "Bluetooth", detail: bluetooth.isOn ? "On" : "Off", symbol: "dot.radiowaves.left.and.right") {
                    Toggle("", isOn: Binding(get: { bluetooth.isOn }, set: { bluetooth.turn(on: $0) })).labelsHidden().toggleStyle(.switch).disabled(!Hardware.canSwitchBluetooth).accessibilityLabel("Bluetooth")
                }
            }
            if bluetooth.isOn {
                SettingsGroup(look: look, title: "Devices", note: bluetooth.problem ?? (bluetooth.devices.isEmpty ? "Nothing is paired with this Mac yet." : "")) {
                    ForEach(bluetooth.devices) { d in
                        SettingsRow(look: look, name: d.name, detail: d.connected ? "Connected" : "Paired", symbol: d.symbol) {
                            if bluetooth.busy.contains(d.id) { ProgressView().controlSize(.small) }
                            else { PillButton(look: look, title: d.connected ? "Disconnect" : "Connect", filled: !d.connected) { bluetooth.toggle(d) } }
                        }
                    }
                }
            }
            PillButton(look: look, title: "Pair a new device…") { if let url = URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings") { NSWorkspace.shared.open(url) } }
        }
        .onAppear { bluetooth.start() }
        .onDisappear { bluetooth.stop() }
    }
}

struct AudioPage: View {
    @ObservedObject var model: ShellModel
    @ObservedObject var audio: AudioModel
    private var look: Look { model.look }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            SettingsGroup(look: look, note: model.volume == nil ? "This output has no volume of its own. Use the buttons on the device." : "") {
                SettingsRow(look: look, name: "Volume", symbol: model.muted ? "speaker.slash.fill" : "speaker.wave.2.fill") {
                    if let v = model.volume {
                        HStack(spacing: 10) {
                            Slider(value: Binding(get: { v }, set: { model.volume = $0; Volume.level = $0 }), in: 0...1).frame(width: 240).accessibilityLabel("Volume")
                            Text("\(Int((v * 100).rounded()))%").font(.system(size: 12, weight: .medium)).monospacedDigit().foregroundStyle(look.dim).frame(width: 40, alignment: .trailing)
                        }
                    }
                }
                SettingsRow(look: look, name: "Mute") {
                    Toggle("", isOn: Binding(get: { model.muted }, set: { model.muted = $0; Volume.muted = $0 })).labelsHidden().toggleStyle(.switch).accessibilityLabel("Mute")
                }
            }
            list("Output", audio.outputs, audio.output, "hifispeaker.fill", input: false)
            list("Microphone", audio.inputs, audio.input, "mic.fill", input: true)
        }
        .onAppear { audio.start() }
        .onDisappear { audio.stop() }
    }

    @ViewBuilder
    private func list(_ title: String, _ all: [AudioModel.Device], _ chosen: AudioModel.Device.ID, _ symbol: String, input: Bool) -> some View {
        if !all.isEmpty {
            SettingsGroup(look: look, title: title) {
                ForEach(all) { d in
                    Button { audio.use(d, forInput: input) } label: {
                        SettingsRow(look: look, name: d.name, symbol: symbol) {
                            Image(systemName: d.id == chosen ? "checkmark.circle.fill" : "circle").font(.system(size: 16)).foregroundStyle(d.id == chosen ? look.accent : look.dim)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityLabel(d.name).accessibilityValue(d.id == chosen ? "In use" : "")
                }
            }
        }
    }
}
