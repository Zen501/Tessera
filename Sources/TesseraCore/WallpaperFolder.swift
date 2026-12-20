import Foundation

/// The one folder wallpapers come from. Nothing outside it is listed, read or shown.
public struct WallpaperFolder: Equatable, Sendable {
    public let path: String

    public init(_ c: Config) {
        let t = c.text("wallpaper:folder").trimmingCharacters(in: .whitespaces)
        self.init(path: t.isEmpty ? Config.options["wallpaper:folder"]!.value : t)
    }
    public init(path: String) { self.path = URL(fileURLWithPath: (path as NSString).expandingTildeInPath).standardizedFileURL.path }

    /// The real place of a file if it's in the folder, however the path is written. A link that leads out of the folder doesn't count.
    public func file(_ text: String) -> String? {
        guard !text.isEmpty else { return nil }
        let wide = (text as NSString).expandingTildeInPath
        let url = URL(fileURLWithPath: wide.hasPrefix("/") ? wide : path + "/" + wide).resolvingSymlinksInPath().standardizedFileURL
        let home = URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
        guard url.path.hasPrefix(home == "/" ? "/" : home + "/"), FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url.path
    }

    public func create() { try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true) }

    /// Copies a file in, next to anything that already has its name. One that's there already stays as it is.
    public func add(_ source: String) throws -> String {
        if let inside = file(source) { return inside }
        create()
        let name = (source as NSString).lastPathComponent as NSString, files = FileManager.default
        var goal = path + "/" + (name as String), n = 2
        while files.fileExists(atPath: goal) {
            if files.contentsEqual(atPath: goal, andPath: source) { return goal }
            goal = path + "/" + name.deletingPathExtension + " \(n)." + name.pathExtension
            n += 1
        }
        try files.copyItem(atPath: source, toPath: goal)
        return goal
    }
}
