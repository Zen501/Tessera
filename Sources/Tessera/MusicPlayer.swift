import AppKit
import AVFoundation
import CoreGraphics
import ImageIO
import MediaPlayer
import NewDockKit
import SwiftUI
import TesseraCore
import UniformTypeIdentifiers

/// Songs and videos you saved in Tessera, and the player for them. The files are copies in Tessera's own folder,
/// so nothing you do here changes the ones you added.
@MainActor
final class MusicPlayer: ObservableObject {
    @Published private(set) var library = MusicLibrary() { didSet { if library != oldValue { saveSoon() } } }
    @Published private(set) var current: String?
    @Published private(set) var isPlaying = false
    /// How many files are still being added.
    @Published private(set) var adding = 0
    @Published private(set) var covers: [String: NSImage] = [:]
    let clock = PlayClock()
    let player = AVPlayer()
    var notify: (String, String, String) -> Void = { _, _, _ in }
    private weak var media: MediaCenter?
    private var timer: Timer?, saves = 0, isLoaded = false, asked: Set<String> = [], keys: SystemMedia?

    nonisolated static let folder = URL(fileURLWithPath: NSHomeDirectory() + "/Library/Application Support/Tessera/music")
    private var list: URL { Self.folder.appendingPathComponent("library.json") }

    var track: Track? { library[current] }
    var time: Double { let t = player.currentTime().seconds; return t.isFinite ? max(t, 0) : 0 }
    var length: Double {
        let t = player.currentItem?.duration.seconds ?? 0
        return t.isFinite && t > 0 ? t : track?.seconds ?? 0
    }

    func connect(_ m: MediaCenter) { media = m }

