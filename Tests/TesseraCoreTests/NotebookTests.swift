import XCTest
@testable import TesseraCore

final class NotebookTests: XCTestCase {
    func testAPastedListBecomesToDos() {
        var b = Notebook()
        XCTAssertEqual(b.add("  call Ahmed "), 1)
        XCTAssertEqual(b.add("- milk\n• bread\n\n[ ] eggs\n☑ شراء القهوة"), 4)
        XCTAssertEqual(b.todos.map(\.text), ["milk", "bread", "eggs", "شراء القهوة", "call Ahmed"])
        XCTAssertEqual(b.add(" \n "), 0)
    }

    func testDoneGoesLastAndComesBack() {
        var b = Notebook()
        b.add("a\nb\nc")
        b.toggle(b.todos[0].id)
        XCTAssertEqual(b.sorted().map(\.text), ["b", "c", "a"])
        XCTAssertEqual(b.left, 2)
        b.toggle(b.todos[2].id)
        let gone = b.removeDone()
        XCTAssertEqual(b.todos.map(\.text), ["b"])
        b.restore(gone!)
        XCTAssertEqual(b.todos.map(\.text), ["a", "b", "c"])
        b.restore(gone!)
        XCTAssertEqual(b.todos.count, 3)
        XCTAssertNil(b.edit(b.todos[1].id, " B "))
        XCTAssertEqual(b.todos[1].text, "B")
        XCTAssertNotNil(b.edit(b.todos[1].id, "  "))
        XCTAssertEqual(b.todos.map(\.text), ["a", "c"])
    }

    func testNotes() {
        var b = Notebook()
        XCTAssertNil(b.current)
        b.new()
        let first = b.open
        b.new()
        XCTAssertEqual(b.notes.count, 1, "an empty note is used again")
        XCTAssertEqual(b.open, first)
        b.write("\n☐ Plan\nMonday  \n• Tuesday", in: first!)
        XCTAssertEqual(b.current?.title, "Plan")
        XCTAssertEqual(b.current?.preview, "Monday  Tuesday")
        b.new("Second one")
        XCTAssertEqual(b.search("tues plan").map(\.id), [first!])
        XCTAssertTrue(b.search(" ").isEmpty)
        let gone = b.remove(note: b.open!)
        XCTAssertEqual(b.open, first)
        b.restore(gone!)
        XCTAssertEqual(b.current?.text, "Second one")
        b.new()
        XCTAssertNil(b.remove(note: b.open!), "an empty note needs no undo")
        XCTAssertNotNil(b.current)
    }

