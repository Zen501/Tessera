import AppKit
import Darwin
import Foundation
import TerminalCore
import TerminalPTY

/// Which shell runs, and with what.
struct ShellChoice {
    var path: String
    var arguments: [String]
    var name: String { (path as NSString).lastPathComponent }

    static let fishPlaces = ["/opt/homebrew/bin/fish", "/usr/local/bin/fish", "/opt/local/bin/fish", "~/.homebrew/bin/fish", "~/.local/bin/fish", "~/.cargo/bin/fish", "~/.nix-profile/bin/fish", "/run/current-system/sw/bin/fish"]
        .map { ($0 as NSString).expandingTildeInPath }
    static var fish: String? { fishPlaces.first { FileManager.default.isExecutableFile(atPath: $0) } }

    static var login: String {
        if let entry = getpwuid(getuid()), let shell = entry.pointee.pw_shell { return String(cString: shell) }
        return "/bin/zsh"
    }

    init(_ c: TerminalConfig) {
        let words = c.text("shell").split(separator: " ").map(String.init)
        if let first = words.first, first != "." {
            path = (first as NSString).expandingTildeInPath
            if !path.contains("/") { path = (Self.fishPlaces.map { ($0 as NSString).deletingLastPathComponent } + ["/bin", "/usr/bin"]).map { $0 + "/" + first }.first { FileManager.default.isExecutableFile(atPath: $0) } ?? Self.login }
            arguments = Array(words.dropFirst())
        } else {
            path = Self.fish ?? Self.login
            arguments = []
        }
        // A login shell reads the files where PATH is usually set up.
        if arguments.isEmpty, ["fish", "zsh", "bash"].contains(name) { arguments = ["-l"] }
    }
}

/// One running shell and the screen it writes to.
@MainActor
final class Session {
    let terminal: Terminal
    private(set) var pid: pid_t = 0
    private var fd: Int32 = -1
    private let inbox = Inbox()
    private let writing = DispatchQueue(label: "terminal.write")
    private var startedAt = Date()
    private(set) var hasEnded = false
    private(set) var shell = ""

    /// Something on the screen may have changed.
    var onOutput: () -> Void = {}
    /// The shell ended. The flag says whether it failed right away, so the message should stay readable.
    var onEnd: (Bool) -> Void = { _ in }

    init(columns: Int, rows: Int, historyLimit: Int) {
        terminal = Terminal(columns: columns, rows: rows, historyLimit: historyLimit)
        terminal.reply = { [weak self] bytes in MainActor.assumeIsolated { self?.send(bytes) } }
    }

    /// Bytes on their way from the reading thread to the main one. When the shell prints faster than the screen
    /// can follow, reading waits, and so does the shell.
    private final class Inbox: @unchecked Sendable {
        private let gate = NSCondition()
        private var bytes: [UInt8] = []
        private var scheduled = false
        private var stopped = false
        var isStopped: Bool { gate.withLock { stopped } }
        func stop() { gate.withLock { stopped = true; gate.broadcast() } }

        /// Returns true when the main thread has to be told.
        func add(_ new: ArraySlice<UInt8>) -> Bool {
            gate.lock()
            defer { gate.unlock() }
            while bytes.count > 1 << 20, !stopped { gate.wait() }
            bytes += new
            if scheduled { return false }
            scheduled = true
            return true
        }
        /// Takes a bite small enough to keep the app responsive, and says whether more is waiting.
        func take() -> (bytes: [UInt8], more: Bool) {
            gate.withLock {
                let n = min(bytes.count, 1 << 17), part = Array(bytes[..<n])
                bytes.removeFirst(n)
                scheduled = !bytes.isEmpty
                gate.broadcast()
                return (part, scheduled)
            }
        }
    }

    func start(_ c: TerminalConfig, directory: String?, greeting: Bool) {
        let choice = ShellChoice(c)
        shell = choice.name
        if greeting {
            switch c.text("greeting") {
            case "none", "": break
            case "fetch": terminal.feed(Fetch.text(shell: choice, theme: c.text("theme"), columns: terminal.columns, cell: terminal.cellSize))
            case let command:
                // Runs first, then becomes the shell.
                launch(ShellChoice(path: "/bin/sh", arguments: ["-c", command + "\nexec \"$0\" \"$@\"", choice.path] + choice.arguments), c, directory, path: choice.path)
                return
            }
        }
        launch(choice, c, directory, path: choice.path)
    }

