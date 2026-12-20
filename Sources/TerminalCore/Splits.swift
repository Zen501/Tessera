#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

/// How the panes of a tab share its space.
public struct Splits: Sendable {
    public enum Side: String, Sendable { case left, right, up, down }
    private indirect enum Node: Sendable {
        case pane(Int)
        case split(sideBySide: Bool, ratio: CGFloat, Node, Node)
    }
    private var root: Node?
    public init(_ first: Int) { root = .pane(first) }

    public var panes: [Int] {
        func walk(_ n: Node) -> [Int] { switch n { case .pane(let id): return [id]; case .split(_, _, let a, let b): return walk(a) + walk(b) } }
        return root.map(walk) ?? []
    }

    public mutating func add(_ id: Int, beside other: Int, sideBySide: Bool) {
        func walk(_ n: Node) -> Node {
            switch n {
            case .pane(let p): return p == other ? .split(sideBySide: sideBySide, ratio: 0.5, n, .pane(id)) : n
            case .split(let s, let r, let a, let b): return .split(sideBySide: s, ratio: r, walk(a), walk(b))
            }
        }
        root = root.map(walk) ?? .pane(id)
    }

    /// Returns the pane that takes over the space.
    @discardableResult
    public mutating func remove(_ id: Int) -> Int? {
        var heir: Int?
        func first(_ n: Node) -> Int { switch n { case .pane(let p): return p; case .split(_, _, let a, _): return first(a) } }
        func walk(_ n: Node) -> Node? {
            switch n {
            case .pane(let p): return p == id ? nil : n
            case .split(let s, let r, let a, let b):
                guard let x = walk(a) else { heir = heir ?? first(b); return b }
                guard let y = walk(b) else { heir = heir ?? first(a); return a }
                return .split(sideBySide: s, ratio: r, x, y)
            }
        }
        root = root.flatMap(walk)
        return heir
    }

    public struct Divider: Sendable {
        public var rect: CGRect
        public var sideBySide: Bool
        fileprivate var area: CGRect
        fileprivate var path: [Bool]
    }

    private func walk(_ rect: CGRect, gap: CGFloat, pane: (Int, CGRect) -> Void, divider: (Divider) -> Void) {
        func go(_ n: Node, _ r: CGRect, _ path: [Bool]) {
            switch n {
            case .pane(let id): pane(id, r)
            case .split(let side, let ratio, let a, let b):
                if side {
                    let w = ((r.width - gap) * ratio).rounded()
                    go(a, CGRect(x: r.minX, y: r.minY, width: w, height: r.height), path + [false])
                    go(b, CGRect(x: r.minX + w + gap, y: r.minY, width: r.width - w - gap, height: r.height), path + [true])
                    divider(Divider(rect: CGRect(x: r.minX + w, y: r.minY, width: gap, height: r.height), sideBySide: true, area: r, path: path))
                } else {
                    let h = ((r.height - gap) * ratio).rounded()
                    go(a, CGRect(x: r.minX, y: r.minY, width: r.width, height: h), path + [false])
                    go(b, CGRect(x: r.minX, y: r.minY + h + gap, width: r.width, height: r.height - h - gap), path + [true])
                    divider(Divider(rect: CGRect(x: r.minX, y: r.minY + h, width: r.width, height: gap), sideBySide: false, area: r, path: path))
                }
            }
        }
        if let root { go(root, rect, []) }
    }

    /// Top-left origin.
    public func frames(in rect: CGRect, gap: CGFloat) -> [Int: CGRect] {
        var out: [Int: CGRect] = [:]
        walk(rect, gap: gap, pane: { out[$0] = $1 }, divider: { _ in })
        return out
    }

    public func dividers(in rect: CGRect, gap: CGFloat) -> [Divider] {
        var out: [Divider] = []
        walk(rect, gap: gap, pane: { _, _ in }, divider: { out.append($0) })
        return out
    }

    private mutating func setRatio(at path: [Bool], _ change: (CGFloat) -> CGFloat) {
        func go(_ n: Node, _ p: ArraySlice<Bool>) -> Node {
            guard case .split(let s, let r, let a, let b) = n else { return n }
            guard let next = p.first else { return .split(sideBySide: s, ratio: min(max(change(r), 0.1), 0.9), a, b) }
            return next ? .split(sideBySide: s, ratio: r, a, go(b, p.dropFirst())) : .split(sideBySide: s, ratio: r, go(a, p.dropFirst()), b)
        }
        root = root.map { go($0, path[...]) }
    }

    public mutating func drag(_ d: Divider, to p: CGPoint) {
        let r = d.sideBySide ? (p.x - d.area.minX) / max(d.area.width, 1) : (p.y - d.area.minY) / max(d.area.height, 1)
        setRatio(at: d.path) { _ in r }
    }

    /// Grows a pane, or shrinks it with a negative amount, along the nearest divider in that direction.
    public mutating func grow(_ id: Int, sideBySide: Bool, by amount: CGFloat) {
        var found: (path: [Bool], first: Bool)?
        func go(_ n: Node, _ path: [Bool]) -> Bool {
            switch n {
            case .pane(let p): return p == id
            case .split(let s, _, let a, let b):
                for (second, child) in [(false, a), (true, b)] where go(child, path + [second]) {
                    if s == sideBySide, found == nil { found = (path, !second) }
                    return true
                }
                return false
            }
        }
        if let root { _ = go(root, []) }
        if let found { setRatio(at: found.path) { $0 + (found.first ? amount : -amount) } }
    }

    public func neighbor(of id: Int, _ side: Side) -> Int? {
        let all = frames(in: CGRect(x: 0, y: 0, width: 10_000, height: 10_000), gap: 0)
        guard let me = all[id] else { return nil }
        func shared(_ r: CGRect) -> CGFloat {
            side == .left || side == .right ? min(r.maxY, me.maxY) - max(r.minY, me.minY) : min(r.maxX, me.maxX) - max(r.minX, me.minX)
        }
        return all.filter { other, r in
            guard other != id, shared(r) > 1 else { return false }
            switch side {
            case .left: return abs(r.maxX - me.minX) < 3
            case .right: return abs(r.minX - me.maxX) < 3
            case .up: return abs(r.maxY - me.minY) < 3
            case .down: return abs(r.minY - me.maxY) < 3
            }
        }.max { (shared($0.value), $1.key) < (shared($1.value), $0.key) }?.key
    }
}
