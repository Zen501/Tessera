import Foundation

/// One program that's running, as macOS counts it. The numbers grow from the moment it started.
public struct RunningProgram: Sendable, Equatable {
    public enum State: Sendable { case running, suspended, ended }

    /// A pid is used again once its program is gone. Together with the start it isn't.
    public struct Key: Hashable, Sendable {
        public var pid: Int32, started: Int64
        public init(pid: Int32, started: Int64) { self.pid = pid; self.started = started }
    }

    public var pid: Int32, parent: Int32, owner: Int32
    public var user: UInt32
    public var name: String, path: String
    public var state = State.running
    public var isIntel = false, isEfficient = false
    /// false for other people's programs: macOS only tells their processor time and memory.
    public var isOpen = true
    public var threads = 0
    public var started: Int64 = 0
    /// Seconds.
    public var cpuTime = 0.0, gpuTime = 0.0
    /// Bytes.
    public var memory: UInt64 = 0, read: UInt64 = 0, written: UInt64 = 0
    /// Joules.
    public var energy = 0.0

    public init(pid: Int32, parent: Int32 = 1, owner: Int32 = 0, user: UInt32 = 501, name: String, path: String = "") {
        self.pid = pid; self.parent = parent; self.owner = owner; self.user = user; self.name = name; self.path = path
    }

    public var key: Key { Key(pid: pid, started: started) }
}

/// What a program uses right now, or several together.
public struct ProgramUse: Sendable, Equatable {
    /// 0...1 of the whole Mac.
    public var cpu = 0.0, gpu = 0.0
    public var memory: UInt64 = 0
    /// Bytes a second.
    public var disk = 0.0, network = 0.0
    /// Watts.
    public var power = 0.0
    public init() {}
    public static func + (a: ProgramUse, b: ProgramUse) -> ProgramUse {
        var c = a
        c.cpu += b.cpu; c.gpu += b.gpu; c.memory += b.memory; c.disk += b.disk; c.network += b.network; c.power += b.power
        return c
    }
}

/// Turns numbers that only grow into what's used per second.
public struct ProgramMeter: Sendable {
    private var last: [RunningProgram.Key: RunningProgram] = [:]
    private var at: Double?
    public init() {}

    /// `network` is already per second, by pid. The first reading has nothing to compare with, so everything but memory is 0.
    public mutating func read(_ all: [RunningProgram], at now: Double, cores: Int, network: [Int32: Double] = [:]) -> [Int32: ProgramUse] {
        let time = at.map { now - $0 } ?? 0
        var out: [Int32: ProgramUse] = [:]
        out.reserveCapacity(all.count)
        for p in all {
            var u = ProgramUse()
            u.memory = p.memory
            u.network = network[p.pid] ?? 0
            if time > 0.05, let l = last[p.key] {
                u.cpu = min(max(p.cpuTime - l.cpuTime, 0) / time / Double(max(cores, 1)), 1)
                u.gpu = min(max(p.gpuTime - l.gpuTime, 0) / time, 1)
                u.power = max(p.energy - l.energy, 0) / time
                func grown(_ a: UInt64, _ b: UInt64) -> Double { a > b ? Double(a - b) : 0 }
                u.disk = (grown(p.read, l.read) + grown(p.written, l.written)) / time
            }
            out[p.pid] = u
        }
        last = Dictionary(all.map { ($0.key, $0) }) { a, _ in a }
        at = now
        return out
    }
}

/// A line in the list of programs. An app has its helpers below it, and its numbers include theirs.
public struct ProgramRow: Identifiable, Sendable, Equatable {
    public enum Kind: Int, Sendable, CaseIterable { case app, background, system }
    public var program: RunningProgram
    public var kind: Kind
    public var title: String
    public var use: ProgramUse
    public var children: [ProgramRow] = []
    public var id: RunningProgram.Key { program.key }

    /// This one and everything below it.
    public var all: [RunningProgram] { [program] + children.flatMap(\.all) }
    public init(program: RunningProgram, kind: Kind, title: String, use: ProgramUse, children: [ProgramRow] = []) {
        self.program = program; self.kind = kind; self.title = title; self.use = use; self.children = children
    }
}

public enum ProgramColumn: String, Sendable, CaseIterable {
    case name, pid, status, user, cpu, memory, disk, network, gpu, power, threads, kind
    /// Numbers are most useful with the biggest first.
    public var startsDescending: Bool { ![.name, .pid, .status, .user, .kind].contains(self) }
}

public enum ProgramTable {
    /// The outermost app a file is in: a browser's helpers are apps inside the browser.
    public static func bundle(_ path: String) -> String? {
        guard let r = path.range(of: ".app/") else { return nil }
        return String(path[..<r.lowerBound]) + ".app"
    }

