import AppKit
import CoreGraphics
import Foundation
import NewDockKit
import SwiftUI
import TesseraCore

/// A Task Manager laid out like the one in Windows, with what macOS can tell and do.
struct TaskManagerView: View {
    @ObservedObject var tasks: TaskManagerModel
    @ObservedObject var shell: ShellModel
    let close: () -> Void
    static let size = CGSize(width: 1040, height: 700)
    private var look: Look { tasks.look }

    private static let pages: [(page: TaskManagerModel.Page, name: String, symbol: String)] = [
        (.processes, "Processes", "square.grid.2x2"), (.performance, "Performance", "waveform.path.ecg"), (.history, "App history", "clock.arrow.circlepath"),
        (.startup, "Startup apps", "speedometer"), (.users, "Users", "person.2"), (.details, "Details", "list.bullet"), (.services, "Services", "puzzlepiece.extension"),
    ]

    var body: some View {
        VStack(spacing: 0) {
            titleBar
            HStack(spacing: 0) {
                nav
                page.frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(RoundedRectangle(cornerRadius: pane, style: .continuous).fill(look.surface.opacity(look.isWindows ? 0.75 : 0.35)))
                    .clipShape(RoundedRectangle(cornerRadius: pane, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: pane, style: .continuous).strokeBorder(look.text.opacity(look.isWindows ? 0.07 : 0), lineWidth: 1).allowsHitTesting(false))
                    .padding(.trailing, look.isWindows ? 6 : 10).padding(.bottom, look.isWindows ? 6 : 10)
            }
        }
        .frame(minWidth: 780, maxWidth: .infinity, minHeight: 480, maxHeight: .infinity)
        .overlay(alignment: .bottom) { notice }
        .overlay { dialogs }
        .foregroundStyle(look.text)
        .background(look.base)
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: corner, style: .continuous).strokeBorder(look.text.opacity(look.isWindows ? 0.2 : 0.14), lineWidth: 1).allowsHitTesting(false))
        .tint(look.accent)
        .environment(\.colorScheme, look.theme.isLight ? .light : .dark)
        .environment(\.layoutDirection, Strings.isRightToLeft ? .rightToLeft : .leftToRight)
        .environment(\.locale, Strings.locale)
        .ignoresSafeArea()
    }

    private var corner: CGFloat { look.isWindows ? 9 : 18 }
    private var pane: CGFloat { look.isWindows ? 7 : 14 }

    private var titleBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "chart.bar.xaxis").font(.system(size: 14, weight: .bold)).foregroundStyle(look.accent)
            Text(L("Task Manager")).font(.system(size: 13, weight: look.isWindows ? .regular : .semibold))
            // Small and grey, but always there: nobody should buy a Mac by made-up numbers.
            if tasks.flex.isOn { Text(verbatim: "Flex").font(.system(size: 11)).foregroundStyle(look.dim).help(L("Some of these names and amounts are made up. Settings has the way back.")) }
            Spacer(minLength: 12)
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .semibold)).foregroundStyle(look.dim)
                TextField("", text: Binding(get: { tasks.search }, set: { tasks.search = $0 }), prompt: Text(L("Type a name or PID to search")).foregroundColor(look.dim)).textFieldStyle(.plain).font(.system(size: 13)).autocorrectionDisabled()
                if !tasks.search.isEmpty { Button { tasks.search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(look.dim).frame(width: 24, height: 24).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel(L("Clear")) }
            }
            .padding(.leading, 12).padding(.trailing, 6).frame(height: 32).frame(maxWidth: 380)
            .background(RoundedRectangle(cornerRadius: look.soft, style: .continuous).fill(look.isWindows ? look.surface : look.text.opacity(0.08)))
            .overlay(RoundedRectangle(cornerRadius: look.soft, style: .continuous).strokeBorder(look.text.opacity(look.isWindows ? 0.12 : 0), lineWidth: 1).allowsHitTesting(false))
            .opacity([.processes, .details, .services].contains(tasks.page) ? 1 : 0)
            .allowsHitTesting([.processes, .details, .services].contains(tasks.page))
            Spacer(minLength: 12)
            HStack(spacing: 0) {
                WindowButton(look: look, symbol: "minus", name: "Minimize", action: tasks.minimize)
                WindowButton(look: look, symbol: "square", name: "Maximize", action: tasks.zoom)
                WindowButton(look: look, symbol: "xmark", name: "Close", isClose: true, action: close)
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .padding(.leading, 18).frame(height: 50)
        .background(DragHandle())
    }

    private var nav: some View {
        VStack(spacing: 3) {
            HoverButton(look: look, radius: look.isWindows ? 5 : 10, help: "Open or close the list of pages", action: { withAnimation(FrameMotion.move) { tasks.isWide.toggle() } }) {
                Image(systemName: "line.3.horizontal").font(.system(size: 14, weight: .semibold)).frame(width: 40, height: 38).frame(maxWidth: .infinity, alignment: .leading)
            }
            ForEach(Self.pages, id: \.page) { p in place(p.page, p.name, p.symbol) }
            Spacer(minLength: 0)
            place(.settings, "Settings", "gearshape")
        }
        .frame(width: tasks.isWide ? 178 : 40).padding(.horizontal, 8).padding(.bottom, 10)
    }

    private func place(_ p: TaskManagerModel.Page, _ name: String, _ symbol: String) -> some View {
        let on = tasks.page == p
        return HoverButton(look: look, radius: look.isWindows ? 5 : 10, help: name, action: { withAnimation(FrameMotion.move) { tasks.page = p } }) {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(on ? look.accent : look.text).frame(width: 40, height: 38)
                if tasks.isWide { Text(L(name)).font(.system(size: 13, weight: on ? .semibold : .regular)).lineLimit(1).fixedSize().transition(.opacity) }
                Spacer(minLength: 0)
            }
            .background(RoundedRectangle(cornerRadius: look.isWindows ? 5 : 10, style: .continuous).fill(look.text.opacity(on ? 0.1 : 0)))
            .overlay(alignment: .leading) { Capsule().fill(look.accent).frame(width: 3, height: on ? 18 : 0).opacity(on ? 1 : 0) }
            .clipped()
        }
    }

    @ViewBuilder
    private var page: some View {
        switch tasks.page {
        case .processes: ProcessesPage(tasks: tasks, shell: shell).transition(.opacity)
        case .performance: PerformancePage(tasks: tasks, shell: shell).transition(.opacity)
        case .history: HistoryPage(tasks: tasks, look: look).transition(.opacity)
        case .startup: StartupPage(tasks: tasks, startup: tasks.startup, look: look).transition(.opacity)
        case .users: UsersPage(tasks: tasks, look: look).transition(.opacity)
        case .details: DetailsPage(tasks: tasks, shell: shell).transition(.opacity)
        case .services: ServicesPage(tasks: tasks, startup: tasks.startup, look: look).transition(.opacity)
        case .settings: TaskSettingsPage(tasks: tasks, shell: shell).transition(.opacity)
        }
    }

    @ViewBuilder
    private var notice: some View {
        if let n = tasks.notice {
            Text(n).font(.system(size: 12.5, weight: .medium)).multilineTextAlignment(.center).padding(.horizontal, 18).padding(.vertical, 11)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(look.base))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(look.text.opacity(0.14), lineWidth: 1))
                .shadow(color: .black.opacity(0.3), radius: 16, x: 0, y: 6).frame(maxWidth: 560).padding(.bottom, 24)
                .allowsHitTesting(false).transition(.offset(y: 30).combined(with: .opacity))
        }
    }

    @ViewBuilder
    private var dialogs: some View {
        if let q = tasks.question {
            ZStack {
                Color.black.opacity(0.35).contentShape(Rectangle()).onTapGesture { tasks.answer(false) }.transition(.opacity)
                VStack(alignment: .leading, spacing: 10) {
                    Text(q.title).font(.system(size: 16, weight: .semibold))
                    Text(q.text).font(.system(size: 13)).foregroundStyle(look.dim).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 10) {
                        Spacer(minLength: 0)
                        TaskButton(look: look, title: "Cancel") { tasks.answer(false) }
                        TaskButton(look: look, title: q.yes, isDanger: true) { tasks.answer(true) }
                    }
                    .padding(.top, 8)
                }
                .modifier(DialogCard(look: look)).transition(.scale(scale: 0.92).combined(with: .opacity))
            }
        } else if tasks.isRunning {
            ZStack {
                Color.black.opacity(0.35).contentShape(Rectangle()).onTapGesture { withAnimation(FrameMotion.move) { tasks.isRunning = false } }.transition(.opacity)
                RunCard(look: look, tasks: tasks).modifier(DialogCard(look: look)).transition(.scale(scale: 0.92).combined(with: .opacity))
            }
        }
    }
}

