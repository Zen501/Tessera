import AppKit
import CoreGraphics
import NewDockKit
import SwiftUI
import TesseraCore

/// Your to-dos and notes, for the dashboard, the desktop and the launcher. Saves itself a moment after every change.
@MainActor
final class NotesModel: ObservableObject {
    @Published var book: Notebook { didSet { if book != oldValue { saveSoon() } } }
    /// Can still be brought back.
    @Published private(set) var removed: Notebook.Removed?
    /// Goes up when the cursor should go into the note: the one on the dashboard, or the one on the desktop.
    @Published private(set) var wantsNote = 0
    private var wantsSmall: Bool?
    var report: (String, String) -> Void = { _, _ in }
    private var damaged: String?, failed = false
    @Published private(set) var today = Day()
    /// Ticked a moment ago. They move down once you've seen the tick.
    @Published private(set) var staying: Set<UUID> = []
    /// The to-do that's being typed.
    @Published var draft = Draft()
    @Published private(set) var picking: Pick?
    var newDay: () -> Void = {}
    private var clock: Timer?
    private var saving: Timer?
    private var removals = 0

    init() {
        let found = Notebook.load()
        if let b = found.book { book = b } else {
            book = Notebook()
            // The one note there was before 0.9.3.
            if let old = UserDefaults.standard.string(forKey: "note"), !old.isEmpty { book.new(old) }
        }
        damaged = found.kept
        clock = every(30) { [weak self] in
            guard let self, Day() != self.today else { return }
            withAnimation(FrameMotion.move) { self.today = Day() }
            self.newDay()
        }
    }

    struct Draft: Equatable { var important = false, day: Day? }
    /// Whose day is being picked, and whether on the desktop's small window.
    struct Pick: Equatable {
        enum For: Equatable { case new, todo(UUID), note(UUID) }
        var what: For, small: Bool
        var isNote: Bool { if case .note = what { return true }; return false }
    }

    func pick(_ what: Pick.For, small: Bool) { let p = Pick(what: what, small: small); withAnimation(FrameMotion.move) { picking = picking == p ? nil : p } }
    func stopPicking() { if picking != nil { withAnimation(FrameMotion.move) { picking = nil } } }
    func day(of p: Pick) -> Day? {
        switch p.what {
        case .new: return draft.day
        case .todo(let id): return book.todos.first { $0.id == id }?.day
        case .note(let id): return book.notes.first { $0.id == id }?.day
        }
    }
    func plan(_ p: Pick, _ day: Day?) {
        withAnimation(FrameMotion.move) {
            switch p.what {
            case .new: draft.day = day
            case .todo(let id): book.plan(todo: id, day)
            case .note(let id): book.plan(note: id, day)
            }
            picking = nil
        }
    }

    func tick(_ id: UUID) {
        guard let t = book.todos.first(where: { $0.id == id }) else { return }
        withAnimation(FrameMotion.move) {
            if t.done { staying.remove(id) } else { staying.insert(id) }
            book.toggle(id)
        }
        after(0.75) { [weak self] in if self?.staying.contains(id) == true { withAnimation(FrameMotion.move) { _ = self?.staying.remove(id) } } }
    }

    /// Once there's somewhere to say it.
    func check() { if let d = damaged { damaged = nil; report("Your notes couldn't be read", L("They're kept in %@", (d as NSString).lastPathComponent)) } }

    private func saveSoon() {
        guard saving == nil else { return }
        saving = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.save() } }
    }

    func save() {
        guard saving != nil else { return }
        saving?.invalidate()
        saving = nil
        do { try book.save(); failed = false } catch {
            // Said once, and tried again with the next change.
            if !failed { failed = true; report("Your notes can't be saved", error.localizedDescription) }
        }
    }

    func remove(_ r: Notebook.Removed?) {
        guard let r else { return }
        withAnimation(FrameMotion.move) { removed = r }
        removals += 1
        let n = removals
        after(7) { [weak self] in if self?.removals == n { withAnimation(FrameMotion.move) { self?.removed = nil } } }
    }
    func undo() {
        guard let r = removed else { return }
        withAnimation(FrameMotion.move) { book.restore(r); removed = nil }
    }

    func write(small: Bool = false) { wantsSmall = small; wantsNote += 1 }
    /// Only the first one who asks gets it, so nothing else takes the keyboard later.
    func takeWish(small: Bool) -> Bool {
        guard wantsSmall == small else { return false }
        wantsSmall = nil
        return true
    }
    func newNote(small: Bool = false) { withAnimation(FrameMotion.move) { book.new() }; write(small: small) }
    func open(_ id: UUID) { if book.open != id { withAnimation(FrameMotion.move) { book.open = id } } }

    static func color(_ i: Int, _ look: Look) -> Color {
        let all: [Color] = [look.accent, .yellow, .green, .blue, .pink, .orange]
        return all[abs(i) % all.count]
    }
    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

// MARK: - Days

extension Date.FormatStyle {
    /// In Tessera's language and the calendar this Mac uses, so names fit the days next to them.
    var ours: Date.FormatStyle { var s = locale(Strings.locale); s.calendar = .current; return s }
}

