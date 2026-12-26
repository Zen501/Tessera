import AppKit
import QuartzCore
import SwiftUI

/// Lets the first click work even though the panel never becomes key.
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// The taskbar window. Sits on any screen edge.
final class TaskbarPanel: NSPanel {
    private let settings: TaskbarSettings

    /// Hidden because an app fills the screen.
    private(set) var autoHidden = false

    init(model: DockModel, settings: TaskbarSettings, status: SystemStatus, telemetry: Telemetry, input: InputSourceMonitor) {
        self.settings = settings
        super.init(contentRect: NSRect(x: 0, y: 0, width: 800, height: 48),
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)))
        // stationary = Mission Control / "click wallpaper to reveal desktop" leave it alone
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        isMovable = false
        hidesOnDeactivate = false
        acceptsMouseMovedEvents = true
        isReleasedWhenClosed = false
        contentView = FirstMouseHostingView(rootView: TaskbarView(model: model, settings: settings, status: status, telemetry: telemetry, input: input))
        fit()
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    var targetFrame: NSRect {
        guard let screen = NSScreen.screens.first else { return frame }
        let f = screen.frame
        let top = HostSpace.top?() ?? screen.visibleFrame.maxY   // just under Tessera's bar or the menu bar
        let gap: CGFloat = settings.floating ? 8 : 0
        let t = settings.thickness + gap * 2

        let r: NSRect
        switch settings.edge {
        case .bottom: r = NSRect(x: f.minX, y: f.minY, width: f.width, height: t)
        case .top:    r = NSRect(x: f.minX, y: top - t, width: f.width, height: t)
        case .left:   r = NSRect(x: f.minX, y: f.minY, width: t, height: top - f.minY)
        case .right:  r = NSRect(x: f.maxX - t, y: f.minY, width: t, height: top - f.minY)
        }
        return r.insetBy(dx: gap, dy: gap)
    }

    func fit() {
        guard !autoHidden else { return }
        let target = targetFrame
        if frame != target { setFrame(target, display: true) }
    }

    /// Slides the bar off the screen edge (or back) with a fade.
    func setAutoHidden(_ hidden: Bool) {
        guard hidden != autoHidden else { return }
        autoHidden = hidden
        let target = targetFrame
        let away = settings.thickness + 12
        let off: NSRect
        switch settings.edge {
        case .bottom: off = target.offsetBy(dx: 0, dy: -away)
        case .top:    off = target.offsetBy(dx: 0, dy: away)
        case .left:   off = target.offsetBy(dx: -away, dy: 0)
        case .right:  off = target.offsetBy(dx: away, dy: 0)
        }
        if hidden {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.22
                ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
                self.animator().setFrame(off, display: true)
                self.animator().alphaValue = 0
            }, completionHandler: { [weak self] in
                Task { @MainActor in
                    guard let self, self.autoHidden else { return }
                    self.orderOut(nil)
                }
            })
        } else {
            if !isVisible {
                setFrame(off, display: false)
                alphaValue = 0
                orderFrontRegardless()
            }
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.28
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1.0, 0.3, 1.0)
                self.animator().setFrame(target, display: true)
                self.animator().alphaValue = 1
            }
        }
    }

    /// Safety net: if anything hid or moved the bar, put it back.
    func ensureVisible() {
        guard !autoHidden else { return }
        if alphaValue < 1 { alphaValue = 1 }
        if !isVisible || !isOnActiveSpace { orderFrontRegardless() }
        fit()
    }
}

struct TaskbarView: View {
    @ObservedObject var model: DockModel
    @ObservedObject var settings: TaskbarSettings
    @ObservedObject var status: SystemStatus
    @ObservedObject var telemetry: Telemetry
    @ObservedObject var input: InputSourceMonitor