    public static func isSystem(_ p: RunningProgram) -> Bool {
        if p.path.isEmpty { return p.pid <= 1 || p.user < 500 }
        if p.path.hasPrefix("/usr/local/") { return false }
        return ["/System/", "/usr/", "/sbin/", "/bin/", "/Library/Apple/"].contains { p.path.hasPrefix($0) }
    }

    /// `apps` are the ones with windows and a Dock icon, with the names people know them by.
    public static func rows(_ all: [RunningProgram], uses: [Int32: ProgramUse], apps: [Int32: String]) -> [ProgramRow] {
        let known = Dictionary(all.map { ($0.pid, $0) }) { a, _ in a }
        var home: [String: Int32] = [:]
        for p in all where apps[p.pid] != nil { if let b = bundle(p.path), home[b] == nil { home[b] = p.pid } }
        // Helpers of something without a Dock icon still belong together: the program itself leads, or else the oldest.
        for p in all.sorted(by: { ($0.started, $0.pid) < ($1.started, $1.pid) }) {
            guard let b = bundle(p.path), home[b] == nil || (apps[home[b]!] == nil && !isMain(known[home[b]!]!.path, b) && isMain(p.path, b)) else { continue }
            home[b] = p.pid
        }

        func root(_ p: RunningProgram) -> Int32 {
            if apps[p.pid] != nil { return p.pid }
            if p.owner != p.pid, apps[p.owner] != nil { return p.owner }
            // Whatever an app started is the app's, however deep.
            var up = p.parent, steps = 0
            while let q = known[up], up > 1, steps < 32 {
                if apps[up] != nil { return up }
                up = q.parent
                steps += 1
            }
            return bundle(p.path).flatMap { home[$0] } ?? p.pid
        }

        var below: [Int32: [RunningProgram]] = [:], roots: [RunningProgram] = []
        for p in all {
            let r = root(p)
            if r == p.pid { roots.append(p) } else { below[r, default: []].append(p) }
        }
        return roots.map { p in
            let kind: ProgramRow.Kind = apps[p.pid] != nil ? .app : isSystem(p) ? .system : .background
            let own = uses[p.pid] ?? ProgramUse(), helpers = below[p.pid] ?? []
            var row = ProgramRow(program: p, kind: kind, title: apps[p.pid] ?? p.name, use: own)
            guard !helpers.isEmpty else { return row }
            row.children = ([p] + helpers).map { ProgramRow(program: $0, kind: kind, title: $0.name, use: uses[$0.pid] ?? ProgramUse()) }
            row.use = helpers.reduce(own) { $0 + (uses[$1.pid] ?? ProgramUse()) }
            return row
        }
    }

    private static func isMain(_ path: String, _ bundle: String) -> Bool { path.hasPrefix(bundle + "/Contents/MacOS/") }

    /// Every program on a line of its own.
    public static func flat(_ all: [RunningProgram], uses: [Int32: ProgramUse]) -> [ProgramRow] {
        all.map { ProgramRow(program: $0, kind: isSystem($0) ? .system : .background, title: $0.name, use: uses[$0.pid] ?? ProgramUse()) }
    }

    /// Lines that are equal keep their place, so the list doesn't jump every second.
    public static func sorted(_ rows: [ProgramRow], by column: ProgramColumn, descending: Bool, user: @escaping (UInt32) -> String = { "\($0)" }) -> [ProgramRow] {
        func names(_ a: ProgramRow, _ b: ProgramRow) -> Bool {
            let o = a.title.localizedStandardCompare(b.title)
            return o == .orderedSame ? a.program.pid < b.program.pid : o == .orderedAscending
        }
        func order<T: Comparable>(_ value: @escaping (ProgramRow) -> T) -> (ProgramRow, ProgramRow) -> Bool {
            { let x = value($0), y = value($1); return x == y ? names($0, $1) : descending ? x > y : x < y }
        }
        // What the screen rounds to the same number counts as the same.
        func steps(_ v: Double, _ step: Double) -> Int { Int((v / step).rounded()) }
        let before: (ProgramRow, ProgramRow) -> Bool
        switch column {
        case .name: before = descending ? { names($1, $0) } : names
        case .pid: before = order { $0.program.pid }
        case .status: before = order { $0.program.state == .suspended ? 0 : $0.program.isEfficient ? 1 : 2 }
        case .user: before = order { user($0.program.user) }
        case .cpu: before = order { steps($0.use.cpu, 0.001) }
        case .memory: before = order { Int($0.use.memory / 104_858) }
        case .disk: before = order { steps($0.use.disk, 52_429) }
        case .network: before = order { steps($0.use.network, 6_250) }
        case .gpu: before = order { steps($0.use.gpu, 0.001) }
        case .power: before = order { steps($0.use.power, 0.01) }
        case .threads: before = order { $0.program.threads }
        case .kind: before = order { $0.program.isIntel ? 1 : 0 }
        }
        return rows.sorted(by: before).map { r in
            guard r.children.count > 1 else { return r }
            var r = r
            r.children.sort(by: before)
            return r
        }
    }

