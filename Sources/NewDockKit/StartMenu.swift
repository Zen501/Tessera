import AppKit
import QuartzCore
import SwiftUI

/// The Start menu popup. It can become key so you can type in the search box.
final class StartMenuPanel: FlyoutPanel {
    static let size = NSSize(width: 600, height: 680)
    private let model: DockModel

    init(model: DockModel, settings: TaskbarSettings) {
        self.model = model
        super.init(settings: settings)
        setContent(StartMenuView(model: model, settings: settings, close: { [weak self] in self?.hide() }))
    }

    override func willOpen() {
        model.searchText = ""
        model.startPage = .home
        model.scanApps()
    }

    override func didOpen() {
        DispatchQueue.main.async { [weak self] in self?.focusSearchField() }
    }

    /// Next to the taskbar, centered or at the start, on whichever edge it's on.
    override func placement(anchor a: NSRect, size: NSSize) -> NSPoint {
        let gap: CGFloat = settings.isFramed ? 0 : 12
        let centered = settings.alignment == .center || settings.isFramed
        switch settings.edge {
        case .bottom: return NSPoint(x: centered ? a.midX - size.width / 2 : a.minX + 8, y: a.maxY + gap)
        case .top:    return NSPoint(x: centered ? a.midX - size.width / 2 : a.minX + 8, y: a.minY - gap - size.height)
        case .left:   return NSPoint(x: a.maxX + gap, y: centered ? a.midY - size.height / 2 : a.maxY - size.height - 8)
        case .right:  return NSPoint(x: a.minX - gap - size.width, y: centered ? a.midY - size.height / 2 : a.maxY - size.height - 8)
        }
    }

    private func focusSearchField() {
        func find(_ view: NSView) -> NSTextField? {
            if let tf = view as? NSTextField, tf.isEditable { return tf }
            for sub in view.subviews { if let tf = find(sub) { return tf } }
            return nil
        }
        if let content = contentView, let field = find(content) {
            makeFirstResponder(field)
        }
    }
}