    private var vertical: Bool { settings.edge.isVertical }
    private var radius: CGFloat { settings.floating ? (settings.useLiquidGlass ? 20 : 12) : 0 }
    private var stack: AnyLayout {
        vertical ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 4))
    }
    private var mainAlignment: Alignment {
        settings.alignment == .center ? .center : (vertical ? .top : .leading)
    }
    private let smooth = Animation.spring(response: 0.38, dampingFraction: 0.82)

    var body: some View {
        ZStack(alignment: mainAlignment) {
            // Start, Search, apps
            stack {
                if settings.showStart {
                    TaskbarButton(id: "start", model: model, settings: settings,
                                  wide: startIsWide ? settings.button * (settings.look == .gnome ? 1.6 : 2.1) : nil,
                                  action: { model.onToggleStart?() }) {
                        StartGlyph(settings: settings, vertical: vertical)
                    }
                    .help("Start (tap ⌘)")
                }
                if settings.showSearch {
                    TaskbarButton(id: "search", model: model, settings: settings, action: { model.onToggleStart?() }) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: settings.icon * 0.6, weight: .medium))
                    }
                    .help("Search")
                }
                if settings.showScriptsButton {
                    TaskbarButton(id: "scripts", model: model, settings: settings,
                                  action: { ScriptRunner.showMenu(settings: settings, openSettings: { model.onOpenSettings?() }) }) {
                        Image(systemName: "chevron.left.forwardslash.chevron.right")
                            .font(.system(size: settings.icon * 0.5, weight: .semibold))
                    }
                    .help("Scripts")
                }
                ForEach(settings.scripts.filter(\.pinned)) { script in
                    TaskbarButton(id: "script:" + script.id.uuidString, model: model, settings: settings,
                                  action: { ScriptRunner.run(script, terminal: settings.terminalApp) }) {
                        Image(systemName: script.symbol)
                            .font(.system(size: settings.icon * 0.55, weight: .semibold))
                            .foregroundStyle(settings.vividAccent)
                    }
                    .help(script.name + " — " + script.command)
                    .popMenu {[
                        MenuEntry("Run", symbol: "play.fill") { ScriptRunner.run(script, terminal: settings.terminalApp) },
                        MenuEntry("Unpin", symbol: "pin.slash") {
                            if let i = settings.scripts.firstIndex(where: { $0.id == script.id }) {
                                settings.scripts[i].pinned = false
                            }
                        },
                        MenuEntry("Edit scripts…", symbol: "pencil") { model.onOpenSettings?() },
                    ]}
                }
                ForEach(model.items) { item in
                    TaskbarAppButton(item: item, model: model, settings: settings)
                        .transition(.scale(scale: 0.4).combined(with: .opacity))
                }
            }
            .padding(vertical ? .vertical : .horizontal, settings.alignment == .start ? 8 : 0)
            .animation(smooth, value: model.items.map(\.id))

            // Tray + clock + show-desktop at the far end
            stack {
                Spacer(minLength: 0)
                TelemetryPillsView(telemetry: telemetry, status: status, settings: settings, model: model, vertical: vertical)
                SystemTrayView(model: model, settings: settings, status: status, input: input, vertical: vertical)
                if settings.showClock {
                    TaskbarButton(id: "clock", model: model, settings: settings, wide: vertical ? nil : 86,
                                  action: { model.launch(URL(fileURLWithPath: "/System/Applications/Calendar.app")) }) {
                        ClockView(compact: vertical)
                    }
                }
                if settings.showDesktop {
                    Rectangle()
                        .fill(Color.primary.opacity(model.hoveredID == "desktop" ? 0.25 : 0.001))
                        .frame(width: vertical ? nil : 8, height: vertical ? 8 : nil)
                        .onHover { model.setHover("desktop", $0) }
                        .onTapGesture { model.showDesktop() }
                        .help("Show desktop")
                }
            }
            .padding(vertical ? .bottom : .trailing, settings.showDesktop ? 0 : 6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { if !settings.isFramed { BarBackground(cornerRadius: radius, settings: settings, vertical: vertical) } }
        .overlay(border.allowsHitTesting(false))
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .popMenu {[
            MenuEntry("Style", symbol: "paintbrush", children: TaskbarSettings.Look.allCases.map { look in
                MenuEntry(look.title, on: settings.look == look) { settings.apply(look) }
            }),
            .separator,
            MenuEntry("Taskbar settings…", symbol: "gearshape") { model.onOpenSettings?() },
        ]}
        .dropDestination(for: URL.self) { urls, _ in
            model.pin(urls)   // drag an app from Start or Finder onto the taskbar to pin it
            return true
        }
        .animation(smooth, value: settings.look)
        .animation(smooth, value: settings.iconSize)
        .environment(\.colorScheme, settings.isDark ? .dark : .light)
    }

    private var startIsWide: Bool {
        (settings.look == .luna || settings.look == .gnome) && !vertical && settings.customStartImage == nil
    }

    @ViewBuilder private var border: some View {
        if settings.rainbowEdge {
            RainbowEdge(cornerRadius: radius, lineWidth: settings.floating ? 2 : 1.5, animated: settings.animateRainbow,
                        edgeOnly: settings.floating ? nil : innerEdge, vertical: vertical)
        } else if settings.look == .neon {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(settings.accentColor.opacity(0.9), lineWidth: 1.5)
                .shadow(color: settings.accentColor, radius: 6)
        } else if settings.isFramed {
            EmptyView()   // the frame has no line between itself and the bar
        } else if settings.useLiquidGlass {
            EmptyView()   // glass draws its own edge highlight
        } else if settings.floating {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.15), lineWidth: 1)
        } else {
            Rectangle()
                .fill(Color.primary.opacity(0.12))
                .frame(width: vertical ? 1 : nil, height: vertical ? nil : 1)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: innerEdge)
        }
    }

    /// The side of the bar that faces the middle of the screen.
    private var innerEdge: Alignment {
        switch settings.edge {
        case .bottom: return .top
        case .top:    return .bottom
        case .left:   return .trailing
        case .right:  return .leading
        }
    }
}

