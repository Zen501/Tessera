import AppKit
import ApplicationServices
import CoreWLAN
import Foundation
import TesseraCore
import TesseraProbe

/// Everything the Task Manager shows, read at one moment.
struct MacReading: Sendable {
    struct Disk: Sendable, Identifiable { var id = "", model = "", medium = "", size: UInt64 = 0, removable = false, active = 0.0, read = 0.0, written = 0.0, answer = 0.0 }
    struct Link: Sendable, Identifiable { var id = "", isWiFi = false, received = 0.0, sent = 0.0, speed: UInt64 = 0, four = "", six = "" }
    struct GPU: Sendable { var model = "", cores = 0, load = 0.0, render = 0.0, geometry = 0.0, used: UInt64 = 0, allocated: UInt64 = 0 }
    struct Memory: Sendable {
        var total: UInt64 = 0, app: UInt64 = 0, wired: UInt64 = 0, compressed: UInt64 = 0, cached: UInt64 = 0, free: UInt64 = 0, swapUsed: UInt64 = 0, swapTotal: UInt64 = 0, pressure = 1
        var used: UInt64 { app + wired + compressed }
        var parts: MemoryParts { MemoryParts(total: total, used: used, cached: cached) }
        var share: Double { total > 0 ? min(Double(used) / Double(total), 1) : 0 }
    }

    var programs: [RunningProgram] = []
    var uses: [Int32: ProgramUse] = [:]
    var received: [Int32: UInt64] = [:]
    var users: [UInt32: String] = [:]
    var cpu = 0.0, kernel = 0.0
    var cores: [Double] = [], coreKernels: [Double] = []
    /// Hz that the cores really ran at. 0 until something has run.
    var clock = 0.0
    var threads = 0, files = 0
    var memory = Memory()
    var disks: [Disk] = []
    var links: [Link] = []
    var gpu: GPU?
    var frozen: Set<Int32> = []

    var graphics: GraphicsMemory? { gpu.map { GraphicsMemory(card: $0.model, used: $0.used, memory: memory.total) } }
    var diskActive: Double { disks.map(\.active).max() ?? 0 }
    /// How full the busiest connection is, when its speed is known.
    var networkShare: Double { links.map { $0.speed > 0 ? ($0.received + $0.sent) * 8 / Double($0.speed) : 0 }.max().map { min($0, 1) } ?? 0 }
}

/// Reads all of it away from the main thread. Readings compare with the one before, so there's one reader per window.
final class MacReader: @unchecked Sendable {
    private let queue = DispatchQueue(label: "dev.tessera.tasks", qos: .userInitiated)
    private let networkQueue = DispatchQueue(label: "dev.tessera.tasks.network", qos: .utility)
    private let appQueue = DispatchQueue(label: "dev.tessera.tasks.apps", qos: .utility)
    private let lock = NSLock()

    // Only used on `queue`.
    private var meter = ProgramMeter()
    private var paths: [RunningProgram.Key: String] = [:], owners: [RunningProgram.Key: Int32] = [:], names: [UInt32: String] = [:]
    private var lastCores: [tprobe_core] = [], lastDisks: [String: tprobe_disk] = [:], lastLinks: [String: tprobe_link] = [:]
    private var lastWork: [RunningProgram.Key: (cycles: UInt64, time: UInt64)] = [:]
    private var at = 0.0, clock = 0.0, count = 0
    private var buffer = [tprobe_process](repeating: tprobe_process(), count: 8192)
    private lazy var wifi: Set<String> = Set((CWWiFiClient.shared().interfaces() ?? []).compactMap(\.interfaceName))

    // Shared between the queues, behind `lock`.
    private var isBusy = false, askingNetwork = false, askingApps = false
    private var traffic: (rates: [Int32: Double], total: [Int32: UInt64]) = ([:], [:])
    private var lastTraffic: (all: [Int32: (received: UInt64, sent: UInt64)], at: Double)?
    private var frozen: Set<Int32> = [], misses: [Int32: Int] = [:], answered: Set<Int32> = []

