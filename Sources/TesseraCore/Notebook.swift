import Foundation

/// Your to-dos and notes. One small file, only on this Mac.
public struct Notebook: Codable, Equatable, Sendable {
    public struct Todo: Codable, Equatable, Sendable, Identifiable {
        public var id = UUID()
        public var text: String
        public var done = false
        public var important = false
        public var day: Day?
        public init(_ text: String, important: Bool = false, day: Day? = nil) { self.text = text; self.important = important; self.day = day }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(UUID.self, forKey: .id)
            text = try c.decode(String.self, forKey: .text)
            // A day or a mark that can't be read costs only itself, never the note.
            done = (try? c.decode(Bool.self, forKey: .done)) ?? false
            important = (try? c.decode(Bool.self, forKey: .important)) ?? false
            day = try? c.decode(Day.self, forKey: .day)
        }
    }
    public struct Note: Codable, Equatable, Sendable, Identifiable {
        public var id = UUID()
        public var text: String
        public var color: Int
        public var edited = Date()
        public var important = false
        public var day: Day?
        public init(_ text: String, color: Int = 0) { self.text = text; self.color = color }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(UUID.self, forKey: .id)
            text = try c.decode(String.self, forKey: .text)
            color = (try? c.decode(Int.self, forKey: .color)) ?? 0
            edited = (try? c.decode(Date.self, forKey: .edited)) ?? Date()
            important = (try? c.decode(Bool.self, forKey: .important)) ?? false
            day = try? c.decode(Day.self, forKey: .day)
        }

        /// The first line with words in it.
        public var title: String {
            for line in text.split(separator: "\n") {
                let t = NoteText.bare(String(line))
                if !t.isEmpty { return String(t.prefix(60)) }
            }
            return ""
        }
        /// What comes after the title, in one line.
        public var preview: String {
            let lines = text.split(separator: "\n").map { NoteText.bare(String($0)) }.filter { !$0.isEmpty }
            return String(lines.dropFirst().joined(separator: "  ").prefix(80))
        }
        public var isEmpty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }
    /// What was deleted last, and where it was.
    public enum Removed: Equatable, Sendable { case todos([(index: Int, todo: Todo)]), note(Int, Note)
        public static func == (a: Removed, b: Removed) -> Bool {
            switch (a, b) {
            case (.todos(let x), .todos(let y)): return x.map(\.todo) == y.map(\.todo) && x.map(\.index) == y.map(\.index)
            case (.note(let i, let x), .note(let j, let y)): return i == j && x == y
            default: return false
            }
        }
    }

    public static let colors = 6
    public var todos: [Todo] = []
    public private(set) var notes: [Note] = []
    /// The note in the editor.
    public var open: UUID?

    public init() {}

    // MARK: To-dos

    /// What's due or over comes first, then what's important, then what has a day, and the rest as it was.
    private static func rank(_ important: Bool, _ day: Day?, _ today: Day) -> (Int, Int) {
        let left = day.map { $0.left(from: today) } ?? Int.max
        return (left <= 0 ? 0 : important ? 1 : 2, left)
    }
    private static func order<T>(_ all: [T], _ key: (T) -> (Int, Int)) -> [T] {
        all.enumerated().map { (key($0.element), $0.offset, $0.element) }.sorted { ($0.0.0, $0.0.1, $0.1) < ($1.0.0, $1.0.1, $1.1) }.map(\.2)
    }

    /// What's left, most pressing first, then what's done. Those in `staying` keep their place although they're done.
    public func sorted(today: Day = Day(), staying: Set<UUID> = []) -> [Todo] {
        let open = todos.filter { !$0.done || staying.contains($0.id) }
        return Self.order(open) { Self.rank($0.important, $0.day, today) } + todos.filter { $0.done && !staying.contains($0.id) }
    }
    public func listed(today: Day = Day()) -> [Note] { Self.order(notes) { Self.rank($0.important, $0.day, today) } }
    /// Everything that has to be done by today, or should have been.
    public func due(today: Day = Day()) -> [String] {
        todos.filter { !$0.done && ($0.day.map { $0 <= today } ?? false) }.map(\.text) + notes.filter { $0.day.map { $0 <= today } ?? false }.map(\.title).filter { !$0.isEmpty }
    }
    /// The days something is planned for.
    public var days: Set<Day> { Set(todos.filter { !$0.done }.compactMap(\.day) + notes.compactMap(\.day)) }
    public var left: Int { todos.lazy.filter { !$0.done }.count }

    /// One for each line, so a pasted list becomes a list. The newest are on top. Says how many there were.
    @discardableResult
    public mutating func add(_ text: String, important: Bool = false, day: Day? = nil, today: Day = Day()) -> Int {
        let lines = text.components(separatedBy: .newlines).map(NoteText.bare).filter { !$0.isEmpty }.prefix(100)
        let new = lines.map { l -> Todo in
            let r = Day.read(l, today: today)
            return Todo(String(r.text.prefix(500)), important: important || r.important, day: day ?? r.day)
        }
        todos.insert(contentsOf: new, at: 0)
        return new.count
    }
    public mutating func toggle(_ id: UUID) { if let i = todos.firstIndex(where: { $0.id == id }) { todos[i].done.toggle() } }
    public mutating func mark(todo id: UUID, important: Bool) { if let i = todos.firstIndex(where: { $0.id == id }) { todos[i].important = important } }
    public mutating func plan(todo id: UUID, _ day: Day?) { if let i = todos.firstIndex(where: { $0.id == id }) { todos[i].day = day } }
    public mutating func mark(note id: UUID, important: Bool) { if let i = notes.firstIndex(where: { $0.id == id }) { notes[i].important = important } }
    public mutating func plan(note id: UUID, _ day: Day?) { if let i = notes.firstIndex(where: { $0.id == id }) { notes[i].day = day } }
    /// Nothing left of the text means it can go.
    public mutating func edit(_ id: UUID, _ text: String) -> Removed? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return remove(todos: [id]) }
        if let i = todos.firstIndex(where: { $0.id == id }) { todos[i].text = t }
        return nil
    }
    public mutating func remove(todos ids: Set<UUID>) -> Removed? {
        let gone = todos.enumerated().filter { ids.contains($0.element.id) }.map { (index: $0.offset, todo: $0.element) }
        guard !gone.isEmpty else { return nil }
        todos.removeAll { ids.contains($0.id) }
        return .todos(gone)
    }
    public mutating func removeDone() -> Removed? { remove(todos: Set(todos.filter(\.done).map(\.id))) }

    // MARK: Notes

    public var current: Note? { notes.first { $0.id == open } ?? notes.first }

    /// Opens a new note. An empty one that's already there is used first.
    public mutating func new(_ text: String = "") {
        if text.isEmpty, let old = notes.first(where: \.isEmpty) { open = old.id; return }
        let note = Note(text, color: ((notes.first?.color ?? -1) + 1) % Self.colors)
        notes.insert(note, at: 0)
        open = note.id
    }
    public mutating func write(_ text: String, in id: UUID) {
        guard let i = notes.firstIndex(where: { $0.id == id }), notes[i].text != text else { return }
        notes[i].text = text
        notes[i].edited = Date()
    }
    public mutating func paint(_ id: UUID, _ color: Int) { if let i = notes.firstIndex(where: { $0.id == id }) { notes[i].color = color % Self.colors } }
    public mutating func moveNoteToTop(_ id: UUID) {
        guard let i = notes.firstIndex(where: { $0.id == id }) else { return }
        let n = notes.remove(at: i)
        notes.insert(n, at: 0)
    }
    public mutating func remove(note id: UUID) -> Removed? {
        guard let i = notes.firstIndex(where: { $0.id == id }) else { return nil }
        let gone = notes.remove(at: i)
        if open == id || open == nil { open = notes.indices.contains(i) ? notes[i].id : notes.last?.id }
        // Nobody misses an empty note.
        return gone.isEmpty ? nil : .note(i, gone)
    }
    /// Notes with all of these words in them.
    public func search(_ words: String) -> [Note] {
        let all = words.split(separator: " ")
        return all.isEmpty ? [] : notes.filter { n in all.allSatisfy { n.text.localizedCaseInsensitiveContains($0) } }
    }

    public mutating func restore(_ r: Removed) {
        switch r {
        case .todos(let all): for t in all where !todos.contains(where: { $0.id == t.todo.id }) { todos.insert(t.todo, at: min(t.index, todos.count)) }
        case .note(let i, let n):
            guard !notes.contains(where: { $0.id == n.id }) else { return }
            notes.insert(n, at: min(i, notes.count))
            open = n.id
        }
    }

    // MARK: The file

    public static var file: String { NSHomeDirectory() + "/Library/Application Support/Tessera/notes.json" }

    /// Empty if there's no file yet. A file that can't be read is kept under another name, never written over.
    public static func load(_ path: String = file) -> (book: Notebook?, kept: String?) {
        guard let data = FileManager.default.contents(atPath: path) else { return (nil, nil) }
        if let book = try? JSONDecoder().decode(Notebook.self, from: data) { return (book, nil) }
        let other = (path as NSString).deletingPathExtension + "-damaged-\(Int(Date().timeIntervalSince1970)).json"
        try? FileManager.default.moveItem(atPath: path, toPath: other)
        return (nil, other)
    }

    /// All of it or nothing, and only you can read it.
    public func save(_ path: String = file) throws {
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: URL(fileURLWithPath: path), options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
    }
}