/// Rounded square button with the Windows hover highlight.
struct TaskbarButton<Label: View>: View {
    let id: String
    @ObservedObject var model: DockModel
    @ObservedObject var settings: TaskbarSettings
    var wide: CGFloat? = nil
    let action: () -> Void
    @ViewBuilder let label: () -> Label

    var body: some View {
        label()
            .frame(width: wide ?? settings.button, height: settings.button)
            .background(
                RoundedRectangle(cornerRadius: settings.look.highlightRadius, style: .continuous)
                    .fill(Color.primary.opacity(model.hoveredID == id ? 0.12 : 0))
            )
            .contentShape(Rectangle())
            .animation(.easeOut(duration: 0.12), value: model.hoveredID == id)
            .onHover { model.setHover(id, $0) }
            .onTapGesture(perform: action)
    }
}

struct TaskbarAppButton: View {
    let item: DockItem
    @ObservedObject var model: DockModel
    @ObservedObject var settings: TaskbarSettings

    private var hovering: Bool { model.hoveredID == item.id }
    private var bouncing: Bool { model.bouncingID == item.id }
    private var isActive: Bool { item.isRunning && model.activeID == item.id }
    private var vertical: Bool { settings.edge.isVertical }

    /// Indicator sits on the screen-edge side, like Windows.
    private var indicatorSide: Alignment {
        switch settings.edge {
        case .bottom: return .bottom
        case .top:    return .top
        case .left:   return .leading
        case .right:  return .trailing
        }
    }

    /// Bounce away from the screen edge.
    private var bounceOffset: CGSize {
        guard bouncing else { return .zero }
        switch settings.edge {
        case .bottom: return CGSize(width: 0, height: -8)
        case .top:    return CGSize(width: 0, height: 8)
        case .left:   return CGSize(width: 8, height: 0)
        case .right:  return CGSize(width: -8, height: 0)
        }
    }

