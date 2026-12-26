import AppKit
import Combine
import CoreGraphics
import SwiftUI
import TesseraCore

/// The address. It shows whose site it is, and the whole address once you click into it.
private struct AddressField: NSViewRepresentable {
    final class Field: NSTextField {
        var onFocus: () -> Void = {}
        override func becomeFirstResponder() -> Bool {
            let ok = super.becomeFirstResponder()
            if ok { onFocus() }
            return ok
        }
    }
    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var go: (String) -> Void = { _ in }, leave: () -> Void = {}
        var whole = "", short = "", isEditing = false, asked = 0

        func focused(_ f: NSTextField) {
            guard !isEditing else { return }
            isEditing = true
            f.stringValue = whole
            after(0) { [weak f] in f?.currentEditor()?.selectAll(nil) }
        }
        func controlTextDidEndEditing(_ obj: Notification) { end(obj.object as? NSTextField) }
        func end(_ f: NSTextField?) { isEditing = false; f?.stringValue = short }
        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            switch NSStringFromSelector(commandSelector) {
            case "insertNewline:":
                let text = control.stringValue
                go(text)
                return true
            case "cancelOperation:":
                control.stringValue = whole
                leave()
                return true
            default: return false
            }
        }
    }

    let url: String, short: String, color: Int, asks: Int
    let go: (String) -> Void, leave: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> Field {
        let f = Field(frame: .zero), c = context.coordinator
        f.isBordered = false
        f.drawsBackground = false
        f.focusRingType = .none
        f.font = .systemFont(ofSize: 13, weight: .medium)
        f.alignment = .center
        f.lineBreakMode = .byTruncatingTail
        f.cell?.usesSingleLineMode = true
        f.placeholderString = L("Search or enter an address")
        f.delegate = c
        f.onFocus = { [weak f, weak c] in if let f { c?.focused(f) } }
        f.setAccessibilityLabel(L("Address"))
        c.asked = asks
        // A new tab starts here.
        if url.isEmpty { after(0.05) { [weak f] in if let f { f.window?.makeFirstResponder(f) } } }
        return f
    }
    func updateNSView(_ f: Field, context: Context) {
        let c = context.coordinator
        c.go = go
        c.leave = leave
        c.whole = url
        c.short = short
        f.textColor = .hex(color)
        if !c.isEditing, f.stringValue != short { f.stringValue = short }
        if c.asked != asks {
            c.asked = asks
            after(0.02) { [weak f] in if let f { f.window?.makeFirstResponder(f) } }
        }
    }
}

