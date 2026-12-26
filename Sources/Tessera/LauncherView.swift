import AppKit
import Combine
import SwiftUI
import TesseraCore

struct InstalledApp: Identifiable, Hashable, Sendable {
    var id: String { path }
    var name: String
    var path: String
}

struct LauncherResult: Identifiable {
    enum Icon { case file(String), symbol(String) }
    var id: String
    var name: String
    var detail: String
    var icon: Icon
    var run: @MainActor () -> Void
}

@MainActor
final class LauncherModel: ObservableObject {
    @Published var query = "" { didSet { if query != oldValue { refresh() } } }
    @Published private(set) var results: [LauncherResult] = []
    @Published var selected = 0
    /// Open apps come first in the grid. This many of the results are.
    @Published private(set) var openCount = 0
    var isOpen: (String) -> Bool = { _ in false }
    /// Brings an open app to where you are. Returns false when it isn't open.
    var focus: (String) -> Bool = { _ in false }

    var addTodo: (String) -> Void = { _ in }
    var findNotes: (String) -> [Notebook.Note] = { _ in [] }
    var openNote: (UUID) -> Void = { _ in }

    private var apps: [InstalledApp] = []
    private var commands: [(name: String, symbol: String, run: @MainActor () -> Void)] = []
    var close: () -> Void = {}

    /// How often each app was opened from here; the ones used most come first.
    private var uses: [String: Int] {
        get { UserDefaults.standard.dictionary(forKey: "launches") as? [String: Int] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: "launches") }
    }

    func setCommands(_ c: [(name: String, symbol: String, run: @MainActor () -> Void)]) { commands = c }

    /// How many apps are next to each other, for the arrow keys.
    var columns = LauncherView.columns

    func prepare() {
        columns = LauncherView.columns
        query = ""
        refresh()
        DispatchQueue.global(qos: .userInitiated).async {
            let found = Self.findApps()
            DispatchQueue.main.async { MainActor.assumeIsolated { if found != self.apps { self.apps = found; self.refresh() } } }
        }
    }

    nonisolated static func findApps() -> [InstalledApp] {
        let fm = FileManager.default
        var found: [String: InstalledApp] = [:]
        func scan(_ folder: String, depth: Int) {
            for item in (try? fm.contentsOfDirectory(atPath: folder)) ?? [] where !item.hasPrefix(".") {
                let path = folder + "/" + item
                if item.hasSuffix(".app") {
                    let shown = fm.displayName(atPath: path)
                    found[path] = InstalledApp(name: shown.hasSuffix(".app") ? String(shown.dropLast(4)) : shown, path: path)
                } else if depth > 0, !item.contains(".") || item.hasSuffix(".localized") {
                    var isFolder: ObjCBool = false
                    if fm.fileExists(atPath: path, isDirectory: &isFolder), isFolder.boolValue { scan(path, depth: depth - 1) }
                }
            }
        }
        for root in ["/Applications", "/System/Applications", NSHomeDirectory() + "/Applications"] { scan(root, depth: 2) }
        let finder = "/System/Library/CoreServices/Finder.app"
        found[finder] = InstalledApp(name: "Finder", path: finder)
        return found.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func result(_ app: InstalledApp) -> LauncherResult {
        LauncherResult(id: app.path, name: app.name, detail: L("App"), icon: .file(app.path)) { [weak self] in
            self?.uses[app.path, default: 0] += 1
            if self?.focus(app.path) == true { return }
            NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: app.path), configuration: NSWorkspace.OpenConfiguration())
        }
    }

    private func refresh() {
        selected = 0
        let q = query.trimmingCharacters(in: .whitespaces), counts = uses
        if q.isEmpty {
            let sorted = apps.sorted { (counts[$0.path] ?? 0) > (counts[$1.path] ?? 0) }, open = sorted.filter { isOpen($0.path) }
            results = (open + sorted.filter { !isOpen($0.path) }).map(result)
            openCount = open.count
            return
        }
        openCount = 0
        var out: [LauncherResult] = []
        // "+ call Ahmed" writes it down.
        if q.hasPrefix("+") {
            let text = q.dropFirst().trimmingCharacters(in: .whitespaces)
            if !text.isEmpty, Calculator.evaluate(q) == nil {
                results = [LauncherResult(id: "todo", name: text, detail: L("Press Return to add it to your to-dos"), icon: .symbol("plus.circle.fill")) { [weak self] in self?.addTodo(text) }]
                return
            }
        }
        if let value = Calculator.evaluate(q) {
            let text = Calculator.format(value)
            out.append(LauncherResult(id: "calc", name: text, detail: L("Press Return to copy"), icon: .symbol("equal.circle.fill")) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            })
        }
        var scored: [(score: Int, result: LauncherResult)] = []
        for app in apps {
            if let s = Fuzzy.score(q, app.name) { scored.append((s + min(counts[app.path] ?? 0, 20) * 3, result(app))) }
        }
        for c in commands {
            if let s = [Fuzzy.score(q, c.name), Strings.code == "en" ? nil : Fuzzy.score(q, L(c.name))].compactMap({ $0 }).max() {
                scored.append((s - 20, LauncherResult(id: "cmd." + c.name, name: L(c.name), detail: L("Command"), icon: .symbol(c.symbol), run: c.run)))
            }
        }
        out += scored.sorted { $0.score > $1.score }.prefix(24).map(\.result)
        if q.count > 1 {
            for n in findNotes(q).prefix(4) {
                out.append(LauncherResult(id: "note." + n.id.uuidString, name: n.title, detail: L("Note"), icon: .symbol("note.text")) { [weak self] in self?.openNote(n.id) })
            }
        }
        var web = URLComponents(string: "https://duckduckgo.com/")!
        web.queryItems = [URLQueryItem(name: "q", value: q)]
        if let url = web.url {
            out.append(LauncherResult(id: "web", name: L("Search the web for “%@”", q), detail: "DuckDuckGo", icon: .symbol("globe")) { NSWorkspace.shared.open(url) })
        }
        results = out
    }

    /// Sorts the grid again and stays on the app you were on.
    func openAppsChanged() {
        guard query.trimmingCharacters(in: .whitespaces).isEmpty, !results.isEmpty else { return }
        let on = results.indices.contains(selected) ? results[selected].id : nil
        refresh()
        selected = results.firstIndex { $0.id == on } ?? 0
    }

    func run(_ r: LauncherResult) { close(); r.run() }

    /// Returns true if the key was used.
    func key(_ event: NSEvent) -> Bool {
        let grid = query.trimmingCharacters(in: .whitespaces).isEmpty
        let step = grid ? columns : 1
        switch event.keyCode {
        case 53: close()
        case 36, 76: if results.indices.contains(selected) { run(results[selected]) }
        case 125: selected = min(selected + step, max(results.count - 1, 0))
        case 126: selected = max(selected - step, 0)
        case 124 where grid: selected = min(selected + 1, max(results.count - 1, 0))
        case 123 where grid: selected = max(selected - 1, 0)
        case 48: selected = results.isEmpty ? 0 : (selected + (event.modifierFlags.contains(.shift) ? results.count - 1 : 1)) % results.count
        default: return false
        }
        return true
    }
}