    var body: some View {
        let b = settings.button
        let pillLength: CGFloat = isActive ? 18 : hovering ? 10 : 6

        ZStack(alignment: indicatorSide) {
            RoundedRectangle(cornerRadius: settings.look.highlightRadius, style: .continuous)
                .fill(Color.primary.opacity(hovering ? 0.12 : (isActive ? 0.08 : 0)))
                .frame(width: b, height: b)

            Image(nsImage: model.icon(for: item.url))
                .resizable()
                .interpolation(.high)
                .frame(width: settings.icon, height: settings.icon)
                .scaleEffect(hovering ? 1.14 : 1, anchor: indicatorSide.anchor)
                .offset(bounceOffset)
                .frame(width: b, height: b)

            Capsule()
                .fill(settings.rainbowEdge && isActive
                      ? AnyShapeStyle(LinearGradient(colors: RainbowEdge.colors, startPoint: .leading, endPoint: .trailing))
                      : AnyShapeStyle(isActive ? settings.accentColor : Color.primary.opacity(0.55)))
                .frame(width: vertical ? 3 : pillLength, height: vertical ? pillLength : 3)
                .opacity(item.isRunning ? 1 : 0)
                .padding(1)
        }
        .frame(width: b, height: b)
        .contentShape(Rectangle())
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: isActive)
        .animation(.spring(response: 0.25, dampingFraction: 0.6), value: hovering)
        .animation(.easeOut(duration: 0.2), value: item.isRunning)
        .onHover { h in model.setHover(item.id, h) }
        .onTapGesture { tap() }
        .help(item.name)
        // Drag to reorder, or drop another app here to pin it in this spot
        .draggable(item.url) {
            Image(nsImage: model.icon(for: item.url)).resizable().frame(width: 36, height: 36)
        }
        .dropDestination(for: URL.self) { urls, _ in
            model.pin(urls, before: item.id)
            return true
        }
        .popMenu {
            var menu = [
                MenuEntry("Open", symbol: "arrow.up.forward.app") { model.launch(item.url) },
                MenuEntry(item.isPinned ? "Unpin from taskbar" : "Pin to taskbar", symbol: item.isPinned ? "pin.slash" : "pin") { model.togglePin(item) },
                MenuEntry("Show in Finder", symbol: "folder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) },
                MenuEntry("Add to Desktop", symbol: "plus.app") { model.addToDesktop(item) },
                MenuEntry("Taskbar settings…", symbol: "gearshape") { model.onOpenSettings?() },
            ]
            if item.isRunning {
                menu += [.separator, MenuEntry("Close windows", symbol: "macwindow.badge.minus") { model.closeWindows(item) },
                         MenuEntry(AppExit.title(model.runningApp(item.id)), symbol: "xmark") { model.quit(item) }, MenuEntry("Force quit", symbol: "bolt.fill") { model.forceQuit(item) }]
            }
            return menu
        }
    }

    private func tap() {
        if !item.isRunning {
            withAnimation(.easeOut(duration: 0.15).repeatCount(4, autoreverses: true)) { model.bouncingID = item.id }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [model, id = item.id] in
                if model.bouncingID == id { model.bouncingID = nil }
            }
        }
        model.click(item)
    }
}

private extension Alignment {
    var anchor: UnitPoint {
        switch self {
        case .top: return .top
        case .leading: return .leading
        case .trailing: return .trailing
        default: return .bottom
        }
    }
}

/// Network, Bluetooth and battery icons (Windows-style tray).
struct SystemTrayView: View {
    @ObservedObject var model: DockModel
    @ObservedObject var settings: TaskbarSettings
    @ObservedObject var status: SystemStatus
    @ObservedObject var input: InputSourceMonitor
    var vertical: Bool

    private var stack: AnyLayout {
        vertical ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
    }
    private var glyph: CGFloat { max(12, settings.icon * 0.52) }
    private var narrow: CGFloat? { vertical ? nil : settings.button * 0.85 }