    /// Reads the list the first time somebody needs it.
    func load() {
        guard !isLoaded else { return }
        isLoaded = true
        if let data = try? Data(contentsOf: list) {
            if let l = try? JSONDecoder().decode(MusicLibrary.self, from: data) { library = l } else {
                // Never write over a list that can't be read.
                try? FileManager.default.moveItem(at: list, to: Self.folder.appendingPathComponent("library-broken-\(Int(Date().timeIntervalSince1970)).json"))
            }
        }
        player.volume = Float(library.volume)
        NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: nil, queue: .main) { [weak self] n in
            let item = n.object as AnyObject?
            MainActor.assumeIsolated {
                // The moving wallpaper has a player too.
                guard let self, item === self.player.currentItem else { return }
                self.ended()
            }
        }
    }

    private func saveSoon() {
        guard isLoaded else { return }
        saves += 1
        let mine = saves
        after(0.5) { [weak self] in if let self, mine == self.saves { self.save() } }
    }
    func save() {
        guard isLoaded else { return }
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(library) { try? data.write(to: list, options: .atomic) }
    }

    // MARK: Playing

    func play(_ t: Track) {
        let url = Self.folder.appendingPathComponent(t.file)
        guard FileManager.default.fileExists(atPath: url.path) else { notify("This file is gone", t.title, "exclamationmark.triangle.fill"); return }
        withAnimation(FrameMotion.open) { current = t.id }
        player.replaceCurrentItem(with: AVPlayerItem(url: url))
        needCover(t)
        set(playing: true)
    }
    func playPause() {
        if track == nil { if let t = library.after(nil) { play(t) }; return }
        // At its very end, play means once more.
        if !isPlaying, length > 0, time > length - 0.3 { seek(0) }
        set(playing: !isPlaying)
    }
    func next() { if let t = library.after(current) { play(t) } }
    func previous() { if time > 4 { seek(0) } else if let t = library.after(current, by: -1) { play(t) } }
    private func ended() {
        if let t = library.after(current, ended: true) { if t.id == current { seek(0); set(playing: true) } else { play(t) } } else { set(playing: false) }
    }
    func seek(_ t: Double) {
        player.seek(to: CMTime(seconds: max(t, 0), preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        clock.set(t, length)
        tell()
    }
    func stop() {
        set(playing: false)
        player.replaceCurrentItem(with: nil)
        current = nil
        tell()
    }

    private func set(playing: Bool) {
        if playing { player.play() } else { player.pause() }
        withAnimation(FrameMotion.open) { isPlaying = playing }
        timer?.invalidate()
        timer = playing ? every(0.25) { [weak self] in self?.tick() } : nil
        tick()
        tell()
    }
    private func tick() { clock.set(time, length) }

    /// The dashboard, the side menu, the lyrics and the Mac's own play keys hear about it.
    private func tell() {
        guard let t = track else { media?.use(nil, nil); keys?.clear(); return }
        media?.use(MediaCenter.Own(title: t.title, artist: t.artist, source: "Tessera Music", isPlaying: isPlaying, artwork: covers[t.id]),
                   MediaCenter.Remote(previous: { [weak self] in self?.previous() }, playPause: { [weak self] in self?.playPause() }, next: { [weak self] in self?.next() },
                                      position: { [weak self] in self.map { ($0.time, $0.length) } }))
        let k = keys ?? SystemMedia(self)
        keys = k
        k.show(t, cover: covers[t.id], time: time, length: length, isPlaying: isPlaying)
    }

    func toggleShuffle() { library.shuffles.toggle() }
    func stepRepeat() { let all = MusicLibrary.Repeat.allCases; library.repeats = all[((all.firstIndex(of: library.repeats) ?? 0) + 1) % all.count] }
    func setVolume(_ v: Double) { library.volume = min(max(v, 0), 1); player.volume = Float(library.volume) }

    // MARK: Adding and changing

    func chooseFiles() {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = true
        p.canChooseDirectories = false
        p.allowedContentTypes = [.audio, .movie, .mp3, .mpeg4Movie]
        p.message = L("Choose mp3 or mp4 files. Tessera keeps a copy.")
        p.level = .popUpMenu
        guard p.runModal() == .OK else { return }
        add(p.urls)
    }

    func add(_ urls: [URL]) {
        load()
        let good = urls.filter { $0.isFileURL && MusicLibrary.takes($0.lastPathComponent) }
        if good.count < urls.count { notify("Some files can't be added", "Music takes mp3, m4a, wav, flac, mp4, m4v and mov.", "exclamationmark.triangle.fill") }
        guard !good.isEmpty else { return }
        adding += good.count
        Task { [weak self] in
            for u in good {
                let t = await Self.bring(u)
                guard let self else { return }
                self.adding -= 1
                if let t { withAnimation(FrameMotion.open) { self.library.add(t) }; self.needCover(t) } else { self.notify("This file can't be added", u.lastPathComponent, "exclamationmark.triangle.fill") }
            }
        }
    }

    /// Copies a file and reads what it says about itself.
    private nonisolated static func bring(_ from: URL) async -> Track? {
        let files = FileManager.default, id = UUID().uuidString, name = id + "." + from.pathExtension.lowercased(), to = folder.appendingPathComponent(name)
        do {
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            try files.copyItem(at: from, to: to)
        } catch { return nil }
        let asset = AVURLAsset(url: to)
        var title = "", artist = "", picture: Data?
        for i in (try? await asset.load(.commonMetadata)) ?? [] {
            switch i.commonKey {
            case .commonKeyTitle?: title = (try? await i.load(.stringValue)) ?? ""
            case .commonKeyArtist?: artist = (try? await i.load(.stringValue)) ?? ""
            case .commonKeyArtwork?: picture = try? await i.load(.dataValue)
            default: break
            }
        }
        let seconds = (try? await asset.load(.duration))?.seconds ?? 0
        let isVideo = !((try? await asset.loadTracks(withMediaType: .video)) ?? []).isEmpty, hasSound = !((try? await asset.loadTracks(withMediaType: .audio)) ?? []).isEmpty
        guard isVideo || hasSound else { try? files.removeItem(at: to); return nil }
        if picture == nil, isVideo {
            // A moment into it, because many videos begin in black.
            let g = AVAssetImageGenerator(asset: asset)
            g.appliesPreferredTrackTransform = true
            g.maximumSize = CGSize(width: 900, height: 900)
            if let frame = try? await g.image(at: CMTime(seconds: min(max(seconds * 0.1, 0), 20), preferredTimescale: 600)).image { picture = NSBitmapImageRep(cgImage: frame).representation(using: .jpeg, properties: [.compressionFactor: 0.85]) }
        }
        let cover = picture.flatMap { keep($0, id) }, guess = MusicLibrary.guess(from.lastPathComponent)
        return Track(id: id, title: title.isEmpty ? guess.title : title, artist: artist.isEmpty && title.isEmpty ? guess.artist : artist, file: name, cover: cover, isVideo: isVideo, seconds: seconds.isFinite ? seconds : 0)
    }

    /// Saves a cover as JPEG or PNG, no larger than it needs to be. Answers its name.
    private nonisolated static func keep(_ data: Data, _ id: String) -> String? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 1000] as CFDictionary),
              let jpeg = NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.88]) else { return nil }
        // A new name each time, so no old picture is shown by mistake.
        let name = "cover-\(id.prefix(8))-\(UUID().uuidString.prefix(8)).jpg", to = folder.appendingPathComponent(name)
        do { try jpeg.write(to: to, options: .atomic) } catch { return nil }
        return name
    }

    /// Reads a cover from the disk once it's looked at.
    func needCover(_ t: Track) {
        guard let name = t.cover, covers[t.id] == nil, asked.insert(name).inserted else { return }
        let url = Self.folder.appendingPathComponent(name), id = t.id
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let image = NSImage(contentsOf: url)
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, let image, self.library[id]?.cover == name else { return }
                    withAnimation(FrameMotion.move) { self.covers[id] = image }
                    if id == self.current { self.tell() }
                }
            }
        }
    }

    func rename(_ id: String, title: String, artist: String) {
        withAnimation(FrameMotion.move) { library.rename(id, title: title, artist: artist) }
        if id == current { tell() }
    }
    /// true when a picture was chosen.
    func chooseCover(_ id: String) {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.image]
        p.message = L("Choose the new cover")
        p.level = .popUpMenu
        guard p.runModal() == .OK, let u = p.url else { return }
        setCover(id, u)
    }
    func setCover(_ id: String, _ url: URL) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let name = (try? Data(contentsOf: url)).flatMap { Self.keep($0, id) }
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, let old = self.library[id] else { return }
                    guard let name else { self.notify("This picture can't be used", url.lastPathComponent, "exclamationmark.triangle.fill"); return }
                    self.library.setCover(id, name)
                    if let o = old.cover { try? FileManager.default.removeItem(at: Self.folder.appendingPathComponent(o)) }
                    self.covers[id] = nil
                    if let t = self.library[id] { self.needCover(t) }
                }
            }
        }
    }

    func remove(_ id: String) {
        if id == current { stop() }
        guard let t = withAnimation(FrameMotion.move, { library.remove(id) }) else { return }
        covers[id] = nil
        // To the Trash, in case it was the only copy.
        for name in [t.file, t.cover].compactMap({ $0 }) { try? FileManager.default.trashItem(at: Self.folder.appendingPathComponent(name), resultingItemURL: nil) }
    }
    func reveal(_ t: Track) { NSWorkspace.shared.activateFileViewerSelecting([Self.folder.appendingPathComponent(t.file)]) }

    /// A file with the name and the cover inside, for other players and other people.
    func export(_ t: Track) {
        let end = (t.file as NSString).pathExtension, p = NSSavePanel()
        p.nameFieldStringValue = ((t.artist.isEmpty ? "" : t.artist + " - ") + t.title).replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-") + "." + end
        p.level = .popUpMenu
        guard p.runModal() == .OK, let to = p.url else { return }
        let from = Self.folder.appendingPathComponent(t.file), cover = t.cover.map { Self.folder.appendingPathComponent($0) }
        Task { [weak self] in
            let worked = await Self.write(t, from, cover, to)
            self?.notify(worked ? "Saved" : "This file couldn't be saved", to.lastPathComponent, worked ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
        }
    }

    private nonisolated static func write(_ t: Track, _ from: URL, _ cover: URL?, _ to: URL) async -> Bool {
        let files = FileManager.default, picture = cover.flatMap { try? Data(contentsOf: $0) }, end = from.pathExtension
        // Beside it first, so a file that's already there is only replaced by a whole one.
        let draft = to.deletingLastPathComponent().appendingPathComponent(".tessera-" + UUID().uuidString + "." + end)
        defer { try? files.removeItem(at: draft) }
        do {
            if end == "mp3" { try ID3.tagged(Data(contentsOf: from), title: t.title, artist: t.artist, cover: picture).write(to: draft) }
            else if let kind = ["mp4": AVFileType.mp4, "m4v": .m4v, "mov": .mov, "m4a": .m4a][end], let s = AVAssetExportSession(asset: AVURLAsset(url: from), presetName: AVAssetExportPresetPassthrough) {
                func item(_ id: AVMetadataIdentifier, _ v: any NSCopying & NSObjectProtocol) -> AVMetadataItem {
                    let i = AVMutableMetadataItem()
                    i.identifier = id
                    i.value = v
                    i.extendedLanguageTag = "und"
                    return i
                }
                s.metadata = [item(.commonIdentifierTitle, NSString(string: t.title)), item(.commonIdentifierArtist, NSString(string: t.artist))] + (picture.map { [item(.commonIdentifierArtwork, NSData(data: $0))] } ?? [])
                s.outputURL = draft
                s.outputFileType = kind
                await s.export()
                guard s.status == .completed else { return false }
            } else { try files.copyItem(at: from, to: draft) }
            if files.fileExists(atPath: to.path) { _ = try files.replaceItemAt(to, withItemAt: draft) } else { try files.moveItem(at: draft, to: to) }
            return true
        } catch { return false }
    }
}