struct StartMenuView: View {
    @ObservedObject var model: DockModel
    @ObservedObject var settings: TaskbarSettings
    let close: () -> Void

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 6)
    private var radius: CGFloat { settings.useLiquidGlass ? 22 : 12 }
    private var searching: Bool { !model.searchText.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            searchBox

            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    if searching {
                        searchResults.transition(.opacity)
                    } else if model.startPage == .allApps {
                        allAppsPage.transition(.move(edge: .trailing).combined(with: .opacity))
                    } else {
                        home.transition(.move(edge: .leading).combined(with: .opacity))
                    }
                }
                .animation(.easeOut(duration: 0.18), value: searching)
                .animation(.spring(response: 0.35, dampingFraction: 0.86), value: model.startPage)
                .padding(.horizontal, 24)
                .padding(.bottom, 16)
            }

            bottomBar
        }
        .frame(width: StartMenuPanel.size.width, height: StartMenuPanel.size.height)
        .background(BarBackground(cornerRadius: radius, settings: settings))
        .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
            .strokeBorder(Color.primary.opacity(settings.useLiquidGlass ? 0 : 0.12)))
        .environment(\.colorScheme, settings.isDark ? .dark : .light)
    }

    // MARK: Sections

    private var searchBox: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Search apps, folders and files", text: $model.searchText)
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .onSubmit(openFirstResult)
        }
        .padding(.horizontal, 14)
        .frame(height: 38)
        .background(RoundedRectangle(cornerRadius: 19).fill(Color.primary.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: 19).strokeBorder(Color.primary.opacity(0.12)))
        .overlay(alignment: .bottom) {
            Capsule().fill(settings.accentColor).frame(height: 2).padding(.horizontal, 18).offset(y: -1)
        }
        .padding(.horizontal, 28)
        .padding(.top, 24)
        .padding(.bottom, 10)
    }

    /// Start menu when the search box is empty: Pinned, Finder, All apps
    /// Start menu when the search box is empty: Pinned, Recent, Folders
    @ViewBuilder private var home: some View {
        sectionHeader("Pinned", button: "All apps", symbol: "chevron.right") { model.startPage = .allApps }
        if model.pinnedApps.isEmpty {
            Text("Right-click any app and choose Pin, or drag it onto the taskbar.")
                .font(.system(size: 11)).foregroundStyle(.secondary).padding(8)
        } else {
            appGrid(model.pinnedApps)
        }

        let recent = model.recentApps
        if !recent.isEmpty {
            sectionHeader("Recent", button: nil, symbol: nil, action: nil)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 4) {
                ForEach(recent) { app in
                    AppRow(app: app, model: model, detail: relative(model.lastUsedDate(app.url))) {
                        open(app.url, isApp: true)
                    }
                }
            }
        }

        sectionHeader("Folders", button: nil, symbol: nil, action: nil)
        LazyVGrid(columns: columns, spacing: 10) {
            ForEach(model.places) { place in
                StartTile(hoverID: "place:" + place.id, model: model, name: place.name,
                          action: { open(place.url, isApp: false) }) {
                    PlaceIcon(place: place, accent: settings.accentColor)
                } menu: {
                    [MenuEntry("Open", symbol: "arrow.up.forward.app") { open(place.url, isApp: false) }]
                }
            }
        }
    }

    /// Every app: A–Z with letter headings, or most recently used first.
    @ViewBuilder private var allAppsPage: some View {
        HStack {
            Label("Back", systemImage: "chevron.left")
                .font(.system(size: 12, weight: .medium))
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(Capsule().fill(Color.primary.opacity(model.hoveredID == "back" ? 0.14 : 0.07)))
                .contentShape(Capsule())
                .onHover { model.setHover("back", $0) }
                .onTapGesture { model.startPage = .home }
            Spacer()
            Picker("", selection: $model.allAppsSort) {
                Text("A–Z").tag(AllAppsSort.name)
                Text("Recent first").tag(AllAppsSort.recent)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 190)
        }
        .padding(.top, 8)
        .padding(.horizontal, 6)

        if model.allAppsSort == .name {
            ForEach(letterGroups) { group in
                Text(group.letter)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(settings.vividAccent)
                    .padding(.horizontal, 10).padding(.top, 10)
                ForEach(group.apps) { app in
                    AppRow(app: app, model: model, detail: nil) { open(app.url, isApp: true) }
                }
            }
        } else {
            ForEach(model.sortedApps) { app in
                AppRow(app: app, model: model, detail: relative(model.lastUsedDate(app.url))) {
                    open(app.url, isApp: true)
                }
            }
        }
    }

    private var letterGroups: [LetterGroup] {
        let groups = Dictionary(grouping: model.apps) { app -> String in
            let first = app.name.prefix(1).uppercased()
            return first.rangeOfCharacter(from: .letters) == nil ? "#" : first
        }
        return groups.keys.sorted().map { LetterGroup(letter: $0, apps: groups[$0] ?? []) }
    }

    private func relative(_ date: Date?) -> String? {
        guard let date else { return nil }
        if Date().timeIntervalSince(date) < 60 { return "Just now" }
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .abbreviated
        return f.localizedString(for: date, relativeTo: Date())
    }

    private func sectionHeader(_ title: String, button: String?, symbol: String?, action: (() -> Void)?) -> some View {
        HStack {
            Text(title).font(.system(size: 13, weight: .semibold))
            Spacer()
            if let button, let action {
                HStack(spacing: 4) {
                    Text(button)
                    if let symbol { Image(systemName: symbol).font(.system(size: 9, weight: .bold)) }
                }
                .font(.system(size: 11, weight: .medium))
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(Capsule().fill(Color.primary.opacity(model.hoveredID == "hdr:" + title ? 0.14 : 0.07)))
                .contentShape(Capsule())
                .onHover { model.setHover("hdr:" + title, $0) }
                .onTapGesture(perform: action)
            }
        }
        .padding(.horizontal, 8)
        .padding(.top, 12)
        .padding(.bottom, 2)
    }

    /// Results while typing: Apps, Folders, Files (Spotlight)
    @ViewBuilder private var searchResults: some View {
        let apps = Array(model.filteredApps.prefix(12))
        let places = model.filteredPlaces
        let extras = model.extras

        ForEach(extras) { extra in ExtraRow(extra: extra, model: model, accent: settings.vividAccent) { close(); extra.run() } }

        if !apps.isEmpty {
            sectionTitle("Apps")
            appGrid(apps)
        }
        if !places.isEmpty {
            sectionTitle("Folders")
            ForEach(places) { place in
                FileRow(url: place.url, title: place.name, model: model) { open(place.url, isApp: false) }
            }
        }
        if !model.fileResults.isEmpty {
            sectionTitle("Files")
            ForEach(model.fileResults, id: \.self) { url in
                FileRow(url: url, title: url.lastPathComponent, model: model) { open(url, isApp: false) }
            }
        }
        if apps.isEmpty && places.isEmpty && model.fileResults.isEmpty && extras.isEmpty {
            Text("No results for “\(model.searchText)”")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .padding(.top, 40)
        }
    }

    private var bottomBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "person.crop.circle.fill").font(.system(size: 26))
            Text(NSFullUserName()).font(.system(size: 12))
            Spacer()
            barIcon("folder", help: "Finder") {
                open(URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app"), isApp: true)
            }
            barIcon("gearshape", help: "Taskbar settings") { close(); model.onOpenSettings?() }
            Menu {
                Button("Sleep") { model.power(.sleep) }
                Button("Restart…") { model.power(.restart) }
                Button("Shut Down…") { model.power(.shutDown) }
                Divider()
                Button("Log Out…") { model.power(.logOut) }
            } label: {
                Image(systemName: "power").font(.system(size: 15, weight: .semibold))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .padding(.leading, 6)
            .help("Power")
        }
        .padding(.horizontal, 28)
        .frame(height: 62)
        .background(Color.primary.opacity(0.06))
    }

    // MARK: Helpers

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13, weight: .semibold))
            .padding(.horizontal, 8)
            .padding(.top, 12)
            .padding(.bottom, 2)
    }

    private func appGrid(_ apps: [AppEntry]) -> some View {
        LazyVGrid(columns: columns, spacing: 10) {
            ForEach(apps) { app in
                StartTile(hoverID: "app:" + app.id, model: model, name: app.name, dragURL: app.url,
                          action: { open(app.url, isApp: true) }) {
                    Image(nsImage: model.icon(for: app.url))
                        .resizable().interpolation(.high)
                        .frame(width: 40, height: 40)
                } menu: {
                    model.menu(for: app.url, open: { open(app.url, isApp: true) })
                }
            }
        }
    }

    private func barIcon(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 15, weight: .semibold))
            .frame(width: 32, height: 32)
            .background(RoundedRectangle(cornerRadius: 6)
                .fill(Color.primary.opacity(model.hoveredID == "bar:" + symbol ? 0.1 : 0)))
            .contentShape(Rectangle())
            .onHover { model.setHover("bar:" + symbol, $0) }
            .onTapGesture(perform: action)
            .help(help)
    }

    private func open(_ url: URL, isApp: Bool) {
        if isApp { model.launch(url) } else { model.openFile(url) }
        close()
    }

    private func openFirstResult() {
        if let answer = model.extras.first, answer.first { close(); answer.run() }
        else if let app = model.filteredApps.first { open(app.url, isApp: true) }
        else if let extra = model.extras.first { close(); extra.run() }
        else if let place = model.filteredPlaces.first { open(place.url, isApp: false) }
        else if let file = model.fileResults.first { open(file, isApp: false) }
    }
}