    var body: some View {
        stack {
            if settings.showMonitorButton {
                TaskbarButton(id: "tray:monitor", model: model, settings: settings,
                              wide: vertical ? nil : settings.button * 0.7,
                              action: { model.onToggleMonitor?() }) {
                    Image(systemName: chevron)
                        .font(.system(size: max(10, settings.icon * 0.42), weight: .bold))
                }
                .help("CPU & memory")
            }
            if settings.showLanguage {
                LanguageButton(model: model, settings: settings, input: input, vertical: vertical)
            }
            if settings.showNetwork {
                TaskbarButton(id: "tray:net", model: model, settings: settings, wide: narrow,
                              action: { model.onToggleQuickSettings?() }) {
                    networkIcon.font(.system(size: glyph, weight: .medium))
                }
                .help(networkHelp)
            }

            if settings.showBluetooth {
                TaskbarButton(id: "tray:bt", model: model, settings: settings, wide: narrow,
                              action: { model.onToggleQuickSettings?() }) {
                    Image(systemName: status.bluetoothOn ? "antenna.radiowaves.left.and.right"
                                                         : "antenna.radiowaves.left.and.right.slash")
                        .font(.system(size: glyph * 0.9, weight: .medium))
                        .foregroundStyle(status.bluetoothOn && status.bluetoothConnected > 0
                                         ? settings.accentColor : Color.primary)
                }
                .help(bluetoothHelp)
            }

            if settings.showBattery, let b = status.battery {
                let showPercent = settings.showBatteryPercent && !vertical
                TaskbarButton(id: "tray:bat", model: model, settings: settings,
                              wide: vertical ? nil : (showPercent ? settings.button * 1.6 : settings.button * 0.85),
                              action: { model.onToggleQuickSettings?() }) {
                    HStack(spacing: 3) {
                        Image(systemName: SystemStatus.batterySymbol(b))
                            .font(.system(size: glyph, weight: .medium))
                            .foregroundStyle(b.level < 20 && !b.charging ? Color.red : Color.primary)
                        if showPercent {
                            Text("\(b.level)%").font(.system(size: 11)).monospacedDigit()
                        }
                    }
                }
                .help("Battery: \(b.level)%" + (b.charging ? ", charging" : (b.onAC ? ", plugged in" : "")))
            }
        }
        .animation(.easeInOut(duration: 0.25), value: status.network)
        .animation(.easeInOut(duration: 0.25), value: status.battery)
        .onAppear { status.bluetoothEnabled = settings.showBluetooth }
        .onChange(of: settings.showBluetooth) { status.bluetoothEnabled = $0 }
    }

    /// "^" pointing away from the screen edge, like Windows.
    private var chevron: String {
        switch settings.edge {
        case .bottom: return "chevron.up"
        case .top:    return "chevron.down"
        case .left:   return "chevron.right"
        case .right:  return "chevron.left"
        }
    }

    @ViewBuilder private var networkIcon: some View {
        switch status.network {
        case .wifi:     Image(systemName: "wifi", variableValue: status.wifiStrength)
        case .ethernet: Image(systemName: "network")
        case .other:    Image(systemName: "network")
        case .none:     Image(systemName: "wifi.slash").foregroundStyle(.secondary)
        }
    }

    private var networkHelp: String {
        switch status.network {
        case .wifi:     return "Wi-Fi: connected"
        case .ethernet: return "Ethernet: connected"
        case .other:    return "Network: connected"
        case .none:     return "Not connected"
        }
    }

    private var bluetoothHelp: String {
        guard status.bluetoothOn else { return "Bluetooth: off" }
        let n = status.bluetoothConnected
        return n == 0 ? "Bluetooth: on" : "Bluetooth: \(n) connected"
    }
}

struct ClockView: View {
    var compact = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            VStack(alignment: compact ? .center : .trailing, spacing: 1) {
                Text(context.date, format: .dateTime.hour().minute())
                if !compact {
                    Text(context.date, format: .dateTime.day().month(.defaultDigits).year())
                }
            }
            .font(.system(size: compact ? 10 : 11))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .foregroundStyle(.primary)
        }
    }
}

/// Real macOS blur (behind-window), optionally rounded with a mask image.
struct BlurBackground: NSViewRepresentable {
    var cornerRadius: CGFloat
    var dark: Bool = true

    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.blendingMode = .behindWindow
        v.state = .active
        updateNSView(v, context: context)
        return v
    }

    func updateNSView(_ v: NSVisualEffectView, context: Context) {
        v.material = dark ? .hudWindow : .popover
        v.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        v.maskImage = cornerRadius > 0 ? Self.mask(radius: cornerRadius) : nil
    }

    private static func mask(radius: CGFloat) -> NSImage {
        let edge = radius * 2 + 1
        let img = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        img.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        img.resizingMode = .stretch
        return img
    }
}

