import AppKit
import CoreGraphics
import Foundation
import NewDockKit
import SwiftUI
import TesseraCore
import TesseraProbe

/// What the Task Manager knows and can do. It only takes readings while its window is open.
@MainActor
final class TaskManagerModel: ObservableObject {
    enum Page: String, CaseIterable { case processes, performance, history, startup, users, details, services, settings }

    /// Something to decide before it happens.
    struct Question: Identifiable {
        let id = UUID()
        var title: String, text: String, yes: String, isDanger = true
        var run: @MainActor () -> Void
    }

    /// One line in a table. An app and its own process are two lines, so the depth counts too.
    struct Spot: Hashable { var key: RunningProgram.Key, depth: Int }

    /// The last minute of everything that has a graph.
    struct Past {
        static let length = 122
        var cpu: [Double] = [], kernel: [Double] = [], memory: [Double] = [], gpu: [Double] = [], render: [Double] = [], geometry: [Double] = [], busiest: [Double] = [], dedicated: [Double] = [], shared: [Double] = []
        var cores: [[Double]] = [], coreKernels: [[Double]] = []
        var active: [String: [Double]] = [:], read: [String: [Double]] = [:], written: [String: [Double]] = [:]
        var received: [String: [Double]] = [:], sent: [String: [Double]] = [:]

        private static func push(_ list: inout [Double], _ v: Double) { list.append(v); if list.count > length { list.removeFirst(list.count - length) } }

        mutating func add(_ r: MacReading) {
            Self.push(&cpu, r.cpu); Self.push(&kernel, r.kernel); Self.push(&memory, r.memory.share)
            if let g = r.gpu { Self.push(&gpu, g.load); Self.push(&render, g.render); Self.push(&geometry, g.geometry); Self.push(&busiest, r.uses.values.map(\.gpu).max() ?? 0) }
            if let g = r.graphics { Self.push(&shared, g.shared.share); if let own = g.dedicated { Self.push(&dedicated, own.share) } }
            if cores.count != r.cores.count { cores = r.cores.map { _ in [] }; coreKernels = cores }
            for i in r.cores.indices { Self.push(&cores[i], r.cores[i]); Self.push(&coreKernels[i], r.coreKernels[i]) }
            for d in r.disks { Self.push(&active[d.id, default: []], d.active); Self.push(&read[d.id, default: []], d.read); Self.push(&written[d.id, default: []], d.written) }
            for l in r.links { Self.push(&received[l.id, default: []], l.received); Self.push(&sent[l.id, default: []], l.sent) }
        }
    }

    let shell: ShellModel
    let startup = StartupModel()
    private let real: Processor
    var processor: Processor { real.renamed(flex.cpu) }
    var flex: Flex { Flex(shell.config) }
    /// The Windows look follows the theme only in light and dark.
    var look: Look { shell.config.text("dev:task_look") == "windows" ? .windows(light: shell.look.theme.isLight) : shell.look }
    var minimize: () -> Void = {}, zoom: () -> Void = {}

    @Published private(set) var reading: MacReading?
    @Published private(set) var past = Past()
    /// Counts the readings, so graphs know when to move.
    @Published private(set) var tick = 0
    @Published private(set) var rows: [ProgramRow] = []
    @Published private(set) var flat: [ProgramRow] = []
    @Published var page = Page.processes { didSet { if page != oldValue { selected = nil; before = [:]; arrange() } } }
    @Published var selected: Spot?
    @Published var open: Set<RunningProgram.Key> = []
    @Published var search = "" { didSet { before = [:]; arrange() } }
    @Published var graph = "cpu"
    @Published var showsCores = false
    @Published var showsKernel = false
    @Published var isWide = true
    @Published var question: Question?
    @Published var isRunning = false
    @Published private(set) var notice: String?
    @Published private(set) var ending: Set<RunningProgram.Key> = []
    @Published private(set) var goTo: Spot?
    @Published private(set) var sort: [Page: (column: ProgramColumn, descending: Bool)] = [:]
    @Published private(set) var columns: Set<ProgramColumn>
    var focusSearch: () -> Void = {}, leaveSearch: () -> Void = {}

