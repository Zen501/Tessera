import AppKit
import Combine
import Darwin
import NewDockKit
import SwiftUI
import TesseraCore

/// Every wallpaper there is, and small pictures of them. The strip and Settings both use it.
@MainActor
final class WallpaperLibrary: ObservableObject {
    @Published private(set) var files: [String] = []
    @Published private(set) var thumbnails: [String: NSImage] = [:]
    private var asked: Set<String> = []

    private var folder: WallpaperFolder?
    private var watcher: DispatchSourceFileSystemObject?

    /// Lists the wallpaper folder, and keeps the list right when something is put in or taken out.
    func load(_ c: Config) {
        let f = WallpaperFolder(c)
        if f != folder {
            folder = f
            f.create()
            watcher?.cancel()
            watcher = nil
            let door = open(f.path, O_EVTONLY)
            if door >= 0 {
                let w = DispatchSource.makeFileSystemObjectSource(fileDescriptor: door, eventMask: .write, queue: .main)
                // Copying a big file takes a moment.
                w.setEventHandler { [weak self] in MainActor.assumeIsolated { after(0.4) { self?.list(f) } } }
                w.setCancelHandler { close(door) }
                w.resume()
                watcher = w
            }
        }
        list(f)
    }

    private func list(_ f: WallpaperFolder) {
        DispatchQueue.global(qos: .userInitiated).async {
            let all = Array(Wallpaper.everything(in: f).prefix(400))
            DispatchQueue.main.async { MainActor.assumeIsolated { if self.folder == f, self.files != all { self.files = all } } }
        }
    }

    func makeThumbnail(_ path: String) {
        guard asked.insert(path).inserted else { return }
        let done: @Sendable (CGImage?) -> Void = { image in
            guard let image else { return }
            let box = UncheckedBox(image)
            DispatchQueue.main.async { MainActor.assumeIsolated { self.thumbnails[path] = NSImage(cgImage: box.value, size: .zero) } }
        }
        if Wallpaper.videoTypes.contains((path as NSString).pathExtension.lowercased()) { Wallpaper.still(path, pixels: 360, done); return }
        DispatchQueue.global(qos: .utility).async { done(Wallpaper.load(path, pixels: 360)) }
    }
}

/// One thing to put on the wall.
enum WallpaperItem: Identifiable, Equatable {
    case motion(String), file(String)
    var id: String { switch self { case .motion(let n): return "motion:" + n; case .file(let p): return p } }
    var name: String {
        switch self {
        case .motion(let n): return n.capitalized
        case .file(let p): return ((p as NSString).lastPathComponent as NSString).deletingPathExtension
        }
    }
    var isVideo: Bool { if case .file(let p) = self { return Wallpaper.videoTypes.contains((p as NSString).pathExtension.lowercased()) }; return false }
}

@MainActor
final class WallpaperStripModel: ObservableObject {
    @Published var selected = 0
    let library: WallpaperLibrary
    /// Puts one on the wall.
    var use: (WallpaperItem) -> Void = { _ in }
    var prepare: ([String]) -> Void = { _ in }
    var close: () -> Void = {}
    private var change = 0

    init(library: WallpaperLibrary) { self.library = library }

    var items: [WallpaperItem] { library.files.map { .file($0) } + Motions.all.map { .motion($0) } }

    func open(_ c: Config) {
        library.load(c)
        selectCurrent(c)
        // The list may still be loading the first time.
        after(0.4) { [weak self] in self?.selectCurrent(c) }
    }

    private func selectCurrent(_ c: Config) {
        let now: WallpaperItem = c.text("wallpaper:kind") == "animated" ? .motion(c.text("wallpaper:motion")) : .file((c.text("wallpaper:path") as NSString).expandingTildeInPath)
        if let i = items.firstIndex(of: now) { selected = i }
    }

    /// Moving along the strip changes the wallpaper as you go. Holding the key down only shows the one you stop at.
    func go(to i: Int, now: Bool = false) {
        guard !items.isEmpty else { return }
        selected = (i + items.count) % items.count
        let near = [selected + 1, selected - 1].compactMap { n -> String? in
            guard items.indices.contains(n), case .file(let p) = items[n], !items[n].isVideo else { return nil }
            return p
        }
        change += 1
        let mine = change
        after(now ? 0 : 0.14) { [weak self] in
            guard let self, mine == self.change, self.items.indices.contains(self.selected) else { return }
            self.use(self.items[self.selected])
            self.prepare(near)
        }
    }