/// Square tile: icon + name, Windows hover highlight.
struct StartTile<Icon: View>: View {
    let hoverID: String
    @ObservedObject var model: DockModel
    let name: String
    var dragURL: URL? = nil
    let action: () -> Void
    @ViewBuilder let icon: () -> Icon
    let menu: @MainActor () -> [MenuEntry]

    var body: some View {
        VStack(spacing: 6) {
            icon()
            Text(name)
                .font(.system(size: 11))
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .frame(width: 84, height: 78)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.primary.opacity(model.hoveredID == hoverID ? 0.1 : 0))
        )
        .contentShape(Rectangle())
        .onHover { model.setHover(hoverID, $0) }
        .onTapGesture(perform: action)
        .help(name)
        .popMenu(menu)
        .modifier(DragOut(url: dragURL))
    }
}

extension DockModel {
    /// The right-click menu of an app in the Start menu.
    func menu(for app: URL, open: @escaping () -> Void) -> [MenuEntry] {
        var out = [MenuEntry("Open", symbol: "arrow.up.forward.app") { open() }]
        if isPinned(app) {
            out.append(MenuEntry("Unpin from Start and taskbar", symbol: "pin.slash") { self.togglePin(DockItem(url: app, isRunning: false, isPinned: true)) })
        } else {
            out.append(MenuEntry("Pin to Start and taskbar", symbol: "pin") { self.pin([app]) })
        }
        if let add = addToDesktop { out.append(MenuEntry("Add to Desktop", symbol: "plus.app") { add(app) }) }
        out.append(MenuEntry("Show in Finder", symbol: "folder") { NSWorkspace.shared.activateFileViewerSelecting([app]) })
        if let running = runningApp(appKey(app)) {
            out += [.separator, MenuEntry("Close windows", symbol: "macwindow.badge.minus") { HostSpace.closeWindows?(running.processIdentifier) },
                    MenuEntry(AppExit.title(running), symbol: "xmark") { AppExit.quit(running) }, MenuEntry("Force quit", symbol: "bolt.fill") { _ = running.forceTerminate() }]
        }
        return out
    }
}