/// Start button icon: your own logo, or one styled by the chosen preset.
struct StartGlyph: View {
    @ObservedObject var settings: TaskbarSettings
    var vertical = false

    var body: some View {
        if let custom = settings.customStartImage {
            Image(nsImage: custom)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: settings.icon * 0.9, height: settings.icon * 0.9)
                .clipShape(RoundedRectangle(cornerRadius: settings.startImageRound ? settings.icon : 4,
                                            style: .continuous))
        } else {
            builtIn
        }
    }

    @ViewBuilder private var builtIn: some View {
        switch settings.look {
        case .win7:
            // glossy round orb
            ZStack {
                Circle().fill(RadialGradient(colors: [settings.accentColor.opacity(0.9), settings.accentColor.opacity(0.4), .black.opacity(0.6)],
                                             center: .center, startRadius: 1, endRadius: settings.icon * 0.55))
                Circle().fill(LinearGradient(colors: [.white.opacity(0.55), .clear], startPoint: .top, endPoint: .center))
                    .padding(2)
                Image(systemName: "square.grid.2x2.fill")
                    .font(.system(size: settings.icon * 0.4))
                    .foregroundStyle(.white)
            }
            .frame(width: settings.icon * 1.05, height: settings.icon * 1.05)
            .overlay(Circle().strokeBorder(.white.opacity(0.35), lineWidth: 1))
        case .luna:
            // green "start" pill
            HStack(spacing: 4) {
                Image(systemName: "square.grid.2x2.fill").font(.system(size: settings.icon * 0.45))
                if !vertical { Text("start").font(.system(size: settings.icon * 0.5, weight: .bold)).italic() }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, vertical ? 4 : 10)
            .frame(height: settings.icon)
            .background(
                Capsule().fill(LinearGradient(colors: [Color(red: 0.35, green: 0.75, blue: 0.35),
                                                       Color(red: 0.16, green: 0.55, blue: 0.2)],
                                              startPoint: .top, endPoint: .bottom))
            )
            .overlay(Capsule().strokeBorder(.white.opacity(0.3), lineWidth: 1))
        case .gnome:
            // Activities pill with workspace dots
            HStack(spacing: 3) {
                Capsule().fill(Color.primary).frame(width: settings.icon * 0.6, height: settings.icon * 0.28)
                Circle().fill(Color.primary.opacity(0.5)).frame(width: settings.icon * 0.28)
                Circle().fill(Color.primary.opacity(0.5)).frame(width: settings.icon * 0.28)
            }
        case .plasma:
            Image(systemName: "circle.hexagongrid.fill")
                .font(.system(size: settings.icon * 0.7))
                .foregroundStyle(settings.accentColor)
        case .ubuntu:
            Image(systemName: "square.grid.3x3.fill")
                .font(.system(size: settings.icon * 0.55))
                .foregroundStyle(.primary)
        case .chromeos:
            Circle()
                .strokeBorder(Color.primary, lineWidth: max(1.5, settings.icon * 0.09))
                .frame(width: settings.icon * 0.62, height: settings.icon * 0.62)
        case .aurora:
            Image(systemName: "sparkles")
                .font(.system(size: settings.icon * 0.66, weight: .semibold))
                .foregroundStyle(LinearGradient(colors: [settings.accentColor, Color(red: 0.2, green: 0.85, blue: 0.9)],
                                                startPoint: .topLeading, endPoint: .bottomTrailing))
        case .neon:
            Image(systemName: "square.grid.2x2.fill")
                .font(.system(size: settings.icon * 0.68))
                .foregroundStyle(settings.rainbowEdge
                                 ? AnyShapeStyle(AngularGradient(colors: RainbowEdge.colors, center: .center))
                                 : AnyShapeStyle(settings.accentColor))
                .shadow(color: settings.accentColor, radius: 5)
        case .synthwave:
            Image(systemName: "sun.horizon.fill")
                .font(.system(size: settings.icon * 0.66))
                .foregroundStyle(LinearGradient(colors: [Color(red: 1, green: 0.85, blue: 0.3), Color(red: 1, green: 0.24, blue: 0.67)],
                                                startPoint: .top, endPoint: .bottom))
        case .dracula:
            Image(systemName: "moon.stars.fill")
                .font(.system(size: settings.icon * 0.64))
                .foregroundStyle(settings.accentColor)
        case .catppuccin:
            Image(systemName: "pawprint.fill")
                .font(.system(size: settings.icon * 0.62))
                .foregroundStyle(settings.accentColor)
        case .nord:
            Image(systemName: "snowflake")
                .font(.system(size: settings.icon * 0.64, weight: .semibold))
                .foregroundStyle(settings.accentColor)
        case .hacker:
            Text(">_")
                .font(.system(size: settings.icon * 0.55, weight: .bold, design: .monospaced))
                .foregroundStyle(settings.accentColor)
                .shadow(color: settings.accentColor.opacity(0.8), radius: 4)
        case .win10:
            Image(systemName: "squareshape.split.2x2")
                .font(.system(size: settings.icon * 0.66))
                .foregroundStyle(.primary)
        case .dock:
            Image(systemName: "circle.grid.3x3.fill")
                .font(.system(size: settings.icon * 0.6))
                .foregroundStyle(settings.accentColor)
        default:
            Image(systemName: "square.grid.2x2.fill")
                .font(.system(size: settings.icon * 0.72))
                .foregroundStyle(settings.accentColor)
        }
    }
}