/// The box with the day in it. It's quiet while there's time, and gets redder every day of the last week.
struct DayBox: View {
    let look: Look
    let day: Day
    let today: Day
    var isSmall = false

    static func color(_ day: Day, _ today: Day, _ look: Look) -> Color {
        let c = day.closeness(from: today)
        return c == 0 ? look.dim : Color(hue: 0.125 * (1 - c), saturation: 0.72 + 0.1 * c, brightness: look.theme.isLight ? 0.66 + 0.16 * c : 1 - 0.06 * c)
    }
    static func words(_ day: Day, _ today: Day) -> String {
        guard let w = day.words(from: today) else { return day.date.formatted((abs(day.left(from: today)) < 300 ? Date.FormatStyle.dateTime.day().month() : .dateTime.day().month().year()).ours) }
        return w.value.isEmpty ? L(w.text) : L(w.text, w.value)
    }

    var body: some View {
        let color = Self.color(day, today, look), now = day.left(from: today) <= 1
        HStack(spacing: 5) {
            Image(systemName: day < today ? "exclamationmark.triangle.fill" : "calendar").font(.system(size: isSmall ? 8.5 : 10.5, weight: .bold))
            Text(Self.words(day, today)).font(.system(size: isSmall ? 10 : 11.5, weight: .semibold)).lineLimit(1).fixedSize()
        }
        .foregroundStyle(now ? .white : color)
        .padding(.horizontal, isSmall ? 6 : 9).frame(height: isSmall ? 18 : 24)
        .background(RoundedRectangle(cornerRadius: isSmall ? 6 : 8, style: .continuous).fill(color.opacity(now ? 1 : 0.12 + 0.2 * day.closeness(from: today))))
        .overlay(RoundedRectangle(cornerRadius: isSmall ? 6 : 8, style: .continuous).strokeBorder(color.opacity(now ? 0 : 0.35), lineWidth: 1))
        .shadow(color: color.opacity(now && !isSmall ? 0.35 : 0), radius: 6, x: 0, y: 2)
        .contentTransition(.opacity)
        .help(day.date.formatted(.dateTime.weekday(.wide).day().month(.wide).year().ours))
    }
}

/// A red dot while something is due. For the bar and the tab.
struct DueDot: View {
    @ObservedObject var notes: NotesModel
    var body: some View {
        let due = !notes.book.due(today: notes.today).isEmpty
        Circle().fill(Color(hue: 0, saturation: 0.8, brightness: 0.95)).frame(width: 7, height: 7).scaleEffect(due ? 1 : 0.01).opacity(due ? 1 : 0)
            .animation(FrameMotion.open, value: due).allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// A month to pick from, with the usual days one click away.
private struct DayPicker: View {
    let look: Look
    @ObservedObject var notes: NotesModel
    let pick: NotesModel.Pick
    @StateObject private var month = Local(Date())
    private static let cell = CGSize(width: 35, height: 27)

    var body: some View {
        let chosen = notes.day(of: pick), today = notes.today
        VStack(spacing: 8) {
            HStack(spacing: 0) {
                arrow("chevron.left", "The month before", -1)
                Text(month.value.formatted(.dateTime.month(.wide).year().ours)).font(.system(size: 13, weight: .bold)).frame(maxWidth: .infinity).contentTransition(.numericText())
                arrow("chevron.right", "The next month", 1)
            }
            .frame(height: 28)
            grid(chosen, today)
            HStack(spacing: 5) {
                quick("Today", today, chosen)
                quick("Tomorrow", today.adding(1), chosen)
                if chosen == nil { quick("Next week", today.adding(7), chosen) } else { button("No day", false) { notes.plan(pick, nil) } }
            }
        }
        .padding(10).frame(width: Self.cell.width * 7 + 20)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(look.base))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(look.text.opacity(0.12), lineWidth: 1).allowsHitTesting(false))
        .shadow(color: .black.opacity(0.3), radius: 18, x: 0, y: 8)
        .contentShape(Rectangle())
        .onTapGesture {}
        .onAppear { if let c = chosen { month.value = c.date } }
    }

    private func grid(_ chosen: Day?, _ today: Day) -> some View {
        let cal = Calendar.current, start = cal.dateInterval(of: .month, for: month.value)?.start ?? month.value
        let count = cal.range(of: .day, in: .month, for: month.value)?.count ?? 30, lead = (cal.component(.weekday, from: start) - cal.firstWeekday + 7) % 7
        let names = cal.veryShortWeekdaySymbols, first = Day(start.addingTimeInterval(43200)), marked = notes.book.days
        return VStack(spacing: 0) {
            HStack(spacing: 0) { ForEach(0..<7, id: \.self) { i in Text(names[(i + cal.firstWeekday - 1) % 7]).frame(width: Self.cell.width, height: 16) } }.font(.system(size: 10, weight: .semibold)).foregroundStyle(look.dim)
            // Always six rows, so the card keeps its size.
            ForEach(0..<6, id: \.self) { row in
                HStack(spacing: 0) {
                    ForEach(0..<7, id: \.self) { column in
                        let n = row * 7 + column - lead
                        if n >= 0, n < count { cell(n + 1, first.adding(n), chosen, today, marked) } else { Color.clear.frame(width: Self.cell.width, height: Self.cell.height) }
                    }
                }
            }
        }
        .id(start).transition(.opacity)
    }