private struct DialogCard: ViewModifier {
    let look: Look
    func body(content: Content) -> some View {
        let corner: CGFloat = look.isWindows ? 9 : 20
        content.padding(22).frame(width: 440)
            .background(RoundedRectangle(cornerRadius: corner, style: .continuous).fill(look.base))
            .overlay(RoundedRectangle(cornerRadius: corner, style: .continuous).strokeBorder(look.text.opacity(0.14), lineWidth: 1).allowsHitTesting(false))
            .shadow(color: .black.opacity(0.35), radius: 24, x: 0, y: 10)
    }
}

private struct RunCard: View {
    let look: Look
    @ObservedObject var tasks: TaskManagerModel
    @StateObject private var text = Local("")

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("Run new task")).font(.system(size: 16, weight: .semibold))
            Text(L("Type the name of an app, folder, document or website, and Tessera opens it.")).font(.system(size: 13)).foregroundStyle(look.dim).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Text(L("Open:")).font(.system(size: 13, weight: .medium))
                TextField("", text: $text.value, prompt: nil).textFieldStyle(.plain).font(.system(size: 14)).autocorrectionDisabled().onSubmit { tasks.run(text.value) }.background(TakesCursor())
                    .padding(.horizontal, 12).frame(height: 36).background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(look.text.opacity(0.08)))
            }
            HStack(spacing: 10) {
                TaskButton(look: look, title: "Browse…") { tasks.browse() }
                Spacer(minLength: 0)
                TaskButton(look: look, title: "Cancel") { withAnimation(FrameMotion.move) { tasks.isRunning = false } }
                TaskButton(look: look, title: "OK", isFilled: true) { tasks.run(text.value) }
            }
            .padding(.top, 4)
        }
    }
}

/// Minimize, maximize and close: flat, wide and easy to hit, all the way up into the corner.
private struct WindowButton: View {
    let look: Look
    let symbol: String, name: String
    var isClose = false
    let action: () -> Void
    @StateObject private var hover = Local(false)

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 11, weight: .medium)).foregroundStyle(isClose && hover.value ? .white : look.text)
                .frame(width: 47, height: 34).background(isClose ? Color(hue: 0.99, saturation: 0.82, brightness: 0.78).opacity(hover.value ? 1 : 0) : look.text.opacity(hover.value ? 0.09 : 0))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hover.value = $0 }.help(L(name)).accessibilityLabel(L(name))
    }
}

struct TaskButton: View {
    let look: Look
    let title: String
    var symbol: String?
    var isFilled = false, isDanger = false, isOn = true
    let action: () -> Void
    static let red = Color(hue: 0, saturation: 0.72, brightness: 0.85)

    var body: some View {
        // Buttons with a picture stand in the bar at the top, where Windows draws no box around them.
        let isFlat = look.isWindows && symbol != nil, r = look.soft
        HoverButton(look: look, radius: r, help: title, action: action) {
            HStack(spacing: 7) {
                if let symbol { Image(systemName: symbol).font(.system(size: 12, weight: .semibold)) }
                Text(L(title)).font(.system(size: 12.5, weight: look.isWindows ? .regular : .semibold)).lineLimit(1).fixedSize()
            }
            .foregroundStyle(isDanger ? .white : isFilled ? look.onAccent : look.text)
            .padding(.horizontal, 13).frame(height: 34)
            .background(RoundedRectangle(cornerRadius: r, style: .continuous).fill(isDanger ? Self.red : isFilled ? look.accent : look.text.opacity(isFlat ? 0 : 0.07)))
        }
        .opacity(isOn ? 1 : 0.35).disabled(!isOn)
    }
}

/// The page's name and what can be done on it.
private struct PageHead<C: View>: View {
    let look: Look
    let title: String
    @ViewBuilder let buttons: () -> C
    var body: some View {
        HStack(spacing: 8) {
            Text(L(title)).font(.system(size: look.isWindows ? 20 : 17, weight: .semibold)).lineLimit(1)
            Spacer(minLength: 8)
            buttons()
        }
        .padding(.horizontal, 18).frame(height: 56)
    }
}

/// Names and widths of the columns.
@MainActor
enum TaskPages {
    static func name(_ c: ProgramColumn) -> String {
        switch c {
        case .name: return "Name"
        case .pid: return "PID"
        case .status: return "Status"
        case .user: return "User name"
        case .cpu: return "CPU"
        case .memory: return "Memory"
        case .disk: return "Disk"
        case .network: return "Network"
        case .gpu: return "GPU"
        case .power: return "Power usage"
        case .threads: return "Threads"
        case .kind: return "Architecture"
        }
    }

    static func width(_ c: ProgramColumn) -> CGFloat {
        switch c {
        case .name: return 0
        case .pid: return 72
        case .status: return 116
        case .user: return 118
        case .cpu: return 72
        case .memory: return 96
        case .disk: return 92
        case .network: return 96
        case .gpu: return 72
        case .power: return 100
        case .threads: return 76
        case .kind: return 104
        }
    }

    static func value(_ c: ProgramColumn, _ row: ProgramRow, _ tasks: TaskManagerModel) -> String {
        let p = row.program, u = row.use
        switch c {
        case .name: return row.title
        case .pid: return "\(p.pid)"
        case .status: return ""
        case .user: return tasks.user(p)
        case .cpu: return Amount.percent(u.cpu, digits: 1)
        case .memory: return Amount.megabytes(u.memory)
        case .disk: return Amount.diskSpeed(u.disk)
        case .network: return Amount.networkSpeed(u.network)
        case .gpu: return Amount.percent(u.gpu, digits: 1)
        case .power: return p.isOpen ? L(Amount.power(u.power)) : ""
        case .threads: return p.isOpen ? "\(p.threads)" : ""
        case .kind: return p.isIntel ? "Intel" : L("Apple")
        }
    }
}

/// The title of a column. Click to sort, right-click to choose columns.
private struct ColumnTitle: View {
    let look: Look
    let column: ProgramColumn
    @ObservedObject var tasks: TaskManagerModel
    var total: String?

