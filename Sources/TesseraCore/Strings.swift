import Foundation

/// Tessera's languages. English is in the code itself; the others are tables with one `English = translation` per line.
/// To add a language: write a table like the one in Arabic.swift, and add it here and to `general:language`.
public enum Strings {
    public static let languages: [(code: String, name: String, rightToLeft: Bool, table: [String: String])] = [
        ("en", "English", false, [:]), ("ar", "العربية", true, parse(arabic)),
    ]
    nonisolated(unsafe) private static var current = 0

    /// `auto` takes the Mac's language if Tessera knows it. Returns true if the language changed.
    @discardableResult
    public static func use(_ name: String, system: [String] = Locale.preferredLanguages) -> Bool {
        let code = name == "auto" ? system.lazy.map { String($0.prefix(2)) }.first { c in languages.contains { $0.code == c } } ?? "en" : name
        let i = languages.firstIndex { $0.code == code } ?? 0
        defer { current = i }
        return i != current
    }

    public static var code: String { languages[current].code }
    public static var isRightToLeft: Bool { languages[current].rightToLeft }
    /// For dates and numbers.
    public static var locale: Locale { current == 0 ? .current : Locale(identifier: languages[current].code) }

    public static func find(_ english: String) -> String { languages[current].table[english] ?? english }

    static func parse(_ text: String) -> [String: String] {
        var out: [String: String] = [:]
        for line in text.split(separator: "\n") {
            guard let cut = line.range(of: " = ") else { continue }
            out[String(line[..<cut.lowerBound])] = String(line[cut.upperBound...])
        }
        return out
    }
}

/// The text in Tessera's language, or in English if it hasn't been translated.
public func L(_ english: String) -> String { Strings.find(english) }

/// `%@` stands for a value, such as a number or a name.
public func L(_ english: String, _ value: String) -> String { Strings.find(english).replacingOccurrences(of: "%@", with: value) }
