import Darwin
import Foundation
import TesseraCore

/// The `tessera` command talks to the running shell over a socket only this user can open.
enum RemoteControl {
    static let commands: Set<String> = ["dispatch", "clients", "workspaces", "problems", "reload", "notify", "wallpaper", "version", "help", "--help", "-h"]

    static let usage = """
    usage: tessera <command>

      dispatch <name> [argument]   run any dispatcher, e.g. tessera dispatch workspace 3
      clients                      list managed windows as JSON
      workspaces                   list workspaces as JSON
      problems                     show mistakes in the config file
      reload                       read the config file again
      notify <title> [message]     show a notification
      wallpaper <name>             a file in the wallpaper folder; also: next, previous, random,
                                   or aurora, waves, stars, tiles
      version

    With no command, Tessera starts.
    """

    private static var socketPath: String { NSHomeDirectory() + "/Library/Caches/dev.tessera.shell/ipc.sock" }

    private static func withAddress(_ body: (UnsafePointer<sockaddr>, socklen_t) -> Int32) -> Int32 {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let path = Array(socketPath.utf8)
        guard path.count < MemoryLayout.size(ofValue: address.sun_path) else { return -1 }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path) }
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
    }

    private static func setTimeout(_ fd: Int32) {
        var t = timeval(tv_sec: 3, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &t, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &t, socklen_t(MemoryLayout<timeval>.size))
    }

    private static func readAll(_ fd: Int32, untilNewline: Bool) -> String {
        var data: [UInt8] = [], buffer = [UInt8](repeating: 0, count: 4096)
        while data.count < 1 << 20 {
            let n = read(fd, &buffer, buffer.count)
            if n <= 0 { break }
            data += buffer[0..<n]
            if untilNewline, data.last == 10 { break }
        }
        return String(decoding: data, as: UTF8.self)
    }

    private static func writeAll(_ fd: Int32, _ text: String) {
        let bytes = Array(text.utf8)
        var sent = 0
        while sent < bytes.count {
            let n = bytes[sent...].withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
            if n <= 0 { return }
            sent += n
        }
    }

    /// Sends one request to the running shell. Returns nil if it isn't running.
    static func request(_ words: [String]) -> String? {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        guard withAddress({ connect(fd, $0, $1) }) == 0 else { return nil }
        setTimeout(fd)
        writeAll(fd, words.map { $0.replacingOccurrences(of: "\n", with: " ") }.joined(separator: "\u{1F}") + "\n")
        return readAll(fd, untilNewline: false)
    }

    static func runClient(_ words: [String]) -> Int32 {
        if ["help", "--help", "-h"].contains(words[0]) { print(usage); return 0 }
        var words = words
        // The running Tessera has another current folder, so it needs the whole path.
        if words[0] == "wallpaper", words.count > 1, !["next", "prev", "previous", "random"].contains(words[1]), FileManager.default.fileExists(atPath: words[1]) { words[1] = URL(fileURLWithPath: words[1]).standardizedFileURL.path }
        guard let reply = request(words) else {
            FileHandle.standardError.write(Data("Tessera isn't running.\n".utf8))
            return 1
        }
        if !reply.isEmpty { print(reply) }
        return reply.hasPrefix("error:") ? 1 : 0
    }

    static func startServer(_ handler: @escaping @MainActor ([String]) -> String) {
        signal(SIGPIPE, SIG_IGN)
        let folder = (socketPath as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        chmod(folder, 0o700)
        unlink(socketPath)
        let server = socket(AF_UNIX, SOCK_STREAM, 0)
        guard server >= 0, withAddress({ bind(server, $0, $1) }) == 0, listen(server, 8) == 0 else {
            NSLog("Tessera: the tessera command won't work: \(String(cString: strerror(errno)))")
            return
        }
        chmod(socketPath, 0o600)
        let thread = Thread {
            while true {
                let client = accept(server, nil, nil)
                guard client >= 0 else { if errno == EINTR { continue }; return }
                setTimeout(client)
                let words = readAll(client, untilNewline: true).trimmingCharacters(in: .newlines).components(separatedBy: "\u{1F}")
                let reply = DispatchQueue.main.sync { MainActor.assumeIsolated { handler(words) } }
                writeAll(client, reply)
                close(client)
            }
        }
        thread.name = "Tessera IPC"
        thread.start()
    }

    static func stopServer() { unlink(socketPath) }
}