    private func cell(_ n: Int, _ day: Day, _ chosen: Day?, _ today: Day, _ marked: Set<Day>) -> some View {
        let on = day == chosen
        return HoverButton(look: look, radius: 9, help: DayBox.words(day, today), action: { notes.plan(pick, day) }) {
            Text(verbatim: "\(n)").font(.system(size: 12, weight: on || day == today ? .bold : .medium)).monospacedDigit()
                .foregroundStyle(on ? look.onAccent : day == today ? look.accent : look.text)
                .frame(width: Self.cell.width, height: Self.cell.height)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(on ? look.accent : .clear).padding(1))
                .overlay(alignment: .bottom) { if marked.contains(day), !on { Circle().fill(DayBox.color(day, today, look)).frame(width: 4, height: 4).padding(.bottom, 2) } }
        }
        .opacity(day < today ? 0.35 : 1).disabled(day < today)
    }

    private func arrow(_ symbol: String, _ name: String, _ by: Int) -> some View {
        HoverButton(look: look, radius: 10, help: name, action: { withAnimation(FrameMotion.move) { month.value = Calendar.current.date(byAdding: .month, value: by, to: month.value) ?? month.value } }) {
            Image(systemName: symbol).font(.system(size: 12, weight: .bold)).foregroundStyle(look.accent).frame(width: 36, height: 28)
        }
    }
    private func quick(_ name: String, _ day: Day, _ chosen: Day?) -> some View { button(name, day == chosen) { notes.plan(pick, day) } }
    private func button(_ name: String, _ on: Bool, _ action: @escaping () -> Void) -> some View {
        HoverButton(look: look, radius: 10, help: name, action: action) {
            Text(L(name)).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(on ? look.onAccent : look.accent).lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity).frame(height: 30)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(on ? look.accent : look.accent.opacity(0.14)))
        }
    }
}

/// The picker over what's under it. Clicking next to it closes it.
private struct PickerLayer: View {
    let look: Look
    @ObservedObject var notes: NotesModel
    let small: Bool
    /// nil for both.
    let forNotes: Bool?

    var body: some View {
        if let p = notes.picking, p.small == small, forNotes == nil || forNotes == p.isNote {
            ZStack {
                look.base.opacity(0.55).contentShape(Rectangle()).onTapGesture { notes.stopPicking() }.transition(.opacity)
                DayPicker(look: look, notes: notes, pick: p).transition(.scale(scale: 0.86).combined(with: .opacity))
            }
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
    }
}

/// Marks something as important.
private let flagColor = Color(hue: 0.075, saturation: 0.85, brightness: 1)

private struct FlagButton: View {
    let look: Look
    let on: Bool
    var size: CGFloat = 34
    let action: () -> Void
    var body: some View {
        HoverButton(look: look, radius: 10, help: on ? "Not important" : "Important", action: action) {
            Image(systemName: on ? "flag.fill" : "flag").font(.system(size: size * 0.41, weight: .semibold)).foregroundStyle(on ? flagColor : look.dim)
                .scaleEffect(on ? 1.12 : 1).frame(width: size, height: size).animation(FrameMotion.open, value: on)
        }
    }
}

// MARK: - The page

/// To-dos on the left, notes on the right. Everything can be typed right away.
struct NotesPage: View {
    @ObservedObject var model: ShellModel
    @ObservedObject var notes: NotesModel
    private var look: Look { model.look }

    var body: some View {
        HStack(spacing: 12) {
            TodoList(look: look, notes: notes, animates: model.animates).padding(14).frame(width: 316).background(back)
                .overlay { PickerLayer(look: look, notes: notes, small: false, forNotes: false) }
            HStack(spacing: 0) {
                NoteList(look: look, notes: notes).frame(width: 178)
                look.text.opacity(0.1).frame(width: 1).padding(.vertical, 14)
                NotePane(look: look, notes: notes)
            }
            .background(back)
            .overlay { PickerLayer(look: look, notes: notes, small: false, forNotes: true) }
        }
        .overlay(alignment: .bottom) { UndoBar(look: look, notes: notes).padding(.bottom, 12) }
        .onDisappear { notes.stopPicking(); notes.save() }
    }

    private var back: some View { RoundedRectangle(cornerRadius: 22, style: .continuous).fill(look.surface.opacity(look.glass ? 0.4 : 0.75)) }
}

/// "Deleted", with a way back.
struct UndoBar: View {
    let look: Look
    @ObservedObject var notes: NotesModel

    var body: some View {
        if notes.removed != nil {
            HStack(spacing: 12) {
                Text(L("Deleted")).font(.system(size: 13, weight: .medium))
                PillButton(look: look, title: "Undo", filled: true) { notes.undo() }
            }
            .padding(.leading, 18).padding(.trailing, 7).frame(height: 44)
            .background(Capsule().fill(look.base)).overlay(Capsule().strokeBorder(look.text.opacity(0.14), lineWidth: 1).allowsHitTesting(false))
            .transition(.offset(y: 40).combined(with: .opacity))
        }
    }
}

// MARK: - To-dos

struct TodoList: View {
    let look: Look
    @ObservedObject var notes: NotesModel
    let animates: Bool
    var isSmall = false
    @StateObject private var typed = Local("")
    @StateObject private var editing = Local<UUID?>(nil)

