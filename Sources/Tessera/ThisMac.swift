import AppKit
import CoreGraphics
import NewDockKit
import SwiftUI
import TesseraCore
import TesseraLive
import TesseraProbe

/// "About this Mac", with a picture and a name of your own. The serial number is never asked for.
@MainActor
final class ThisMac {
    private let model: ShellModel
    private var window: PlainWindow?
    init(_ model: ShellModel) { self.model = model }

    func open() {
        let isNew = window == nil
        let w = window ?? PlainWindow(size: ThisMacView.size, content: PanelHostingView(rootView: ThisMacView(model: model, picture: model.macPicture, facts: MacFacts(), type: { [weak self] in self?.type() }, close: { [weak self] in self?.window?.close() })))
        window = w
        model.macPicture.refresh()
        restyle()
        if isNew { w.title = L("About this Mac"); w.minSize = CGSize(width: 280, height: 460); w.center() }
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }
    func restyle() {
        window?.appearance = NSAppearance(named: model.look.theme.isLight ? .aqua : .darkAqua)
        window?.level = model.level(onTop: false)
    }
    /// The field for the name appears with the cursor in it.
    private func type() {
        after(0.05) { [weak self] in
            guard let w = self?.window, let v = w.contentView, let field = DevTools.field(in: v) else { return }
            w.makeFirstResponder(field)
        }
    }

    static func choose(_ model: ShellModel) {
        if model.macPicture.choose({ model.notify($0, $1, symbol: "exclamationmark.triangle.fill") }) { model.setOption("about:drawing", "false") }
    }
}

/// What's worth knowing about this Mac.
struct MacFacts {
    let name: String, chip: String, memory: String, disk: String, system: String
    @MainActor init() {
        name = Self.realName
        chip = About.system("machdep.cpu.brand_string")
        memory = ByteCountFormatter.string(fromByteCount: Int64(ProcessInfo.processInfo.physicalMemory), countStyle: .memory)
        disk = FileManager.default.displayName(atPath: "/")
        system = MacName.system(About.macOS)
    }
    /// "MacBook Pro", without its size and its date.
    static let realName: String = {
        var text = [CChar](repeating: 0, count: 120)
        let n = Int(tprobe_product(&text, 120))
        let name = n > 0 ? MacName.short(String(cString: text)) : ""
        return name.isEmpty ? MacName.from(model: About.system("hw.model")) : name
    }()
}

/// The back of a window that lets through what's behind it.
struct SeeThroughBack: View {
    let look: Look
    /// 0 for none of it, 100 for all.
    let amount: CGFloat
    let blurs: Bool
    /// How frosted the glass is, 0...1.
    var frost: Double = 1
    var radius: CGFloat = 18
    /// What's behind it moves, such as a video.
    var moving = false

    var body: some View {
        ZStack {
            if amount > 0, blurs, frost > 0 { FrostedBack(radius: radius, frost: frost, moving: moving) }
            look.base.opacity(1 - Double(amount) / 100)
        }
        .animation(FrameMotion.move, value: amount)
    }
}

struct FrostedBack: NSViewRepresentable {
    let radius: CGFloat, frost: Double, moving: Bool

    /// macOS may keep an old picture of what's behind a window. Behind this one something moves, so it has to look again.
    final class Glass: NSVisualEffectView {
        private var fresh: Refresher?
        var moving = false { didSet { if moving != oldValue { update() } } }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); fresh?.stop(); fresh = nil; update() }
        private func update() {
            guard moving, window != nil else { fresh?.stop(); fresh = nil; return }
            if fresh == nil { fresh = Refresher(self) { _ in } }
        }
    }
    func makeNSView(context: Context) -> Glass {
        let v = Glass(frame: .zero)
        v.material = .fullScreenUI
        v.blendingMode = .behindWindow
        v.state = .active
        // What's behind the window can't be cut by a layer, only by a mask.
        let r = radius, mask = NSImage(size: CGSize(width: r * 2 + 1, height: r * 2 + 1), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: r, yRadius: r).fill()
            return true
        }
        mask.capInsets = NSEdgeInsets(top: r, left: r, bottom: r, right: r)
        mask.resizingMode = .stretch
        v.maskImage = mask
        return v
    }
    func updateNSView(_ v: Glass, context: Context) {
        v.alphaValue = CGFloat(min(max(frost, 0), 1))
        v.moving = moving
    }
}