/// Where the song is. Apart from the rest, so a running clock doesn't draw the whole list again.
@MainActor
final class PlayClock: ObservableObject {
    @Published private(set) var time = 0.0
    @Published private(set) var length = 0.0
    func set(_ t: Double, _ l: Double) { if t != time { time = t }; if l != length { length = l } }
    var part: Double { length > 0 ? min(max(time / length, 0), 1) : 0 }
}

/// The Mac's play keys, Control Center and headphones.
@MainActor
private final class SystemMedia {
    init(_ p: MusicPlayer) {
        let c = MPRemoteCommandCenter.shared()
        func on(_ command: MPRemoteCommand, _ run: @escaping @MainActor (MusicPlayer) -> Void) {
            _ = command.addTarget(handler: Self.handler { [weak p] in if let p, p.track != nil { run(p) } })
        }
        on(c.playCommand) { if !$0.isPlaying { $0.playPause() } }
        on(c.pauseCommand) { if $0.isPlaying { $0.playPause() } }
        on(c.togglePlayPauseCommand) { $0.playPause() }
        on(c.nextTrackCommand) { $0.next() }
        on(c.previousTrackCommand) { $0.previous() }
    }
    /// macOS may call these from any thread.
    private nonisolated static func handler(_ run: @escaping @MainActor () -> Void) -> (MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus {
        { _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { run() } }
            return .success
        }
    }
    private nonisolated static func artwork(_ i: NSImage) -> MPMediaItemArtwork { MPMediaItemArtwork(boundsSize: i.size) { _ in i } }