    private let reader = MacReader()
    private var timer: Timer?, noticeID = 0, skips = true
    private var before: [RunningProgram.Key: Int] = [:]
    private var pointerMoved = Date.distantPast

    static let choices: [ProgramColumn] = [.status, .cpu, .memory, .disk, .network, .gpu, .power]

    init(_ shell: ShellModel, processor: Processor) {
        self.shell = shell
        real = processor
        let saved = UserDefaults.standard.stringArray(forKey: "taskColumns")?.compactMap(ProgramColumn.init)
        columns = Set(saved ?? [.status, .cpu, .memory, .disk, .network, .gpu])
    }

    // MARK: Readings

    var interval: Double {
        switch shell.config.text("dev:task_speed") { case "high": return 0.5; case "low": return 4; case "paused": return 0; default: return 1 }
    }

    /// A graph is a minute wide, however often it's read. Only the slow speed shows more.
    var steps: Double { interval == 0.5 ? 120 : 60 }

    /// The app or program that keeps the graphics busiest right now.
    var busiestOnGPU: (name: String, share: Double)? {
        guard let r = reading, let top = r.uses.max(by: { $0.value.gpu < $1.value.gpu }), top.value.gpu >= 0.005 else { return nil }
        let row = grouped.first { $0.program.pid == top.key || $0.children.contains { $0.program.pid == top.key } }
        return (row?.title ?? "PID \(top.key)", top.value.gpu)
    }

    /// Everything at a glance, as text.
    func copySummary() {
        guard let r = reading else { return }
        var lines = ["CPU: \(processor.name), \(Amount.percent(r.cpu))", "Memory: \(Amount.bytes(r.memory.used)) / \(Amount.bytes(r.memory.total)) (\(Amount.percent(r.memory.share)))"]
        for (i, d) in r.disks.enumerated() { lines.append("Disk \(i): \(d.model), \(Amount.bytes(d.size)), \(Amount.percent(d.active))") }
        for l in r.links { lines.append("\(l.isWiFi ? "Wi-Fi" : "Ethernet"): S \(Amount.bits(l.sent)), R \(Amount.bits(l.received))") }
        if let g = r.gpu { lines.append("GPU: \(g.model), \(Amount.percent(g.load))") }
        if flex.isOn { lines.append("(Flex is on: some names and amounts are made up)") }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
        say(L("Copied"))
    }

    func start() {
        stop()
        past = Past()
        skips = true
        refresh()
        // Shares are what happened between two readings, so the second one comes right after the first.
        after(0.35) { [weak self] in if self?.timer != nil || self?.interval == 0 { self?.refresh() } }
        if interval > 0 { timer = every(interval) { [weak self] in self?.refresh() } }
    }

    func stop() { timer?.invalidate(); timer = nil }
    var isStopped: Bool { timer == nil }

    func refresh() {
        var names: [Int32: String] = [:]
        for a in NSWorkspace.shared.runningApplications where a.activationPolicy == .regular && a.processIdentifier > 0 { names[a.processIdentifier] = a.localizedName ?? "" }
        reader.read(apps: Set(names.keys)) { r in
            DispatchQueue.main.async { MainActor.assumeIsolated { self.take(r, names) } }
        }
    }

    private var plain: MacReading?, lastFlex = Flex()

    /// The same reading with the hardware you'd like to have.
    private func flexed(_ r: MacReading) -> MacReading {
        let f = flex
        guard f.isOn else { return r }
        var r = r
        r.memory.total = f.memory(r.memory.total)
        if !f.gpu.isEmpty { r.gpu?.model = f.gpu }
        if let i = r.disks.firstIndex(where: { !$0.removable }) {
            if !f.disk.isEmpty { r.disks[i].model = f.disk }
            r.disks[i].size = f.diskSize(r.disks[i].size)
        }
        return r
    }

