import Foundation
import TesseraCore

/// Reads `~/.config/tessera/tessera.conf`, notices edits from any program, and writes changes made in Settings.
@MainActor
final class ConfigStore {
    let url: URL
    private(set) var config = Config()
    private var modified: Date?
    var onChange: ((Config) -> Void)?

    init() {
        let base = ProcessInfo.processInfo.environment["XDG_CONFIG_HOME"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config")
        url = base.appendingPathComponent("tessera/tessera.conf")
    }

    private var modificationDate: Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    func load() {
        if !FileManager.default.fileExists(atPath: url.path) {
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try defaultConfig.write(to: url, atomically: true, encoding: .utf8)
            } catch { NSLog("Tessera: could not create the config file: \(error)") }
        }
        upgrade()
        modified = modificationDate
        // If the file can't be read, the defaults keep every shortcut working.
        config = Config((try? String(contentsOf: url, encoding: .utf8)) ?? defaultConfig)
        onChange?(config)
    }

    /// Adds the sections newer versions need. The file from before is kept next to it.
    private func upgrade() {
        guard let source = try? String(contentsOf: url, encoding: .utf8), let new = ConfigMigration.upgrade(source) else { return }
        let target = url.resolvingSymlinksInPath()
        do {
            try source.write(to: target.appendingPathExtension("backup"), atomically: true, encoding: .utf8)
            try new.write(to: target, atomically: true, encoding: .utf8)
        } catch { NSLog("Tessera: could not update the config file: \(error)") }
    }

    /// Polling one date a second costs nothing and, unlike a file watch, survives editors that replace the file.
    func watch() {
        every(1) { [weak self] in
            guard let self, let now = self.modificationDate, now != self.modified else { return }
            self.load()
        }
    }

    func set(_ pairs: [(String, String)]) throws {
        let source = FileManager.default.fileExists(atPath: url.path) ? try String(contentsOf: url, encoding: .utf8) : defaultConfig
        // Write through a symlink instead of replacing it: many people keep their dotfiles elsewhere.
        try pairs.reduce(source) { ConfigWriter.set($1.0, to: $1.1, in: $0) }.write(to: url.resolvingSymlinksInPath(), atomically: true, encoding: .utf8)
        load()
    }
}