    var body: some View {
        let o = tasks.order(tasks.page), on = o.column == column, isName = column == .name || column == .status || column == .user || column == .kind
        HoverButton(look: look, radius: 6, help: TaskPages.name(column), action: { tasks.sort(by: column) }) {
            VStack(alignment: isName ? .leading : .trailing, spacing: 1) {
                HStack(spacing: 3) {
                    if on { Image(systemName: o.descending ? "chevron.down" : "chevron.up").font(.system(size: 8, weight: .bold)).foregroundStyle(look.accent) }
                    if let total { Text(total).font(.system(size: 15, weight: .medium)).monospacedDigit().contentTransition(.numericText()) }
                }
                .frame(height: total == nil ? 10 : 20)
                Text(L(TaskPages.name(column))).font(.system(size: 11.5)).foregroundStyle(on ? look.text : look.dim).lineLimit(1)
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: isName ? .bottomLeading : .bottomTrailing).padding(.bottom, 6)
        }
    }
}

/// The picture of a program: the app's own, or a cog for what has none.
private struct ProgramIcon: View {
    let shell: ShellModel
    let program: RunningProgram
    var size: CGFloat = 20
    var body: some View {
        if let b = ProgramTable.bundle(program.path) { Image(nsImage: shell.icon(path: b)).resizable().frame(width: size, height: size) }
        else { Image(systemName: program.path.hasPrefix("/System/") || program.path.isEmpty ? "gearshape" : "terminal").font(.system(size: size * 0.62, weight: .medium)).foregroundStyle(shell.look.dim).frame(width: size, height: size) }
    }
}

private struct StatusText: View {
    let look: Look
    let status: String
    var body: some View {
        HStack(spacing: 5) {
            if status == "Efficiency mode" { Image(systemName: "leaf.fill").font(.system(size: 10, weight: .semibold)).foregroundStyle(Color(hue: 0.36, saturation: 0.7, brightness: look.theme.isLight ? 0.6 : 0.85)) }
            if status == "Suspended" { Image(systemName: "pause.circle.fill").font(.system(size: 11, weight: .semibold)).foregroundStyle(look.dim) }
            Text(L(status)).font(.system(size: 12)).foregroundStyle(status == "Not responding" ? TaskButton.red : look.dim).lineLimit(1)
        }
    }
}

/// One line of the lists of programs.
private struct ProgramLine: View {
    let look: Look
    let row: ProgramRow
    let depth: Int
    let columns: [ProgramColumn]
    let tasks: TaskManagerModel
    let shell: ShellModel
    let isSelected: Bool, isOpen: Bool
    let height: CGFloat
    let total: UInt64
    @StateObject private var hover = Local(false)

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 8) {
                if tasks.page == .processes {
                    if depth == 0, row.children.count > 1 {
                        Button { tasks.expand(row) } label: {
                            Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(look.dim).rotationEffect(.degrees(isOpen ? 90 : 0)).frame(width: 30, height: height).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).accessibilityLabel(L(isOpen ? "Collapse" : "Expand"))
                    } else { Color.clear.frame(width: depth == 0 ? 30 : 56, height: 1) }
                }
                ProgramIcon(shell: shell, program: row.program, size: min(height - 12, 20))
                Text(row.title).font(.system(size: 12.5)).lineLimit(1).truncationMode(.middle)
                if depth == 0, row.children.count > 1, tasks.page == .processes { Text(verbatim: "(\(row.children.count))").font(.system(size: 12)).foregroundStyle(look.dim).fixedSize() }
                Spacer(minLength: 4)
            }
            .padding(.leading, tasks.page == .processes ? 4 : 14).frame(maxWidth: .infinity, alignment: .leading)
            ForEach(columns, id: \.self) { c in cell(c) }
        }
        .frame(height: height)
        .background(look.accent.opacity(isSelected ? 0.24 : 0))
        .background(look.text.opacity(hover.value ? 0.06 : 0))
        .contentShape(Rectangle())
        .onTapGesture { tasks.select(TaskManagerModel.Spot(key: row.id, depth: depth)) }
        .onHover { hover.value = $0 }
        .popMenu { tasks.menu(row, depth: depth) }
        .help(row.program.path.isEmpty ? row.program.name : row.program.path)
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
    }

    @ViewBuilder
    private func cell(_ c: ProgramColumn) -> some View {
        if c == .status {
            StatusText(look: look, status: tasks.status(row.program)).padding(.horizontal, 8).frame(width: TaskPages.width(c), alignment: .leading)
        } else {
            let heat = Amount.heat(c, row.use, memory: total), isText = c == .user || c == .kind
            Text(TaskPages.value(c, row, tasks)).font(.system(size: 12)).monospacedDigit().lineLimit(1).padding(.horizontal, 8)
                .frame(width: TaskPages.width(c), height: height, alignment: isText ? .leading : .trailing)
                .background(look.accent.opacity(isText || c == .pid || c == .threads ? 0 : 0.04 + 0.5 * heat))
                .animation(.easeOut(duration: 0.3), value: heat)
        }
    }
}

// MARK: Processes

private struct ProcessesPage: View {
    @ObservedObject var tasks: TaskManagerModel
    @ObservedObject var shell: ShellModel
    private var look: Look { tasks.look }

    var body: some View {
        let row = tasks.selection, returns = row.map { tasks.comesBack($0) } == true, saves = row.map { tasks.isEfficient($0) } == true
        let columns = TaskManagerModel.choices.filter { tasks.columns.contains($0) }
        VStack(spacing: 0) {
            PageHead(look: look, title: "Processes") {
                TaskButton(look: look, title: "Run new task", symbol: "plus.square.on.square") { withAnimation(FrameMotion.move) { tasks.isRunning = true } }
                TaskButton(look: look, title: returns ? "Restart" : "End task", symbol: returns ? "arrow.clockwise" : "xmark.circle", isOn: row != nil) { if let row { tasks.end(row) } }
                TaskButton(look: look, title: "Efficiency mode", symbol: "leaf", isFilled: saves, isOn: row?.program.isOpen == true) { if let row { tasks.setEfficient(row) } }
                TaskButton(look: look, title: "View", symbol: "eye") { PopMenu.shared.show(tasks.viewMenu) }
            }
            HStack(spacing: 0) {
                ColumnTitle(look: look, column: .name, tasks: tasks).frame(maxWidth: .infinity)
                ForEach(columns, id: \.self) { c in ColumnTitle(look: look, column: c, tasks: tasks, total: total(c)).frame(width: TaskPages.width(c)).overlay(alignment: .leading) { Rectangle().fill(look.text.opacity(0.1)).frame(width: 1) } }
            }
            .frame(height: 50).padding(.horizontal, 6)
            .popMenu { tasks.columnMenu }
            Rectangle().fill(look.text.opacity(0.1)).frame(height: 1)
            list(columns)
        }
    }

    private func total(_ c: ProgramColumn) -> String? {
        guard let r = tasks.reading else { return nil }
        switch c {
        case .cpu: return Amount.percent(r.cpu)
        case .memory: return Amount.percent(r.memory.share)
        case .disk: return Amount.percent(r.diskActive)
        case .network: return Amount.percent(r.networkShare)
        case .gpu: return r.gpu.map { Amount.percent($0.load) }
        default: return nil
        }
    }