    func flexChanged() {
        let f = flex
        guard f != lastFlex else { return }
        lastFlex = f
        guard let p = plain, let old = reading else { return }
        let new = flexed(p)
        // What's in use stays the same, so its share of the new amount is another one.
        if new.memory.total > 0, old.memory.total != new.memory.total {
            let k = Double(old.memory.total) / Double(new.memory.total)
            past.memory = past.memory.map { min($0 * k, 1) }
        }
        if old.graphics?.dedicated?.total != new.graphics?.dedicated?.total || old.graphics?.shared.total != new.graphics?.shared.total { past.dedicated = []; past.shared = [] }
        withAnimation(FrameMotion.move) { reading = new }
    }

    private func take(_ found: MacReading, _ names: [Int32: String]) {
        plain = found
        lastFlex = flex
        let r = flexed(found)
        tick += 1
        // The first one has nothing to compare with, or something from long ago.
        if skips { skips = false } else { past.add(r) }
        reading = r
        ending.formIntersection(Set(r.programs.map(\.key)))
        grouped = ProgramTable.rows(r.programs, uses: r.uses, apps: names)
        arrange()
        if let s = selected, !r.programs.contains(where: { $0.key == s.key }) { selected = nil }
    }

    private var grouped: [ProgramRow] = []
    var isGrouped: Bool { shell.config.bool("dev:task_groups") }

    func order(_ p: Page) -> (column: ProgramColumn, descending: Bool) { sort[p] ?? (p == .details || p == .processes ? (.name, false) : (.cpu, true)) }

    func sort(by c: ProgramColumn) {
        let now = order(page)
        sort[page] = (c, now.column == c ? !now.descending : c.startsDescending)
        before = [:]
        arrange()
    }

    /// Lines don't change places while the pointer moves over them. Otherwise you'd end the wrong program.
    func pointerIsMoving() { pointerMoved = Date() }

    private func arrange() {
        guard let r = reading else { return }
        let o = order(page), names = r.users
        func ready(_ all: [ProgramRow]) -> [ProgramRow] {
            let sorted = ProgramTable.sorted(ProgramTable.search(all, search), by: o.column, descending: o.descending) { names[$0] ?? "\($0)" }
            guard Date().timeIntervalSince(pointerMoved) < 1.5, !before.isEmpty else { return sorted }
            return sorted.enumerated().sorted { a, b in
                let x = before[a.element.id] ?? 100_000 + a.offset, y = before[b.element.id] ?? 100_000 + b.offset
                return x < y
            }.map(\.element)
        }
        switch page {
        case .processes, .history: rows = ready(grouped)
        case .details: flat = ready(ProgramTable.flat(r.programs, uses: r.uses))
        case .users: rows = grouped
        default: break
        }
        let shown = page == .details ? flat : rows
        before = Dictionary(shown.enumerated().map { ($0.element.id, $0.offset) }) { a, _ in a }
    }

    /// What the lists show from top to bottom. The titles of the groups are lines too.
    struct Shown: Identifiable { var id: Spot, row: ProgramRow?, title = "" }

    var shown: [Shown] {
        if page == .details { return flat.map { Shown(id: Spot(key: $0.id, depth: 0), row: $0) } }
        var out: [Shown] = []
        for g in groups {
            if let k = g.kind {
                let n = "\(g.rows.count)", name = k == .app ? L("Apps (%@)", n) : k == .background ? L("Background processes (%@)", n) : L("macOS processes (%@)", n)
                out.append(Shown(id: Spot(key: RunningProgram.Key(pid: Int32(-1 - k.rawValue), started: 0), depth: -1), row: nil, title: name))
            }
            for r in g.rows {
                out.append(Shown(id: Spot(key: r.id, depth: 0), row: r))
                if open.contains(r.id), r.children.count > 1 { out += r.children.map { Shown(id: Spot(key: $0.id, depth: 1), row: $0) } }
            }
        }
        return out
    }

    /// The groups of the process list, or one without a name when it isn't grouped.
    var groups: [(kind: ProgramRow.Kind?, rows: [ProgramRow])] {
        guard isGrouped, search.trimmingCharacters(in: .whitespaces).isEmpty else { return [(nil, rows)] }
        return ProgramRow.Kind.allCases.map { k in (k, rows.filter { $0.kind == k }) }.filter { !$0.1.isEmpty }
    }