/// Lets you drag an app out of Start and drop it on the taskbar to pin it.
struct DragOut: ViewModifier {
    let url: URL?
    func body(content: Content) -> some View {
        if let url {
            content.draggable(url) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                    .resizable().frame(width: 40, height: 40)
            }
        } else {
            content
        }
    }
}

/// Finder folder icon with a small symbol badge.
struct PlaceIcon: View {
    let place: PlaceEntry
    let accent: Color

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(accent.opacity(0.22))
            Image(systemName: place.symbol)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(accent)
        }
        .frame(width: 40, height: 40)
    }
}

/// A result from Tessera: a sum, or a command such as "Next wallpaper".
struct ExtraRow: View {
    let extra: NewDock.Extra
    @ObservedObject var model: DockModel
    let accent: Color
    let action: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: extra.symbol).font(.system(size: 16, weight: .semibold)).foregroundStyle(accent).frame(width: 26, height: 26)
            Text(extra.title).font(.system(size: extra.first ? 17 : 12, weight: extra.first ? .semibold : .regular)).lineLimit(1)
            Spacer()
            Text(extra.detail).font(.system(size: 10)).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 8)
        .frame(height: 40)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(model.hoveredID == "extra:" + extra.id ? 0.1 : 0)))
        .contentShape(Rectangle())
        .onHover { model.setHover("extra:" + extra.id, $0) }
        .onTapGesture(perform: action)
    }
}

/// A row in search results: icon, name, folder path.
struct FileRow: View {
    let url: URL
    let title: String
    @ObservedObject var model: DockModel
    let action: () -> Void

    private var hoverID: String { "file:" + url.path }

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                .resizable().interpolation(.high)
                .frame(width: 26, height: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 12)).lineLimit(1)
                Text(url.deletingLastPathComponent().path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
        }
        .padding(.horizontal, 8)
        .frame(height: 40)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.primary.opacity(model.hoveredID == hoverID ? 0.1 : 0))
        )
        .contentShape(Rectangle())
        .onHover { model.setHover(hoverID, $0) }
        .onTapGesture(perform: action)
        .popMenu {[
            MenuEntry("Open", symbol: "arrow.up.forward.app") { action() },
            MenuEntry("Show in Finder", symbol: "folder") { NSWorkspace.shared.activateFileViewerSelecting([url]) },
        ]}
    }
}


/// One app as a row: icon, name, and an optional detail like "5 min. ago".
struct AppRow: View {
    let app: AppEntry
    @ObservedObject var model: DockModel
    let detail: String?
    let action: () -> Void

    private var hoverID: String { "row:" + app.id }

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: model.icon(for: app.url))
                .resizable().interpolation(.high)
                .frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(app.name).font(.system(size: 12)).lineLimit(1)
                if let detail {
                    Text(detail).font(.system(size: 10)).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .frame(height: 40)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(Color.primary.opacity(model.hoveredID == hoverID ? 0.1 : 0)))
        .contentShape(Rectangle())
        .onHover { model.setHover(hoverID, $0) }
        .onTapGesture(perform: action)
        .modifier(DragOut(url: app.url))
        .popMenu { model.menu(for: app.url, open: action) }
    }
}

struct LetterGroup: Identifiable {
    let letter: String
    let apps: [AppEntry]
    var id: String { letter }
}
