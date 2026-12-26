#if canImport(CoreGraphics)
import CoreGraphics
#endif
#if os(Linux)
import Glibc
#else
import Darwin
#endif
import Dispatch
import Foundation

/// What Tessera and its terminal tell each other while the terminal is a real window on the infinite desktop.
/// Places count from the top left of the main display.
public enum LiveMessage: Equatable, Sendable {
    /// Tessera: show this window here, this big, drawn at this zoom. `pid` is Tessera's own, to notice when it's gone.
    case place(id: UInt32, pid: Int32, at: CGPoint, size: CGSize, zoom: CGFloat, visible: Bool)
    /// Tessera: a normal window again, here if a place is given.
    case free(id: UInt32, home: CGRect?)
    /// The terminal: understood, and whether it can draw itself smaller and bigger.
    case ready(id: UInt32, scales: Bool)
    /// The terminal: somebody moved or resized the window by hand.
    case moved(id: UInt32, to: CGRect)

    public var text: String {
        func n(_ v: CGFloat) -> String { String(Double(v)) }
        switch self {
        case .place(let id, let pid, let p, let s, let z, let v): return "place \(id) \(pid) \(n(p.x)) \(n(p.y)) \(n(s.width)) \(n(s.height)) \(n(z)) \(v ? 1 : 0)"
        case .free(let id, let h): return "free \(id)" + (h.map { " \(n($0.minX)) \(n($0.minY)) \(n($0.width)) \(n($0.height))" } ?? "")
        case .ready(let id, let s): return "ready \(id) \(s ? 1 : 0)"
        case .moved(let id, let r): return "moved \(id) \(n(r.minX)) \(n(r.minY)) \(n(r.width)) \(n(r.height))"
        }
    }

    public init?(_ text: String) {
        let w = text.split(separator: " "), v = w.dropFirst(2).compactMap { Double($0) }.filter(\.isFinite).map { CGFloat($0) }
        guard w.count >= 2, let id = UInt32(w[1]), v.count == w.count - 2 else { return nil }
        func rect(_ i: Int) -> CGRect? { v[i + 2] > 0 && v[i + 3] > 0 ? CGRect(x: v[i], y: v[i + 1], width: v[i + 2], height: v[i + 3]) : nil }
        switch (w[0], v.count) {
        case ("place", 7):
            guard let pid = Int32(w[2]), let r = rect(1), v[5] > 0.01, v[5] < 20 else { return nil }
            self = .place(id: id, pid: pid, at: r.origin, size: r.size, zoom: v[5], visible: v[6] == 1)
        case ("free", 0): self = .free(id: id, home: nil)
        case ("free", 4): guard let r = rect(0) else { return nil }; self = .free(id: id, home: r)
        case ("ready", 1): self = .ready(id: id, scales: v[0] == 1)
        case ("moved", 4): guard let r = rect(0) else { return nil }; self = .moved(id: id, to: r)
        default: return nil
        }
    }

    /// Only the newest place of a window matters. Everything else counts, in order.
    public static func latest(_ all: [LiveMessage]) -> [LiveMessage] {
        var out: [LiveMessage] = []
        for m in all {
            if case .place(let id, _, _, _, _, _) = m, case .place(let before, _, _, _, _, _)? = out.last, id == before { out[out.count - 1] = m } else { out.append(m) }
        }
        return out
    }
}

/// Short messages between the two apps, through files only this user can open. Nobody waits for an answer.
public final class LiveLink: @unchecked Sendable {
    public enum End: String, Sendable { case shell = "board.sock", terminal = "terminal.sock", browser = "browser.sock" }

    private let fd: Int32, path: String, folder: String, source: DispatchSourceRead

    public init?(_ end: End, folder: String = NSHomeDirectory() + "/Library/Caches/dev.tessera.shell", queue: DispatchQueue = .main, onMessages: @escaping @Sendable ([LiveMessage]) -> Void) {
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        chmod(folder, 0o700)
        self.folder = folder
        path = folder + "/" + end.rawValue
        #if os(Linux)
        let kind = Int32(SOCK_DGRAM.rawValue)
        #else
        let kind = SOCK_DGRAM
        #endif
        let s = socket(AF_UNIX, kind, 0)
        guard s >= 0 else { return nil }
        unlink(path)
        guard Self.with(path, { bind(s, $0, $1) }) == 0 else { close(s); return nil }
        chmod(path, 0o600)
        _ = fcntl(s, F_SETFL, O_NONBLOCK)
        fd = s
        source = DispatchSource.makeReadSource(fileDescriptor: s, queue: queue)
        source.setEventHandler {
            var all: [LiveMessage] = [], buffer = [UInt8](repeating: 0, count: 512)
            while all.count < 400 {
                let n = recv(s, &buffer, buffer.count, 0)
                if n <= 0 { break }
                if let m = LiveMessage(String(decoding: buffer[0..<n], as: UTF8.self)) { all.append(m) }
            }
            if !all.isEmpty { onMessages(LiveMessage.latest(all)) }
        }
        source.setCancelHandler { close(s) }
        source.resume()
    }

    deinit { source.cancel(); unlink(path) }

    /// false when nobody listens at the other end.
    @discardableResult
    public func send(_ m: LiveMessage, to end: End) -> Bool {
        let bytes = Array(m.text.utf8)
        return Self.with(folder + "/" + end.rawValue) { address, length in bytes.withUnsafeBytes { sendto(fd, $0.baseAddress, $0.count, Int32(MSG_DONTWAIT), address, length) } == bytes.count ? 0 : -1 } == 0
    }

    private static func with(_ path: String, _ body: (UnsafePointer<sockaddr>, socklen_t) -> Int32) -> Int32 {
        var a = sockaddr_un()
        a.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: a.sun_path) else { return -1 }
        withUnsafeMutableBytes(of: &a.sun_path) { $0.copyBytes(from: bytes) }
        return withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
    }
}