    func toggle(_ c: ProgramColumn) {
        if columns.contains(c) { columns.remove(c) } else { columns.insert(c) }
        UserDefaults.standard.set(columns.map(\.rawValue), forKey: "taskColumns")
    }

    func use(_ p: RunningProgram) -> ProgramUse { reading?.uses[p.pid] ?? ProgramUse() }
    func user(_ p: RunningProgram) -> String { reading?.users[p.user] ?? "\(p.user)" }

    func status(_ p: RunningProgram) -> String {
        if ending.contains(p.key) { return "Ending…" }
        if reading?.frozen.contains(p.pid) == true { return "Not responding" }
        if p.state == .suspended { return "Suspended" }
        return p.isEfficient ? "Efficiency mode" : ""
    }

    // MARK: What can be done

    /// What the selected line stands for: an app with its helpers, or one process.
    var selection: ProgramRow? {
        guard let s = selected else { return nil }
        if page == .details { return flat.first { $0.id == s.key } }
        if s.depth == 0 { return rows.first { $0.id == s.key } }
        for r in rows { if let c = r.children.first(where: { $0.id == s.key }) { return c } }
        return nil
    }

    func say(_ text: String) {
        noticeID += 1
        let id = noticeID
        withAnimation(FrameMotion.move) { notice = text }
        after(6) { [weak self] in if self?.noticeID == id { withAnimation(FrameMotion.move) { self?.notice = nil } } }
    }

    private func ask(_ title: String, _ text: String, _ yes: String, _ run: @escaping @MainActor () -> Void) {
        withAnimation(FrameMotion.move) { question = Question(title: title, text: text, yes: yes, run: run) }
    }
    func answer(_ yes: Bool) {
        let q = question
        withAnimation(FrameMotion.move) { question = nil }
        if yes { q?.run() }
    }

    private static let vital = ["loginwindow", "WindowServer", "launchd", "kernel_task", "logd", "opendirectoryd"]
    private func isVital(_ p: RunningProgram) -> Bool { p.pid <= 1 || Self.vital.contains(p.name) }

    /// Finder and the Dock come back by themselves, like Explorer does on Windows.
    func comesBack(_ r: ProgramRow) -> Bool { ["/System/Library/CoreServices/Finder.app", "/System/Library/CoreServices/Dock.app"].contains(ProgramTable.bundle(r.program.path) ?? "") }

    private func refused(_ p: RunningProgram, _ error: Int32) {
        switch error {
        case ESRCH: break
        case EPERM, EACCES: say(L("“%@” belongs to the system or to somebody else. Tessera never asks for your password, so it can't change it.", p.name))
        default: say(L("That didn't work: %@", String(cString: strerror(error))))
        }
    }

    /// Asks an app to quit, so it can still save. Everything else gets the usual signal to stop.
    func end(_ row: ProgramRow) {
        let p = row.program
        if p.name == "loginwindow" {
            ask(L("End “%@”?", row.title), L("This logs you out at once. Everything that isn't saved is lost."), "End task") { [weak self] in self?.stop([p], force: false) }
            return
        }
        if isVital(p) { say(L("“%@” keeps the Mac running, so it can't be ended.", row.title)); return }
        if p.pid == getpid() {
            ask(L("Quit Tessera?"), L("This window belongs to it and closes too. Your windows go back to where macOS puts them."), "Quit Tessera") { NSApp.terminate(nil) }
            return
        }
        if comesBack(row) { stop([p], force: false); return }
        if page == .details {
            ask(L("End “%@”?", row.title), L("If an open program uses it, that one closes too and what isn't saved is lost."), "End task") { [weak self] in self?.quit(row, single: true) }
        } else { quit(row, single: selected?.depth == 1) }
    }