    private func locked<T>(_ body: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return body() }
    private static func text<T>(_ letters: T) -> String { withUnsafeBytes(of: letters) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) } }
    private static var now: Double { ProcessInfo.processInfo.systemUptime }

    /// `apps` are the ones with a Dock icon. A reading that's asked for while one is still going on is left out.
    func read(apps: Set<Int32>, _ done: @escaping @Sendable (MacReading) -> Void) {
        guard locked({ if isBusy { return false }; isBusy = true; return true }) else { return }
        askNetwork()
        askApps(apps)
        queue.async { [self] in
            let r = reading()
            locked { isBusy = false }
            done(r)
        }
    }

    private func reading() -> MacReading {
        var r = MacReading()
        let now = Self.now, passed = at > 0 ? now - at : 0
        at = now
        count += 1

        readCores(&r)
        programs(&r, now)
        var threads: Int32 = 0, files: Int32 = 0
        tprobe_counts(&threads, &files)
        r.threads = Int(threads); r.files = Int(files)

        var m = tprobe_memory()
        if tprobe_read_memory(&m) == 1 {
            r.memory = .init(total: m.total, app: m.app, wired: m.wired, compressed: m.compressed, cached: m.cached, free: m.free, swapUsed: m.swap_used, swapTotal: m.swap_total, pressure: Int(m.pressure))
        }
        disks(&r, passed)
        links(&r, passed)
        var g = tprobe_gpu()
        if tprobe_read_gpu(&g) == 1 { r.gpu = .init(model: Self.text(g.model), cores: Int(g.cores), load: min(g.load, 1), render: min(g.render, 1), geometry: min(g.geometry, 1), used: g.used, allocated: g.allocated) }
        (r.received, r.frozen) = locked { (traffic.total, frozen) }
        return r
    }

    private func readCores(_ r: inout MacReading) {
        var cores = [tprobe_core](repeating: tprobe_core(), count: 256)
        let found = Int(tprobe_cores(&cores, 256))
        cores.removeLast(cores.count - found)
        defer { lastCores = cores }
        guard cores.count == lastCores.count else { r.cores = cores.map { _ in 0 }; r.coreKernels = r.cores; return }
        var busyAll = 0.0, kernelAll = 0.0, all = 0.0
        for (a, b) in zip(cores, lastCores) {
            // The counters start again at 0 once they're full.
            let user = Double(a.user &- b.user) + Double(a.nice &- b.nice), system = Double(a.system &- b.system), idle = Double(a.idle &- b.idle)
            let total = max(user + system + idle, 1)
            r.cores.append((user + system) / total)
            r.coreKernels.append(system / total)
            busyAll += user + system; kernelAll += system; all += total
        }
        r.cpu = all > 0 ? busyAll / all : 0
        r.kernel = all > 0 ? kernelAll / all : 0
    }

    private func programs(_ r: inout MacReading, _ now: Double) {
        let n = Int(tprobe_processes(&buffer, Int32(buffer.count)))
        // macOS lets only `ps` look at other people's programs.
        let others = ToolOutput.ps(Shell.tool("/bin/ps", ["-axo", "pid=,rss=,time="]))
        var uses = [tprobe_gpu_use](repeating: tprobe_gpu_use(), count: 512)
        let users = Int(tprobe_gpu_uses(&uses, 512))
        let gpu = Dictionary(uses.prefix(users).map { ($0.pid, Double($0.time) / 1e9) }) { a, _ in a }
        var keys: Set<RunningProgram.Key> = [], work: [RunningProgram.Key: (cycles: UInt64, time: UInt64)] = [:]
        var cycles = 0.0, time = 0.0
        r.programs.reserveCapacity(n)
        for i in 0..<n {
            let c = buffer[i]
            guard c.state != 2 else { continue }
            var p = RunningProgram(pid: c.pid, parent: c.parent, user: c.user, name: Self.text(c.name))
            p.started = c.started
            p.state = c.state == 1 ? .suspended : .running
            p.isIntel = c.translated != 0
            p.isEfficient = c.background != 0
            p.isOpen = c.open != 0
            p.threads = Int(c.threads)
            if p.isOpen {
                p.cpuTime = Double(c.cpu) / 1e9
                p.memory = c.memory; p.read = c.read; p.written = c.written
                p.energy = Double(c.energy) / 1e9
                work[p.key] = (c.cycles, c.cpu)
                if let l = lastWork[p.key], c.cycles > l.cycles, c.cpu > l.time { cycles += Double(c.cycles - l.cycles); time += Double(c.cpu - l.time) }
            } else if let o = others[p.pid] { p.cpuTime = o.cpuTime; p.memory = o.memory }
            p.gpuTime = gpu[p.pid] ?? 0
            keys.insert(p.key)
            if paths[p.key] == nil {
                var path = [CChar](repeating: 0, count: 4096)
                paths[p.key] = tprobe_path(p.pid, &path, 4096) > 0 ? String(cString: path) : ""
                owners[p.key] = tprobe_owner(p.pid)
            }
            p.path = paths[p.key] ?? ""
            p.owner = owners[p.key] ?? 0
            // The system only keeps the first letters of a name. The file has all of it.
            if !p.path.isEmpty { p.name = (p.path as NSString).lastPathComponent }
            if names[p.user] == nil {
                var name = [CChar](repeating: 0, count: 128)
                names[p.user] = tprobe_user(p.user, &name, 128) > 0 ? String(cString: name) : "\(p.user)"
            }
            r.programs.append(p)
        }
        paths = paths.filter { keys.contains($0.key) }
        owners = owners.filter { keys.contains($0.key) }
        lastWork = work
        // With hardly anything running there's nothing to measure, so the last speed stays.
        if time > 3_000_000 { clock = cycles / time * 1e9 }
        r.clock = clock
        r.users = names
        r.uses = meter.read(r.programs, at: now, cores: max(r.cores.count, 1), network: locked { traffic.rates })
    }

    private func disks(_ r: inout MacReading, _ passed: Double) {
        var all = [tprobe_disk](repeating: tprobe_disk(), count: 16)
        let found = Int(tprobe_disks(&all, 16))
        for d in all.prefix(found) {
            var x = MacReading.Disk(id: Self.text(d.id), model: Self.text(d.model), medium: Self.text(d.medium), size: d.size, removable: d.removable != 0)
            if passed > 0, let l = lastDisks[x.id], d.read >= l.read, d.written >= l.written, d.busy >= l.busy, d.operations >= l.operations {
                x.read = Double(d.read - l.read) / passed
                x.written = Double(d.written - l.written) / passed
                x.active = min(Double(d.busy - l.busy) / 1e9 / passed, 1)
                x.answer = d.operations > l.operations ? Double(d.busy - l.busy) / 1e6 / Double(d.operations - l.operations) : 0
            }
            lastDisks[x.id] = d
            r.disks.append(x)
        }
        r.disks.sort { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
    }

    private func links(_ r: inout MacReading, _ passed: Double) {
        var all = [tprobe_link](repeating: tprobe_link(), count: 64)
        let found = Int(tprobe_links(&all, 64))
        for l in all.prefix(found) {
            let name = Self.text(l.name)
            guard name.hasPrefix("en"), l.up != 0 else { continue }
            var address = [CChar](repeating: 0, count: 64)
            let four = tprobe_address(name, 0, &address, 64) > 0 ? String(cString: address) : ""
            let six = tprobe_address(name, 1, &address, 64) > 0 ? String(cString: address) : ""
            defer { lastLinks[name] = l }
            // Many Macs have ports that are "up" with nothing on the other end.
            guard !four.isEmpty || !six.isEmpty else { continue }
            var x = MacReading.Link(id: name, isWiFi: wifi.contains(name), speed: l.speed, four: four, six: six)
            if passed > 0, let last = lastLinks[name], l.received >= last.received, l.sent >= last.sent {
                x.received = Double(l.received - last.received) / passed
                x.sent = Double(l.sent - last.sent) / passed
            }
            r.links.append(x)
        }
    }

    /// Only Apple's `nettop` knows which program sends how much. It takes a moment, so it runs next to everything else.
    private func askNetwork() {
        guard locked({ if askingNetwork { return false }; askingNetwork = true; return true }) else { return }
        networkQueue.async { [self] in
            let all = ToolOutput.nettop(Shell.tool("/usr/bin/nettop", ["-P", "-x", "-n", "-L", "1", "-J", "bytes_in,bytes_out"])), now = Self.now
            var rates: [Int32: Double] = [:]
            if let last = lastTraffic, now > last.at {
                for (pid, b) in all {
                    guard let a = last.all[pid], b.received >= a.received, b.sent >= a.sent else { continue }
                    rates[pid] = Double(b.received - a.received + b.sent - a.sent) / (now - last.at)
                }
            }
            lastTraffic = (all, now)
            locked { traffic = (rates, all.mapValues { $0.received + $0.sent }); askingNetwork = false }
        }
    }

    /// An app that doesn't answer a simple question twice in a row hangs. Some never answer; those are left alone.
    private func askApps(_ apps: Set<Int32>) {
        guard AXIsProcessTrusted(), locked({ if askingApps { return false }; askingApps = true; return true }) else { return }
        appQueue.async { [self] in
            for pid in apps where pid != getpid() {
                let app = AXUIElementCreateApplication(pid)
                AXUIElementSetMessagingTimeout(app, 1)
                var role: CFTypeRef?
                let result = AXUIElementCopyAttributeValue(app, "AXRole" as CFString, &role)
                locked {
                    if result == .cannotComplete { misses[pid, default: 0] += 1 } else { misses[pid] = 0; answered.insert(pid) }
                }
            }
            locked {
                frozen = Set(misses.filter { $0.value >= 2 && apps.contains($0.key) && answered.contains($0.key) }.keys)
                misses = misses.filter { apps.contains($0.key) }
                answered.formIntersection(apps)
            }
            Thread.sleep(forTimeInterval: 3)
            locked { askingApps = false }
        }
    }
}
