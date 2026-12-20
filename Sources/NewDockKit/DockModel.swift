import AppKit

/// Stable key for comparing app bundle URLs.
func appKey(_ url: URL) -> String {
    url.standardizedFileURL.resolvingSymlinksInPath().path
}

func appName(_ url: URL) -> String {
    FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
}

/// An app on the taskbar (pinned and/or running).
struct DockItem: Identifiable, Equatable {
    let url: URL
    var isRunning: Bool
    var isPinned: Bool
    var id: String { appKey(url) }
    var name: String { appName(url) }
}

/// A Finder folder shortcut in the Start menu.
struct PlaceEntry: Identifiable {
    let url: URL
    let name: String
    let symbol: String
    var id: String { url.path }
}

/// An installed app shown in the Start menu.
struct AppEntry: Identifiable {
    let url: URL
    let name: String
    var id: String { appKey(url) }
    init(url: URL) { self.url = url; self.name = appName(url) }
}

enum PowerAction { case sleep, restart, shutDown, logOut }
enum StartPage { case home, allApps }
enum AllAppsSort: String { case name, recent }

@MainActor
final class DockModel: ObservableObject {
    // Taskbar
    @Published private(set) var items: [DockItem] = []
    @Published private(set) var activeID: String?

    // Start menu
    @Published private(set) var apps: [AppEntry] = []
    @Published var searchText = "" { didSet { scheduleFileSearch() } }
    @Published private(set) var fileResults: [URL] = []
    private var searchTask: Task<Void, Never>?

    /// Finder shortcuts shown in Start
    let places: [PlaceEntry] = {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        return [
            PlaceEntry(url: home, name: "Home", symbol: "house.fill"),
            PlaceEntry(url: home.appendingPathComponent("Desktop"), name: "Desktop", symbol: "menubar.dock.rectangle"),
            PlaceEntry(url: home.appendingPathComponent("Documents"), name: "Documents", symbol: "doc.fill"),
            PlaceEntry(url: home.appendingPathComponent("Downloads"), name: "Downloads", symbol: "arrow.down.circle.fill"),
            PlaceEntry(url: URL(fileURLWithPath: "/Applications"), name: "Applications", symbol: "square.grid.3x3.fill"),
            PlaceEntry(url: home.appendingPathComponent("Pictures"), name: "Pictures", symbol: "photo.fill"),
        ]
    }()

    var pinnedApps: [AppEntry] { pinned.map { AppEntry(url: $0) } }

    // UI state (kept here instead of @State so it builds with Command Line Tools only)
    @Published var hoveredID: String?
    @Published var bouncingID: String?

    // Start menu navigation
    @Published var startPage: StartPage = .home
    @Published var allAppsSort: AllAppsSort =
        AllAppsSort(rawValue: UserDefaults.standard.string(forKey: "AllAppsSort") ?? "") ?? .name {
        didSet { UserDefaults.standard.set(allAppsSort.rawValue, forKey: "AllAppsSort") }
    }

    /// When each app was last used (saved, so "Recent" survives restarts).
    @Published private(set) var recentUse: [String: Double] =
        (UserDefaults.standard.dictionary(forKey: "RecentApps") as? [String: Double]) ?? [:]

    var onToggleStart: (@MainActor () -> Void)?
    var onOpenSettings: (@MainActor () -> Void)?
    var onToggleQuickSettings: (@MainActor () -> Void)?
    var onToggleMonitor: (@MainActor () -> Void)?

    private var pinned: [URL]
    private var observers: [NSObjectProtocol] = []
    private var iconCache: [String: NSImage] = [:]
    private let defaultsKey = "PinnedApps"

    private static let defaultApps = [
        "/System/Library/CoreServices/Finder.app",
        "/Applications/Safari.app",
        "/System/Applications/Mail.app",
        "/System/Applications/Messages.app",
        "/System/Applications/Music.app",
        "/System/Applications/Notes.app",
        "/System/Applications/Utilities/Terminal.app",
        "/System/Applications/System Settings.app",
    ]

