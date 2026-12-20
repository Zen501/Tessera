import Foundation
import TerminalPTY
import XCTest

final class PTYTests: XCTestCase {
    private func run(_ path: String, _ args: [String], in folder: String, send: String = "", after: String = "", until: String, named: Bool = true) -> String {
        func list(_ all: [String]) -> [UnsafeMutablePointer<CChar>?] { all.map { s -> UnsafeMutablePointer<CChar>? in strdup(s) } + [nil] }
        let argv = list([path] + args), envp = list(["TERM=xterm-256color", "PATH=/usr/bin:/bin"])
        defer { argv.forEach { free($0) }; envp.forEach { free($0) } }
        var pid: pid_t = 0
        let fd = tpty_spawn(path, argv, envp, folder, 97, 31, 0, 0, &pid)
        XCTAssertGreaterThan(fd, 2); XCTAssertGreaterThan(pid, 0)
        var name = [CChar](repeating: 0, count: 64), out = "", buffer = [UInt8](repeating: 0, count: 4096)
        var sent = send.isEmpty
        while !out.contains(until) {
            if !sent, out.contains(after) { sent = true; _ = send.withCString { write(fd, $0, strlen($0)) } }
            let n = read(fd, &buffer, buffer.count)
            if n <= 0 { break }
            out += String(decoding: buffer[0..<n], as: UTF8.self)
        }
        // A program that has already ended has no name on a Mac.
        if named { XCTAssertGreaterThan(tpty_name(pid, &name, 64), 0) }
        close(fd); kill(pid, SIGKILL); var status: Int32 = 0; waitpid(pid, &status, 0)
        return out
    }

    func testShellGetsATerminalOfTheRightSize() {
        let out = run("/bin/sh", ["-c", "stty size; pwd; tty; echo do''ne; sleep 5"], in: "/usr", until: "done")
        XCTAssertTrue(out.contains("31 97"), out); XCTAssertTrue(out.contains("/usr"), out); XCTAssertTrue(out.contains("/dev/pts") || out.contains("/dev/ttys"), out)
    }
    func testControlCInterrupts() {
        let out = run("/bin/sh", ["-c", "trap 'echo st''opped; sleep 5' INT; echo ready; while :; do sleep 0.05; done"], in: "/", send: "\u{3}", after: "ready", until: "stopped")
        XCTAssertTrue(out.contains("stopped"), out)
    }
    func testMissingProgramSaysSo() { XCTAssertTrue(run("/nope", [], in: "/", until: "Settings", named: false).contains("can't be started")) }
}
