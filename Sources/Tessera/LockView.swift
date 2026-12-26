import AppKit
import Combine
import LocalAuthentication
import LocalAuthenticationEmbeddedUI
import NewDockKit
import SwiftUI
import TesseraCore

/// A hexagon with soft corners, lying on its side.
struct SoftHexagon: Shape {
    var inset: CGFloat = 0.2
    var radius: CGFloat = 26

    func path(in r: CGRect) -> Path {
        let cut = r.width * inset
        let p = [CGPoint(x: r.minX + cut, y: r.minY), CGPoint(x: r.maxX - cut, y: r.minY), CGPoint(x: r.maxX, y: r.midY),
                 CGPoint(x: r.maxX - cut, y: r.maxY), CGPoint(x: r.minX + cut, y: r.maxY), CGPoint(x: r.minX, y: r.midY)]
        return Path { path in
            path.move(to: CGPoint(x: r.midX, y: r.minY))
            for i in 1...6 { path.addArc(tangent1End: p[i % 6], tangent2End: p[(i + 1) % 6], radius: radius) }
            path.closeSubpath()
        }
    }
}

/// The surface of a `Tide`, filled down to the bottom.
struct Wave: Shape {
    let tide: Tide
    let back: Bool

    func path(in r: CGRect) -> Path {
        Path { p in
            p.move(to: CGPoint(x: r.minX, y: r.maxY))
            var x = r.minX
            while x < r.maxX + 3 {
                let part = min((x - r.minX) / r.width, 1)
                p.addLine(to: CGPoint(x: r.minX + part * r.width, y: r.maxY - r.height * CGFloat(tide.surface(at: Double(part), back: back))))
                x += 3
            }
            p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
            p.closeSubpath()
        }
    }
}

/// Keeps the water moving between one frame and the next.
private final class Water: ObservableObject {
    private var tide = Tide(), last: Date?
    func at(_ now: Date, _ level: Double, _ activity: Double) -> Tide {
        tide.advance(last.map { now.timeIntervalSince($0) } ?? 0, to: level, activity: activity)
        last = now
        return tide
    }
}

/// A reading as a glass of water.
private struct WaterTile: View {
    let look: Look
    let symbol: String, name: String
    let value: Double, activity: Double
    let moves: Bool
    /// Full is a problem for some readings and good news for the battery.
    var warns = true
    @StateObject private var water = Water()

