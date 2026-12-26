import Foundation
@testable import TesseraCore
import XCTest

final class TasksTests: XCTestCase {
    private func p(_ pid: Int32, _ name: String, _ path: String = "", parent: Int32 = 1, owner: Int32 = 0, user: UInt32 = 501, started: Int64 = 100) -> RunningProgram {
        var r = RunningProgram(pid: pid, parent: parent, owner: owner, user: user, name: name, path: path)
        r.started = started
        return r
    }

    func testUsePerSecond() {
        var m = ProgramMeter(), a = p(10, "a")
        a.cpuTime = 5; a.memory = 100; a.read = 1000
        XCTAssertEqual(m.read([a], at: 1, cores: 8)[10]?.cpu, 0)
        a.cpuTime = 9; a.read = 3000; a.written = 500; a.energy = 4; a.gpuTime = 1; a.memory = 50
        let u = m.read([a], at: 3, cores: 8, network: [10: 7])[10]!
        XCTAssertEqual(u.cpu, 0.25, accuracy: 1e-9)      // two of eight cores
        XCTAssertEqual(u.gpu, 0.5, accuracy: 1e-9)
        XCTAssertEqual(u.disk, 1250, accuracy: 1e-9)
        XCTAssertEqual(u.power, 2, accuracy: 1e-9)
        XCTAssertEqual(u.memory, 50); XCTAssertEqual(u.network, 7)
        // Another program got the same number: nothing carries over, not even downwards.
        var b = p(10, "b", started: 500)
        b.cpuTime = 900
        XCTAssertEqual(m.read([b], at: 4, cores: 8)[10]?.cpu, 0)
        b.cpuTime = 1
        XCTAssertEqual(m.read([b], at: 5, cores: 8)[10]?.cpu, 0)
    }

    func testHelpersBelongToTheirApp() {
        let web = "/Applications/Web Browser.app/Contents/"
        let all = [
            p(0, "kernel_task", user: 0), p(1, "launchd", "/sbin/launchd", parent: 0, user: 0),
            p(20, "Web Browser", web + "MacOS/Web Browser"),
            p(21, "Helper", web + "Frameworks/Helper.app/Contents/MacOS/Helper", parent: 20),
            p(22, "Page", "/System/Library/Frameworks/WebKit.framework/Page", owner: 20),
            p(23, "Updater", web + "Library/Updater"),
            p(30, "Terminal", "/System/Applications/Terminal.app/Contents/MacOS/Terminal"),
            p(31, "zsh", "/bin/zsh", parent: 30), p(32, "node", "/opt/homebrew/bin/node", parent: 31),
            p(40, "Sync", "/Applications/Sync.app/Contents/MacOS/Sync", started: 200), p(41, "Sync Extra", "/Applications/Sync.app/Contents/Extra", started: 90),
            p(50, "mds", "/System/Library/mds", user: 0), p(51, "redis", "/usr/local/bin/redis"),
            p(60, "loop a", parent: 61), p(61, "loop b", parent: 60),
        ]
        var uses: [Int32: ProgramUse] = [:]
        for q in all { uses[q.pid] = { var u = ProgramUse(); u.cpu = 0.01; u.memory = 10; return u }() }
        let rows = ProgramTable.rows(all, uses: uses, apps: [20: "Web", 30: "Terminal"])
        func row(_ pid: Int32) -> ProgramRow? { rows.first { $0.program.pid == pid } }
        XCTAssertEqual(row(20)?.kind, .app); XCTAssertEqual(row(20)?.title, "Web")
        XCTAssertEqual(row(20)?.children.map(\.program.pid), [20, 21, 22, 23])
        XCTAssertEqual(row(20)?.use.memory, 40); XCTAssertEqual(row(20)!.use.cpu, 0.04, accuracy: 1e-9)
        XCTAssertEqual(row(30)?.children.map(\.program.pid), [30, 31, 32])
        XCTAssertEqual(row(40)?.children.map(\.program.pid), [40, 41]); XCTAssertEqual(row(40)?.kind, .background)
        XCTAssertEqual(row(50)?.kind, .system); XCTAssertEqual(row(1)?.kind, .system); XCTAssertEqual(row(0)?.kind, .system)
        XCTAssertEqual(row(51)?.kind, .background)
        XCTAssertNotNil(row(60)); XCTAssertNotNil(row(61))
        // Nobody gets lost or counted twice.
        XCTAssertEqual(rows.flatMap { $0.children.isEmpty ? [$0.program.pid] : $0.children.map(\.program.pid) }.sorted(), all.map(\.pid).sorted())
        XCTAssertEqual(ProgramTable.tree(30, in: all).map(\.pid), [32, 31, 30])
        XCTAssertEqual(ProgramTable.tree(1, in: all), [])
        XCTAssertEqual(Set(ProgramTable.tree(60, in: all).map(\.pid)), [60, 61])

        XCTAssertEqual(ProgramTable.search(rows, "node").map(\.program.pid), [30])
        XCTAssertEqual(ProgramTable.search(rows, "node")[0].children.map(\.program.pid), [32])
        XCTAssertEqual(ProgramTable.search(rows, " 51 ").map(\.program.pid), [51])
        XCTAssertEqual(ProgramTable.search(rows, "").count, rows.count)
        XCTAssertEqual(ProgramTable.search(rows, "nothing like it"), [])
    }