    private func list(_ columns: [ProgramColumn]) -> some View {
        let height: CGFloat = shell.config.bool("dev:task_compact") ? 26 : 34, all = tasks.reading?.memory.total ?? 0
        return ScrollViewReader { place in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(tasks.shown) { s in
                        if let r = s.row { line(r, s.id, columns, height, all) } else { title(s.title) }
                    }
                    if tasks.rows.isEmpty { Text(L(tasks.reading == nil ? "One moment…" : "Nothing found")).font(.system(size: 13)).foregroundStyle(look.dim).padding(.top, 50) }
                }
                .padding(.horizontal, 6).padding(.bottom, 14)
            }
            .onContinuousHover { phase in if case .active = phase { tasks.pointerIsMoving() } }
            .onChange(of: tasks.goTo) { _, s in if let s { withAnimation(FrameMotion.move) { place.scrollTo(s) } } }
        }
    }

    private func title(_ name: String) -> some View {
        Text(name).font(.system(size: 13, weight: .semibold)).foregroundStyle(look.accent).padding(.leading, 12).padding(.top, 12).padding(.bottom, 5).frame(maxWidth: .infinity, alignment: .leading)
    }

    private func line(_ r: ProgramRow, _ spot: TaskManagerModel.Spot, _ columns: [ProgramColumn], _ height: CGFloat, _ all: UInt64) -> some View {
        ProgramLine(look: look, row: r, depth: spot.depth, columns: columns, tasks: tasks, shell: shell, isSelected: tasks.selected == spot, isOpen: tasks.open.contains(r.id), height: height, total: all)
            .clipShape(RoundedRectangle(cornerRadius: look.isWindows ? 3 : 6, style: .continuous))
    }
}

// MARK: Details

private struct DetailsPage: View {
    @ObservedObject var tasks: TaskManagerModel
    @ObservedObject var shell: ShellModel
    private var look: Look { tasks.look }
    private static let columns: [ProgramColumn] = [.pid, .status, .user, .cpu, .memory, .threads, .kind]

    var body: some View {
        let row = tasks.selection, all = tasks.reading?.memory.total ?? 0
        VStack(spacing: 0) {
            PageHead(look: look, title: "Details") {
                TaskButton(look: look, title: "Run new task", symbol: "plus.square.on.square") { withAnimation(FrameMotion.move) { tasks.isRunning = true } }
                TaskButton(look: look, title: "End task", symbol: "xmark.circle", isOn: row != nil) { if let row { tasks.end(row) } }
            }
            HStack(spacing: 0) {
                ColumnTitle(look: look, column: .name, tasks: tasks).frame(maxWidth: .infinity)
                ForEach(Self.columns, id: \.self) { c in ColumnTitle(look: look, column: c, tasks: tasks).frame(width: TaskPages.width(c)) }
            }
            .frame(height: 36).padding(.horizontal, 6)
            Rectangle().fill(look.text.opacity(0.1)).frame(height: 1)
            ScrollViewReader { place in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(tasks.shown) { s in
                            if let r = s.row {
                                ProgramLine(look: look, row: r, depth: 0, columns: Self.columns, tasks: tasks, shell: shell, isSelected: tasks.selected == s.id, isOpen: false, height: 28, total: all)
                                    .clipShape(RoundedRectangle(cornerRadius: look.isWindows ? 3 : 6, style: .continuous))
                            }
                        }
                        if tasks.flat.isEmpty { Text(L("Nothing found")).font(.system(size: 13)).foregroundStyle(look.dim).padding(.top, 50) }
                    }
                    .padding(.horizontal, 6).padding(.bottom, 14)
                }
                .onContinuousHover { phase in if case .active = phase { tasks.pointerIsMoving() } }
                .onChange(of: tasks.goTo) { _, s in if let s { withAnimation(FrameMotion.move) { place.scrollTo(s) } } }
                .onAppear { if let s = tasks.goTo { after(0.15) { place.scrollTo(s) } } }
            }
        }
    }
}

// MARK: Performance

private struct PerformancePage: View {
    @ObservedObject var tasks: TaskManagerModel
    @ObservedObject var shell: ShellModel
    private var look: Look { tasks.look }

    private struct Entry: Identifiable { var id: String, title: String, detail: String, values: [Double], top: Double, hue: Double }

    /// Every part has a color of its own: blue, purple, green, orange and teal.
    private enum Part { static let cpu = 0.565, memory = 0.79, disk = 0.33, network = 0.075, gpu = 0.485 }

    static func color(_ hue: Double, _ look: Look) -> NSColor { NSColor(Color(hue: hue, saturation: look.theme.isLight ? 0.85 : 0.6, brightness: look.theme.isLight ? 0.68 : 0.95)) }

    private func entries(_ r: MacReading) -> [Entry] {
        let past = tasks.past
        var out = [
            Entry(id: "cpu", title: "CPU", detail: Amount.percent(r.cpu) + (r.clock > 0 ? "  " + Amount.clock(r.clock) : ""), values: past.cpu, top: 1, hue: Part.cpu),
            Entry(id: "memory", title: L("Memory"), detail: of(r.memory.used, r.memory.total) + " (" + Amount.percent(r.memory.share) + ")", values: past.memory, top: 1, hue: Part.memory),
        ]
        for (i, d) in r.disks.enumerated() { out.append(Entry(id: "disk:" + d.id, title: L("Disk %@", "\(i)"), detail: (d.medium == "Solid State" ? "SSD  " : "") + Amount.percent(d.active), values: past.active[d.id] ?? [], top: 1, hue: Part.disk)) }
        for l in r.links {
            let both = (past.received[l.id] ?? []) + (past.sent[l.id] ?? [])
            out.append(Entry(id: "link:" + l.id, title: l.isWiFi ? "Wi-Fi" : "Ethernet", detail: look.isWindows ? "S: " + Amount.bits(l.sent) + "\nR: " + Amount.bits(l.received) : "↓ " + Amount.bits(l.received) + "  ↑ " + Amount.bits(l.sent), values: past.received[l.id] ?? [], top: Amount.top(both, least: 12_500), hue: Part.network))
        }
        if let g = r.gpu { out.append(Entry(id: "gpu", title: "GPU 0", detail: g.model + "\n" + Amount.percent(g.load), values: past.gpu, top: 1, hue: Part.gpu)) }
        return out
    }

    var body: some View {
        VStack(spacing: 0) {
            PageHead(look: look, title: "Performance") {
                TaskButton(look: look, title: "Run new task", symbol: "plus.square.on.square") { withAnimation(FrameMotion.move) { tasks.isRunning = true } }
            }
            Rectangle().fill(look.text.opacity(0.1)).frame(height: 1)
            if let r = tasks.reading {
                let all = entries(r), now = all.first { $0.id == tasks.graph } ?? all[0]
                HStack(spacing: 0) {
                    ScrollView(showsIndicators: false) { VStack(spacing: 4) { ForEach(all) { e in item(e, e.id == now.id) } }.padding(8) }.frame(width: 252)
                    ScrollView { page(now, r).padding(.horizontal, 20).padding(.vertical, 14) }.id(now.id).transition(.opacity)
                }
            } else { Spacer(minLength: 0) }
        }
    }

