import AppKit
import Combine
import CryptoKit
import Foundation
import TesseraCore

/// New versions from the project's releases on GitHub. It only looks by itself; installing always takes a click.
@MainActor
final class Updater: ObservableObject {
    enum State: Equatable { case idle, checking, upToDate, none, available, downloading(Double), installing, failed(String) }
    @Published private(set) var state = State.idle
    @Published private(set) var release: Release?
    @Published private(set) var checked: Date? = UserDefaults.standard.object(forKey: "updateChecked") as? Date
    /// Asked to leave, with the new version already in place.
    var restart: () -> Void = {}
    var onFound: (Release) -> Void = { _ in }
    private var download: URLSessionDownloadTask?, watch: Timer?

    nonisolated static var repository: String { Bundle.main.infoDictionary?["TesseraRepository"] as? String ?? "" }
    nonisolated static var page: URL? { Release.isRepository(repository) ? URL(string: "https://github.com/" + repository) : nil }
    private static var current: Version { Version(About.version) ?? Version("0.0.0")! }

    var isBusy: Bool {
        switch state {
        case .checking, .downloading, .installing: return true
        default: return false
        }
    }

    /// Once a day, without a word unless there's something new.
    func checkQuietly() {
        guard !isBusy, state != .available, checked.map({ Date().timeIntervalSince($0) > 86400 }) ?? true else { return }
        check(quiet: true)
    }

    func check(quiet: Bool = false) {
        guard !isBusy else { return }
        guard let url = Release.latestURL(Self.repository) else { state = .none; return }
        if !quiet { state = .checking }
        var r = URLRequest(url: url)
        r.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        r.cachePolicy = .reloadIgnoringLocalCacheData
        r.timeoutInterval = 15
        let request = r
        Task { [weak self] in
            let reply = try? await URLSession.shared.data(for: request)
            let status = (reply?.1 as? HTTPURLResponse)?.statusCode ?? 0, found = reply.flatMap { Release(data: $0.0, repository: Self.repository) }
            guard let self else { return }
            if status == 200 || status == 404 { self.checked = Date(); UserDefaults.standard.set(Date(), forKey: "updateChecked") }
            if let found {
                self.release = found
                self.state = found.version > Self.current ? .available : .upToDate
                if found.version > Self.current, quiet { self.onFound(found) }
            } else if !quiet {
                self.state = status == 404 ? .none : .failed(status == 403 || status == 429 ? "GitHub is busy. Try again in an hour." : "Can't reach GitHub")
            }
        }
    }

    func cancel() { download?.cancel(); finish(.available) }

    private func finish(_ s: State) { watch?.invalidate(); watch = nil; download = nil; state = s }