    init() {
        if let saved = UserDefaults.standard.stringArray(forKey: defaultsKey) {
            pinned = saved.map { URL(fileURLWithPath: $0) }
        } else {
            pinned = Self.defaultApps
                .map { URL(fileURLWithPath: $0) }
                .filter { FileManager.default.fileExists(atPath: $0.path) }
        }

        let nc = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification,
                     NSWorkspace.didTerminateApplicationNotification,
                     NSWorkspace.didActivateApplicationNotification] {
            observers.append(nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.refresh() }
            })
        }
        refresh()
        scanApps()
    }

    // MARK: Taskbar list

    /// Where open apps go: the one you're using on the right, on the left, or in launch order.
    var runningOrder: TaskbarSettings.RunningOrder = .recentRight {
        didSet { if oldValue != runningOrder { refresh() } }
    }
    private var lastUsed: [String: Date] = [:]

    func refresh() {
        let running = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && $0.processIdentifier != ProcessInfo.processInfo.processIdentifier
        }
        let runningKeys = Set(running.compactMap { $0.bundleURL.map(appKey) })

        let front = NSWorkspace.shared.frontmostApplication?.bundleURL.map(appKey)
        if let front, front != activeID || lastUsed[front] == nil {
            lastUsed[front] = Date()
            if front != appKey(Bundle.main.bundleURL) { rememberUse(front) }
        }
        if front != activeID { activeID = front }

        // Pinned apps keep their place
        var result = pinned.map {
            DockItem(url: $0, isRunning: runningKeys.contains(appKey($0)), isPinned: true)
        }
        let pinnedKeys = Set(result.map(\.id))

        // Open (unpinned) apps
        var seen = Set<String>()
        var others: [(item: DockItem, launched: Date, used: Date)] = []
        for app in running {
            guard let url = app.bundleURL else { continue }
            let key = appKey(url)
            guard !pinnedKeys.contains(key), seen.insert(key).inserted else { continue }
            let launched = app.launchDate ?? .distantPast
            others.append((DockItem(url: url, isRunning: true, isPinned: false), launched, lastUsed[key] ?? launched))
        }
        switch runningOrder {
        case .recentRight: others.sort { $0.used < $1.used }        // app in use → far right
        case .recentLeft:  others.sort { $0.used > $1.used }        // app in use → first (left)
        case .launchOrder: others.sort { $0.launched < $1.launched } // first opened → left
        }
        result += others.map(\.item)
        if HostSpace.openFirst { result = result.filter(\.isRunning) + result.filter { !$0.isRunning } }

        if result != items { items = result }
    }

    private func rememberUse(_ key: String) {
        recentUse[key] = Date().timeIntervalSince1970
        if recentUse.count > 60 {   // keep the list small
            let keep = recentUse.sorted { $0.value > $1.value }.prefix(40)
            recentUse = Dictionary(uniqueKeysWithValues: keep.map { ($0.key, $0.value) })
        }
        UserDefaults.standard.set(recentUse, forKey: "RecentApps")
    }

    func lastUsedDate(_ url: URL) -> Date? {
        recentUse[appKey(url)].map { Date(timeIntervalSince1970: $0) }
    }

    /// Apps you used most recently first (newest → oldest).
    var recentApps: [AppEntry] {
        recentUse.sorted { $0.value > $1.value }
            .map { URL(fileURLWithPath: $0.key) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
            .prefix(8)
            .map { AppEntry(url: $0) }
    }

    /// All apps, A–Z or most recently used first.
    var sortedApps: [AppEntry] {
        guard allAppsSort == .recent else { return apps }
        return apps.sorted {
            let a = recentUse[$0.id] ?? 0, b = recentUse[$1.id] ?? 0
            return a != b ? a > b : $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    func icon(for url: URL) -> NSImage {
        let key = appKey(url)
        if let cached = iconCache[key] { return cached }
        let img = NSWorkspace.shared.icon(forFile: url.path)
        iconCache[key] = img
        return img
    }

    func setHover(_ id: String, _ isHovering: Bool) {
        if isHovering { hoveredID = id }
        else if hoveredID == id { hoveredID = nil }
    }

    // MARK: Actions

    /// Windows behaviour: clicking the app that's in front minimizes (hides) it.
    func click(_ item: DockItem) {
        if item.isRunning, item.id == activeID, let app = runningApp(item.id) {
            app.hide()
        } else {
            launch(item.url)
        }
    }

    func launch(_ url: URL) {
        // An open app comes to you instead of taking you to its workspace.
        if let app = runningApp(appKey(url)), HostSpace.focus?(app.processIdentifier) == true { return }
        NSWorkspace.shared.openApplication(at: url, configuration: .init()) { _, error in
            if let error { NSLog("NewDock open error: \(error)") }
        }
    }

    /// Opens a file or folder (folders open in Finder).
    func openFile(_ url: URL) { NSWorkspace.shared.open(url) }

    func quit(_ item: DockItem) { AppExit.quit(runningApp(item.id)) }
    func forceQuit(_ item: DockItem) { runningApp(item.id)?.forceTerminate() }
    func closeWindows(_ item: DockItem) { if let app = runningApp(item.id) { HostSpace.closeWindows?(app.processIdentifier) } }
    func addToDesktop(_ item: DockItem) { addToDesktop?(item.url) }

    func showDesktop() {
        for app in NSWorkspace.shared.runningApplications
        where app.activationPolicy == .regular && app.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            app.hide()
        }
    }

    func togglePin(_ item: DockItem) {
        if item.isPinned {
            pinned.removeAll { appKey($0) == item.id }
        } else {
            pinned.append(item.url)
        }
        save()
        refresh()
    }

    /// Pins apps (or moves already-pinned ones). With `before`, they go in front of that icon.
    func pin(_ urls: [URL], before targetID: String? = nil) {
        for url in urls where url.pathExtension == "app" {
            let key = appKey(url)
            if key == targetID { continue }   // dropped on itself
            pinned.removeAll { appKey($0) == key }
            if let targetID, let i = pinned.firstIndex(where: { appKey($0) == targetID }) {
                pinned.insert(url, at: i)
            } else {
                pinned.append(url)
            }
        }
        save()
        refresh()
    }

    func isPinned(_ url: URL) -> Bool { pinned.contains { appKey($0) == appKey(url) } }

    func power(_ action: PowerAction) {
        switch action {
        case .sleep:    runShell("pmset sleepnow")
        case .restart:  runShell("osascript -e 'tell application \"loginwindow\" to «event aevtrrst»'")
        case .shutDown: runShell("osascript -e 'tell application \"loginwindow\" to «event aevtrsdn»'")
        case .logOut:   runShell("osascript -e 'tell application \"loginwindow\" to «event aevtrlgo»'")
        }
    }

    func runningApp(_ id: String) -> NSRunningApplication? {
        NSWorkspace.shared.runningApplications.first { $0.bundleURL.map(appKey) == id }
    }

    private func save() {
        UserDefaults.standard.set(pinned.map(\.path), forKey: defaultsKey)
    }

    // MARK: Start menu

    func scanApps() {
        let fm = FileManager.default
        let dirs = ["/Applications", "/Applications/Utilities", "/System/Applications",
                    "/System/Applications/Utilities", NSHomeDirectory() + "/Applications"]
        var found: [String: URL] = [:]
        for dir in dirs {
            let base = URL(fileURLWithPath: dir)
            guard let contents = try? fm.contentsOfDirectory(at: base, includingPropertiesForKeys: [.isDirectoryKey],
                                                             options: [.skipsHiddenFiles]) else { continue }
            for url in contents {
                if url.pathExtension == "app" {
                    found[appKey(url)] = url
                } else if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                    // one level of sub-folders (e.g. /Applications/Adobe …/)
                    let inner = (try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil,
                                                             options: [.skipsHiddenFiles])) ?? []
                    for app in inner where app.pathExtension == "app" { found[appKey(app)] = app }
                }
            }
        }
        let finder = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")
        found[appKey(finder)] = finder

        apps = found.values.map { AppEntry(url: $0) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var filteredPlaces: [PlaceEntry] {
        let q = searchText.trimmingCharacters(in: .whitespaces)
        return q.isEmpty ? places : places.filter { $0.name.localizedCaseInsensitiveContains(q) }
    }

    /// Searches files in your home folder with Spotlight (mdfind), a moment after you stop typing.
    private func scheduleFileSearch() {
        searchTask?.cancel()
        let q = searchText.trimmingCharacters(in: .whitespaces)
        guard q.count >= 2 else {
            if !fileResults.isEmpty { fileResults = [] }
            return
        }
        searchTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            if Task.isCancelled { return }
            let found = await Task.detached { DockModel.spotlight(q) }.value
            if Task.isCancelled { return }
            self?.fileResults = found
        }
    }

    nonisolated static func spotlight(_ query: String) -> [URL] {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/mdfind")
        p.arguments = ["-onlyin", NSHomeDirectory(), "-name", query]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
            .split(separator: "\n")
            .map(String.init)
            .filter { !$0.contains("/Library/") && !$0.contains("/.") && !$0.hasSuffix(".app") }
            .prefix(8)
            .map { URL(fileURLWithPath: $0) }
    }

    /// More results from the host, such as sums and commands.
    var extraResults: ((String) -> [NewDock.Extra])?
    /// Set by the host when it has a desktop to put icons on.
    var addToDesktop: ((URL) -> Void)?
    var extras: [NewDock.Extra] {
        let q = searchText.trimmingCharacters(in: .whitespaces)
        return q.isEmpty ? [] : extraResults?(q) ?? []
    }

    var filteredApps: [AppEntry] {
        let q = searchText.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return apps }
        let matches = apps.filter { $0.name.localizedCaseInsensitiveContains(q) }
        let starts = matches.filter { $0.name.lowercased().hasPrefix(q.lowercased()) }
        let rest = matches.filter { !$0.name.lowercased().hasPrefix(q.lowercased()) }
        return starts + rest
    }
}