private struct ThisMacView: View {
    @ObservedObject var model: ShellModel
    @ObservedObject var picture: FetchPictureModel
    let facts: MacFacts
    let type: () -> Void
    let close: () -> Void
    static let size = CGSize(width: 300, height: 530)
    @StateObject private var typed = Local<String?>(nil)
    @StateObject private var hovers = Local(false)
    private var look: Look { model.look }
    private var ownName: String { model.config.text("about:name") }
    private var name: String { ownName.isEmpty ? facts.name : ownName }
    private var showsPicture: Bool { picture.picture != nil && !model.config.bool("about:drawing") }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button(action: close) {
                    Circle().fill(Color(red: 1, green: 0.37, blue: 0.34)).frame(width: 13, height: 13)
                        .overlay(Image(systemName: "xmark").font(.system(size: 7, weight: .black)).foregroundStyle(Color.black.opacity(hovers.value ? 0.55 : 0)))
                        .frame(width: 34, height: 34).contentShape(Rectangle())
                }
                .buttonStyle(.plain).help(L("Close")).accessibilityLabel(L("Close"))
                Spacer(minLength: 0)
            }
            .padding(.leading, 6).padding(.top, 4)
            laptop.frame(height: 176).padding(.horizontal, 26)
            title.frame(height: 44).padding(.top, 18)
            VStack(spacing: 9) {
                fact("Chip", facts.chip)
                fact("Memory", facts.memory)
                fact("Startup disk", facts.disk)
                fact("macOS", facts.system)
            }
            .padding(.top, 18).padding(.horizontal, 16)
            Spacer(minLength: 14)
            HoverButton(look: look, radius: 13, help: "More info…", action: { model.settingsTab = "about"; model.perform(.settings) }) {
                Text(L("More info…")).font(.system(size: 13, weight: .medium)).padding(.horizontal, 18).frame(height: 30)
                    .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(look.text.opacity(0.13)))
            }
            .padding(.bottom, 26)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(DragHandle())
        .foregroundStyle(look.text)
        .background(SeeThroughBack(look: look, amount: model.config.number("about:see_through"), blurs: model.config.bool("settings:blur")))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(look.text.opacity(0.14), lineWidth: 1).allowsHitTesting(false))
        .onHover { hovers.value = $0 }
        .popMenu { menu }
        .tint(look.accent)
        .environment(\.colorScheme, look.theme.isLight ? .light : .dark)
        .environment(\.layoutDirection, Strings.isRightToLeft ? .rightToLeft : .leftToRight)
        .environment(\.locale, Strings.locale)
        .ignoresSafeArea()
    }

    private var laptop: some View {
        ZStack {
            if showsPicture, let p = picture.picture {
                PictureView(picture: p, plays: model.animates, fills: false).transition(.scale(scale: 0.9).combined(with: .opacity))
            } else {
                MacDrawing(look: look, isLaptop: MacName.isLaptop(facts.name)).transition(.scale(scale: 0.9).combined(with: .opacity))
            }
        }
        .animation(model.animates ? FrameMotion.open : nil, value: showsPicture)
        .help(L("Right-click to change the picture or the name"))
        .dropDestination(for: URL.self) { urls, _ in
            guard let u = urls.first(where: \.isFileURL) else { return false }
            picture.keep(u) { model.notify($0, $1, symbol: "exclamationmark.triangle.fill") }
            model.setOption("about:drawing", "false")
            return true
        }
    }

    @ViewBuilder private var title: some View {
        if let t = typed.value {
            TextField("", text: Binding(get: { t }, set: { typed.value = $0 }), prompt: Text(verbatim: facts.name).foregroundColor(look.dim))
                .textFieldStyle(.plain).multilineTextAlignment(.center).font(.system(size: 22, weight: .bold))
                .padding(.horizontal, 10).frame(height: 40)
                .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(look.text.opacity(0.1))).padding(.horizontal, 22)
                .onSubmit(keep).onDisappear(perform: keep)
        } else {
            Button(action: rename) { Text(verbatim: name).font(.system(size: 26, weight: .bold)).lineLimit(1).minimumScaleFactor(0.5).padding(.horizontal, 20).frame(height: 40).contentShape(Rectangle()) }
                .buttonStyle(.plain).help(L("Click to change the name"))
        }
    }

    private func rename() { typed.value = name; type() }
    private func keep() {
        guard let t = typed.value else { return }
        typed.value = nil
        let clean = Flex.clean(t)
        model.setOption("about:name", clean == facts.name ? "" : clean)
    }

    private func fact(_ name: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(L(name)).font(.system(size: 13, weight: .medium)).frame(width: 108, alignment: .trailing)
            Text(verbatim: value).font(.system(size: 13)).foregroundStyle(look.dim).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    private var menu: [MenuEntry] {
        var all = [MenuEntry("Choose a picture…", symbol: "photo") { ThisMac.choose(model) }]
        if picture.picture != nil {
            all.append(MenuEntry("My picture", on: showsPicture) { model.setOption("about:drawing", "false") })
            all.append(MenuEntry("Drawing", on: !showsPicture) { model.setOption("about:drawing", "true") })
        }
        all += [.separator, MenuEntry("Change the name…", symbol: "pencil") { rename() }]
        if !ownName.isEmpty { all.append(MenuEntry("Back to the real name", symbol: "arrow.uturn.backward") { model.setOption("about:name", "") }) }
        let now = Int(model.config.number("about:see_through"))
        all += [.separator, MenuEntry("See-through", symbol: "square.dashed", children: [0, 25, 50, 75, 90].map { n in MenuEntry("\(n)%", on: n == now) { model.setOption("about:see_through", "\(n)") } }),
                .separator, MenuEntry("Close", symbol: "xmark") { close() }]
        return all
    }
}

