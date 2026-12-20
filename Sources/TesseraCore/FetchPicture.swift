import Foundation

/// A picture you chose for one place in Tessera. It keeps a copy of its own,
/// so it still works after the original has moved, and nothing else has to be read.
public struct FetchPicture: Sendable {
    /// Next to tesserafetch, and in the menu for locking and shutting down.
    public static let fetch = FetchPicture(name: "fetch-picture"), session = FetchPicture(name: "session-picture")
    let name: String
    public static func current(in folder: String = folder) -> String? { fetch.current(in: folder) }
    @discardableResult
    public static func keep(_ path: String, in folder: String = folder) throws -> String { try fetch.keep(path, in: folder) }
    public static func remove(in folder: String = folder) { fetch.remove(in: folder) }

    public static let types: Set<String> = ["png", "gif", "jpg", "jpeg", "webp", "heic", "tiff", "bmp"]
    public static var folder: String { NSHomeDirectory() + "/.config/tessera" }

    public func current(in folder: String = FetchPicture.folder) -> String? {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).sorted()
            .first { ($0 as NSString).deletingPathExtension == name && Self.types.contains(($0 as NSString).pathExtension.lowercased()) }.map { folder + "/" + $0 }
    }

    public struct Problem: Error, CustomStringConvertible { public let description: String }

    @discardableResult
    public func keep(_ path: String, in folder: String = FetchPicture.folder) throws -> String {
        let type = (path as NSString).pathExtension.lowercased(), files = FileManager.default
        guard Self.types.contains(type) else { throw Self.Problem(description: "not a picture: \((path as NSString).lastPathComponent)") }
        let size = (try files.attributesOfItem(atPath: path)[.size] as? NSNumber)?.intValue ?? 0
        guard size > 0, size < 40 << 20 else { throw Self.Problem(description: "the picture has to be smaller than 40 MB") }
        try files.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let goal = folder + "/" + name + "." + type
        if URL(fileURLWithPath: path).standardizedFileURL.path == goal { return goal }
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        remove(in: folder)
        try data.write(to: URL(fileURLWithPath: goal), options: .atomic)
        return goal
    }

    public func remove(in folder: String = FetchPicture.folder) {
        while let old = current(in: folder) { if (try? FileManager.default.removeItem(atPath: old)) == nil { return } }
    }
}