    private func item(_ e: Entry, _ on: Bool) -> some View {
        HoverButton(look: look, radius: look.isWindows ? 5 : 12, help: e.title, action: { withAnimation(FrameMotion.move) { tasks.graph = e.id } }) {
            HStack(spacing: 10) {
                LiveGraph(values: e.values, top: e.top, color: Self.color(e.hue, look), tick: tasks.tick, interval: moves, steps: CGFloat(tasks.steps), grid: false, radius: look.isWindows ? 4 : 8).frame(width: 66, height: 46)
                VStack(alignment: .leading, spacing: 2) {
                    Text(e.title).font(.system(size: 13.5, weight: .medium)).lineLimit(1)
                    ForEach(e.detail.components(separatedBy: "\n"), id: \.self) { t in
                        Text(t).font(.system(size: 11)).monospacedDigit().foregroundStyle(look.dim).lineLimit(1).minimumScaleFactor(0.8)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(8).background(RoundedRectangle(cornerRadius: look.isWindows ? 5 : 12, style: .continuous).fill(look.text.opacity(on ? 0.1 : 0)))
        }
    }

    /// "10.0/128 GB", the way Windows writes it.
    private func of(_ used: UInt64, _ total: UInt64) -> String {
        guard total >= 1 << 30 else { return Amount.bytes(used) + " / " + Amount.bytes(total) }
        let a = Double(used) / 1_073_741_824, b = Double(total) / 1_073_741_824
        return String(format: b >= 100 || b == b.rounded() ? "%.1f/%.0f GB" : "%.1f/%.1f GB", a, b)
    }

    private var moves: Double { shell.animates ? tasks.interval : 0 }
    private var span: String {
        let s = Int(tasks.interval * tasks.steps)
        return s == 0 ? "" : s < 120 ? L("%@ seconds", "\(s)") : L("%@ minutes", "\(s / 60)")
    }

    private func head(_ title: String, _ detail: String) -> some View {
        HStack(alignment: .bottom) {
            Text(title).font(.system(size: look.isWindows ? 28 : 24, weight: look.isWindows ? .regular : .semibold))
            Spacer(minLength: 12)
            Text(detail).font(.system(size: look.isWindows ? 18 : 14)).lineLimit(1).minimumScaleFactor(0.7).contentTransition(.opacity)
        }
    }

    /// The words above and below a graph.
    private func framed<C: View>(_ name: String, _ top: String, @ViewBuilder _ graph: () -> C) -> some View {
        VStack(spacing: 4) {
            HStack { Text(L(name)); Spacer(minLength: 0); Text(top).monospacedDigit() }.font(.system(size: 11)).foregroundStyle(look.dim)
            graph()
            HStack { Text(span); Spacer(minLength: 0); Text(verbatim: "0") }.font(.system(size: 11)).foregroundStyle(look.dim)
        }
    }

    /// The live numbers, as wide as they need to be. Digits keep their width, so nothing shifts while they change.
    private func big(_ all: [(String, String)]) -> some View {
        let starts = Array(stride(from: 0, to: all.count, by: 3))
        return Grid(alignment: .leading, horizontalSpacing: 28, verticalSpacing: 10) {
            ForEach(starts, id: \.self) { start in
                GridRow { ForEach(start..<min(start + 3, all.count), id: \.self) { i in number(all[i].0, all[i].1) } }
            }
        }
    }

    private func number(_ name: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(L(name)).font(.system(size: 12)).foregroundStyle(look.dim)
            Text(value).font(.system(size: 20)).monospacedDigit()
        }
        .lineLimit(1).fixedSize()
    }

    /// What doesn't change: name and value close together, in two straight columns.
    private func small(_ all: [(String, String)]) -> some View {
        let shown = all.filter { !$0.1.isEmpty }
        return Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 4) {
            ForEach(shown, id: \.0) { f in
                GridRow {
                    Text(L(f.0) + ":").foregroundStyle(look.dim).lineLimit(1).fixedSize()
                    Text(f.1).monospacedDigit().lineLimit(1).fixedSize().textSelection(.enabled)
                }
            }
        }
        .font(.system(size: 12))
    }

    private func below(_ a: [(String, String)], _ b: [(String, String)]) -> some View {
        // Next to each other where there's room, or else below each other.
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 44) { big(a); small(b); Spacer(minLength: 0) }
            VStack(alignment: .leading, spacing: 16) { big(a); small(b) }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8)
    }

    @ViewBuilder
    private func page(_ e: Entry, _ r: MacReading) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if e.id == "cpu" { cpu(r) } else if e.id == "memory" { memory(r) } else if e.id == "gpu", let g = r.gpu { gpu(g, r) }
            else if let i = r.disks.firstIndex(where: { "disk:" + $0.id == e.id }) { disk(r.disks[i], i) }
            else if let l = r.links.first(where: { "link:" + $0.id == e.id }) { link(l) }
        }
    }

    // MARK: CPU

    @ViewBuilder
    private func cpu(_ r: MacReading) -> some View {
        let c = Self.color(Part.cpu, look), past = tasks.past
        head("CPU", tasks.processor.name)
        framed("% Utilization", "100%") {
            Group {
                if tasks.showsCores { cores(c) } else { LiveGraph(values: past.cpu, others: tasks.showsKernel ? past.kernel : [], second: .filled, color: c, tick: tasks.tick, interval: moves, steps: CGFloat(tasks.steps), radius: look.isWindows ? 4 : 8).frame(height: 250) }
            }
            .contentShape(Rectangle())
            .popMenu {[
                .header("Change graph to"),
                MenuEntry("Overall utilization", on: !tasks.showsCores) { withAnimation(FrameMotion.move) { tasks.showsCores = false } },
                MenuEntry("Every core", on: tasks.showsCores) { withAnimation(FrameMotion.move) { tasks.showsCores = true } },
                .separator,
                MenuEntry("Show the system's part", on: tasks.showsKernel) { tasks.showsKernel.toggle() },
            ]}
        }
        HStack(spacing: 8) {
            TaskButton(look: look, title: "Overall", isFilled: !tasks.showsCores) { withAnimation(FrameMotion.move) { tasks.showsCores = false } }
            TaskButton(look: look, title: "Every core", isFilled: tasks.showsCores) { withAnimation(FrameMotion.move) { tasks.showsCores = true } }
            TaskButton(look: look, title: "The system's part", isFilled: tasks.showsKernel) { tasks.showsKernel.toggle() }
        }
        below(live(r), fixed(r))
    }

    private func cores(_ c: NSColor) -> some View {
        let past = tasks.past, n = past.cores.count, across = n <= 4 ? 2 : n <= 12 ? 4 : 6, down = max((n + across - 1) / across, 1), height = max(250 / CGFloat(down), 56)
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: across), spacing: 6) {
            ForEach(0..<n, id: \.self) { i in
                LiveGraph(values: past.cores[i], others: tasks.showsKernel ? past.coreKernels[i] : [], second: .filled, color: c, tick: tasks.tick, interval: moves, steps: CGFloat(tasks.steps), radius: look.isWindows ? 4 : 8).frame(height: height).help(L("Core %@", String(i)))
            }
        }
    }

    private func live(_ r: MacReading) -> [(String, String)] {
        let speed = r.clock > 0 ? Amount.clock(r.clock) : "–", up = Amount.time(ProcessInfo.processInfo.systemUptime)
        return [("Utilization", Amount.percent(r.cpu)), ("Speed", speed), ("Processes", String(r.programs.count)), ("Threads", String(r.threads)), (look.isWindows ? "Handles" : "Open files", String(r.files)), ("Up time", up)]
    }

    /// What the chip is made of. With another chip chosen in Flex it's that one's, so nothing contradicts its name.
    private func fixed(_ r: MacReading) -> [(String, String)] {
        let p = tasks.processor, threads = p.kinds.map(\.threads).reduce(0, +), isReal = tasks.flex.cpu.isEmpty
        let cores = p.cores > 0 ? p.cores : ProcessInfo.processInfo.processorCount
        var out: [(String, String)] = [("Highest speed", Amount.clock(p.kinds.first?.clock ?? 0))]
        if look.isWindows { out.append(("Sockets", "1")) }
        out.append(("Cores", String(cores)))
        var first = 0, second = 0
        for k in p.kinds {
            if !k.name.isEmpty { out.append((k.name, String(k.cores))) }
            first += (k.instructions + k.data) * k.cores
            let groups = k.sharedBy > 0 ? max((k.cores + k.sharedBy - 1) / k.sharedBy, 1) : 1
            second += k.second * groups
        }
        out.append(("Logical processors", String(isReal ? r.cores.count : max(threads, cores))))
        if look.isWindows { out.append(("Virtualization", L(p.virtualizes ? "Enabled" : "Disabled"))) }
        out.append(("L1 cache", Processor.size(first)))
        out.append(("L2 cache", Processor.size(second)))
        out.append(("L3 cache", Processor.size(p.third)))
        return out
    }

    // MARK: Memory

    @ViewBuilder
    private func memory(_ r: MacReading) -> some View {
        let c = Self.color(Part.memory, look), m = r.memory
        head(L("Memory"), Amount.bytes(m.total))
        framed("Memory usage", L("%@ in use", Amount.bytes(m.used)) + " (" + Amount.percent(m.share) + ")") { LiveGraph(values: tasks.past.memory, color: c, tick: tasks.tick, interval: moves, steps: CGFloat(tasks.steps), radius: look.isWindows ? 4 : 8).frame(height: 230) }
        Text(L("Memory composition")).font(.system(size: 11)).foregroundStyle(look.dim)
        composition(m, Color(nsColor: c))
        below(memoryNow(m), memoryRest(m))
    }

    private func memoryNow(_ m: MacReading.Memory) -> [(String, String)] {
        let p = m.parts
        if look.isWindows {
            // Memory and page file together are what programs can be promised.
            return [("In use (Compressed)", Amount.bytes(p.used) + " (" + Amount.bytes(m.compressed) + ")"), ("Available", Amount.bytes(p.available)), ("Committed", of(p.used + m.swapUsed, m.total + m.swapTotal)),
                    ("Cached", Amount.bytes(p.standby)), ("Non-paged pool", Amount.bytes(m.wired))]
        }
        return [("In use", Amount.bytes(p.used)), ("Available", Amount.bytes(p.available)), ("Compressed", Amount.bytes(m.compressed)), ("Cached", Amount.bytes(p.standby)), ("Apps", Amount.bytes(m.app)), ("Wired", Amount.bytes(m.wired))]
    }

    private func memoryRest(_ m: MacReading.Memory) -> [(String, String)] {
        let p = m.parts
        if look.isWindows { return [("Standby", Amount.bytes(p.standby)), ("Free", Amount.bytes(p.free)), ("Page file", m.swapTotal > 0 ? of(m.swapUsed, m.swapTotal) : L("Not in use"))] }
        let pressure = m.pressure >= 4 ? L("Critical") : m.pressure == 2 ? L("High") : L("Normal")
        return [("Memory pressure", pressure), ("Swap used", Amount.bytes(m.swapUsed)), ("Swap file", Amount.bytes(m.swapTotal)), ("Free", Amount.bytes(p.free))]
    }

    private func composition(_ m: MacReading.Memory, _ c: Color) -> some View {
        let p = m.parts, parts: [(name: String, size: UInt64, strength: Double)] = look.isWindows
            ? [("In use", p.used, 0.5), ("Standby", p.standby, 0.16), ("Free", p.free, 0.02)]
            : [("Apps", m.app, 0.75), ("Wired", m.wired, 0.55), ("Compressed", m.compressed, 0.38), ("Cached", p.standby, 0.2), ("Free", p.free, 0.04)]
        return GeometryReader { g in
            HStack(spacing: 0) {
                ForEach(parts, id: \.name) { p in
                    Rectangle().fill(c.opacity(p.strength)).frame(width: g.size.width * CGFloat(m.total > 0 ? min(Double(p.size) / Double(m.total), 1) : 0))
                        .overlay(alignment: .trailing) { Rectangle().fill(c.opacity(0.8)).frame(width: 1) }
                        .help(L(p.name) + ": " + Amount.bytes(p.size))
                }
            }
        }
        .frame(height: 46).clipShape(RoundedRectangle(cornerRadius: look.isWindows ? 4 : 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: look.isWindows ? 4 : 8, style: .continuous).strokeBorder(c.opacity(0.55), lineWidth: 1).allowsHitTesting(false))
        .animation(.easeOut(duration: 0.4), value: m.used)
    }

    // MARK: Disk, network, graphics

    @ViewBuilder
    private func disk(_ d: MacReading.Disk, _ i: Int) -> some View {
        let c = Self.color(Part.disk, look), read = tasks.past.read[d.id] ?? [], written = tasks.past.written[d.id] ?? [], top = Amount.top(read + written, least: 100_000)
        head(L("Disk %@", "\(i)"), d.model)
        framed("Active time", "100%") { LiveGraph(values: tasks.past.active[d.id] ?? [], color: c, tick: tasks.tick, interval: moves, steps: CGFloat(tasks.steps), radius: look.isWindows ? 4 : 8).frame(height: 180) }
        framed("Disk transfer rate", Amount.bytes(top) + "/s") { LiveGraph(values: read, others: written, top: top, color: c, tick: tasks.tick, interval: moves, steps: CGFloat(tasks.steps), radius: look.isWindows ? 4 : 8).frame(height: 100) }
        below([("Active time", Amount.percent(d.active)), ("Average response time", String(format: "%.1f ms", d.answer)), ("Read speed", Amount.bytes(d.read) + "/s"), ("Write speed", Amount.bytes(d.written) + "/s")],
              [("Capacity", Amount.bytes(d.size)), ("Name", d.id), ("Type", d.medium == "Solid State" ? "SSD" : d.medium == "Rotational" ? "HDD" : ""), ("Removable", L(d.removable ? "Yes" : "No"))])
    }

    @ViewBuilder
    private func link(_ l: MacReading.Link) -> some View {
        let c = Self.color(Part.network, look), received = tasks.past.received[l.id] ?? [], sent = tasks.past.sent[l.id] ?? [], top = Amount.top(received + sent, least: 12_500)
        head(l.isWiFi ? "Wi-Fi" : "Ethernet", l.id)
        framed("Throughput", Amount.bits(top)) { LiveGraph(values: received, others: sent, top: top, color: c, tick: tasks.tick, interval: moves, steps: CGFloat(tasks.steps), radius: look.isWindows ? 4 : 8).frame(height: 260) }
        below([("Send", Amount.bits(l.sent)), ("Receive", Amount.bits(l.received))],
              [("Adapter name", l.id), ("Connection type", l.isWiFi ? "Wi-Fi" : "Ethernet"), ("Link speed", l.speed > 0 ? Amount.bits(Double(l.speed) / 8) : ""), ("IPv4 address", l.four), ("IPv6 address", l.six)])
    }

    @ViewBuilder
    private func gpu(_ g: MacReading.GPU, _ r: MacReading) -> some View {
        let c = Self.color(Part.gpu, look), parts = r.graphics, isReal = tasks.flex.gpu.isEmpty
        head("GPU", g.model)
        // The number above each graph is where its line is right now.
        let past = tasks.past, busiest = tasks.busiestOnGPU
        VStack(spacing: 10) {
            HStack(spacing: 14) { quarter("3D", g.load, past.gpu, c); quarter(L("Render"), g.render, past.render, c) }
            HStack(spacing: 14) { quarter(L("Geometry"), g.geometry, past.geometry, c); quarter(busiest?.name ?? L("Busiest app"), busiest?.share ?? 0, past.busiest, c) }
        }
        if let own = parts?.dedicated { framed("Dedicated GPU memory", of(own.used, own.total)) { plot(tasks.past.dedicated, c, 76) } }
        if let shared = parts?.shared { framed("Shared GPU memory", of(shared.used, shared.total)) { plot(tasks.past.shared, c, 76) } }
        below(gpuNow(g, parts), [("Cores", isReal && g.cores > 0 ? "\(g.cores)" : "")])
    }

    /// One of the four graphs at the top, with its number above it.
    private func quarter(_ name: String, _ now: Double, _ values: [Double], _ color: NSColor) -> some View {
        VStack(spacing: 3) {
            HStack(spacing: 8) { Text(name).lineLimit(1); Spacer(minLength: 0); Text(Amount.percent(now)).monospacedDigit() }.font(.system(size: 11)).foregroundStyle(look.dim)
            plot(values, color, 104)
        }
    }

    private func plot(_ values: [Double], _ color: NSColor, _ height: CGFloat) -> some View {
        LiveGraph(values: values, color: color, tick: tasks.tick, interval: moves, steps: CGFloat(tasks.steps), radius: look.isWindows ? 4 : 8).frame(height: height)
    }

    private func gpuNow(_ g: MacReading.GPU, _ parts: GraphicsMemory?) -> [(String, String)] {
        var out: [(String, String)] = [("Utilization", Amount.percent(g.load))]
        guard let parts else { return out }
        if let own = parts.dedicated {
            out.append(("Dedicated GPU memory", of(own.used, own.total)))
            out.append(("GPU memory", of(own.used + parts.shared.used, own.total + parts.shared.total)))
        }
        out.append(("Shared GPU memory", of(parts.shared.used, parts.shared.total)))
        return out
    }
}