/// A Mac drawn in the colors of the theme. Tessera's own drawing, not a photo of a real one.
struct MacDrawing: View {
    let look: Look, isLaptop: Bool

    var body: some View {
        Canvas { g, size in
            let u = min(size.width / 240, size.height / 160)
            g.translateBy(x: (size.width - 240 * u) / 2, y: (size.height - 160 * u) / 2)
            g.scaleBy(x: u, y: u)
            if isLaptop { base(&g) } else { stand(&g) }
            screen(&g, notch: isLaptop)
        }
        .accessibilityHidden(true)
    }

    private func round(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> Path { Path(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: r, style: .continuous) }
    private func down(_ top: Color, _ bottom: Color, _ from: CGFloat, _ to: CGFloat) -> GraphicsContext.Shading {
        .linearGradient(Gradient(colors: [top, bottom]), startPoint: CGPoint(x: 0, y: from), endPoint: CGPoint(x: 0, y: to))
    }

    private func screen(_ g: inout GraphicsContext, notch: Bool) {
        g.fill(round(30, 8, 180, 122, 10), with: .color(Color(white: 0.62)))
        g.fill(round(31, 9, 178, 120, 9), with: .color(Color(white: 0.06)))
        let glass = round(36, 14, 168, 110, 5), a = Color(nsColor: look.theme.accentA), b = Color(nsColor: look.theme.accentB)
        var inside = g
        inside.clip(to: glass)
        inside.fill(glass, with: .linearGradient(Gradient(colors: [b, a]), startPoint: CGPoint(x: 36, y: 14), endPoint: CGPoint(x: 204, y: 124)))
        inside.fill(glass, with: .color(Color.black.opacity(0.18)))
        // Water, like the rest of Tessera.
        for i in 0..<3 {
            let y = 62 + CGFloat(i) * 18
            var wave = Path()
            wave.move(to: CGPoint(x: 36, y: y + 10))
            wave.addCurve(to: CGPoint(x: 204, y: y - 6), control1: CGPoint(x: 86, y: y - 34 + CGFloat(i) * 10), control2: CGPoint(x: 138, y: y + 44 - CGFloat(i) * 8))
            wave.addLine(to: CGPoint(x: 204, y: 124))
            wave.addLine(to: CGPoint(x: 36, y: 124))
            wave.closeSubpath()
            inside.fill(wave, with: down(Color.white.opacity(0.26), Color.white.opacity(0.03), y - 14, 124))
        }
        if notch { inside.fill(round(108, 6, 24, 14, 4), with: .color(Color(white: 0.06))) }
    }

    private func base(_ g: inout GraphicsContext) {
        var shadow = g
        shadow.addFilter(.blur(radius: 5))
        shadow.fill(Path(ellipseIn: CGRect(x: 16, y: 136, width: 208, height: 10)), with: .color(Color.black.opacity(0.4)))
        var p = Path()
        p.move(to: CGPoint(x: 8, y: 129))
        p.addLine(to: CGPoint(x: 232, y: 129))
        p.addLine(to: CGPoint(x: 232, y: 133))
        p.addQuadCurve(to: CGPoint(x: 216, y: 141), control: CGPoint(x: 230, y: 141))
        p.addLine(to: CGPoint(x: 24, y: 141))
        p.addQuadCurve(to: CGPoint(x: 8, y: 133), control: CGPoint(x: 10, y: 141))
        p.closeSubpath()
        g.fill(p, with: down(Color(white: 0.86), Color(white: 0.5), 129, 141))
        g.fill(round(102, 126, 36, 7, 3), with: .color(Color(white: 0.55)))
    }

    private func stand(_ g: inout GraphicsContext) {
        g.fill(Path(CGRect(x: 104, y: 126, width: 32, height: 20)), with: down(Color(white: 0.5), Color(white: 0.75), 126, 146))
        g.fill(round(82, 145, 76, 5, 2.5), with: .color(Color(white: 0.8)))
    }
}

/// The same things on the About page in the settings.
struct ThisMacOptions: View {
    @ObservedObject var model: ShellModel
    @ObservedObject var picture: FetchPictureModel
    let look: Look