    var body: some View {
        let words = typed.value.trimmingCharacters(in: .whitespaces), read = Day.read(words, today: notes.today)
        VStack(spacing: 8) {
            VStack(spacing: 6) {
                HStack(spacing: 10) {
                    Image(systemName: "plus").font(.system(size: 13, weight: .bold)).foregroundStyle(look.accent)
                    TextField("", text: Binding(get: { typed.value }, set: { typed.value = $0 }), prompt: Text(L("Add a to-do, then press Return")).foregroundColor(look.dim))
                        .textFieldStyle(.plain).font(.system(size: 14)).onSubmit(add)
                    Button(action: add) { Image(systemName: "return").font(.system(size: 12, weight: .bold)).foregroundStyle(look.onAccent).frame(width: 34, height: 28).background(Capsule().fill(look.accent)) }
                        .buttonStyle(SoftPress()).accessibilityLabel(L("Add")).scaleEffect(words.isEmpty ? 0.5 : 1).opacity(words.isEmpty ? 0 : 1).allowsHitTesting(!words.isEmpty)
                }
                .padding(.leading, 14).padding(.trailing, 7).frame(height: 42)
                if !words.isEmpty || notes.draft != NotesModel.Draft() || notes.picking?.what == .new {
                    options(read.important, read.day).transition(.offset(y: -14).combined(with: .opacity))
                }
            }
            .background(RoundedRectangle(cornerRadius: 21, style: .continuous).fill(look.text.opacity(0.07)))
            .animation(animates ? FrameMotion.move : nil, value: words.isEmpty)
            if notes.book.todos.isEmpty { empty.transition(.opacity) } else {
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 3) {
                        ForEach(notes.book.sorted(today: notes.today, staying: notes.staying)) { t in
                            TodoRow(look: look, todo: t, notes: notes, editing: editing, isSmall: isSmall)
                                .transition(.asymmetric(insertion: .offset(y: -18).combined(with: .opacity), removal: .offset(x: 40).combined(with: .opacity)))
                        }
                    }
                    .padding(.bottom, 14)
                }
                .frame(maxHeight: .infinity)
                // Rows fade out at the bottom instead of being cut.
                .mask { VStack(spacing: 0) { Color.black; LinearGradient(colors: [.black, .black.opacity(0)], startPoint: .top, endPoint: .bottom).frame(height: 16) } }
                foot
            }
        }
    }

    /// What the new to-do gets. A day or a "!" that you typed shows up here before you press Return.
    private func options(_ important: Bool, _ day: Day?) -> some View {
        let on = notes.draft.important || important, d = notes.draft.day ?? day
        return HStack(spacing: 6) {
            HoverButton(look: look, radius: 10, help: "Important", action: { withAnimation(FrameMotion.move) { notes.draft.important.toggle() } }) {
                HStack(spacing: 6) {
                    Image(systemName: on ? "flag.fill" : "flag").font(.system(size: 11.5, weight: .bold))
                    Text(L("Important")).font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(on ? flagColor : look.dim).padding(.horizontal, 11).frame(height: 30)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(on ? flagColor.opacity(0.16) : look.text.opacity(0.06)))
            }
            Button { notes.pick(.new, small: isSmall) } label: {
                Group {
                    if let d { DayBox(look: look, day: d, today: notes.today) } else {
                        HStack(spacing: 6) {
                            Image(systemName: "calendar").font(.system(size: 11.5, weight: .bold))
                            Text(L("Day")).font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundStyle(look.dim).padding(.horizontal, 11).frame(height: 30).background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(look.text.opacity(0.06)))
                    }
                }
                .frame(height: 30).contentShape(Rectangle())
            }
            .buttonStyle(SoftPress()).accessibilityLabel(L("Choose a day…"))
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8).padding(.bottom, 8)
        .animation(FrameMotion.move, value: d)
    }

    private func add() {
        guard !typed.value.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        withAnimation(animates ? FrameMotion.open : nil) {
            _ = notes.book.add(typed.value, important: notes.draft.important, day: notes.draft.day, today: notes.today)
            typed.value = ""
            notes.draft = NotesModel.Draft()
        }
        notes.stopPicking()
    }

    private var foot: some View {
        let done = notes.book.todos.count - notes.book.left, all = max(notes.book.todos.count, 1)
        return HStack(spacing: 10) {
            // How much of it is done.
            ZStack {
                Circle().stroke(look.text.opacity(0.12), style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                Circle().trim(from: 0, to: CGFloat(done) / CGFloat(all)).stroke(look.accent, style: StrokeStyle(lineWidth: 3.5, lineCap: .round)).rotationEffect(.degrees(-90))
            }
            .frame(width: 18, height: 18)
            Text(notes.book.left == 0 ? L("All done") : L("%@ left", "\(notes.book.left)")).font(.system(size: 12, weight: .medium)).foregroundStyle(look.dim).contentTransition(.numericText())
            Spacer()
            if done > 0 { PillButton(look: look, title: "Clear done") { withAnimation(FrameMotion.move) { notes.remove(notes.book.removeDone()) } }.transition(.opacity) }
        }
        .padding(.leading, 4).frame(height: 30)
        .animation(FrameMotion.move, value: done)
    }

    private var empty: some View {
        VStack(spacing: 10) {
            Image(systemName: "checklist").font(.system(size: 34, weight: .medium)).foregroundStyle(look.sweep)
            Text(L("Nothing to do")).font(.system(size: 14, weight: .semibold))
            Text(L("Type “call Ahmed tomorrow” and it gets its day. A ! makes it important, and a pasted list becomes to-dos.")).font(.system(size: 11.5)).foregroundStyle(look.dim).multilineTextAlignment(.center)
        }
        .padding(.horizontal, 14).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The hook that draws itself into the circle.
private struct Hook: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX + r.width * 0.27, y: r.minY + r.height * 0.53))
        p.addLine(to: CGPoint(x: r.minX + r.width * 0.44, y: r.minY + r.height * 0.69))
        p.addLine(to: CGPoint(x: r.minX + r.width * 0.74, y: r.minY + r.height * 0.34))
        return p
    }
}