/// What makes writing lists quick. Places are counted the way text views do.
public enum NoteText {
    public static let box = "☐ ", ticked = "☑ ", bullet = "• "
    public struct Change: Equatable, Sendable {
        public let range: NSRange, text: String
        /// Where the cursor goes.
        public let cursor: Int
    }

    /// A line without the mark in front of it.
    public static func bare(_ line: String) -> String {
        var t = line.trimmingCharacters(in: .whitespaces)
        for m in ["- [ ] ", "- [x] ", "- [X] ", "[ ] ", "[x] ", "[] ", "☐ ", "☑ ", "• ", "- ", "* ", "☐", "☑", "•"] where t.hasPrefix(m) { t = String(t.dropFirst(m.count)); break }
        return t.trimmingCharacters(in: .whitespaces)
    }

    /// Spaces and mark at the start of a line: how long it is, and what the next line gets.
    private static func mark(_ line: String) -> (length: Int, next: String)? {
        let space = String(line.prefix { $0 == " " || $0 == "\t" }), rest = line.dropFirst(space.count)
        for m in [box, ticked, bullet] where rest.hasPrefix(m) { return ((space + m).utf16.count, space + (m == ticked ? box : m)) }
        let digits = rest.prefix { $0.isASCII && $0.isNumber }
        if !digits.isEmpty, digits.count < 5, rest.dropFirst(digits.count).hasPrefix(". "), let n = Int(digits) { return ((space + digits + ". ").utf16.count, space + "\(n + 1). ") }
        return nil
    }