    var body: some View {
        let color = warns && value > 0.88 ? Color(nsColor: Theme.color(0xFF7A59)) : look.accent
        ZStack {
            look.text.opacity(0.07)
            TimelineView(.animation(minimumInterval: 1.0 / 40, paused: !moves)) { t in
                let tide = moves ? water.at(t.date, value, activity) : Tide(level: value)
                ZStack {
                    Wave(tide: tide, back: true).fill(color.opacity(0.28))
                    Wave(tide: tide, back: false).fill(color.opacity(0.5))
                }
            }
            VStack(spacing: 3) {
                Image(systemName: symbol).font(.system(size: 14, weight: .semibold))
                Text("\(Int((value * 100).rounded()))%").font(.system(size: 20, weight: .bold, design: .rounded)).monospacedDigit().contentTransition(.numericText())
                Text(L(name)).font(.system(size: 10, weight: .medium)).opacity(0.75)
            }
        }
        .frame(height: 104).frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

private struct Shake: GeometryEffect {
    var amount: CGFloat
    var animatableData: CGFloat { get { amount } set { amount = newValue } }
    func effectValue(size: CGSize) -> ProjectionTransform { ProjectionTransform(CGAffineTransform(translationX: 9 * sin(amount * .pi * 6), y: 0)) }
}

/// The fingerprint that lights up while Touch ID is waiting.
private struct TouchID: NSViewRepresentable {
    let context: LAContext
    func makeNSView(context c: Context) -> LAAuthenticationView { LAAuthenticationView(context: context, controlSize: .small) }
    func updateNSView(_ v: LAAuthenticationView, context c: Context) {}
}

/// A plain NSSecureTextField: macOS keeps other programs from reading what's typed into one.
private struct PasswordField: NSViewRepresentable {
    @ObservedObject var state: LockState

    @MainActor final class Delegate: NSObject, NSTextFieldDelegate {
        let state: LockState
        var focused = -1
        init(_ s: LockState) { state = s }
        func controlTextDidChange(_ n: Notification) { if let f = n.object as? NSTextField { state.password = f.stringValue } }
        func control(_ c: NSControl, textView: NSTextView, doCommandBy s: Selector) -> Bool {
            if s == #selector(NSResponder.insertNewline(_:)) { state.submit(); return true }
            return false
        }
    }
    func makeCoordinator() -> Delegate { Delegate(state) }

    func makeNSView(context: Context) -> NSSecureTextField {
        let f = NSSecureTextField()
        f.isBordered = false
        f.drawsBackground = false
        f.focusRingType = .none
        f.alignment = .center
        // While it's switched off, macOS would draw its dots in grey after all.
        f.alphaValue = 0.01
        f.font = .systemFont(ofSize: 14, weight: .medium)
        f.delegate = context.coordinator
        f.setAccessibilityLabel("Password")
        return f
    }

    func updateNSView(_ f: NSSecureTextField, context: Context) {
        // Its own dots, cursor and selection are out of sight. TypedRow draws what you see.
        f.textColor = .clear
        if let e = f.currentEditor() as? NSTextView {
            e.insertionPointColor = .clear
            e.selectedTextAttributes = [.backgroundColor: NSColor.clear, .foregroundColor: NSColor.clear]
        }
        if f.stringValue != state.password { f.stringValue = state.password }
        f.isEnabled = !state.checking && state.wait == 0
        let wanted = state.focus
        guard context.coordinator.focused != wanted else { return }
        let coordinator = context.coordinator
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                guard let w = f.window, f.isEnabled else { return }
                if w.makeFirstResponder(f) {
                    coordinator.focused = wanted
                    (f.currentEditor() as? NSTextView)?.insertionPointColor = .clear
                }
            }
        }
    }
}

struct LockView: View {
    @ObservedObject var model: ShellModel
    @ObservedObject var state: LockState
    @ObservedObject var center: WeatherCenter
    @ObservedObject var lockPicture: FetchPictureModel
    @ObservedObject var facePicture: FetchPictureModel
    let main: Bool
    let media: AnyView?
    private var look: Look { model.look }

    var body: some View {
        GeometryReader { g in
            let wide = main && g.size.width > 900
            let size = wide ? CGSize(width: 1180, height: 690) : CGSize(width: 460, height: main ? 560 : 330)
            // Big displays get a somewhat bigger card. On small ones the whole card shrinks, so nothing falls off it.
            let fit = min(g.size.width * 0.9 / size.width, g.size.height * 0.84 / size.height), k = min(max(fit * 0.8, 1), 1.25)
            let full = CGSize(width: size.width * k, height: size.height * k), open = state.shown
            ZStack {
                RoundedRectangle(cornerRadius: open ? 44 : 36, style: .continuous).fill(look.base.opacity(0.9))
                    .frame(width: open ? full.width : 116, height: open ? full.height : 116)
                    .shadow(color: Color.black.opacity(0.35), radius: 40, x: 0, y: 18)
                Image(systemName: "lock.fill").font(.system(size: 44, weight: .semibold)).foregroundStyle(look.accent)
                    .scaleEffect(open ? 1.6 : 1).opacity(open ? 0 : 1)
                content(wide, k).frame(width: full.width, height: full.height)
                    .scaleEffect(open ? 1 : 0.8).opacity(open ? 1 : 0)
            }
            .scaleEffect(min(fit, 1))
            .frame(width: g.size.width, height: g.size.height)
        }
        .foregroundStyle(look.text)
        .environment(\.colorScheme, look.theme.isLight ? .light : .dark)
        .environment(\.locale, Strings.locale)
        .environment(\.layoutDirection, Strings.isRightToLeft ? .rightToLeft : .leftToRight)
    }