/// Click anywhere on it to tick it off.
private struct TodoRow: View {
    let look: Look
    let todo: Notebook.Todo
    @ObservedObject var notes: NotesModel
    @ObservedObject var editing: Local<UUID?>
    let isSmall: Bool
    @StateObject private var hover = Local(false)
    @StateObject private var text = Local("")
    private var flagged: Bool { todo.important && !todo.done }

    var body: some View {
        HStack(spacing: 11) {
            box
            if editing.value == todo.id {
                TextField("", text: $text.value, prompt: nil).textFieldStyle(.plain).font(.system(size: 13.5)).onSubmit(finish).background(TakesCursor())
                small("checkmark", "Save", finish)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Text(todo.text).font(.system(size: 13.5, weight: flagged ? .semibold : .regular)).strikethrough(todo.done, color: look.dim).foregroundStyle(todo.done ? look.dim : look.text).lineLimit(3)
                    if let d = todo.day, !todo.done {
                        Button { notes.pick(.todo(todo.id), small: isSmall) } label: { DayBox(look: look, day: d, today: notes.today) }.buttonStyle(SoftPress()).transition(.scale(scale: 0.7).combined(with: .opacity))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if flagged { Image(systemName: "flag.fill").font(.system(size: 12, weight: .bold)).foregroundStyle(flagColor).padding(.trailing, 6).transition(.scale(scale: 0.4).combined(with: .opacity)) }
            }
        }
        .padding(.leading, 10).padding(.trailing, 5).padding(.vertical, 7).frame(minHeight: 40)
        .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(flagged ? flagColor.opacity(hover.value ? 0.17 : 0.1) : look.text.opacity(hover.value ? 0.08 : 0)))
        // Over the text, so nothing moves when the pointer passes by.
        .overlay(alignment: .trailing) { if hover.value, editing.value != todo.id { tools.transition(.offset(x: 12).combined(with: .opacity)) } }
        .contentShape(Rectangle())
        .onTapGesture { if editing.value != todo.id { notes.tick(todo.id) } }
        .onHover { h in withAnimation(.easeOut(duration: 0.16)) { hover.value = h } }
        .popMenu {[
            MenuEntry(todo.done ? "Not done yet" : "Done", symbol: todo.done ? "circle" : "checkmark.circle") { notes.tick(todo.id) },
            MenuEntry(todo.important ? "Not important" : "Important", symbol: todo.important ? "flag.slash" : "flag") { flag() },
            MenuEntry("Choose a day…", symbol: "calendar") { notes.pick(.todo(todo.id), small: isSmall) },
            MenuEntry("Edit", symbol: "pencil") { edit() },
            MenuEntry("Copy", symbol: "doc.on.doc") { NotesModel.copy(todo.text) },
            .separator,
            MenuEntry("Delete", symbol: "trash") { delete() },
        ]}
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
        .accessibilityAction { notes.tick(todo.id) }
    }