    private func quit(_ row: ProgramRow, single: Bool) {
        let p = row.program
        if let app = NSRunningApplication(processIdentifier: p.pid), app.activationPolicy == .regular, p.state != .suspended {
            app.terminate()
            ending.insert(p.key)
        } else { stop(single || row.children.isEmpty ? [p] : row.children.map(\.program), force: false) }
        // Closing takes a moment, and an app may be asking whether to save.
        after(5) { [weak self] in
            guard let self, self.ending.contains(p.key), self.question == nil else { return }
            self.ending.remove(p.key)
            self.ask(L("“%@” is still open", row.title), L("It may be asking you to save something. Forcing it closes it at once, and what isn't saved is lost."), "Force to end") { [weak self] in self?.force(row) }
        }
    }

    func force(_ row: ProgramRow) {
        guard !isVital(row.program), row.program.pid != getpid() else { return }
        stop([row.program], force: true)
    }

    func askForce(_ row: ProgramRow) {
        guard !isVital(row.program), row.program.pid != getpid() else { end(row); return }
        ask(L("Force “%@” to end?", row.title), L("It closes at once, and what isn't saved is lost."), "Force to end") { [weak self] in self?.force(row) }
    }

    func askTree(_ row: ProgramRow) {
        let all = ProgramTable.tree(row.program.pid, in: reading?.programs ?? [])
        guard !isVital(row.program), !all.contains(where: { $0.pid == getpid() }) else { end(row); return }
        ask(L("End “%@” and everything it started?", row.title), L("Programs: %@. What isn't saved in them is lost.", "\(all.count)"), "End process tree") { [weak self] in self?.stop(all, force: false) }
    }

    private func stop(_ all: [RunningProgram], force: Bool) {
        for p in all where !isVital(p) || p.name == "loginwindow" {
            guard p.pid != getpid() else { continue }
            let error = tprobe_signal(p.pid, p.started, force ? SIGKILL : SIGTERM)
            // A program that's suspended only hears it once it goes on.
            if error == 0 { ending.insert(p.key); if p.state == .suspended { _ = tprobe_signal(p.pid, p.started, SIGCONT) } } else { refused(p, error) }
        }
        after(0.4) { [weak self] in self?.refresh() }
    }

    func suspend(_ row: ProgramRow) {
        let p = row.program, goesOn = p.state == .suspended
        // Without these you couldn't click "Resume" any more.
        guard goesOn || !(isVital(p) || p.pid == getpid() || comesBack(row)) else { say(L("“%@” keeps the Mac running, so it can't be suspended.", row.title)); return }
        let error = tprobe_signal(p.pid, p.started, goesOn ? SIGCONT : SIGSTOP)
        if error != 0 { refused(p, error) }
        after(0.2) { [weak self] in self?.refresh() }
    }

    func isEfficient(_ row: ProgramRow) -> Bool { row.program.isEfficient }
    func setEfficient(_ row: ProgramRow) {
        let on = !isEfficient(row), all = selected?.depth == 0 && page != .details && !row.children.isEmpty ? row.children.map(\.program) : [row.program]
        for p in all where p.pid != getpid() {
            let error = tprobe_set_background(p.pid, p.started, on ? 1 : 0)
            if error != 0 { refused(p, error); break }
        }
        after(0.2) { [weak self] in self?.refresh() }
    }

    func setPriority(_ p: RunningProgram, _ nice: Int32) {
        let error = tprobe_set_nice(p.pid, p.started, nice)
        if error == EACCES || (error == EPERM && p.isOpen) { say(L("macOS only lets a priority go down. It's back to normal once the program is started again.")) } else if error != 0 { refused(p, error) }
    }

    func showDetails(_ row: ProgramRow) {
        search = ""
        page = .details
        let s = Spot(key: row.program.key, depth: 0)
        selected = s
        goTo = s
        after(0.3) { [weak self] in self?.goTo = nil }
    }