    func testSorting() {
        func r(_ pid: Int32, _ name: String, _ cpu: Double, _ memory: UInt64) -> ProgramRow {
            var u = ProgramUse(); u.cpu = cpu; u.memory = memory * 1_048_576
            return ProgramRow(program: p(pid, name), kind: .app, title: name, use: u)
        }
        let rows = [r(1, "b", 0.5, 1), r(2, "A 10", 0.1, 9), r(3, "a 9", 0.1001, 5), r(4, "c", 0, 5)]
        func order(_ c: ProgramColumn, _ d: Bool) -> [Int32] { ProgramTable.sorted(rows, by: c, descending: d).map(\.program.pid) }
        XCTAssertEqual(order(.name, false), [3, 2, 1, 4]); XCTAssertEqual(order(.name, true), [4, 1, 2, 3])
        XCTAssertEqual(order(.cpu, true), [1, 3, 2, 4], "what looks the same goes by name")
        XCTAssertEqual(order(.memory, true), [2, 3, 4, 1])
        XCTAssertEqual(order(.pid, false), [1, 2, 3, 4])
        for c in ProgramColumn.allCases { XCTAssertEqual(Set(order(c, true)), [1, 2, 3, 4]) }
    }

    func testReadsTools() {
        let ps = ToolOutput.ps("    1  22112  83:07.42\n  345   1024   0:00.01\n 9 8 1:02:03\nbad line\n 7 x 0:01\n 8 1 2-01:00:00\n")
        XCTAssertEqual(ps[1]?.memory, 22112 * 1024); XCTAssertEqual(ps[1]!.cpuTime, 4987.42, accuracy: 1e-6)
        XCTAssertEqual(ps[9]?.cpuTime, 3723); XCTAssertEqual(ps[8]?.cpuTime, 176400); XCTAssertEqual(ps.count, 4)

        let net = ToolOutput.nettop(",bytes_in,bytes_out,\nlaunchd.1,0,0,\nWeb Browser H.512,1500,300,\nsome.name.v2.77,5,6,\n,bytes_in,bytes_out,\nbroken,1,2,\n")
        XCTAssertEqual(net[512]?.received, 1500); XCTAssertEqual(net[77]?.sent, 6); XCTAssertEqual(net.count, 3)
        XCTAssertEqual(ToolOutput.nettop("time,,interface,bytes_in,bytes_out\n10:00:00.1,mDNSResponder.300,,8,9\n")[300]?.received, 8)
        XCTAssertEqual(ToolOutput.nettop("a.1,2,3\n").count, 0)

        let list = ToolOutput.launchctlList("PID\tStatus\tLabel\n-\t0\tcom.apple.idle\n412\t0\tcom.example.sync\n500\t0\tapplication.com.example.app.1.2\n")
        XCTAssertEqual(list.map(\.label), ["com.apple.idle", "com.example.sync"]); XCTAssertEqual(list.map(\.pid), [nil, 412])
        let printed = ToolOutput.launchctlPrint("system = {\n\ttype = system\n\tservices = {\n\t\t       0      - \tcom.apple.a\n\t\t     321      - \tcom.apple.b\n\t}\n\n\tunmanaged processes = {\n\t\t 5 - x\n\t}\n}")
        XCTAssertEqual(printed.map(\.label), ["com.apple.a", "com.apple.b"]); XCTAssertEqual(printed.map(\.pid), [nil, 321]); XCTAssertTrue(printed[0].isSystem)
        XCTAssertEqual(ToolOutput.disabled("disabled services = {\n\t\t\"a.b\" => disabled\n\t\t\"c\" => enabled\n\t\t\"d\" => true\n\t}"), ["a.b", "d"])
    }