    func install() {
        guard state == .available || { if case .failed = state { return release != nil } else { return false } }(), let release, release.version > Self.current else { return }
        guard let file = release.download else { NSWorkspace.shared.open(release.page); return }
        let app = Bundle.main.bundleURL
        guard app.pathExtension == "app", !app.path.contains("/AppTranslocation/"), FileManager.default.isWritableFile(atPath: app.deletingLastPathComponent().path) else {
            state = .failed("Move Tessera to your Applications folder first")
            return
        }
        state = .downloading(0)
        let version = release.version
        let task = URLSession.shared.downloadTask(with: file.url) { [weak self] place, _, _ in
            // The file is gone once this returns, so it moves next to the app right away.
            let work = place.flatMap { p -> URL? in
                guard let dir = try? FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true) else { return nil }
                return (try? FileManager.default.moveItem(at: p, to: dir.appendingPathComponent("update.zip"))) == nil ? nil : dir
            }
            DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.downloaded(work, file, version, app) } }
        }
        download = task
        task.resume()
        watch = every(0.15) { [weak self] in
            guard let self, case .downloading = self.state, let p = self.download?.progress.fractionCompleted else { return }
            self.state = .downloading(p)
        }
    }

    private func downloaded(_ work: URL?, _ file: Release.Download, _ version: Version, _ app: URL) {
        // Cancelled in the meantime.
        guard case .downloading = state else { if let work { try? FileManager.default.removeItem(at: work) }; return }
        guard let work else { finish(.failed("The download didn't work")); return }
        finish(.installing)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let problem = Self.replace(app, from: work, file, version)
            try? FileManager.default.removeItem(at: work)
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if let problem { self.state = .failed(problem); return }
                    Self.openAgain(app, forget: Self.team(of: app) == nil)
                    self.restart()
                }
            }
        }
    }

    /// Checks everything before it touches the installed app. Returns what's wrong, or nil.
    private nonisolated static func replace(_ app: URL, from work: URL, _ file: Release.Download, _ version: Version) -> String? {
        let fm = FileManager.default, zip = work.appendingPathComponent("update.zip"), out = work.appendingPathComponent("new"), damaged = "The download is damaged, so nothing was changed"
        guard let data = try? Data(contentsOf: zip, options: .mappedIfSafe), data.count == file.bytes, SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == file.sha256 else { return damaged }
        guard status("/usr/bin/ditto", ["-x", "-k", zip.path, out.path]) == 0 else { return damaged }
        func isApp(_ u: URL) -> Bool {
            // A real folder: a link could point anywhere.
            (try? fm.attributesOfItem(atPath: u.path))?[.type] as? FileAttributeType == .typeDirectory
        }
        func info(_ u: URL) -> NSDictionary? { NSDictionary(contentsOf: u.appendingPathComponent("Contents/Info.plist")) }
        let new = out.appendingPathComponent("Tessera.app"), terminal = out.appendingPathComponent("Tessera Terminal.app")
        guard isApp(new), let i = info(new), i["CFBundleIdentifier"] as? String == Bundle.main.bundleIdentifier, (i["CFBundleShortVersionString"] as? String).flatMap({ Version($0) }) == version,
              status("/usr/bin/codesign", ["--verify", "--deep", "--strict", new.path]) == 0 else { return "This isn't a Tessera app, so nothing was changed" }
        // An app signed by a developer is only replaced by one from the same developer.
        if let team = team(of: app), team != Self.team(of: new) { return "The new version is signed by somebody else, so nothing was changed" }
        do { _ = try fm.replaceItemAt(app, withItemAt: new, backupItemName: nil, options: .usingNewMetadataOnly) } catch { return error.localizedDescription }
        for (part, id) in [(terminal, "dev.tessera.terminal"), (out.appendingPathComponent("Tessera Browser.app"), "dev.tessera.browser")] {
            let place = app.deletingLastPathComponent().appendingPathComponent(part.lastPathComponent)
            guard isApp(part), info(part)?["CFBundleIdentifier"] as? String == id, status("/usr/bin/codesign", ["--verify", "--deep", "--strict", part.path]) == 0 else { continue }
            // Something may still be running in it. An open one keeps going with the old copy until it quits.
            if fm.fileExists(atPath: place.path) { _ = try? fm.replaceItemAt(place, withItemAt: part, backupItemName: nil, options: .usingNewMetadataOnly) } else { try? fm.moveItem(at: part, to: place) }
        }
        return nil
    }

    private nonisolated static func team(of app: URL) -> String? {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        p.arguments = ["-dv", app.path]
        // codesign tells its facts on the error channel.
        p.standardError = out
        p.standardOutput = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        let line = text.split(separator: "\n").first { $0.hasPrefix("TeamIdentifier=") }?.dropFirst(15)
        return line.flatMap { $0 == "not set" || $0.isEmpty ? nil : String($0) }
    }

    private nonisolated static func status(_ path: String, _ arguments: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = arguments
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return -1 }
        p.waitUntilExit()
        return p.terminationStatus
    }

    /// Waits for this copy to leave, then opens the new one. `forget`: without a developer's signature the permission
    /// belongs to the old build, and a stale entry looks switched on but isn't. Not before this copy is gone, because
    /// it still needs the permission to put the windows back.
    private static func openAgain(_ app: URL, forget: Bool) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "while /bin/kill -0 \"$1\" 2>/dev/null; do /bin/sleep 0.2; done; [ -n \"$3\" ] && /usr/bin/tccutil reset Accessibility \"$3\" >/dev/null 2>&1; [ -n \"$3\" ] && /usr/bin/tccutil reset ScreenCapture \"$3\" >/dev/null 2>&1; exec /usr/bin/open \"$2\"", "sh", "\(getpid())", app.path, forget ? Bundle.main.bundleIdentifier ?? "" : ""]
        try? p.run()
    }
}