    /// Finds by name, file name or the exact pid. An app stays when one of its helpers fits.
    public static func search(_ rows: [ProgramRow], _ text: String) -> [ProgramRow] {
        let q = text.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return rows }
        func fits(_ r: ProgramRow) -> Bool {
            String(r.program.pid) == q || r.title.localizedCaseInsensitiveContains(q) || r.program.name.localizedCaseInsensitiveContains(q)
        }
        return rows.compactMap { r in
            if fits(r) { return r }
            var r = r
            r.children = r.children.filter(fits)
            return r.children.isEmpty ? nil : r
        }
    }

    /// This program and all it started, the last ones first, so nothing gets restarted by what's above it.
    public static func tree(_ pid: Int32, in all: [RunningProgram]) -> [RunningProgram] {
        let below = Dictionary(grouping: all) { $0.parent }
        var out: [RunningProgram] = [], seen: Set<Int32> = []
        func visit(_ p: RunningProgram) {
            guard p.pid > 1, seen.insert(p.pid).inserted else { return }
            for c in below[p.pid] ?? [] { visit(c) }
            out.append(p)
        }
        if let p = all.first(where: { $0.pid == pid }) { visit(p) }
        return out
    }
}

/// Reads what Apple's own tools print.
public enum ToolOutput {
    /// `ps -axo pid=,rss=,time=`: processor time and memory, also of programs that aren't yours.
    public static func ps(_ text: String) -> [Int32: (memory: UInt64, cpuTime: Double)] {
        var out: [Int32: (memory: UInt64, cpuTime: Double)] = [:]
        for line in text.split(separator: "\n") {
            let f = line.split(separator: " ", omittingEmptySubsequences: true)
            guard f.count == 3, let pid = Int32(f[0]), let kilobytes = UInt64(f[1]), let time = seconds(f[2]) else { continue }
            out[pid] = (kilobytes * 1024, time)
        }
        return out
    }

    /// "83:07.42", "1:02:03", or "2-01:02:03" with days.
    static func seconds(_ text: Substring) -> Double? {
        var rest = text, days = 0.0
        if let dash = rest.firstIndex(of: "-") { guard let d = Double(rest[..<dash]) else { return nil }; days = d; rest = rest[rest.index(after: dash)...] }
        var total = 0.0
        for part in rest.split(separator: ":", omittingEmptySubsequences: false) {
            guard let v = Double(part), v >= 0 else { return nil }
            total = total * 60 + v
        }
        return total + days * 86400
    }

    /// `nettop -P -x -L 1`: a table with commas, and "name.pid" at the start of each line. Bytes so far.
    public static func nettop(_ text: String) -> [Int32: (received: UInt64, sent: UInt64)] {
        var out: [Int32: (received: UInt64, sent: UInt64)] = [:], columns: (name: Int, received: Int, sent: Int)?
        for line in text.split(separator: "\n") {
            let f = line.split(separator: ",", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            if let i = f.firstIndex(of: "bytes_in"), let o = f.firstIndex(of: "bytes_out") {
                // The column with the names has no title. With times on, the time comes before it.
                columns = (max(min(i, o) - 1, 0), i, o)
                if let first = f.firstIndex(of: ""), first < i { columns?.name = first }
                continue
            }
            guard let c = columns, f.count > max(c.name, c.received, c.sent), let dot = f[c.name].lastIndex(of: "."), let pid = Int32(f[c.name][f[c.name].index(after: dot)...]),
                  let received = UInt64(f[c.received]), let sent = UInt64(f[c.sent]) else { continue }
            let old = out[pid] ?? (0, 0)
            out[pid] = (old.received + received, old.sent + sent)
        }
        return out
    }

    public struct Service: Identifiable, Sendable, Equatable {
        public var label: String, pid: Int32?, isSystem: Bool
        public var id: String { (isSystem ? "system/" : "") + label }
        public init(label: String, pid: Int32?, isSystem: Bool) { self.label = label; self.pid = pid; self.isSystem = isSystem }
    }

    /// `launchctl list`: pid, last status, label.
    public static func launchctlList(_ text: String) -> [Service] {
        text.split(separator: "\n").dropFirst().compactMap { line in
            let f = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard f.count == 3, !f[2].isEmpty, !isApp(f[2]) else { return nil }
            return Service(label: String(f[2]), pid: Int32(f[0]), isSystem: false)
        }
    }

    /// The `services = {` part of `launchctl print system`.
    public static func launchctlPrint(_ text: String) -> [Service] {
        var out: [Service] = [], inside = false
        for line in text.split(separator: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t == "services = {" { inside = true; continue }
            if inside, t == "}" { break }
            guard inside else { continue }
            let f = t.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard f.count == 3, let pid = Int32(f[0]), !isApp(f[2]) else { continue }
            out.append(Service(label: String(f[2]), pid: pid > 0 ? pid : nil, isSystem: true))
        }
        return out
    }

    /// Opened apps are listed among the services too.
    private static func isApp(_ label: Substring) -> Bool { label.hasPrefix("application.") || label.hasPrefix("[") }

    /// `launchctl print-disabled gui/501`: "label" => disabled, or true in older versions.
    public static func disabled(_ text: String) -> Set<String> {
        var out: Set<String> = []
        for line in text.split(separator: "\n") {
            let f = line.components(separatedBy: "=>")
            guard f.count == 2, ["disabled", "true"].contains(f[1].trimmingCharacters(in: CharacterSet(charactersIn: " \t,;"))) else { continue }
            out.insert(f[0].trimmingCharacters(in: CharacterSet(charactersIn: " \t\"")))
        }
        return out
    }
}

/// Numbers the way people read them.
public enum Amount {
    public static func percent(_ v: Double, digits: Int = 0) -> String { v < 0.0005 ? "0%" : String(format: "%.\(digits)f%%", v * 100) }