    private var box: some View {
        ZStack {
            Circle().strokeBorder(hover.value || todo.done ? look.accent : look.dim.opacity(0.8), lineWidth: 1.8)
            Circle().fill(look.accent).scaleEffect(todo.done ? 1 : 0.01)
            Hook().trim(from: 0, to: todo.done ? 1 : 0).stroke(look.onAccent, style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
        }
        .frame(width: 20, height: 20)
        .animation(FrameMotion.open, value: todo.done)
    }

    private var tools: some View {
        HStack(spacing: 0) {
            if !todo.done {
                FlagButton(look: look, on: todo.important, size: 30, action: flag)
                small("calendar", "Choose a day…") { notes.pick(.todo(todo.id), small: isSmall) }
            }
            small("pencil", "Edit", edit)
            small("xmark", "Delete", delete)
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(look.base).shadow(color: .black.opacity(0.18), radius: 6, x: 0, y: 2))
        .padding(.trailing, 4)
    }

    private func flag() { withAnimation(FrameMotion.move) { notes.book.mark(todo: todo.id, important: !todo.important) } }
    private func delete() { withAnimation(FrameMotion.move) { notes.remove(notes.book.remove(todos: [todo.id])) } }
    private func edit() { text.value = todo.text; withAnimation(FrameMotion.move) { editing.value = todo.id } }
    private func finish() {
        withAnimation(FrameMotion.move) { editing.value = nil; notes.remove(notes.book.edit(todo.id, text.value)) }
    }

    private func small(_ symbol: String, _ name: String, _ action: @escaping () -> Void) -> some View {
        HoverButton(look: look, radius: 9, help: name, action: action) { Image(systemName: symbol).font(.system(size: 12, weight: .bold)).foregroundStyle(look.dim).frame(width: 30, height: 30) }
    }
}

/// Behind a text field: puts the cursor in it as soon as it's there.
struct TakesCursor: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let v = NSView(frame: .zero)
        after(0.05) { [weak v] in
            guard let v, let window = v.window else { return }
            let mine = v.convert(v.bounds, to: nil)
            guard let all = window.contentView, let field = Self.field(in: all, at: mine) else { return }
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(field)
        }
        return v
    }
    func updateNSView(_ v: NSView, context: Context) {}

    @MainActor
    private static func field(in v: NSView, at place: CGRect) -> NSTextField? {
        if let f = v as? NSTextField, f.isEditable, f.convert(f.bounds, to: nil).intersects(place) { return f }
        for s in v.subviews { if let f = field(in: s, at: place) { return f } }
        return nil
    }
}

// MARK: - Notes

/// All notes by their first line.
private struct NoteList: View {
    let look: Look
    @ObservedObject var notes: NotesModel