    func showFile(_ p: RunningProgram) {
        guard !p.path.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: ProgramTable.bundle(p.path) ?? p.path)])
    }

    func searchOnline(_ p: RunningProgram) {
        var c = URLComponents(string: "https://duckduckgo.com/")
        c?.queryItems = [URLQueryItem(name: "q", value: "macOS process " + p.name)]
        if let u = c?.url { NSWorkspace.shared.open(u) }
    }

    // MARK: The menus

    func menu(_ row: ProgramRow, depth: Int) -> [MenuEntry] {
        select(Spot(key: row.id, depth: depth))
        let p = row.program, mine = p.isOpen && !isVital(p)
        var out: [MenuEntry] = []
        if depth == 0, row.children.count > 1, page == .processes { out.append(MenuEntry(open.contains(row.id) ? "Collapse" : "Expand", symbol: open.contains(row.id) ? "chevron.up" : "chevron.down") { [weak self] in self?.expand(row) }) }
        out.append(MenuEntry(comesBack(row) ? "Restart" : "End task", symbol: comesBack(row) ? "arrow.clockwise" : "xmark.circle") { [weak self] in self?.end(row) })
        if mine, !comesBack(row) { out.append(MenuEntry("Force to end", symbol: "bolt.circle") { [weak self] in self?.askForce(row) }) }
        if page == .details {
            out.append(MenuEntry("End process tree", symbol: "point.3.connected.trianglepath.dotted") { [weak self] in self?.askTree(row) })
            if mine {
                let nice = tprobe_nice(p.pid)
                func level(_ name: String, _ n: Int32, _ on: Bool) -> MenuEntry { MenuEntry(name, on: on) { [weak self] in self?.setPriority(p, n) } }
                out.append(MenuEntry("Set priority", symbol: "arrow.up.arrow.down", children: [level("Normal", 0, nice <= 0), level("Below normal", 5, nice > 0 && nice <= 9), level("Low", 15, nice > 9)]))
            }
        }
        if mine {
            out.append(MenuEntry("Efficiency mode", symbol: "leaf", on: isEfficient(row)) { [weak self] in self?.setEfficient(row) })
            out.append(MenuEntry(p.state == .suspended ? "Resume" : "Suspend", symbol: p.state == .suspended ? "play" : "pause") { [weak self] in self?.suspend(row) })
        }
        out.append(.separator)
        if page != .details { out.append(MenuEntry("Go to details", symbol: "list.bullet.rectangle") { [weak self] in self?.showDetails(row) }) }
        if !p.path.isEmpty { out.append(MenuEntry("Open file location", symbol: "folder") { [weak self] in self?.showFile(p) }) }
        out.append(MenuEntry("Search online", symbol: "magnifyingglass") { [weak self] in self?.searchOnline(p) })
        out.append(MenuEntry("Copy", symbol: "doc.on.doc") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString([p.name, "PID \(p.pid)", p.path].filter { !$0.isEmpty }.joined(separator: "\n"), forType: .string)
        })
        return out
    }

    var columnMenu: [MenuEntry] { [.header("Columns")] + Self.choices.map { c in MenuEntry(TaskPages.name(c), on: columns.contains(c)) { [weak self] in self?.toggle(c) } } }

    var viewMenu: [MenuEntry] {
        let grouped = isGrouped, compact = shell.config.bool("dev:task_compact"), parents = rows.filter { $0.children.count > 1 }.map(\.id)
        return [
            MenuEntry("Group by type", symbol: "square.stack", on: grouped) { [weak self] in self?.shell.setOption("dev:task_groups", grouped ? "false" : "true") },
            MenuEntry("Compact lines", symbol: "list.dash", on: compact) { [weak self] in self?.shell.setOption("dev:task_compact", compact ? "false" : "true") },
            .separator,
            MenuEntry("Expand all", symbol: "chevron.down") { [weak self] in withAnimation(FrameMotion.move) { self?.open = Set(parents) } },
            MenuEntry("Collapse all", symbol: "chevron.up") { [weak self] in withAnimation(FrameMotion.move) { self?.open = [] } },
        ] + [.separator] + columnMenu
    }

    func expand(_ row: ProgramRow) {
        guard row.children.count > 1 else { return }
        withAnimation(FrameMotion.move) { if open.contains(row.id) { open.remove(row.id) } else { open.insert(row.id) } }
    }

    // MARK: Keyboard

    private var lines: [Spot] { [.processes, .details].contains(page) ? shown.filter { $0.row != nil }.map(\.id) : [] }

    func select(_ s: Spot) { selected = s; leaveSearch() }

    /// true when it was for the Task Manager.
    func key(_ e: NSEvent) -> Bool {
        if e.modifierFlags.contains(.command) {
            guard e.charactersIgnoringModifiers == "f" else { return false }
            focusSearch()
            return true
        }
        if question != nil {
            if e.keyCode == 53 { answer(false); return true }
            if e.keyCode == 36 { answer(true); return true }
            return false
        }
        if isRunning { if e.keyCode == 53 { withAnimation(FrameMotion.move) { isRunning = false }; return true }; return false }
        switch e.keyCode {
        case 125, 126:
            let all = lines
            guard !all.isEmpty else { return false }
            let step = e.keyCode == 125 ? 1 : -1, now = selected.flatMap { all.firstIndex(of: $0) }
            let next = all[min(max((now ?? (step > 0 ? -1 : all.count)) + step, 0), all.count - 1)]
            selected = next
            goTo = next
            return true
        case 123, 124:
            guard let r = selection, selected?.depth == 0, r.children.count > 1, open.contains(r.id) != (e.keyCode == 124) else { return false }
            expand(r)
            return true
        case 51, 117:
            guard let r = selection else { return false }
            end(r)
            return true
        case 53: if selected != nil { selected = nil; return true }; return false
        default: return false
        }
    }

    // MARK: Run new task

    /// An app's name, a folder, a file or an address. Commands belong in the terminal.
    func run(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        let path = (t as NSString).expandingTildeInPath
        func done() { withAnimation(FrameMotion.move) { isRunning = false }; after(1) { [weak self] in self?.refresh() } }
        if path.hasPrefix("/") {
            guard FileManager.default.fileExists(atPath: path), NSWorkspace.shared.open(URL(fileURLWithPath: path)) else { say(L("Can't find “%@”. Check the name and try again.", t)); return }
            done()
        } else if t.contains("://") {
            guard let u = URL(string: t), NSWorkspace.shared.open(u) else { say(L("Can't find “%@”. Check the name and try again.", t)); return }
            done()
        } else {
            DispatchQueue.global(qos: .userInitiated).async {
                let opened = Shell.works("/usr/bin/open", ["-a", t])
                DispatchQueue.main.async { MainActor.assumeIsolated {
                    if opened { withAnimation(FrameMotion.move) { self.isRunning = false }; after(1) { [weak self] in self?.refresh() }; return }
                    if t.contains("."), !t.contains(" "), let u = URL(string: "https://" + t) { NSWorkspace.shared.open(u); withAnimation(FrameMotion.move) { self.isRunning = false } }
                    else { self.say(L("Can't find “%@”. Check the name and try again.", t)) }
                } }
            }
        }
    }

    func browse() {
        let p = NSOpenPanel()
        p.directoryURL = URL(fileURLWithPath: "/Applications")
        p.allowsMultipleSelection = false
        p.canChooseDirectories = true
        guard p.runModal() == .OK, let u = p.url else { return }
        NSWorkspace.shared.open(u)
        withAnimation(FrameMotion.move) { isRunning = false }
    }
}