/// Background for the taskbar and Start menu: Liquid Glass (macOS 26+), classic blur + tint, or a preset look.
struct BarBackground: View {
    var cornerRadius: CGFloat
    @ObservedObject var settings: TaskbarSettings
    var vertical = false

    var body: some View {
        ZStack {
            if settings.isFramed {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Color(nsColor: HostSpace.color?() ?? .black))
            } else if settings.look == .synthwave {
                ZStack {
                    BlurBackground(cornerRadius: cornerRadius, dark: true)
                    LinearGradient(colors: [Color(red: 0.17, green: 0.05, blue: 0.32).opacity(0.85),
                                            Color(red: 0.55, green: 0.1, blue: 0.55).opacity(0.75),
                                            Color(red: 1.0, green: 0.36, blue: 0.45).opacity(0.7)],
                                   startPoint: vertical ? .top : .leading, endPoint: vertical ? .bottom : .trailing)
                    Color.black.opacity(settings.tint)
                }
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            } else if settings.look == .aurora {
                ZStack {
                    BlurBackground(cornerRadius: cornerRadius, dark: settings.isDark)
                    LinearGradient(colors: [settings.accentColor.opacity(0.75),
                                            Color(red: 0.25, green: 0.55, blue: 1.0).opacity(0.6),
                                            Color(red: 0.2, green: 0.85, blue: 0.85).opacity(0.55)],
                                   startPoint: vertical ? .top : .leading, endPoint: vertical ? .bottom : .trailing)
                    (settings.isDark ? Color.black : Color.white).opacity(settings.tint)
                }
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            } else if settings.look == .luna {
                LinearGradient(colors: [Color(red: 0.36, green: 0.58, blue: 0.98),
                                        Color(red: 0.14, green: 0.36, blue: 0.86),
                                        Color(red: 0.10, green: 0.28, blue: 0.75)],
                               startPoint: vertical ? .leading : .top, endPoint: vertical ? .trailing : .bottom)
                    .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            } else if settings.useLiquidGlass {
                glass
            } else {
                BlurBackground(cornerRadius: cornerRadius, dark: settings.isDark)
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill((settings.barColor ?? (settings.isDark ? Color.black : Color.white)).opacity(settings.tint))
            }
            if settings.look == .win7 {   // Aero gloss
                LinearGradient(colors: [.white.opacity(0.22), .white.opacity(0.04), .black.opacity(0.15)],
                               startPoint: vertical ? .leading : .top, endPoint: vertical ? .trailing : .bottom)
                    .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            }
        }
    }

    private var glassTint: NSColor? {
        guard settings.tint > 0 else { return nil }
        if let custom = settings.barColor { return NSColor(custom).withAlphaComponent(settings.tint) }
        return NSColor(white: settings.isDark ? 0 : 1, alpha: settings.tint)
    }

    @ViewBuilder private var glass: some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            LiquidGlassBackground(cornerRadius: cornerRadius, tint: glassTint)
        } else {
            BlurBackground(cornerRadius: cornerRadius, dark: settings.isDark)
        }
        #else
        BlurBackground(cornerRadius: cornerRadius, dark: settings.isDark)
        #endif
    }
}