// MARK: App history, users

/// A plain table: a wide first column and some numbers.
private struct PlainTable<C: View>: View {
    let look: Look
    let titles: [(name: String, width: CGFloat)]
    @ViewBuilder let rows: () -> C
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(Array(titles.enumerated()), id: \.offset) { i, t in
                    Text(L(t.name)).font(.system(size: 11.5)).foregroundStyle(look.dim).lineLimit(1).padding(.horizontal, 8)
                        .frame(maxWidth: i == 0 ? .infinity : t.width, alignment: i == 0 ? .leading : .trailing)
                }
            }
            .padding(.horizontal, 14).frame(height: 32)
            Rectangle().fill(look.text.opacity(0.1)).frame(height: 1)
            ScrollView { LazyVStack(spacing: 0) { rows() }.padding(.horizontal, 6).padding(.vertical, 4) }
        }
    }
}

private struct HistoryPage: View {
    @ObservedObject var tasks: TaskManagerModel
    let look: Look

    var body: some View {
        let apps = totals, most = max(apps.first?.cpu ?? 1, 1)
        VStack(spacing: 0) {
            PageHead(look: look, title: "App history") { Text(L("Since each app was opened")).font(.system(size: 12)).foregroundStyle(look.dim) }
            PlainTable(look: look, titles: [("Name", 0), ("CPU time", 100), ("Disk read", 110), ("Disk written", 110), ("Energy", 110)]) {
                ForEach(apps) { a in line(a, most) }
            }
        }
    }