/// What starts with the Mac, and the services behind it.
@MainActor
final class StartupModel: ObservableObject {
    struct Item: Identifiable, Sendable, Equatable {
        enum Origin: Sendable { case loginItem, mine, everyone }
        var id: String, name: String, path: String, origin: Origin, isOn = true, staysOn = false
    }

    @Published private(set) var items: [Item] = []
    @Published private(set) var services: [ToolOutput.Service] = []
    @Published private(set) var isLoading = false
    @Published var selected: String?
    private static let queue = DispatchQueue(label: "dev.tessera.startup", qos: .userInitiated)
    private nonisolated static var domain: String { "gui/\(getuid())" }

    func load() {
        guard !isLoading else { return }
        isLoading = true
        Self.queue.async {
            let all = Self.agents() + Self.loginItems()
            DispatchQueue.main.async { MainActor.assumeIsolated {
                self.items = all.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                self.isLoading = false
            } }
        }
    }

    func loadServices() {
        Self.queue.async {
            let mine = ToolOutput.launchctlList(Shell.tool("/bin/launchctl", ["list"])), system = ToolOutput.launchctlPrint(Shell.tool("/bin/launchctl", ["print", "system"]))
            let all = (mine + system).sorted { $0.label.localizedStandardCompare($1.label) == .orderedAscending }
            DispatchQueue.main.async { MainActor.assumeIsolated { if self.services != all { self.services = all } } }
        }
    }