    public static func bytes(_ v: Double) -> String {
        let units = ["B", "KB", "MB", "GB", "TB", "PB"]
        var v = max(v, 0), i = 0
        while v >= 1000, i < units.count - 1 { v /= 1024; i += 1 }
        return (i == 0 || v >= 100 ? String(format: "%.0f ", v) : String(format: "%.1f ", v)) + units[i]
    }
    public static func bytes(_ v: UInt64) -> String { bytes(Double(v)) }
    /// Always megabytes, so a column can be compared at a glance.
    public static func megabytes(_ v: UInt64) -> String { String(format: "%.1f MB", Double(v) / 1_048_576) }
    public static func diskSpeed(_ v: Double) -> String { v < 52_429 ? "0 MB/s" : String(format: "%.1f MB/s", v / 1_048_576) }
    /// Networks count in bits.
    public static func networkSpeed(_ v: Double) -> String { v < 6_250 ? "0 Mbps" : String(format: "%.1f Mbps", v * 8 / 1_000_000) }
    public static func bits(_ v: Double) -> String {
        let b = max(v, 0) * 8
        return b < 1_000_000 ? String(format: "%.0f Kbps", b / 1000) : b < 1_000_000_000 ? String(format: "%.1f Mbps", b / 1_000_000) : String(format: "%.2f Gbps", b / 1_000_000_000)
    }
    public static func clock(_ hz: Double) -> String { hz > 0 ? String(format: "%.2f GHz", hz / 1_000_000_000) : "" }
    /// 2:03:04:05 is two days, three hours and so on.
    public static func time(_ seconds: Double) -> String {
        let s = Int(max(seconds, 0)), days = s / 86400
        return (days > 0 ? "\(days):" : "") + String(format: "%02d:%02d:%02d", s / 3600 % 24, s / 60 % 60, s % 60)
    }
    public static func power(_ watts: Double) -> String { watts < 0.05 ? "Very low" : watts < 0.4 ? "Low" : watts < 1.5 ? "Moderate" : watts < 5 ? "High" : "Very high" }

    /// How strongly a cell is tinted, 0...1. Small amounts already show, like on a heat map.
    public static func heat(_ column: ProgramColumn, _ u: ProgramUse, memory total: UInt64) -> Double {
        let v: Double
        switch column {
        case .cpu: v = u.cpu
        case .gpu: v = u.gpu
        case .memory: v = total > 0 ? Double(u.memory) / Double(total) * 2 : 0
        case .disk: v = u.disk < 52_429 ? 0 : u.disk / 200_000_000
        case .network: v = u.network < 6_250 ? 0 : u.network / 25_000_000
        case .power: v = u.power < 0.05 ? 0 : u.power / 12
        default: return 0
        }
        return v < 0.0005 ? 0 : min(v.squareRoot(), 1)
    }

    /// The top of a graph: the next round number above everything in it.
    public static func top(_ values: [Double], least: Double) -> Double {
        let most = max(values.max() ?? 0, least)
        var step = 1.0
        while step * 10 <= most { step *= 10 }
        for m in [1.0, 2, 5, 10] where step * m >= most { return step * m }
        return most
    }
}