    @ViewBuilder
    private func content(_ wide: Bool, _ k: CGFloat) -> some View {
        if wide {
            HStack(alignment: .center, spacing: 0) {
                left(k).frame(width: 300 * k)
                center(k).frame(maxWidth: .infinity)
                right(k).frame(width: 300 * k)
            }
            .padding(24 * k)
        } else if main { center(k) } else { clock(k) }
    }

    private func card<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        content().padding(18).frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 28, style: .continuous).fill(look.surface.opacity(0.62)))
    }

    // MARK: Middle

    private func clock(_ k: CGFloat) -> some View {
        let full = model.config.bool("bar:clock_24h"), parts = BarView.time(model.now, full: full).split(separator: ":").map(String.init)
        return VStack(spacing: 6 * k) {
            HStack(alignment: .top, spacing: 8 * k) {
                Text(parts.first ?? "").font(.system(size: 150 * k, weight: .heavy, design: .rounded)).foregroundStyle(look.sweep)
                VStack(spacing: 6 * k) {
                    Text(String((parts.last ?? "").prefix(2))).font(.system(size: 74 * k, weight: .heavy, design: .rounded))
                    if !full {
                        Text(Calendar.current.component(.hour, from: model.now) < 12 ? "AM" : "PM").font(.system(size: 22 * k, weight: .bold))
                            .padding(.horizontal, 12 * k).padding(.vertical, 5 * k)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(look.surface.opacity(0.9)))
                    }
                }
                .padding(.top, 18 * k)
            }
            .monospacedDigit().contentTransition(.numericText()).animation(FrameMotion.move, value: model.now)
            .fixedSize()
            Text(model.now, format: .dateTime.weekday(.wide).day().month(.wide)).font(.system(size: 17 * k, weight: .semibold)).kerning(1).textCase(.uppercase)
        }
    }

    private func center(_ k: CGFloat) -> some View {
        VStack(spacing: 30 * k) {
            DinoStage(look: look, moves: model.animates, play: state.dino) { clock(k) }
            ZStack {
                SoftHexagon().fill(look.surface.opacity(0.9))
                if let own = lockPicture.picture ?? facePicture.picture { PictureView(picture: own, plays: model.animates).frame(width: 236 * k, height: 158 * k).clipShape(SoftHexagon()) }
                else if let p = state.picture { Image(nsImage: p).resizable().scaledToFill().frame(width: 236 * k, height: 158 * k).clipShape(SoftHexagon()) }
                else { Image(systemName: "person").font(.system(size: 62 * k, weight: .medium)).foregroundStyle(look.accent) }
            }
            .frame(width: 236 * k, height: 158 * k)
            .accessibilityHidden(true)
            VStack(spacing: 10) {
                Text(NSFullUserName()).font(.system(size: 16, weight: .semibold))
                password
                // Always there, so nothing jumps when a message appears.
                Text(L(message)).font(.system(size: 12, weight: .medium)).foregroundStyle(look.dim).frame(height: 16).lineLimit(1)
                if state.offersMac { Button(L("Use the Mac's lock screen"), action: state.useMac).buttonStyle(.plain).font(.system(size: 12, weight: .semibold)).foregroundStyle(look.accent) }
            }
        }
    }

    private var message: String { state.wait > 0 ? L("Too many tries. Wait %@ seconds.", "\(state.wait)") : state.message ?? (state.touch != nil ? "Touch ID or password" : " ") }

    private var password: some View {
        HStack(spacing: 8) {
            ZStack {
                if let c = state.touch { TouchID(context: c).frame(width: 22, height: 22).id(ObjectIdentifier(c)) }
                else { Image(systemName: state.wait > 0 ? "hourglass" : "lock.fill").font(.system(size: 12, weight: .semibold)).foregroundStyle(look.dim) }
            }
            .frame(width: 28)
            ZStack {
                if state.password.isEmpty { Text(L("Enter your password")).font(.system(size: 14)).foregroundStyle(look.dim).allowsHitTesting(false) }
                PasswordField(state: state).frame(height: 20)
                TypedRow(look: look, count: state.password.count, style: model.config.text("lock:typed"), symbols: TypedShape.list(model.config.text("lock:symbols")), width: 196, animates: model.animates)
            }
            Button(action: state.submit) {
                Group { if state.checking { ProgressView().controlSize(.small) } else { Image(systemName: "arrow.right").font(.system(size: 13, weight: .bold)) } }
                    .foregroundStyle(state.password.isEmpty ? look.dim : look.onAccent)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(state.password.isEmpty ? Color.clear : look.accent))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain).accessibilityLabel(L("Unlock"))
        }
        .padding(.horizontal, 8).frame(width: 300, height: 46)
        .background(Capsule().fill(look.surface.opacity(0.95)))
        .modifier(Shake(amount: CGFloat(state.shakes)))
    }

    // MARK: Left

    private func left(_ k: CGFloat) -> some View {
        VStack(spacing: 12) {
            card { weather }
            card { fetch }
            if let media { card { media } }
        }
    }

    @ViewBuilder
    private var weather: some View {
        if let w = center.now {
            VStack(spacing: 8) {
                Text(L(w.summary.name)).font(.system(size: 15, weight: .medium))
                HStack(spacing: 12) {
                    Text("\(Int(w.temperature.rounded()))°").font(.system(size: 50, weight: .bold, design: .rounded))
                    Image(systemName: w.summary.symbol).font(.system(size: 34, weight: .medium)).foregroundStyle(look.accent)
                }
                Text(L("Feels like %@°", "\(Int(w.feelsLike.rounded()))")).font(.system(size: 13))
                Text(L("High %@°", "\(Int(w.high.rounded()))") + "  " + L("Low %@°", "\(Int(w.low.rounded()))")).font(.system(size: 12)).foregroundStyle(look.dim)
            }
        } else { MonthView(look: look, today: model.now) }
    }

    private var fetch: some View { FetchCard(model: model, pictures: model.fetchPicture) }

    // MARK: Right

    private func right(_ k: CGFloat) -> some View {
        VStack(spacing: 12) {
            card {
                VStack(spacing: 10) {
                    HStack(spacing: 10) {
                        tile("cpu", "CPU", model.system.cpu)
                        tile("memorychip", "Memory", model.system.memory, activity: model.system.memory * 0.6)
                    }
                    HStack(spacing: 10) {
                        tile("internaldrive", "Disk", state.disk, activity: 0.12)
                        if let b = model.system.battery {
                            WaterTile(look: look, symbol: model.system.charging ? "bolt.fill" : "battery.75percent", name: model.system.charging ? "Charging" : "Battery",
                                      value: Double(b) / 100, activity: model.system.charging ? 0.7 : 0.12, moves: model.animates, warns: false)
                        }
                    }
                }
            }
            if model.config.bool("lock:game") { card { DinoCard(look: look, moves: model.animates, play: state.dino) } }
            if model.config.bool("lock:notifications"), !plays || !model.history.isEmpty { card { messages }.frame(maxHeight: 360 * k) }
        }
    }

    private func tile(_ symbol: String, _ name: String, _ value: Double, activity: Double? = nil) -> some View {
        WaterTile(look: look, symbol: symbol, name: name, value: value, activity: activity ?? value, moves: model.animates)
    }

    private var plays: Bool { model.config.bool("lock:game") }

    /// Tessera's own messages. Apps can't read each other's notifications on a Mac.
    private var messages: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(model.history.isEmpty ? L("No messages") : L("Messages: %@", "\(model.history.count)")).font(.system(size: 13, weight: .semibold)).foregroundStyle(look.dim)
            ForEach(model.history.suffix(plays ? 2 : 5).reversed()) { t in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: t.symbol).foregroundStyle(look.accent).frame(width: 20)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(L(t.title)).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                        Text(L(t.message)).font(.system(size: 11)).foregroundStyle(look.dim).lineLimit(2)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