    var body: some View {
        SettingsGroup(look: look, title: "About this Mac", note: "A window like the one in macOS, with your own picture and name. Right-click it for the same options. It never shows the serial number.") {
            SettingsRow(look: look, name: "About this Mac") { PillButton(look: look, title: "Open", filled: true) { model.openThisMac() } }
            SettingsRow(look: look, name: "Picture") {
                HStack {
                    if picture.picture != nil {
                        let drawing = model.config.bool("about:drawing")
                        PillButton(look: look, title: "My picture", filled: !drawing) { model.setOption("about:drawing", "false") }
                        PillButton(look: look, title: "Drawing", filled: drawing) { model.setOption("about:drawing", "true") }
                    }
                    PillButton(look: look, title: "Choose…") { ThisMac.choose(model) }
                }
            }
            SettingsRow(look: look, name: "Name") { OptionText(look: look, value: model.config.text("about:name"), prompt: MacFacts.realName) { model.setOption("about:name", Flex.clean($0)) } }
            SettingsRow(look: look, name: "See-through") {
                OptionSlider(look: look, name: "See-through", value: Double(model.config.number("about:see_through")), range: 0...90, step: 5, show: { "\(Int($0))%" }) { model.setOption("about:see_through", Calculator.format($0)) }
            }
        }
        .onAppear { picture.refresh() }
    }
}
