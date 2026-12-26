import Foundation
import TesseraProbe
import XCTest

/// Runs against the real system: this Mac, GitHub's Macs, or Linux.
final class ProbeTests: XCTestCase {
    private func all() -> [tprobe_process] {
        var out = [tprobe_process](repeating: tprobe_process(), count: 8192)
        let n = Int(tprobe_processes(&out, 8192))
        return Array(out.prefix(n))
    }

    func testFindsItself() throws {
        let me = try XCTUnwrap(all().first { $0.pid == getpid() })
        XCTAssertEqual(me.open, 1)
        XCTAssertEqual(me.user, getuid())
        XCTAssertGreaterThan(me.memory, 1_000_000)
        XCTAssertLessThan(abs(Double(me.started) - Date().timeIntervalSince1970), 86400 * 30)
        var path = [CChar](repeating: 0, count: 4096)
        XCTAssertGreaterThan(tprobe_path(getpid(), &path, 4096), 1)
        XCTAssertEqual(path[0], 47)
        var name = [CChar](repeating: 0, count: 64)
        XCTAssertGreaterThan(tprobe_user(getuid(), &name, 64), 0)
        var few = [tprobe_process](repeating: tprobe_process(), count: 2)
        XCTAssertLessThanOrEqual(tprobe_processes(&few, 2), 2)
    }

    func testProductName() {
        var name = [CChar](repeating: 1, count: 40)
        let n = Int(tprobe_product(&name, 40))
        XCTAssertEqual(String(cString: name).utf8.count, n); XCTAssertEqual(tprobe_product(&name, 0), 0)
    }

    func testProcessorTimeIsInNanoseconds() throws {
        let before = try XCTUnwrap(all().first { $0.pid == getpid() }).cpu, start = Date()
        var x = 0.0
        while Date().timeIntervalSince(start) < 0.5 { x += sin(x) + 1 }
        let used = Double(try XCTUnwrap(all().first { $0.pid == getpid() }).cpu - before) / 1e9
        XCTAssertGreaterThan(used, 0.1, "\(x)")
        XCTAssertLessThan(used, 5)
    }

    func testCoresAndMemory() {
        var cores = [tprobe_core](repeating: tprobe_core(), count: 256)
        XCTAssertGreaterThan(tprobe_cores(&cores, 256), 0)
        XCTAssertGreaterThan(cores[0].idle, 0)
        var m = tprobe_memory()
        XCTAssertEqual(tprobe_read_memory(&m), 1)
        XCTAssertGreaterThan(m.total, 100_000_000)
        XCTAssertLessThanOrEqual(m.app, m.total * 2)
        // These may find nothing on a virtual machine. They only have to come back.
        var disks = [tprobe_disk](repeating: tprobe_disk(), count: 8), links = [tprobe_link](repeating: tprobe_link(), count: 32), gpu = tprobe_gpu(), uses = [tprobe_gpu_use](repeating: tprobe_gpu_use(), count: 64), clocks = [UInt64](repeating: 0, count: 4)
        XCTAssertLessThanOrEqual(tprobe_disks(&disks, 8), 8)
        XCTAssertLessThanOrEqual(tprobe_links(&links, 32), 32)
        XCTAssertLessThanOrEqual(tprobe_read_gpu(&gpu), 1)
        XCTAssertLessThanOrEqual(tprobe_gpu_uses(&uses, 64), 64)
        XCTAssertLessThanOrEqual(tprobe_clocks(&clocks, 4), 2)
        var threads: Int32 = -1, files: Int32 = -1
        tprobe_counts(&threads, &files)
        XCTAssertGreaterThanOrEqual(threads, 0)
    }

    func testEndsOnlyTheRightProgram() throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sleep")
        p.arguments = ["30"]
        try p.run()
        let pid = p.processIdentifier
        let started = try XCTUnwrap(all().first { $0.pid == pid }).started
        // Somebody else had this number before.
        XCTAssertEqual(tprobe_signal(pid, started - 100, SIGKILL), ESRCH)
        XCTAssertTrue(p.isRunning)
        XCTAssertEqual(tprobe_signal(pid, started, SIGSTOP), 0)
        usleep(100_000)
        XCTAssertEqual(all().first { $0.pid == pid }?.state, 1)
        XCTAssertEqual(tprobe_set_nice(pid, started, 5), 0)
        XCTAssertEqual(tprobe_nice(pid), 5)
        XCTAssertEqual(tprobe_signal(pid, started, SIGCONT), 0)
        XCTAssertEqual(tprobe_signal(pid, started, SIGTERM), 0)
        p.waitUntilExit()
        XCTAssertEqual(tprobe_signal(1, 0, SIGTERM), EPERM)
        XCTAssertEqual(tprobe_signal(0, 0, SIGTERM), EPERM)
        XCTAssertEqual(tprobe_signal(-1, 0, SIGTERM), EPERM)
    }
}
