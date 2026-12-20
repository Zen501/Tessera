import Foundation

/// Small arithmetic evaluator for the launcher. NSExpression is avoided on purpose: it raises
/// an uncatchable Objective-C exception on half-typed input such as "2+".
public enum Calculator {
    public static func evaluate(_ text: String) -> Double? {
        let cleaned = text.filter { !$0.isWhitespace }
            .replacingOccurrences(of: "×", with: "*").replacingOccurrences(of: "÷", with: "/")
        guard cleaned.contains(where: { "+-*/%^".contains($0) }), cleaned.contains(where: \.isNumber) else { return nil }
        var p = Parser(chars: Array(cleaned))
        guard let v = p.sum(), p.i == p.chars.count, v.isFinite else { return nil }
        return v
    }

    public static func format(_ value: Double) -> String {
        if value == value.rounded(), abs(value) < 1e15 { return String(Int64(value)) }
        var s = String(format: "%.8f", value)
        while s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        return s
    }

    private struct Parser {
        let chars: [Character]
        var i = 0
        var depth = 0

        mutating func eat(_ c: Character) -> Bool {
            if i < chars.count, chars[i] == c { i += 1; return true }
            return false
        }

        mutating func sum() -> Double? {
            guard var v = product() else { return nil }
            while true {
                if eat("+") { guard let r = product() else { return nil }; v += r }
                else if eat("-") { guard let r = product() else { return nil }; v -= r }
                else { return v }
            }
        }

        mutating func product() -> Double? {
            guard var v = unary() else { return nil }
            while true {
                if eat("*") { guard let r = unary() else { return nil }; v *= r }
                else if eat("/") { guard let r = unary(), r != 0 else { return nil }; v /= r }
                else if eat("%") { guard let r = unary(), r != 0 else { return nil }; v = v.truncatingRemainder(dividingBy: r) }
                else { return v }
            }
        }

        mutating func unary() -> Double? {
            depth += 1
            defer { depth -= 1 }
            guard depth < 200 else { return nil }
            if eat("-") { return unary().map { -$0 } }
            if eat("+") { return unary() }
            guard let base = atom() else { return nil }
            if eat("^") { return unary().map { pow(base, $0) } }
            return base
        }

        mutating func atom() -> Double? {
            if eat("(") {
                let v = sum()
                return eat(")") ? v : nil
            }
            let start = i
            while i < chars.count, chars[i].isASCII, chars[i].isNumber || chars[i] == "." { i += 1 }
            return Double(String(chars[start..<i]))
        }
    }
}

public enum Fuzzy {
    /// Higher is better; nil means no match.
    public static func score(_ query: String, _ candidate: String) -> Int? {
        let q = Array(query.lowercased().filter { !$0.isWhitespace }), c = Array(candidate.lowercased())
        guard !q.isEmpty else { return 0 }
        guard q.count <= c.count else { return nil }
        let qs = String(q), cs = String(c)
        if cs == qs { return 1000 }
        if cs.hasPrefix(qs) { return 800 - c.count }
        let initials = String(candidate.split(whereSeparator: { " -_.".contains($0) }).compactMap(\.first)).lowercased()
        if initials.hasPrefix(qs) { return 650 - c.count }
        if let r = cs.range(of: qs) {
            let at = cs.distance(from: cs.startIndex, to: r.lowerBound)
            return (at > 0 && " -_.".contains(c[at - 1]) ? 600 : 450) - at
        }
        var qi = 0, score = 200, last = -1
        for (i, ch) in c.enumerated() where qi < q.count && ch == q[qi] {
            if last >= 0 { score -= min(i - last - 1, 10) * 3 }
            last = i
            qi += 1
        }
        return qi == q.count ? max(score - c.count, 1) : nil
    }
}