    func random() { if items.count > 1 { go(to: (selected + Int.random(in: 1..<items.count)) % items.count, now: true) } }

    /// Returns true if the key was for the strip.
    func key(_ e: NSEvent) -> Bool {
        switch e.keyCode {
        case 123: go(to: selected - 1)
        case 124: go(to: selected + 1)
        case 126: go(to: 0)
        case 15: random()
        case 36, 49, 53, 76: close()
        default: return false
        }
        return true
    }
}

/// A row of wallpapers that rises out of the bottom of the frame.
struct WallpaperStrip: View {
    static let size = CGSize(width: 960, height: 214)
    @ObservedObject var model: ShellModel
    @ObservedObject var strip: WallpaperStripModel
    @ObservedObject var library: WallpaperLibrary
    private var look: Look { model.look }

    var body: some View {
        VStack(spacing: 8) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 12) {
                        ForEach(Array(strip.items.enumerated()), id: \.element.id) { i, item in card(item, i).id(item.id) }
                    }
                    .padding(.horizontal, 16)
                }
                .onChange(of: strip.selected) { _, i in
                    guard strip.items.indices.contains(i) else { return }
                    withAnimation(model.animates ? FrameMotion.move : nil) { proxy.scrollTo(strip.items[i].id, anchor: .center) }
                }
                .onAppear { if strip.items.indices.contains(strip.selected) { proxy.scrollTo(strip.items[strip.selected].id, anchor: .center) } }
            }
            HStack(spacing: 14) {
                Text(strip.items.indices.contains(strip.selected) ? strip.items[strip.selected].name : L("No pictures yet")).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Spacer()
                menu
                button("shuffle", "Random") { strip.random() }
                button("folder", "Open the wallpaper folder") { strip.close(); model.openWallpaperFolder() }
                button("photo.badge.plus", "Add a picture or video…") { strip.close(); model.chooseWallpaper() }
                button("gearshape", "Wallpaper settings") { strip.close(); model.settingsTab = "wallpaper"; model.perform(.settings) }
            }
            .padding(.horizontal, 22)
        }
        .padding(.top, 14).padding(.bottom, 10)
    }

    private var menu: some View {
        Menu {
            ForEach(WallpaperTransition.all + ["random", "none"], id: \.self) { name in
                Button { model.setOption("wallpaper:transition", name) } label: {
                    if model.config.text("wallpaper:transition") == name { Label(L(name.capitalized), systemImage: "checkmark") } else { Text(L(name.capitalized)) }
                }
            }
        } label: { Text(L(model.config.text("wallpaper:transition").capitalized)).font(.system(size: 12)) }
        .menuStyle(.borderlessButton).fixedSize().accessibilityLabel(L("Transition"))
    }

    private func button(_ symbol: String, _ name: String, _ action: @escaping () -> Void) -> some View {
        HoverButton(look: look, radius: 9, help: name, action: action) {
            Image(systemName: symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(look.accent).frame(width: 30, height: 28)
        }
    }

    private func card(_ item: WallpaperItem, _ i: Int) -> some View {
        let on = i == strip.selected
        return Button { strip.go(to: i, now: true) } label: {
            WallpaperThumbnail(item: item, look: look, library: library)
                .frame(width: on ? 236 : 176, height: on ? 140 : 112)
                .clipShape(RoundedRectangle(cornerRadius: on ? 20 : 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: on ? 20 : 14, style: .continuous).strokeBorder(look.accent, lineWidth: on ? 3 : 0))
                .opacity(on ? 1 : 0.75)
                .frame(height: 144)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(item.name).accessibilityLabel(item.name)
        .animation(model.animates ? FrameMotion.move : nil, value: on)
    }
}

struct WallpaperThumbnail: View {
    let item: WallpaperItem
    let look: Look
    @ObservedObject var library: WallpaperLibrary

    var body: some View {
        switch item {
        case .motion(let name): MotionThumbnail(name: name, look: look)
        case .file(let path):
            ZStack {
                if let image = library.thumbnails[path] {
                    // The colour decides the size, so a wide picture can't push its neighbours aside.
                    Color.clear.overlay(Image(nsImage: image).resizable().scaledToFill())
                } else {
                    look.surface.onAppear { library.makeThumbnail(path) }
                    Image(systemName: "photo").foregroundStyle(look.dim)
                }
                if item.isVideo { Image(systemName: "play.circle.fill").font(.system(size: 22)).foregroundStyle(.white.opacity(0.9)).shadow(radius: 3) }
            }
        }
    }
}