    var body: some View {
        VStack(spacing: 8) {
            HoverButton(look: look, radius: 14, help: "New note", action: { notes.newNote() }) {
                HStack(spacing: 8) {
                    Image(systemName: "square.and.pencil").font(.system(size: 13, weight: .bold))
                    Text(L("New note")).font(.system(size: 13, weight: .semibold))
                }
                .foregroundStyle(look.accent).frame(maxWidth: .infinity).frame(height: 38)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(look.accent.opacity(0.14)))
            }
            ScrollView(showsIndicators: false) {
                VStack(spacing: 3) { ForEach(notes.book.listed(today: notes.today)) { row($0) } }.animation(FrameMotion.move, value: notes.book.listed(today: notes.today).map(\.id))
            }
        }
        .padding(12)
    }

    private func row(_ n: Notebook.Note) -> some View {
        let on = notes.book.current?.id == n.id
        return HoverButton(look: look, radius: 12, selected: on, help: n.title.isEmpty ? "New note" : n.title, action: { notes.open(n.id); notes.write() }) {
            HStack(spacing: 9) {
                Capsule().fill(NotesModel.color(n.color, look)).frame(width: 4, height: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(n.title.isEmpty ? L("New note") : n.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(n.title.isEmpty ? look.dim : look.text).lineLimit(1)
                    if let d = n.day { DayBox(look: look, day: d, today: notes.today, isSmall: true) } else {
                        Text(n.preview.isEmpty ? n.edited.formatted(.dateTime.day().month().locale(Strings.locale)) : n.preview).font(.system(size: 11)).foregroundStyle(look.dim).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if n.important { Image(systemName: "flag.fill").font(.system(size: 11, weight: .bold)).foregroundStyle(flagColor).transition(.scale(scale: 0.4).combined(with: .opacity)) }
            }
            .padding(.horizontal, 9).frame(height: 50)
        }
        .popMenu {[
            MenuEntry(n.important ? "Not important" : "Important", symbol: n.important ? "flag.slash" : "flag") { withAnimation(FrameMotion.move) { notes.book.mark(note: n.id, important: !n.important) } },
            MenuEntry("Choose a day…", symbol: "calendar") { notes.pick(.note(n.id), small: false) },
            MenuEntry("Move to the top", symbol: "arrow.up.to.line") { withAnimation(FrameMotion.move) { notes.book.moveNoteToTop(n.id) } },
            MenuEntry("Copy", symbol: "doc.on.doc") { NotesModel.copy(n.text) },
            .separator,
            MenuEntry("Delete", symbol: "trash") { withAnimation(FrameMotion.move) { notes.remove(notes.book.remove(note: n.id)) } },
        ]}
    }
}

/// The open note with its few buttons.
struct NotePane: View {
    let look: Look
    @ObservedObject var notes: NotesModel
    /// On the desktop there's less room.
    var isSmall = false
    @StateObject private var editor = EditorHandle()
    @StateObject private var copied = Local(false)

    var body: some View {
        VStack(spacing: 0) {
            if let n = notes.book.current {
                HStack(spacing: isSmall ? 0 : 2) {
                    button("checklist", "Boxes to tick") { editor.view?.mark(NoteText.box) }
                    button("list.bullet", "Points") { editor.view?.mark(NoteText.bullet) }
                    if !isSmall { button("calendar.badge.clock", "Today's date") { editor.view?.type(Date().formatted(.dateTime.weekday(.wide).day().month(.wide).hour().minute().locale(Strings.locale)) + " ") } }
                    Spacer(minLength: 0)
                    if let d = n.day {
                        Button { notes.pick(.note(n.id), small: isSmall) } label: { DayBox(look: look, day: d, today: notes.today).frame(height: 34).contentShape(Rectangle()) }
                            .buttonStyle(SoftPress()).padding(.trailing, 2).transition(.scale(scale: 0.7).combined(with: .opacity))
                    } else { button("calendar", "Choose a day…") { notes.pick(.note(n.id), small: isSmall) } }
                    FlagButton(look: look, on: n.important, size: 31) { withAnimation(FrameMotion.move) { notes.book.mark(note: n.id, important: !n.important) } }
                    if !isSmall {
                        HoverButton(look: look, radius: 10, help: "Another color", action: { withAnimation(FrameMotion.move) { notes.book.paint(n.id, n.color + 1) } }) {
                            Circle().fill(NotesModel.color(n.color, look)).frame(width: 14, height: 14).frame(width: 31, height: 34)
                        }
                    }
                    if !isSmall {
                        button(copied.value ? "checkmark" : "doc.on.doc", "Copy the note") {
                            NotesModel.copy(n.text)
                            copied.value = true
                            after(1.2) { copied.value = false }
                        }
                    }
                    if isSmall { button("plus", "New note") { notes.newNote(small: true) } }
                    button("trash", "Delete the note") { withAnimation(FrameMotion.move) { notes.remove(notes.book.remove(note: n.id)) } }
                }
                .padding(.horizontal, isSmall ? 6 : 10).padding(.top, isSmall ? 0 : 8)
                .animation(FrameMotion.move, value: n.day)
                NoteEditor(look: look, text: n.text, wants: notes.wantsNote, handle: editor, takeWish: { notes.takeWish(small: isSmall) }) { notes.book.write($0, in: n.id) }
                    .id(n.id).transition(.opacity)
                    .overlay(alignment: .topLeading) {
                        if n.text.isEmpty { Text(L("Write here. Start a line with - for a point or [] for a box.")).font(.system(size: 14)).foregroundStyle(look.dim).padding(.horizontal, 19).padding(.top, 8).allowsHitTesting(false) }
                    }
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "note.text").font(.system(size: 34, weight: .medium)).foregroundStyle(look.sweep)
                    PillButton(look: look, title: "New note", filled: true) { notes.newNote(small: isSmall) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func button(_ symbol: String, _ name: String, _ action: @escaping () -> Void) -> some View {
        HoverButton(look: look, radius: 10, help: name, action: action) { Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(look.dim).frame(width: 31, height: 34) }
    }
}

/// Lets the buttons reach the text.
@MainActor
final class EditorHandle: ObservableObject { weak var view: NoteTextView? }

/// A text view that knows lists: Return starts the next item, "- " and "[] " make points and boxes, and a click ticks a box.
struct NoteEditor: NSViewRepresentable {
    let look: Look
    let text: String
    /// Only here so that a wish brings an update.
    let wants: Int
    let handle: EditorHandle
    let takeWish: () -> Bool
    let changed: (String) -> Void

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var changed: (String) -> Void = { _ in }
        let undo = UndoManager()
        func textDidChange(_ n: Notification) {
            guard let v = n.object as? NoteTextView else { return }
            v.paint()
            changed(v.string)
        }
        /// Undo stays within this note.
        func undoManager(for view: NSTextView) -> UndoManager? { undo }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let v = NoteTextView(frame: CGRect(x: 0, y: 0, width: 300, height: 200)), scroll = NSScrollView(frame: .zero)
        v.isRichText = false
        v.allowsUndo = true
        v.drawsBackground = false
        v.isVerticallyResizable = true
        v.isHorizontallyResizable = false
        v.autoresizingMask = [.width]
        v.minSize = CGSize(width: 0, height: 0)
        v.maxSize = CGSize(width: 1e6, height: 1e6)
        v.textContainer?.widthTracksTextView = true
        v.textContainerInset = CGSize(width: 14, height: 8)
        v.isAutomaticQuoteSubstitutionEnabled = false
        v.isAutomaticDashSubstitutionEnabled = false
        v.isContinuousSpellCheckingEnabled = false
        v.look = look
        v.string = text
        v.paint()
        v.delegate = context.coordinator
        scroll.documentView = v
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        handle.view = v
        if takeWish() { after(0.05) { [weak v] in v?.write() } }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let v = scroll.documentView as? NoteTextView else { return }
        let c = context.coordinator
        c.changed = changed
        handle.view = v
        if v.string != text, !v.hasMarkedText() {
            // Changed in the other place that shows it.
            v.string = text
            c.undo.removeAllActions()
            v.paint()
        }
        let old = v.look?.theme, new = look.theme
        if old?.text != new.text || old?.dim != new.dim || old?.accentA != new.accentA { v.look = look; v.paint() }
        if takeWish() { after(0) { [weak v] in v?.write() } }
    }
}

final class NoteTextView: NSTextView {
    var look: Look?
    private static let links = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Puts the cursor at the end.
    func write() {
        guard let window else { return }
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(self)
        setSelectedRange(NSRange(location: (string as NSString).length, length: 0))
        scrollRangeToVisible(selectedRange())
    }

    private func apply(_ c: NoteText.Change) {
        guard shouldChangeText(in: c.range, replacementString: c.text) else { return }
        textStorage?.replaceCharacters(in: c.range, with: c.text)
        didChangeText()
        setSelectedRange(NSRange(location: min(c.cursor, (string as NSString).length), length: 0))
        scrollRangeToVisible(selectedRange())
    }

    func mark(_ m: String) { window?.makeFirstResponder(self); apply(NoteText.set(m, string, selectedRange())) }
    func type(_ text: String) { window?.makeFirstResponder(self); insertText(text, replacementRange: selectedRange()) }

    override func insertNewline(_ sender: Any?) {
        let s = selectedRange()
        if s.length == 0, !hasMarkedText(), let c = NoteText.newLine(string, at: s.location) { apply(c) } else { super.insertNewline(sender) }
    }

    override func insertText(_ text: Any, replacementRange: NSRange) {
        super.insertText(text, replacementRange: replacementRange)
        guard text as? String == " ", !hasMarkedText(), let c = NoteText.shorthand(string, at: selectedRange().location) else { return }
        apply(c)
    }

    override func mouseDown(with event: NSEvent) {
        let place = characterIndexForInsertion(at: convert(event.locationInWindow, from: nil))
        if event.clickCount == 1, let c = NoteText.tick(string, at: place) {
            let before = selectedRange()
            apply(c)
            setSelectedRange(before)
            return
        }
        super.mouseDown(with: event)
    }

    /// The first line is the title, ticked lines step back, boxes and points stand out, and links can be clicked.
    func paint() {
        guard let look, let all = textStorage, !hasMarkedText() else { return }
        let s = all.string as NSString, text = look.theme.text, dim = look.theme.dim, accent = look.theme.accentA
        let shape = NSMutableParagraphStyle()
        shape.lineSpacing = 4
        let plain: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 14, weight: .regular), .foregroundColor: text, .paragraphStyle: shape]
        all.beginEditing()
        all.setAttributes(plain, range: NSRange(location: 0, length: s.length))
        var at = 0, title = true
        while at < s.length {
            let r = s.lineRange(for: NSRange(location: at, length: 0)), line = s.substring(with: r)
            at = r.location + max(r.length, 1)
            let t = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.isEmpty { continue }
            let space = line.prefix { $0 == " " || $0 == "\t" }.utf16.count, mark = NSRange(location: r.location + space, length: 1)
            if t.hasPrefix("☑") {
                all.addAttributes([.foregroundColor: dim, .strikethroughStyle: NSUnderlineStyle.single.rawValue], range: r)
                all.removeAttribute(.strikethroughStyle, range: mark)
            } else if title, !t.hasPrefix("☐"), !t.hasPrefix("•") {
                all.addAttribute(.font, value: NSFont.systemFont(ofSize: 18, weight: .bold), range: r)
            }
            if t.hasPrefix("☑") || t.hasPrefix("☐") { all.addAttributes([.foregroundColor: accent, .font: NSFont.systemFont(ofSize: 17, weight: .medium)], range: mark) }
            if t.hasPrefix("•") { all.addAttribute(.foregroundColor, value: accent, range: mark) }
            title = false
        }
        if s.length < 20_000 {
            Self.links?.enumerateMatches(in: all.string, options: [], range: NSRange(location: 0, length: s.length)) { m, _, _ in
                if let m, let url = m.url { all.addAttribute(.link, value: url, range: m.range) }
            }
        }
        all.endEditing()
        linkTextAttributes = [.foregroundColor: accent, .underlineStyle: NSUnderlineStyle.single.rawValue]
        insertionPointColor = accent
        typingAttributes = plain
    }
}

// MARK: - On the desktop

/// Both in a small window: switch between them at the top.
struct NotesWidget: View {
    let look: Look
    @ObservedObject var notes: NotesModel
    let animates: Bool
    @StateObject private var side = Local(UserDefaults.standard.string(forKey: "noteWidget") ?? "note")

    var body: some View {
        VStack(spacing: 6) {
            // Something to hold on to, since dragging inside the text selects it.
            Capsule().fill(look.text.opacity(0.25)).frame(width: 36, height: 4).padding(.top, 9)
            HStack(spacing: 4) {
                tab("todo", notes.book.left > 0 ? L("To-dos") + " \(notes.book.left)" : "To-dos")
                tab("note", "Notes")
            }
            .padding(.horizontal, 10)
            Group {
                if side.value == "todo" { TodoList(look: look, notes: notes, animates: animates, isSmall: true).padding(.horizontal, 10).padding(.bottom, 10) } else { NotePane(look: look, notes: notes, isSmall: true).padding(.bottom, 8) }
            }
            .transition(.opacity)
        }
        .overlay(alignment: .bottom) { UndoBar(look: look, notes: notes).padding(.bottom, 8) }
        .overlay { PickerLayer(look: look, notes: notes, small: true, forNotes: nil) }
        .panel(look, radius: look.rounding + 2)
    }

    private func tab(_ id: String, _ name: String) -> some View {
        HoverButton(look: look, radius: 10, selected: side.value == id, help: name, action: { withAnimation(FrameMotion.move) { side.value = id }; UserDefaults.standard.set(id, forKey: "noteWidget") }) {
            Text(L(name)).font(.system(size: 12, weight: .semibold)).foregroundStyle(side.value == id ? look.accent : look.dim).frame(maxWidth: .infinity).frame(height: 28)
        }
    }
}