    private func launch(_ s: ShellChoice, _ c: TerminalConfig, _ directory: String?, path: String) {
        var env = ProcessInfo.processInfo.environment
        for k in ["TERM_SESSION_ID", "SHLVL", "PWD", "OLDPWD", "COLUMNS", "LINES", "__CFBundleIdentifier"] { env[k] = nil }
        env["TERM"] = "xterm-256color"
        env["COLORTERM"] = "truecolor"
        env["TERM_PROGRAM"] = "TesseraTerminal"
        env["TERM_PROGRAM_VERSION"] = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        env["SHELL"] = path
        if env["LANG"] == nil { env["LANG"] = "en_US.UTF-8" }
        // Homebrew isn't on the path macOS gives to apps, and fish from Homebrew should find its neighbours.
        let folder = (path as NSString).deletingLastPathComponent
        var places = (env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin").components(separatedBy: ":")
        if !places.contains(folder) { places.insert(folder, at: 0) }
        // Where the installer puts tessera and tesserafetch.
        let mine = NSHomeDirectory() + "/.local/bin"
        if !places.contains(mine) { places.append(mine) }
        env["PATH"] = places.joined(separator: ":")
        env.merge(c.environment) { _, mine in mine }

        func list(_ all: [String]) -> [UnsafeMutablePointer<CChar>?] { all.map { s -> UnsafeMutablePointer<CChar>? in strdup(s) } + [nil] }
        let argv = list([s.path] + s.arguments), envp = list(env.map { "\($0.key)=\($0.value)" })
        defer { argv.forEach { free($0) }; envp.forEach { free($0) } }
        let home = NSHomeDirectory()
        startedAt = Date()
        let result = tpty_spawn(s.path, argv, envp, directory ?? home, UInt16(clamping: terminal.columns), UInt16(clamping: terminal.rows), UInt16(clamping: Int(terminal.cellSize.width) * terminal.columns), UInt16(clamping: Int(terminal.cellSize.height) * terminal.rows), &pid)
        guard result >= 0 else {
            terminal.feed("\r\nNo terminal is available (\(String(cString: strerror(-result)))).\r\n")
            hasEnded = true
            onEnd(true)
            return
        }
        fd = result
        read(from: result, pid)
    }

    private func read(from fd: Int32, _ pid: pid_t) {
        let inbox = inbox, writing = writing
        let notify: @Sendable () -> Void = { [weak self] in DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.drain() } } }
        let ended: @Sendable (Int32) -> Void = { [weak self] status in DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.finish(status) } } }
        let thread = Thread {
            var buffer = [UInt8](repeating: 0, count: 1 << 16), status: Int32 = 0, gone = false
            while !inbox.isStopped {
                var p = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
                let ready = poll(&p, 1, gone ? 50 : 400)
                if ready < 0, errno == EINTR { continue }
                if ready == 0 {
                    // Something in the background can keep the terminal open after the shell has left.
                    if gone { break }
                    gone = waitpid(pid, &status, WNOHANG) == pid
                    continue
                }
                let n = Darwin.read(fd, &buffer, buffer.count)
                if n < 0, errno == EINTR { continue }
                if n <= 0 { break }
                if inbox.add(buffer[0..<n]) { notify() }
            }
            // After the last write, so the number can't be reused while one is still going on.
            inbox.stop()
            writing.async { close(fd) }
            if !gone { waitpid(pid, &status, 0) }
            ended(status)
        }
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    private func drain() {
        let (bytes, more) = inbox.take()
        terminal.feed(bytes)
        onOutput()
        if more { DispatchQueue.main.async { MainActor.assumeIsolated { self.drain() } } }
    }

    private func finish(_ status: Int32) {
        while true {
            let (bytes, more) = inbox.take()
            terminal.feed(bytes)
            if !more { break }
        }
        fd = -1
        hasEnded = true
        let failed = status != 0 && Date().timeIntervalSince(startedAt) < 2
        if failed { terminal.feed("\r\n\u{1B}[2mThe shell ended right away. Press Return to close.\u{1B}[0m") }
        onOutput()
        onEnd(failed)
    }

    func send(_ bytes: [UInt8]) {
        guard fd >= 0, !bytes.isEmpty else { return }
        let fd = fd, inbox = inbox
        // A program that isn't reading must not freeze the window.
        writing.async {
            var rest = bytes[...]
            while !rest.isEmpty, !inbox.isStopped {
                let n = rest.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, min($0.count, 1024)) }
                if n > 0 { rest = rest.dropFirst(n) } else if errno != EINTR && errno != EAGAIN { return }
            }
        }
    }

    func resize(columns: Int, rows: Int, cell: CGSize) {
        terminal.cellSize = (Double(max(cell.width, 1)), Double(max(cell.height, 1)))
        guard columns != terminal.columns || rows != terminal.rows else { return }
        terminal.resize(columns: columns, rows: rows)
        if fd >= 0 { _ = tpty_resize(fd, UInt16(clamping: columns), UInt16(clamping: rows), UInt16(clamping: Int(cell.width) * columns), UInt16(clamping: Int(cell.height) * rows)) }
    }

    func end() {
        guard !hasEnded, pid > 0 else { return }
        onEnd = { _ in }
        onOutput = {}
        kill(pid, SIGHUP)
        kill(pid, SIGCONT)
        let inbox = inbox
        DispatchQueue.global().asyncAfter(deadline: .now() + 1) { inbox.stop() }
    }

    // MARK: What's running

    private var foreground: pid_t { fd >= 0 ? tpty_foreground(fd) : 0 }

    /// The name of the program in front, or nil when the shell is just waiting.
    var runningProgram: String? {
        let f = foreground
        guard !hasEnded, f > 0, f != pid else { return nil }
        var name = [CChar](repeating: 0, count: 256)
        return tpty_name(f, &name, 256) > 0 ? String(cString: name) : nil
    }

    var directory: String? {
        // Asking the system works for every shell; what the shell reports could also be on another machine.
        var path = [CChar](repeating: 0, count: 1025)
        for p in [foreground, pid] where p > 0 && tpty_directory(p, &path, 1025) > 0 { return String(cString: path) }
        return terminal.directory
    }
}

private extension ShellChoice {
    init(path: String, arguments: [String]) { self.path = path; self.arguments = arguments }
}