struct BrowserBar: View {
    @ObservedObject var model: BarModel
    @ObservedObject var settings: BrowserSettings
    @ObservedObject var downloads: Downloads
    @StateObject private var opened = Local("")
    @StateObject private var hovered = Local<UUID?>(nil)
    private var text: Color { Color(nsColor: .hex(model.text)) }
    private var accent: Color { Color(nsColor: .hex(settings.accent)) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Color.clear.frame(width: 74, height: 1)
                button("chevron.left", "Back", isOn: model.page?.canGoBack ?? false) { model.page?.back() }
                button("chevron.right", "Forward", isOn: model.page?.canGoForward ?? false) { model.page?.forward() }
                address.frame(maxWidth: 640).frame(maxWidth: .infinity)
                if !downloads.items.isEmpty {
                    button(downloads.isRunning ? "arrow.down.circle.fill" : "arrow.down.circle", "Downloads") { opened.value = "downloads" }
                        .popover(isPresented: shows("downloads"), arrowEdge: .bottom) { DownloadList(downloads: downloads) }
                }
                button("circle.lefthalf.filled", "See-through") { opened.value = "look" }
                    .popover(isPresented: shows("look"), arrowEdge: .bottom) { LookPanel(settings: settings) }
                button("ellipsis", "More") { opened.value = "more" }
                    .popover(isPresented: shows("more"), arrowEdge: .bottom) { MorePanel(model: model, settings: settings) { opened.value = "" } }
                button("plus", "New tab") { model.add() }
            }
            .padding(.trailing, 10).frame(height: BrowserWindow.barHeight)
            if model.pages.count > 1 { tabs.frame(height: BrowserWindow.tabsHeight) }
            if model.isFinding { FindBar(model: model, text: text).frame(height: 40) }
            Spacer(minLength: 0)
        }
        .foregroundStyle(text)
        .tint(accent)
        .environment(\.layoutDirection, .leftToRight)
        .ignoresSafeArea()
    }

    private func shows(_ name: String) -> Binding<Bool> { Binding(get: { opened.value == name }, set: { if !$0, opened.value == name { opened.value = "" } }) }

    private func button(_ symbol: String, _ help: String, isOn: Bool = true, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).frame(width: 32, height: 32).contentShape(Rectangle())
        }
        .buttonStyle(BarButton(color: text)).opacity(isOn ? 1 : 0.3).disabled(!isOn).help(L(help)).accessibilityLabel(L(help))
    }

    // MARK: Address

    private var address: some View {
        let p = model.page, u = p?.url, isPlain = u?.scheme == "http"
        return HStack(spacing: 6) {
            Group {
                if model.isPrivate { Image(systemName: "eyeglasses").help(L("Private: nothing is kept after you close this window")) }
                else if isPlain { Image(systemName: "lock.open.fill").foregroundStyle(Color.orange).help(L("Not secure: others on the network can read this page")) }
                else if p?.isSecure == true { Image(systemName: "lock.fill").opacity(0.6).help(L("Secure connection")) }
                else { Image(systemName: "magnifyingglass").opacity(0.5) }
            }
            .font(.system(size: 11, weight: .semibold)).frame(width: 16)
            AddressField(url: u?.absoluteString ?? "", short: Browsing.shown(u), color: model.text, asks: model.asksForAddress, go: model.go, leave: model.toPage).frame(height: 18)
            if u != nil {
                small(isFavorite ? "star.fill" : "star", isFavorite ? "Remove from favorites" : "Add to favorites") { if let p, let s = u?.absoluteString { settings.state.toggleFavorite(p.name, s) } }
                small(p?.isLoading == true ? "xmark" : "arrow.clockwise", p?.isLoading == true ? "Stop" : "Reload") { if p?.isLoading == true { p?.stop() } else { p?.reload() } }
            }
        }
        .padding(.horizontal, 10).frame(height: 32)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(text.opacity(0.09)))
        .overlay(alignment: .bottomLeading) {
            GeometryReader { g in
                Capsule().fill(accent).frame(width: g.size.width * (p?.progress ?? 0), height: 2.5)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .opacity(p?.isLoading == true ? 1 : 0)
                    .animation(.easeOut(duration: 0.25), value: p?.progress ?? 0)
            }
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous)).allowsHitTesting(false)
        }
    }
    private var isFavorite: Bool { model.page?.url.map { u in settings.state.favorites.contains { $0.url == u.absoluteString } } ?? false }
    private func small(_ symbol: String, _ help: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) { Image(systemName: symbol).font(.system(size: 11.5, weight: .semibold)).frame(width: 26, height: 26).contentShape(Rectangle()) }
            .buttonStyle(BarButton(color: text)).help(L(help)).accessibilityLabel(L(help))
    }

    // MARK: Tabs

    private var tabs: some View {
        GeometryReader { g in
            let each = min((g.size.width - 16) / CGFloat(max(model.pages.count, 1)), 240)
            let index = model.pages.firstIndex { $0.id == model.selected } ?? 0
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(text.opacity(0.13))
                    .frame(width: max(each - 4, 10), height: 29).offset(x: CGFloat(index) * each + 2)
                    .animation(.spring(response: 0.34, dampingFraction: 0.82), value: index)
                HStack(spacing: 0) { ForEach(model.pages) { p in tab(p, each) } }
                    .animation(.spring(response: 0.34, dampingFraction: 0.86), value: model.pages.map(\.id))
            }
            .padding(.horizontal, 8).frame(height: BrowserWindow.tabsHeight - 3, alignment: .top)
        }
    }

    private func tab(_ p: Page, _ width: CGFloat) -> some View {
        let isFront = p.id == model.selected
        return HStack(spacing: 6) {
            if p.isLoading { ProgressView().controlSize(.mini).frame(width: 12, height: 12) }
            Text(p.name).font(.system(size: 12, weight: isFront ? .semibold : .regular)).lineLimit(1).frame(maxWidth: .infinity)
            if hovered.value == p.id || (isFront && width > 120) {
                Button { model.close(p.id) } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).frame(width: 20, height: 20).contentShape(Rectangle()) }
                    .buttonStyle(BarButton(color: text)).accessibilityLabel(L("Close tab"))
            }
        }
        .opacity(isFront ? 1 : 0.6)
        .padding(.horizontal, 9).frame(width: width, height: 31)
        .contentShape(Rectangle())
        .onTapGesture { model.select(p.id) }
        .onHover { hovered.value = $0 ? p.id : (hovered.value == p.id ? nil : hovered.value) }
        .gesture(DragGesture(minimumDistance: 12).onEnded { d in
            let from = model.pages.firstIndex { $0.id == p.id } ?? 0, steps = Int((d.translation.width / width).rounded())
            model.move(from, min(max(from + steps, 0), model.pages.count - 1))
        })
        .help(p.name)
        .transition(.opacity)
    }
}

