import Foundation

/// A day without a time, written down as 2026-12-25. It's the same day wherever you travel.
public struct Day: Codable, Hashable, Comparable, Sendable, CustomStringConvertible {
    public let year: Int, month: Int, day: Int
    private static var calendar: Calendar { Calendar(identifier: .gregorian) }

    public init(_ date: Date = Date()) {
        let c = Self.calendar.dateComponents([.year, .month, .day], from: date)
        year = c.year ?? 2000; month = c.month ?? 1; day = c.day ?? 1
    }
    public init?(_ text: String) {
        let p = text.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return nil }
        self.init(year: p[0], month: p[1], day: p[2])
    }
    /// Nothing for a day there isn't, like 31 April.
    public init?(year: Int, month: Int, day: Int) {
        guard (1...9999).contains(year), (1...12).contains(month), (1...31).contains(day) else { return nil }
        self.year = year; self.month = month; self.day = day
        guard Day(date) == self else { return nil }
    }
    public init(from decoder: Decoder) throws {
        let t = try decoder.singleValueContainer().decode(String.self)
        guard let d = Day(t) else { throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "not a day: \(t)")) }
        self = d
    }
    public func encode(to encoder: Encoder) throws { var c = encoder.singleValueContainer(); try c.encode(description) }

    public var description: String { String(format: "%04d-%02d-%02d", year, month, day) }
    /// Its noon, which every day has.
    public var date: Date { Self.calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12)) ?? Date() }
    public static func < (a: Day, b: Day) -> Bool { (a.year, a.month, a.day) < (b.year, b.month, b.day) }
    public func adding(_ days: Int) -> Day { Day(Self.calendar.date(byAdding: .day, value: days, to: date) ?? date) }
    /// How many days there are from `today`: 0 is today, and less than that is over.
    public func left(from today: Day) -> Int { Int((date.timeIntervalSince(today.date) / 86400).rounded()) }
    /// 1 for Sunday to 7 for Saturday.
    public var weekday: Int { Self.calendar.component(.weekday, from: date) }

    /// How close it is: 0 while it's more than a week away, then more every day, and 1 from the day before.
    public func closeness(from today: Day) -> Double { min(max(Double(8 - left(from: today)) / 7, 0), 1) }

    /// "In 3 days", as a sentence to translate and what goes into it. nil when a date says more.
    public func words(from today: Day) -> (text: String, value: String)? {
        switch left(from: today) {
        case ..<(-1): return ("%@ days late", "\(-left(from: today))")
        case -1: return ("Yesterday", "")
        case 0: return ("Today", "")
        case 1: return ("Tomorrow", "")
        case 2: return ("In 2 days", "")
        case 3...7: return ("In %@ days", "\(left(from: today))")
        default: return nil
        }
    }

    // MARK: Typed

    private static let names: [String: Int] = {
        var all: [String: Int] = [:]
        for (i, n) in [["sunday", "sun", "الأحد", "الاحد"], ["monday", "mon", "الإثنين", "الاثنين", "الأثنين"], ["tuesday", "tue", "الثلاثاء"], ["wednesday", "wed", "الأربعاء", "الاربعاء"],
                       ["thursday", "thu", "الخميس"], ["friday", "fri", "الجمعة", "الجمعه"], ["saturday", "sat", "السبت"]].enumerated() { for w in n { all[w] = i + 1 } }
        return all
    }()
    private static let joins: Set<String> = ["on", "by", "for", "at", "until", "due", "في", "يوم", "قبل", "بحلول"]

    /// Reads "!" and a day from the ends of what was typed: "! call Ahmed tomorrow", "pay rent on 25/12".
    public static func read(_ typed: String, today: Day = Day()) -> (text: String, important: Bool, day: Day?) {
        var words = typed.split(separator: " ").map(String.init), important = false, day: Day?
        if words.count > 1, words[0].allSatisfy({ $0 == "!" }) { words.removeFirst(); important = true }
        if words.count > 1, words[words.count - 1].allSatisfy({ $0 == "!" }) { words.removeLast(); important = true }
        // There has to be something left to do.
        if words.count > 1, let d = named(words[words.count - 1].lowercased(), today) {
            day = d
            words.removeLast()
            while words.count > 1, joins.contains(words[words.count - 1].lowercased()) { words.removeLast() }
        }
        return (words.joined(separator: " "), important, day)
    }

    private static func named(_ word: String, _ today: Day) -> Day? {
        switch word {
        case "today", "tonight", "اليوم", "الليلة": return today
        case "tomorrow", "tmrw", "غدا", "غدًا", "غداً", "بكرة", "بكره", "باجر": return today.adding(1)
        default: break
        }
        // The next one with this name, never today.
        if let w = names[word] { return today.adding((w - today.weekday + 6) % 7 + 1) }
        // Day first, then month. Without a year it's the next time that day comes.
        let p = word.split(separator: "/", omittingEmptySubsequences: false).map { Int($0) }
        guard p.count == 2 || p.count == 3, let d = p[0], let m = p[1] else { return nil }
        if p.count == 3 { return p[2].flatMap { Day(year: $0 < 100 ? 2000 + $0 : $0, month: m, day: d) } }
        return (0...4).lazy.compactMap { Day(year: today.year + $0, month: m, day: d) }.first { $0 >= today }
    }
}
