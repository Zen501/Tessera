import Foundation

/// The small shapes that stand for the letters of a password. A shape only depends on how many letters came before it,
/// never on which letter it is.
public enum TypedShape: String, CaseIterable, Sendable {
    case dot, heart, star, flower, diamond, square, triangle, drop, sun, clover

    public static func list(_ text: String) -> [TypedShape] {
        let all = Picked.list(text, all: allCases.map(\.rawValue)).compactMap(TypedShape.init)
        return all.isEmpty ? [.dot] : all
    }

    /// Always this many, so one shape can flow into any other.
    public static let count = 120

    /// The outline around 0, 0, reaching about 1 in each direction. Up is negative, like on the screen.
    public var outline: [(x: Double, y: Double)] {
        (0..<Self.count).map { i in
            let t = Double(i) / Double(Self.count) * 2 * Double.pi
            return point(t)
        }
    }

    private func point(_ t: Double) -> (x: Double, y: Double) {
        let s = sin(t), c = cos(t)
        func round(_ r: Double) -> (x: Double, y: Double) { (r * s, -r * c) }
        /// Between a circle and a box: 2 is the circle, 1 the diamond, more is squarer.
        func box(_ p: Double) -> Double { 1 / pow(pow(abs(s), p) + pow(abs(c), p), 1 / p) }
        switch self {
        case .dot: return round(0.86)
        case .heart:
            let across: Double = 16 * s * pow(abs(s), 1.6)
            let up: Double = 13 * c - 5 * cos(2 * t) - 2 * cos(3 * t) - cos(4 * t)
            return (across / 16.5, -(up + 2.2) / 15.5)
        case .star:
            // From point to dent and back, in straight lines.
            let step = Double.pi / 5, k = (t / step).rounded(.down), part = t / step - k
            func corner(_ n: Double) -> (x: Double, y: Double) {
                let r = Int(n) % 2 == 0 ? 1.06 : 0.5
                return (r * sin(n * step), -r * cos(n * step))
            }
            let a = corner(k), b = corner(k + 1)
            return (a.x + (b.x - a.x) * part, a.y + (b.y - a.y) * part)
        case .flower: return round(0.8 + 0.2 * cos(6 * t))
        case .diamond: return round(box(1.18))
        case .square: return round(box(5) * 0.82)
        case .triangle:
            let turn = (t + Double.pi / 3).truncatingRemainder(dividingBy: 2 * Double.pi / 3) - Double.pi / 3
            let sharp = 0.56 / cos(turn - (turn > 0 ? Double.pi / 3 : -Double.pi / 3))
            let p = round(min(sharp, 0.98))
            return (p.x, p.y + 0.14)
        case .drop:
            let half = sin(t / 2)
            return (s * abs(half) * 0.98, -c * 0.98)
        case .sun: return round(0.88 + 0.1 * cos(10 * t))
        case .clover: return round(0.62 + 0.38 * abs(sin(2 * t)))
        }
    }

    /// `part` 0 is `from`, 1 is this one.
    public func outline(from: TypedShape, part: Double) -> [(x: Double, y: Double)] {
        zip(from.outline, outline).map { (x: $0.x + ($1.x - $0.x) * part, y: $0.y + ($1.y - $0.y) * part) }
    }
}

/// A list of things somebody picked, in their order, kept as text: "memory, cpu, gpu". "none" when all of them are hidden.
public enum Picked {
    public static func list(_ text: String, all: [String]) -> [String] {
        var out: [String] = []
        for p in text.split(separator: ",") {
            let name = p.trimmingCharacters(in: .whitespaces).lowercased()
            if all.contains(name), !out.contains(name) { out.append(name) }
        }
        return out
    }
    public static func text(_ list: [String]) -> String { list.isEmpty ? "none" : list.joined(separator: ", ") }

    /// Hides it, or shows it at the end.
    public static func toggle(_ name: String, in list: [String]) -> [String] { list.contains(name) ? list.filter { $0 != name } : list + [name] }
    /// Something else in the same place. If that's already there, the two change places.
    public static func change(_ old: String, to new: String, in list: [String]) -> [String] { list.map { $0 == old ? new : $0 == new ? old : $0 } }
    public static func move(_ name: String, by step: Int, in list: [String]) -> [String] {
        guard let i = list.firstIndex(of: name) else { return list }
        let to = min(max(i + step, 0), list.count - 1)
        var out = list
        out.remove(at: i)
        out.insert(name, at: to)
        return out
    }
}
