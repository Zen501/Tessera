import Foundation

/// 0.9.0, v0.9.1 or 1.0.0-beta.2.
public struct Version: Comparable, Sendable, CustomStringConvertible {
    public let numbers: [Int]
    /// What comes after a dash. A version with one is older than the same version without.
    public let beta: String
    public var description: String { numbers.map(String.init).joined(separator: ".") + (beta.isEmpty ? "" : "-" + beta) }

    public init?(_ text: String) {
        var t = text.trimmingCharacters(in: .whitespaces)
        if t.lowercased().hasPrefix("v") { t.removeFirst() }
        let parts = t.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        let n = (parts.first ?? "").split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard (1...4).contains(n.count), n.allSatisfy({ ($0 ?? -1) >= 0 }) else { return nil }
        let b = parts.count > 1 ? String(parts[1]) : ""
        guard parts.count == 1 || !b.isEmpty, b.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") }) else { return nil }
        numbers = n.compactMap { $0 } + Array(repeating: 0, count: max(3 - n.count, 0))
        beta = b
    }

    public static func < (a: Version, b: Version) -> Bool {
        for i in 0..<max(a.numbers.count, b.numbers.count) {
            let x = i < a.numbers.count ? a.numbers[i] : 0, y = i < b.numbers.count ? b.numbers[i] : 0
            if x != y { return x < y }
        }
        if a.beta.isEmpty || b.beta.isEmpty { return !a.beta.isEmpty && b.beta.isEmpty }
        return a.beta.compare(b.beta, options: .numeric) == .orderedAscending
    }
    public static func == (a: Version, b: Version) -> Bool { !(a < b) && !(b < a) }
}

/// A release on GitHub, as far as Tessera trusts it: the download has to belong to the same project, have the expected
/// name and come with the checksum GitHub made for it.
public struct Release: Sendable {
    public struct Download: Sendable, Equatable { public var url: URL, bytes: Int, sha256: String }
    public var version: Version
    public var notes: String
    public var page: URL
    public var download: Download?

    /// `owner/name`, with nothing in it that could lead elsewhere.
    public static func isRepository(_ r: String) -> Bool { r.range(of: #"^[A-Za-z0-9-]+/[A-Za-z0-9._-]+$"#, options: .regularExpression) != nil && !r.hasSuffix("/..") && !r.hasSuffix("/.") }
    public static func latestURL(_ repository: String) -> URL? { isRepository(repository) ? URL(string: "https://api.github.com/repos/\(repository)/releases/latest") : nil }

    public init?(data: Data, repository: String) {
        struct Reply: Decodable {
            struct Asset: Decodable { var name: String, size: Int, browser_download_url: String, digest: String? }
            var tag_name: String, body: String?, draft: Bool?, prerelease: Bool?, assets: [Asset]?
        }
        guard Self.isRepository(repository), let r = try? JSONDecoder().decode(Reply.self, from: data), r.draft != true, let v = Version(r.tag_name),
              let page = URL(string: "https://github.com/\(repository)/releases") else { return nil }
        version = v
        notes = String((r.body ?? "").replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines).prefix(6000))
        self.page = page
        let path = "/\(repository)/releases/download/".lowercased()
        download = (r.assets ?? []).first { $0.name == "Tessera-\(v).zip" }.flatMap { a in
            guard let url = URL(string: a.browser_download_url), url.scheme == "https", url.host?.lowercased() == "github.com", url.path.lowercased().hasPrefix(path), !url.path.contains(".."),
                  let sum = a.digest?.lowercased(), sum.hasPrefix("sha256:"), sum.count == 71, sum.dropFirst(7).allSatisfy(\.isHexDigit), a.size > 0, a.size < 400_000_000 else { return nil }
            return Download(url: url, bytes: a.size, sha256: String(sum.dropFirst(7)))
        }
    }
}