    private nonisolated static func agents() -> [Item] {
        let off = ToolOutput.disabled(Shell.tool("/bin/launchctl", ["print-disabled", domain]))
        var out: [Item] = []
        for (folder, origin) in [(NSHomeDirectory() + "/Library/LaunchAgents", Item.Origin.mine), ("/Library/LaunchAgents", .everyone)] {
            for file in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [] where file.hasSuffix(".plist") {
                guard let data = FileManager.default.contents(atPath: folder + "/" + file), let d = (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String: Any],
                      let label = d["Label"] as? String, !out.contains(where: { $0.id == label }) else { continue }
                let stays = d["KeepAlive"] != nil && (d["KeepAlive"] as? Bool) != false
                // The others only start when something asks for them.
                guard stays || d["RunAtLoad"] as? Bool == true else { continue }
                let path = d["Program"] as? String ?? (d["ProgramArguments"] as? [String])?.first ?? ""
                let app = ProgramTable.bundle(path).map { (($0 as NSString).lastPathComponent as NSString).deletingPathExtension }
                out.append(Item(id: label, name: app ?? label, path: path, origin: origin, isOn: !off.contains(label), staysOn: stays))
            }
        }
        return out
    }

    private nonisolated static func loginItems() -> [Item] {
        let script = ["tell application \"System Events\"", "set found to \"\"", "repeat with i in login items", "set found to found & name of i & tab & path of i & linefeed", "end repeat", "return found", "end tell"]
        return Shell.tool("/usr/bin/osascript", script.flatMap { ["-e", $0] }).split(separator: "\n").compactMap { line in
            let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            return f.count == 2 && !f[0].isEmpty ? Item(id: "login:" + f[1] + f[0], name: f[0], path: f[1], origin: .loginItem) : nil
        }
    }

    /// Counts from the next login on. Apps in the login items can only be changed in System Settings.
    func toggle(_ item: Item, _ say: @escaping @MainActor (String) -> Void) {
        guard item.origin != .loginItem else { Self.openLoginItems(); return }
        let target = Self.domain + "/" + item.id
        Self.queue.async {
            let worked = Shell.works("/bin/launchctl", [item.isOn ? "disable" : "enable", target])
            DispatchQueue.main.async { MainActor.assumeIsolated {
                if worked { say(item.isOn ? L("“%@” won't start with the Mac any more. It keeps running until then.", item.name) : L("“%@” starts with the Mac again.", item.name)) } else { say(L("That didn't work: %@", item.name)) }
                self.load()
            } }
        }
    }

    static func openLoginItems() { if let u = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") { NSWorkspace.shared.open(u) } }

    enum Change { case start, stop, restart }
    func change(_ s: ToolOutput.Service, _ c: Change, _ say: @escaping @MainActor (String) -> Void) {
        guard !s.isSystem else { return }
        let target = Self.domain + "/" + s.label, words: [String]
        switch c {
        case .start: words = ["kickstart", target]
        case .stop: words = ["kill", "SIGTERM", target]
        case .restart: words = ["kickstart", "-k", target]
        }
        Self.queue.async {
            let worked = Shell.works("/bin/launchctl", words)
            DispatchQueue.main.async { MainActor.assumeIsolated {
                if !worked { say(L("That didn't work: %@", s.label)) }
                self.loadServices()
            } }
        }
    }
}