    func testNumbers() {
        XCTAssertEqual(Amount.percent(0), "0%"); XCTAssertEqual(Amount.percent(0.123, digits: 1), "12.3%"); XCTAssertEqual(Amount.percent(1), "100%")
        XCTAssertEqual(Amount.bytes(512.0), "512 B"); XCTAssertEqual(Amount.bytes(UInt64(8_589_934_592)), "8.0 GB"); XCTAssertEqual(Amount.bytes(1_000_000.0), "977 KB")
        XCTAssertEqual(Amount.networkSpeed(1_250_000), "10.0 Mbps"); XCTAssertEqual(Amount.bits(100), "1 Kbps"); XCTAssertEqual(Amount.bits(250_000_000), "2.00 Gbps")
        XCTAssertEqual(Amount.time(93_784), "1:02:03:04"); XCTAssertEqual(Amount.time(5), "00:00:05")
        XCTAssertEqual(Amount.top([3, 180], least: 10), 200); XCTAssertEqual(Amount.top([], least: 100), 100); XCTAssertEqual(Amount.top([4100], least: 1), 5000)
        var u = ProgramUse(); u.cpu = 0.25
        XCTAssertEqual(Amount.heat(.cpu, u, memory: 1), 0.5); XCTAssertEqual(Amount.heat(.name, u, memory: 1), 0); XCTAssertEqual(Amount.heat(.disk, u, memory: 1), 0)
    }

    private func chip(_ name: String, _ numbers: [String: Int], levels: [String] = [], clocks: [Double] = []) -> Processor {
        Processor(text: { k in k == "machdep.cpu.brand_string" ? name : levels.indices.first { k == "hw.perflevel\($0).name" }.map { levels[$0] } }, number: { numbers[$0] }, clocks: clocks)
    }

    func testProcessor() {
        let m1 = chip("Apple M1", [
            "hw.optional.arm64": 1, "hw.cpufamily": 0x1b588bb3, "hw.nperflevels": 2, "hw.optional.neon": 1, "hw.optional.arm.FEAT_AES": 1,
            "hw.perflevel0.physicalcpu": 4, "hw.perflevel0.logicalcpu": 4, "hw.perflevel0.l1icachesize": 196608, "hw.perflevel0.l1dcachesize": 131072, "hw.perflevel0.l2cachesize": 12582912, "hw.perflevel0.cpusperl2": 4,
            "hw.perflevel1.physicalcpu": 4, "hw.perflevel1.logicalcpu": 4, "hw.perflevel1.l1icachesize": 131072, "hw.perflevel1.l1dcachesize": 65536, "hw.perflevel1.l2cachesize": 4194304, "hw.perflevel1.cpusperl2": 4,
        ], levels: ["Performance", "Efficiency"], clocks: [3_204_000_000, 2_064_000_000])
        XCTAssertEqual(m1.cores, 8); XCTAssertEqual(m1.technology, "5 nm"); XCTAssertEqual(m1.short, "M1")
        let f = m1.facts.map { "\($0.name)=\($0.value)" }
        for want in ["Name=Apple M1", "CPU 1=Performance", "  Microarchitecture=Firestorm", "  Max Frequency=3.204 GHz", "  L1i Size=192 KB (768 KB Total)", "  L2 Size=12 MB", "  Microarchitecture=Icestorm", "Features=NEON,AES"] { XCTAssertTrue(f.contains(want), want) }
        for look in Processor.Look.allCases {
            let widths = Set(m1.picture(look).map { $0.map(\.text.count).reduce(0, +) })
            XCTAssertEqual(widths.count, 1, "\(widths)")
        }
        for n in [20, 40, 80, 200] { XCTAssertFalse(m1.text(columns: n).isEmpty) }
        XCTAssertFalse(m1.text(columns: 30, colors: false).contains("┏"), "the picture leaves when it doesn't fit")

        let max = chip("Apple M4 Max", ["hw.optional.arm64": 1, "hw.cpufamily": 0x17d5b93a, "hw.nperflevels": 2, "hw.perflevel0.physicalcpu": 12, "hw.perflevel0.logicalcpu": 12, "hw.perflevel1.physicalcpu": 4, "hw.perflevel1.logicalcpu": 4], levels: ["Performance", "Efficiency"])
        XCTAssertEqual(max.technology, "3 nm"); XCTAssertEqual(max.family, "Brava"); XCTAssertFalse(max.facts.contains { $0.name.contains("Frequency") })

        let intel = chip("Intel(R) Core(TM) i7-9750H CPU @ 2.60GHz", ["hw.physicalcpu": 6, "hw.logicalcpu": 12, "hw.cpufrequency_max": 2_600_000_000, "hw.l3cachesize": 12582912, "hw.optional.avx2_0": 1])
        XCTAssertEqual(intel.kinds.count, 1); XCTAssertTrue(intel.facts.contains { $0.value == "6 cores (12 threads)" }); XCTAssertEqual(intel.features, ["AVX2"]); XCTAssertEqual(intel.technology, "")
        XCTAssertEqual(chip("", [:]).cores, 0)
    }
}