/// Lights up under the pointer and gives in a little when pressed.
struct BarButton: ButtonStyle {
    let color: Color
    func makeBody(configuration: Configuration) -> some View { Inner(color: color, configuration: configuration) }
    private struct Inner: View {
        let color: Color
        let configuration: ButtonStyleConfiguration
        @StateObject private var hovering = Local(false)
        var body: some View {
            configuration.label
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(color.opacity(configuration.isPressed ? 0.2 : hovering.value ? 0.12 : 0)))
                .scaleEffect(configuration.isPressed ? 0.93 : 1)
                .animation(.easeOut(duration: 0.15), value: hovering.value)
                .animation(.spring(response: 0.26, dampingFraction: 0.6), value: configuration.isPressed)
                .onHover { hovering.value = $0 }
        }
    }
}

private struct FindBar: View {
    @ObservedObject var model: BarModel
    let text: Color
    @StateObject private var words = Local("")

    var body: some View {
        HStack(spacing: 8) {
            Spacer(minLength: 0)
            if model.notFound { Text(L("Not found")).font(.system(size: 12)).opacity(0.7) }
            TextField(L("Find on this page"), text: $words.value).textFieldStyle(.roundedBorder).frame(width: 260).onSubmit { model.find(words.value, false) }
            key("chevron.up", "Previous") { model.find(words.value, true) }
            key("chevron.down", "Next") { model.find(words.value, false) }
            key("xmark", "Close") { model.endFind() }
        }
        .padding(.horizontal, 12)
    }
    private func key(_ symbol: String, _ help: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) { Image(systemName: symbol).font(.system(size: 12, weight: .semibold)).frame(width: 28, height: 28).contentShape(Rectangle()) }
            .buttonStyle(BarButton(color: text)).help(L(help)).accessibilityLabel(L(help))
    }
}

/// How much of what's behind the window shows.
private struct LookPanel: View {
    @ObservedObject var settings: BrowserSettings
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                HStack { Text(L("See-through")).font(.system(size: 13, weight: .semibold)); Spacer(minLength: 12); Text(verbatim: "\(Int((settings.state.clearness * 100).rounded()))%").font(.system(size: 12)).monospacedDigit().foregroundStyle(.secondary) }
                Slider(value: $settings.state.clearness, in: 0...1).accessibilityLabel(L("See-through"))
            }
            Toggle(L("Frosted glass"), isOn: $settings.state.isFrosted)
            Toggle(L("Pages too, not only the bar"), isOn: $settings.state.clearsPages)
            Text(L("Pages keep a hint of their own color, so you can still read them. A site with pictures as its background stays as it is.")).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .toggleStyle(.switch).padding(16).frame(width: 300)
        .environment(\.layoutDirection, Strings.isRightToLeft ? .rightToLeft : .leftToRight)
    }
}

private struct MorePanel: View {
    @ObservedObject var model: BarModel
    @ObservedObject var settings: BrowserSettings
    let done: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Toggle(L("Block ads and trackers"), isOn: $settings.state.blocks)
            HStack {
                Text(L("Search with"))
                Spacer(minLength: 12)
                Picker("", selection: $settings.state.engine) { ForEach(Browsing.engines, id: \.id) { e in Text(e.name).tag(e.id) } }.labelsHidden().fixedSize().accessibilityLabel(L("Search with"))
            }
            Divider()
            Button(L("Clear cookies and site data…")) { done(); after(0.2) { model.clearData() } }
            Text(L("This browser doesn't save passwords or a list of the sites you visit. For your bank and your main accounts, use your main browser.")).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .toggleStyle(.switch).padding(16).frame(width: 320)
        .environment(\.layoutDirection, Strings.isRightToLeft ? .rightToLeft : .leftToRight)
    }
}

private struct DownloadList: View {
    @ObservedObject var downloads: Downloads
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack { Text(L("Downloads")).font(.system(size: 13, weight: .semibold)); Spacer(minLength: 12); Button(L("Clear list")) { downloads.clear() } }
            ForEach(downloads.items.prefix(8)) { i in
                HStack(spacing: 10) {
                    Image(systemName: i.stage == .done ? "checkmark.circle.fill" : i.stage == .failed ? "exclamationmark.circle" : "arrow.down.circle").foregroundStyle(i.stage == .done ? Color.green : Color.secondary)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(i.name).font(.system(size: 12, weight: .medium)).lineLimit(1).truncationMode(.middle)
                        if i.stage == .running { ProgressView(value: min(max(i.part, 0), 1)) }
                        if i.stage == .failed { Text(L("Stopped")).font(.system(size: 11)).foregroundStyle(.secondary) }
                    }
                    Spacer(minLength: 0)
                    if i.stage == .running { Button(L("Stop")) { downloads.cancel(i) } } else if i.stage == .done { Button(L("Show")) { downloads.show(i) } }
                }
            }
        }
        .padding(16).frame(width: 340)
        .environment(\.layoutDirection, Strings.isRightToLeft ? .rightToLeft : .leftToRight)
    }
}