#if compiler(>=6.2)
/// Apple's real Liquid Glass material (AppKit, macOS 26+).
@available(macOS 26.0, *)
struct LiquidGlassBackground: NSViewRepresentable {
    var cornerRadius: CGFloat
    var tint: NSColor?

    func makeNSView(context: Context) -> NSGlassEffectView {
        let v = NSGlassEffectView()
        updateNSView(v, context: context)
        return v
    }

    func updateNSView(_ v: NSGlassEffectView, context: Context) {
        v.cornerRadius = cornerRadius
        v.tintColor = tint
    }
}
#endif


/// Keyboard language indicator ("A" / "ع" or "ENG" / "ARA"), like Windows.
struct LanguageButton: View {
    @ObservedObject var model: DockModel
    @ObservedObject var settings: TaskbarSettings
    @ObservedObject var input: InputSourceMonitor
    var vertical: Bool

    var body: some View {
        let label = InputSourceMonitor.label(for: input.current, code: settings.languageAsCode)
        TaskbarButton(id: "tray:lang", model: model, settings: settings,
                      wide: vertical ? nil : (settings.languageAsCode ? settings.button * 1.1 : settings.button * 0.85),
                      action: {
                          if settings.languageClickSwitches { input.selectNext() }
                          else { input.showMenu(code: settings.languageAsCode) }
                      }) {
            Group {
                if settings.languageAsCode {
                    Text(label)
                        .font(.system(size: max(9, settings.icon * 0.4), weight: .semibold))
                } else {
                    Text(label)
                        .font(.system(size: max(9, settings.icon * 0.42), weight: .bold))
                        .foregroundStyle(settings.isDark ? Color.black : Color.white)
                        .frame(width: max(16, settings.icon * 0.62), height: max(14, settings.icon * 0.55))
                        .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color.primary))
                }
            }
            .id(label)
            .transition(.scale(scale: 0.6).combined(with: .opacity))
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: label)
        }
        .help((input.current?.name ?? "Keyboard") + " — click to change")
        .popMenu { input.menu }
    }
}

/// Rainbow border; optionally slowly rotating. Without a floating bar only the inner edge is drawn.
struct RainbowEdge: View {
    static let colors: [Color] = [.red, .orange, .yellow, .green, .cyan, .blue, .purple, .pink, .red]

    var cornerRadius: CGFloat
    var lineWidth: CGFloat = 2
    var animated = true
    var edgeOnly: Alignment? = nil
    var vertical = false

    var body: some View {
        if animated {
            TimelineView(.animation(minimumInterval: 1.0 / 30)) { ctx in
                edge(angle: (ctx.date.timeIntervalSinceReferenceDate * 45).truncatingRemainder(dividingBy: 360))
            }
        } else {
            edge(angle: 0)
        }
    }

    @ViewBuilder private func edge(angle: Double) -> some View {
        let gradient = AngularGradient(colors: Self.colors, center: .center, angle: .degrees(angle))
        if let edgeOnly {
            // straight bar: a thin rainbow line on the side facing the screen
            let line = LinearGradient(colors: Self.colors,
                                      startPoint: UnitPoint(x: (angle / 360), y: 0),
                                      endPoint: UnitPoint(x: (angle / 360) + 1, y: 0))
            Rectangle()
                .fill(line)
                .frame(width: vertical ? lineWidth : nil, height: vertical ? nil : lineWidth)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: edgeOnly)
                .shadow(color: .white.opacity(0.25), radius: 4)
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(gradient, lineWidth: lineWidth * 2.5)
                    .blur(radius: 6)
                    .opacity(0.7)
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(gradient, lineWidth: lineWidth)
            }
        }
    }
}