    private struct Total: Identifiable {
        var row: ProgramRow, cpu = 0.0, read: UInt64 = 0, written: UInt64 = 0, energy = 0.0
        var id: RunningProgram.Key { row.id }
    }

    private var totals: [Total] {
        var out: [Total] = []
        for r in tasks.rows where r.kind == .app {
            var t = Total(row: r)
            let all: [RunningProgram] = r.children.isEmpty ? [r.program] : r.children.map(\.program)
            for p in all { t.cpu += p.cpuTime; t.read += p.read; t.written += p.written; t.energy += p.energy }
            out.append(t)
        }
        return out.sorted { $0.cpu > $1.cpu }
    }

    private func line(_ a: Total, _ most: Double) -> some View {
        let energy = a.energy > 0 ? String(format: "%.2f Wh", a.energy / 3600) : "–"
        return HStack(spacing: 0) {
            HStack(spacing: 10) { ProgramIcon(shell: tasks.shell, program: a.row.program); Text(a.row.title).font(.system(size: 12.5)).lineLimit(1) }.padding(.horizontal, 8).frame(maxWidth: .infinity, alignment: .leading)
            number(Amount.time(a.cpu), 100, a.cpu / most)
            number(Amount.bytes(a.read), 110, 0)
            number(Amount.bytes(a.written), 110, 0)
            number(energy, 110, 0)
        }
        .frame(height: 34).padding(.horizontal, 8)
    }

    private func number(_ text: String, _ width: CGFloat, _ heat: Double) -> some View {
        Text(text).font(.system(size: 12)).monospacedDigit().padding(.horizontal, 8).frame(width: width, height: 34, alignment: .trailing).background(look.accent.opacity(0.04 + 0.35 * heat))
    }
}

private struct UsersPage: View {
    @ObservedObject var tasks: TaskManagerModel
    let look: Look

    private struct Person: Identifiable { var id: UInt32, name: String, count: Int, use: ProgramUse }

    private var people: [Person] {
        guard let r = tasks.reading else { return [] }
        return Dictionary(grouping: r.programs) { $0.user }.map { id, all in
            Person(id: id, name: r.users[id] ?? "\(id)", count: all.count, use: all.reduce(ProgramUse()) { $0 + (r.uses[$1.pid] ?? ProgramUse()) })
        }
        .sorted { ($0.use.memory, $0.name) > ($1.use.memory, $1.name) }
    }

    var body: some View {
        VStack(spacing: 0) {
            PageHead(look: look, title: "Users") { Text(L("Names with a _ belong to parts of macOS")).font(.system(size: 12)).foregroundStyle(look.dim) }
            PlainTable(look: look, titles: [("User name", 0), ("Processes", 90), ("CPU", 80), ("Memory", 100), ("Disk", 100), ("Network", 100)]) {
                ForEach(people) { p in
                    HStack(spacing: 0) {
                        HStack(spacing: 10) {
                            Image(systemName: p.id == getuid() ? "person.crop.circle.fill" : p.id < 500 ? "gearshape" : "person.crop.circle").font(.system(size: 14, weight: .medium)).foregroundStyle(p.id == getuid() ? look.accent : look.dim).frame(width: 20)
                            Text(p.name).font(.system(size: 12.5, weight: p.id == getuid() ? .semibold : .regular)).lineLimit(1)
                        }
                        .padding(.horizontal, 8).frame(maxWidth: .infinity, alignment: .leading)
                        number("\(p.count)", 90, 0)
                        number(Amount.percent(p.use.cpu, digits: 1), 80, Amount.heat(.cpu, p.use, memory: 1))
                        number(Amount.megabytes(p.use.memory), 100, Amount.heat(.memory, p.use, memory: tasks.reading?.memory.total ?? 0))
                        number(Amount.diskSpeed(p.use.disk), 100, Amount.heat(.disk, p.use, memory: 1))
                        number(Amount.networkSpeed(p.use.network), 100, Amount.heat(.network, p.use, memory: 1))
                    }
                    .frame(height: 34).padding(.horizontal, 8)
                }
            }
        }
    }

    private func number(_ text: String, _ width: CGFloat, _ heat: Double) -> some View {
        Text(text).font(.system(size: 12)).monospacedDigit().padding(.horizontal, 8).frame(width: width, height: 34, alignment: .trailing).background(look.accent.opacity(0.04 + 0.5 * heat))
    }
}

// MARK: Startup apps, services

private struct StartupPage: View {
    let tasks: TaskManagerModel
    @ObservedObject var startup: StartupModel
    let look: Look