    func testFile() throws {
        let folder = NSTemporaryDirectory() + "notebook-\(UUID().uuidString)", path = folder + "/deep/notes.json"
        XCTAssertNil(Notebook.load(path).book)
        var b = Notebook()
        b.add("milk"); b.new("قائمة")
        try b.save(path)
        XCTAssertEqual(Notebook.load(path).book?.todos, b.todos)
        XCTAssertEqual(Notebook.load(path).book?.current?.text, "قائمة")
        XCTAssertEqual((try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        // A broken file isn't lost.
        try Data("{oops".utf8).write(to: URL(fileURLWithPath: path))
        let r = Notebook.load(path)
        XCTAssertNil(r.book)
        XCTAssertEqual(FileManager.default.contents(atPath: r.kept!), Data("{oops".utf8))
        XCTAssertFalse(FileManager.default.fileExists(atPath: path))
    }

    private func apply(_ c: NoteText.Change?, _ t: String) -> String? { c.map { (t as NSString).replacingCharacters(in: $0.range, with: $0.text) } }

    func testReturnContinuesLists() {
        XCTAssertNil(NoteText.newLine("hello", at: 5))
        XCTAssertEqual(apply(NoteText.newLine("a\n☑ milk", at: 8), "a\n☑ milk"), "a\n☑ milk\n☐ ")
        XCTAssertEqual(NoteText.newLine("a\n☑ milk", at: 8)?.cursor, 11)
        XCTAssertEqual(apply(NoteText.newLine("  • one two", at: 7), "  • one two"), "  • one\n  •  two")
        XCTAssertEqual(apply(NoteText.newLine("9. nine", at: 7), "9. nine"), "9. nine\n10. ")
        XCTAssertEqual(apply(NoteText.newLine("☐ a\n☐ ", at: 6), "☐ a\n☐ "), "☐ a\n")
        XCTAssertNil(NoteText.newLine("☐ a", at: 0))
    }

    func testShorthandAndTicks() {
        XCTAssertEqual(apply(NoteText.shorthand("a\n- ", at: 4), "a\n- "), "a\n• ")
        XCTAssertEqual(apply(NoteText.shorthand("[] ", at: 3), "[] "), "☐ ")
        XCTAssertNil(NoteText.shorthand("a - ", at: 4))
        XCTAssertNil(NoteText.shorthand("", at: 0))
        let t = "x\n ☐ milk"
        XCTAssertEqual(apply(NoteText.tick(t, at: 3), t), "x\n ☑ milk")
        XCTAssertNil(NoteText.tick(t, at: 6))
        XCTAssertNil(NoteText.tick(t, at: 0))
        XCTAssertNil(NoteText.tick("", at: 0))
    }

    func testMarksOnAndOff() {
        let t = "a\n\n• b\nc"
        let on = apply(NoteText.set(NoteText.box, t, NSRange(location: 0, length: 6)), t)!
        XCTAssertEqual(on, "☐ a\n\n☐ b\nc")
        XCTAssertEqual(apply(NoteText.set(NoteText.box, on, NSRange(location: 1, length: 7)), on), "a\n\nb\nc")
        XCTAssertEqual(apply(NoteText.set(NoteText.bullet, "", NSRange(location: 0, length: 0)), ""), "• ")
        XCTAssertEqual(apply(NoteText.set(NoteText.box, "☑ a", NSRange(location: 0, length: 0)), "☑ a"), "a")
    }

    // MARK: Days

    private let today = Day("2026-12-23")!  // a Wednesday

    func testDays() throws {
        XCTAssertNil(Day("2026-02-30"))
        XCTAssertNil(Day("soon"))
        XCTAssertEqual(today.adding(9).description, "2027-01-01")
        XCTAssertEqual(Day("2027-01-01")!.left(from: today), 9)
        XCTAssertEqual(Day("2026-03-30")!.left(from: Day("2026-03-28")!), 2, "clocks change in between")
        XCTAssertEqual(try JSONDecoder().decode([Day].self, from: JSONEncoder().encode([today])), [today])
    }

    func testItGetsRedderAsItComesCloser() {
        let c = (0...9).map { today.adding($0).closeness(from: today) }
        XCTAssertEqual(c[9], 0); XCTAssertEqual(c[8], 0)
        XCTAssertEqual(c[1], 1); XCTAssertEqual(c[0], 1); XCTAssertEqual(today.adding(-4).closeness(from: today), 1)
        for i in 1..<8 { XCTAssertGreaterThan(c[i], c[i + 1]) }
        XCTAssertEqual(today.adding(-3).words(from: today)?.value, "3")
        XCTAssertEqual(today.adding(5).words(from: today)?.value, "5")
        XCTAssertNil(today.adding(8).words(from: today))
    }

    func testTypedDays() {
        func r(_ t: String) -> String { let x = Day.read(t, today: today); return "\(x.text)|\(x.important ? "!" : "")|\(x.day?.description ?? "")" }
        XCTAssertEqual(r("call Ahmed tomorrow"), "call Ahmed||2026-12-24")
        XCTAssertEqual(r("! pay rent on Friday"), "pay rent|!|2026-12-25")
        XCTAssertEqual(r("meet Sara wednesday"), "meet Sara||2026-12-30")
        XCTAssertEqual(r("exam 5/1 !"), "exam|!|2027-01-05")
        XCTAssertEqual(r("trip 25/12"), "trip||2026-12-25")
        XCTAssertEqual(r("trip 25/12/27"), "trip||2027-12-25")
        XCTAssertEqual(r("birthday 29/2"), "birthday||2028-02-29")
        XCTAssertEqual(r("دفع الإيجار يوم الخميس"), "دفع الإيجار||2026-12-24")
        // These stay as they are.
        XCTAssertEqual(r("tomorrow"), "tomorrow||")
        XCTAssertEqual(r("read chapter 3/4/5/6"), "read chapter 3/4/5/6||")
        XCTAssertEqual(r("half 40/50"), "half 40/50||")
        XCTAssertEqual(r("!"), "!||")
        XCTAssertEqual(r("Hello!"), "Hello!||")
    }

    func testWhatPressesMostIsOnTop() {
        var b = Notebook()
        b.add("someday\nnext week 30/12\n! big\nlate\ntoday today\n! big soon 26/12", today: today)
        b.plan(todo: b.todos.first { $0.text == "late" }!.id, today.adding(-2))
        XCTAssertEqual(b.sorted(today: today).map(\.text), ["late", "today", "big soon", "big", "next week", "someday"])
        XCTAssertEqual(b.due(today: today), ["late", "today"])
        XCTAssertEqual(b.days.count, 4)
        let late = b.todos.first { $0.text == "late" }!.id
        b.toggle(late)
        XCTAssertEqual(b.sorted(today: today, staying: [late]).first?.text, "late", "it stays until the tick has been seen")
        XCTAssertEqual(b.sorted(today: today).last?.text, "late")
        XCTAssertEqual(b.due(today: today), ["today"])
        b.new("a"); b.new("b"); b.new("c")
        b.mark(note: b.notes[2].id, important: true)
        b.plan(note: b.notes[1].id, today)
        XCTAssertEqual(b.listed(today: today).map(\.text), ["b", "a", "c"])
    }

    /// A file from before there were days, and one with something odd in it.
    func testOldFilesOpen() throws {
        let id = UUID().uuidString
        let old = #"{"todos":[{"id":"\#(id)","text":"milk","done":true},{"id":"\#(UUID().uuidString)","text":"x","done":false,"day":"2026-02-31","important":"yes"}],"notes":[{"id":"\#(UUID().uuidString)","text":"hi","color":2,"edited":700000000}]}"#
        let b = try JSONDecoder().decode(Notebook.self, from: Data(old.utf8))
        XCTAssertEqual(b.todos.map(\.text), ["milk", "x"])
        XCTAssertTrue(b.todos[0].done)
        XCTAssertNil(b.todos[1].day)
        XCTAssertFalse(b.todos[1].important)
        XCTAssertEqual(b.notes[0].color, 2)
        var c = b
        c.plan(todo: c.todos[0].id, today); c.mark(note: c.notes[0].id, important: true)
        XCTAssertEqual(try JSONDecoder().decode(Notebook.self, from: JSONEncoder().encode(c)), c)
    }
}