struct LauncherView: View {
    static let columns = 6
    @ObservedObject var launcher: LauncherModel
    @ObservedObject var model: ShellModel
    private var look: Look { model.look }
    private var showsGrid: Bool { launcher.query.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(look.dim)
                TextField("", text: $launcher.query, prompt: Text(L("Search apps, commands or the web")).foregroundColor(look.dim))
                    .textFieldStyle(.plain).autocorrectionDisabled()
            }
            .font(.system(size: 17)).padding(.horizontal, 18).padding(.vertical, 15)
            Divider().overlay(look.text.opacity(0.1))
            ScrollViewReader { proxy in
                ScrollView {
                    if showsGrid { grid } else { list }
                }
                .onChange(of: launcher.selected) { _, i in
                    if launcher.results.indices.contains(i) { proxy.scrollTo(launcher.results[i].id) }
                }
            }
            .frame(maxHeight: .infinity)
            Divider().overlay(look.text.opacity(0.1))
            footer
        }
        .foregroundStyle(look.text)
        .panel(look, radius: look.rounding + 6)
    }

    private var grid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: Self.columns), spacing: 6) {
            ForEach(Array(launcher.results.enumerated()), id: \.element.id) { i, r in
                HoverButton(look: look, radius: 12, selected: i == launcher.selected, help: r.name, action: { launcher.run(r) }) {
                    VStack(spacing: 6) {
                        icon(r, 46)
                        Text(r.name).font(.system(size: 11)).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 10).padding(.horizontal, 4)
                }
                .id(r.id)
            }
        }
        .padding(12)
    }

    private var list: some View {
        LazyVStack(spacing: 2) {
            ForEach(Array(launcher.results.enumerated()), id: \.element.id) { i, r in
                HoverButton(look: look, radius: 10, selected: i == launcher.selected, help: r.name, action: { launcher.run(r) }) {
                    HStack(spacing: 12) {
                        icon(r, 28)
                        Text(r.name).font(.system(size: 14)).lineLimit(1)
                        Spacer()
                        Text(r.detail).font(.system(size: 11)).foregroundStyle(look.dim)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 7)
                }
                .id(r.id)
            }
        }
        .padding(10)
    }

    @ViewBuilder
    private func icon(_ r: LauncherResult, _ size: CGFloat) -> some View {
        switch r.icon {
        case .file(let path): Image(nsImage: model.icon(path: path)).resizable().frame(width: size, height: size)
        case .symbol(let name): Image(systemName: name).font(.system(size: size * 0.6)).foregroundStyle(look.accent).frame(width: size, height: size)
        }
    }

    private var footer: some View {
        HStack(spacing: 4) {
            Text(NSFullUserName()).font(.system(size: 12, weight: .medium)).foregroundStyle(look.dim)
            Spacer()
            button("gearshape", "Settings") { model.perform(.settings) }
            button("lock", "Lock") { model.perform(.lock) }
            button("moon", "Sleep") { Power.sleep() }
            button("rectangle.portrait.and.arrow.right", "Log out") { Power.logOut() }
            button("arrow.clockwise", "Restart") { Power.restart() }
            button("power", "Shut down") { Power.shutDown() }
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
    }

    private func button(_ symbol: String, _ name: String, _ action: @escaping () -> Void) -> some View {
        HoverButton(look: look, help: name, action: { launcher.close(); action() }) {
            Image(systemName: symbol).font(.system(size: 14)).frame(width: 30, height: 28)
        }
    }
}