    var body: some View {
        let item = startup.items.first { $0.id == startup.selected }
        VStack(spacing: 0) {
            PageHead(look: look, title: "Startup apps") {
                TaskButton(look: look, title: "Login items…", symbol: "gearshape") { StartupModel.openLoginItems() }
                TaskButton(look: look, title: item?.isOn == false ? "Enable" : "Disable", symbol: item?.isOn == false ? "checkmark.circle" : "nosign", isOn: item != nil) { if let item { startup.toggle(item) { tasks.say($0) } } }
            }
            PlainTable(look: look, titles: [("Name", 0), ("Type", 170), ("Status", 120)]) {
                ForEach(startup.items) { i in
                    HoverButton(look: look, radius: 8, selected: startup.selected == i.id, help: i.path, action: { startup.selected = i.id }) {
                        HStack(spacing: 0) {
                            HStack(spacing: 10) {
                                if let b = ProgramTable.bundle(i.path + "/") { Image(nsImage: tasks.shell.icon(path: b)).resizable().frame(width: 20, height: 20) } else { Image(systemName: "terminal").font(.system(size: 12, weight: .medium)).foregroundStyle(look.dim).frame(width: 20) }
                                Text(i.name).font(.system(size: 12.5)).lineLimit(1).truncationMode(.middle)
                            }
                            .padding(.horizontal, 8).frame(maxWidth: .infinity, alignment: .leading)
                            Text(L(kind(i))).font(.system(size: 12)).foregroundStyle(look.dim).lineLimit(1).padding(.horizontal, 8).frame(width: 170, alignment: .trailing)
                            Text(L(i.isOn ? "Enabled" : "Disabled")).font(.system(size: 12)).foregroundStyle(i.isOn ? look.text : look.dim).padding(.horizontal, 8).frame(width: 120, alignment: .trailing)
                        }
                        .frame(height: 36).padding(.horizontal, 8)
                    }
                    .popMenu {[
                        MenuEntry(i.origin == .loginItem ? "Change in System Settings…" : i.isOn ? "Disable" : "Enable", symbol: i.isOn ? "nosign" : "checkmark.circle") { startup.selected = i.id; startup.toggle(i) { tasks.say($0) } },
                        MenuEntry("Open file location", symbol: "folder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: i.path)]) },
                    ]}
                }
                if startup.items.isEmpty { Text(L(startup.isLoading ? "One moment…" : "Nothing starts by itself")).font(.system(size: 13)).foregroundStyle(look.dim).padding(.top, 50) }
            }
        }
        .onAppear { startup.load() }
    }

    private func kind(_ i: StartupModel.Item) -> String { i.origin == .loginItem ? "Login item" : i.staysOn ? "Always kept running" : i.origin == .mine ? "Runs for you" : "Runs for everyone" }
}

private struct ServicesPage: View {
    @ObservedObject var tasks: TaskManagerModel
    @ObservedObject var startup: StartupModel
    let look: Look

    var body: some View {
        let all = found
        let s = startup.services.first { $0.id == startup.selected }, mine = s?.isSystem == false
        VStack(spacing: 0) {
            PageHead(look: look, title: "Services") {
                TaskButton(look: look, title: "Start", symbol: "play", isOn: mine && s?.pid == nil) { if let s { startup.change(s, .start) { tasks.say($0) } } }
                TaskButton(look: look, title: "Stop", symbol: "stop", isOn: mine && s?.pid != nil) { if let s { startup.change(s, .stop) { tasks.say($0) } } }
                TaskButton(look: look, title: "Restart", symbol: "arrow.clockwise", isOn: mine && s?.pid != nil) { if let s { startup.change(s, .restart) { tasks.say($0) } } }
            }
            PlainTable(look: look, titles: [("Name", 0), ("PID", 80), ("Status", 110), ("Group", 110)]) {
                ForEach(all) { v in line(v) }
                if all.isEmpty { Text(L(startup.services.isEmpty ? "One moment…" : "Nothing found")).font(.system(size: 13)).foregroundStyle(look.dim).padding(.top, 50) }
            }
        }
        .onAppear { startup.loadServices() }
        .onChange(of: tasks.tick) { _, t in if t % 5 == 0 { startup.loadServices() } }
    }

    private var found: [ToolOutput.Service] {
        let q = tasks.search.trimmingCharacters(in: .whitespaces), pid = Int32(q)
        return q.isEmpty ? startup.services : startup.services.filter { s in s.label.localizedCaseInsensitiveContains(q) || (pid != nil && s.pid == pid) }
    }

    private func line(_ v: ToolOutput.Service) -> some View {
        let isOn = v.pid != nil, pid = v.pid.map { String($0) } ?? ""
        return HoverButton(look: look, radius: 8, selected: startup.selected == v.id, help: v.label, action: { startup.selected = v.id }) {
            HStack(spacing: 0) {
                Text(v.label).font(.system(size: 12.5)).lineLimit(1).truncationMode(.middle).padding(.horizontal, 8).frame(maxWidth: .infinity, alignment: .leading)
                cell(pid, 80, look.text)
                cell(L(isOn ? "Running" : "Stopped"), 110, isOn ? look.text : look.dim)
                cell(L(v.isSystem ? "System" : "Yours"), 110, look.dim)
            }
            .frame(height: 30).padding(.horizontal, 8)
        }
    }

    private func cell(_ text: String, _ width: CGFloat, _ color: Color) -> some View {
        Text(text).font(.system(size: 12)).monospacedDigit().foregroundStyle(color).padding(.horizontal, 8).frame(width: width, alignment: .trailing)
    }
}

// MARK: Settings

private struct TaskSettingsPage: View {
    @ObservedObject var tasks: TaskManagerModel
    @ObservedObject var shell: ShellModel
    private var look: Look { tasks.look }

    var body: some View {
        VStack(spacing: 0) {
            PageHead(look: look, title: "Settings") { EmptyView() }
            Rectangle().fill(look.text.opacity(0.1)).frame(height: 1)
            ScrollView {
                VStack(spacing: 18) {
                    TaskOptions(shell: shell, look: look)
                    SettingsGroup(look: look) {
                        SettingsRow(look: look, name: "Copy everything as text", detail: "Names, amounts and what's used right now") { PillButton(look: look, title: "Copy") { tasks.copySummary() } }
                    }
                    FlexOptions(shell: shell, look: look)
                }
                .padding(.horizontal, 24).padding(.vertical, 18).frame(maxWidth: 640)
            }
        }
    }
}

/// The same options here and in Tessera's own settings.
struct TaskOptions: View {
    @ObservedObject var shell: ShellModel
    let look: Look

    var body: some View {
        SettingsGroup(look: look, title: "Task Manager", note: "") {
            choice("Look", "dev:task_look", ["windows": "Like Windows", "tessera": "Tessera"])
            choice("Opens on", "dev:task_page", ["processes": "Processes", "performance": "Performance", "history": "App history", "startup": "Startup apps", "users": "Users", "details": "Details", "services": "Services"])
            choice("Update speed", "dev:task_speed", ["high": "High", "normal": "Normal", "low": "Low", "paused": "Paused"])
            onOff("Always on top", "dev:task_top")
            onOff("Group by type", "dev:task_groups")
            onOff("Compact lines", "dev:task_compact")
        }
    }

    private func choice(_ name: String, _ key: String, _ names: [String: String]) -> some View {
        SettingsRow(look: look, name: name) {
            Picker("", selection: Binding(get: { shell.config.text(key) }, set: { shell.setOption(key, $0) })) {
                if case .choice(let all)? = Config.options[key]?.kind { ForEach(all, id: \.self) { Text(L(names[$0] ?? $0)).tag($0) } }
            }
            .labelsHidden().fixedSize().accessibilityLabel(L(name))
        }
    }

    private func onOff(_ name: String, _ key: String) -> some View {
        SettingsRow(look: look, name: name) {
            Toggle("", isOn: Binding(get: { shell.config.bool(key) }, set: { shell.setOption(key, $0 ? "true" : "false") })).labelsHidden().toggleStyle(.switch).accessibilityLabel(L(name))
        }
    }
}