    func show(_ t: Track, cover: NSImage?, time: Double, length: Double, isPlaying: Bool) {
        var info: [String: Any] = [MPMediaItemPropertyTitle: t.title, MPMediaItemPropertyArtist: t.artist, MPMediaItemPropertyPlaybackDuration: length,
                                   MPNowPlayingInfoPropertyElapsedPlaybackTime: time, MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0]
        if let cover { info[MPMediaItemPropertyArtwork] = Self.artwork(cover) }
        let center = MPNowPlayingInfoCenter.default()
        center.nowPlayingInfo = info
        center.playbackState = isPlaying ? .playing : .paused
    }
    func clear() {
        let center = MPNowPlayingInfoCenter.default()
        center.nowPlayingInfo = nil
        center.playbackState = .stopped
    }
}

/// The picture of a video that's playing.
struct VideoView: NSViewRepresentable {
    let player: AVPlayer
    var fills = false
    final class Screen: NSView {
        let shown: AVPlayerLayer
        init(_ p: AVPlayer) {
            shown = AVPlayerLayer(player: p)
            super.init(frame: .zero)
            wantsLayer = true
            layer?.addSublayer(shown)
        }
        required init?(coder: NSCoder) { fatalError("not used") }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            shown.frame = bounds
            CATransaction.commit()
        }
    }
    func makeNSView(context: Context) -> Screen { Screen(player) }
    func updateNSView(_ v: Screen, context: Context) { v.shown.videoGravity = fills ? .resizeAspectFill : .resizeAspect }
}