    private static func line(_ s: NSString, at place: Int) -> NSRange {
        var r = s.lineRange(for: NSRange(location: min(max(place, 0), s.length), length: 0))
        while r.length > 0, [10, 13].contains(s.character(at: r.location + r.length - 1)) { r.length -= 1 }
        return r
    }

    /// Return in a list starts the next item. On an empty item it ends the list.
    public static func newLine(_ text: String, at cursor: Int) -> Change? {
        let s = text as NSString, l = line(s, at: cursor)
        guard let m = mark(s.substring(with: l)), cursor >= l.location + m.length else { return nil }
        if l.length == m.length { return Change(range: l, text: "", cursor: l.location) }
        return Change(range: NSRange(location: cursor, length: 0), text: "\n" + m.next, cursor: cursor + 1 + m.next.utf16.count)
    }

    /// After a space: "- " at the start of a line becomes a point, and "[] " a box.
    public static func shorthand(_ text: String, at cursor: Int) -> Change? {
        let s = text as NSString, l = line(s, at: cursor)
        guard cursor <= s.length, cursor > l.location else { return nil }
        let r = NSRange(location: l.location, length: cursor - l.location), typed = s.substring(with: r)
        let new: String
        switch typed { case "- ", "* ": new = bullet; case "[] ", "[ ] ": new = box; default: return nil }
        return Change(range: r, text: new, cursor: l.location + new.utf16.count)
    }

    /// Ticks the box that's at this place, or takes the tick away.
    public static func tick(_ text: String, at place: Int) -> Change? {
        let s = text as NSString, l = line(s, at: place), t = s.substring(with: l)
        let space = t.prefix { $0 == " " || $0 == "\t" }.utf16.count, at = l.location + space
        guard place >= at, place <= at + 1, at < l.location + l.length else { return nil }
        let r = NSRange(location: at, length: 1)
        switch s.substring(with: r) { case "☐": return Change(range: r, text: "☑", cursor: place); case "☑": return Change(range: r, text: "☐", cursor: place); default: return nil }
    }

    /// Puts a mark in front of every line of the selection, or takes it away if they all have it.
    public static func set(_ m: String, _ text: String, _ selection: NSRange) -> Change {
        let s = text as NSString, first = line(s, at: selection.location), last = line(s, at: selection.location + selection.length)
        let r = NSRange(location: first.location, length: last.location + last.length - first.location)
        let lines = s.substring(with: r).components(separatedBy: "\n")
        func has(_ l: String) -> Bool { let t = l.trimmingCharacters(in: .whitespaces); return t.hasPrefix(m) || t == m.trimmingCharacters(in: .whitespaces) || (m == box && t.hasPrefix(ticked)) }
        let full = lines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }, off = !full.isEmpty && full.allSatisfy(has)
        let new = lines.map { l -> String in
            if l.trimmingCharacters(in: .whitespaces).isEmpty { return lines.count == 1 ? m : l }
            let space = String(l.prefix { $0 == " " || $0 == "\t" })
            return space + (off ? "" : m) + bare(l)
        }.joined(separator: "\n")
        return Change(range: r, text: new, cursor: r.location + new.utf16.count)
    }
}
