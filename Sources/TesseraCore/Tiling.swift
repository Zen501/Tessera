#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

/// A way of dividing an area between windows.
public protocol Tiling: AnyObject {
    var windows: [WindowID] { get }
    /// `near` is the window the new one should appear next to. `side` forces which half it takes.
    func insert(_ id: WindowID, near: WindowID?, side: Direction?, in area: CGRect)
    func remove(_ id: WindowID)
    func swap(_ a: WindowID, _ b: WindowID)
    func replace(_ old: WindowID, with new: WindowID)
    /// Raw tiles without gaps; together they cover `area` exactly.
    func tiles(in area: CGRect) -> [WindowID: CGRect]
    /// Moves one edge of a window by `delta` points (positive = right/down).
    /// Returns false when that edge is the edge of the screen.
    @discardableResult
    func moveEdge(_ edge: Direction, of id: WindowID, by delta: CGFloat, in area: CGRect) -> Bool
    func toggleSplit(_ id: WindowID)
    func equalize()
    /// Gives a window a whole side of the screen, next to everything else.
    func insertAtEdge(_ id: WindowID, side: Direction)
    /// An independent copy, for working out what a change would look like.
    func copy() -> Tiling
}

public extension Tiling {
    /// Grows (or shrinks) a window, using whichever edge is free to move.
    func grow(_ id: WindowID, dx: CGFloat, dy: CGFloat, in area: CGRect) {
        if dx != 0, !moveEdge(.right, of: id, by: dx, in: area) { moveEdge(.left, of: id, by: -dx, in: area) }
        if dy != 0, !moveEdge(.down, of: id, by: dy, in: area) { moveEdge(.up, of: id, by: -dy, in: area) }
    }
}

// MARK: - Dwindle

/// Hyprland's default layout: a binary tree where each new window splits the focused one.
public final class DwindleLayout: Tiling {
    final class Node {
        var window: WindowID?
        var first: Node?, second: Node?
        weak var parent: Node?
        var sideBySide = true
        var ratio: CGFloat = 0.5
        init(window: WindowID?) { self.window = window }
    }

    var root: Node?
    static let ratioLimits: ClosedRange<CGFloat> = 0.1...0.9

    public init() {}

    public var windows: [WindowID] {
        var out: [WindowID] = []
        func walk(_ n: Node?) {
            guard let n else { return }
            if let w = n.window { out.append(w) }
            walk(n.first); walk(n.second)
        }
        walk(root)
        return out
    }

    func leaf(_ id: WindowID) -> Node? {
        func find(_ n: Node?) -> Node? {
            guard let n else { return nil }
            if n.window == id { return n }
            return find(n.first) ?? find(n.second)
        }
        return find(root)
    }

    private func split(_ rect: CGRect, _ n: Node) -> (CGRect, CGRect) {
        if n.sideBySide {
            let w = rect.width * n.ratio
            return (CGRect(x: rect.minX, y: rect.minY, width: w, height: rect.height),
                    CGRect(x: rect.minX + w, y: rect.minY, width: rect.width - w, height: rect.height))
        }
        let h = rect.height * n.ratio
        return (CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: h),
                CGRect(x: rect.minX, y: rect.minY + h, width: rect.width, height: rect.height - h))
    }

    private func rect(of target: Node, in area: CGRect) -> CGRect {
        guard let p = target.parent else { return area }
        let (a, b) = split(rect(of: p, in: area), p)
        return p.first === target ? a : b
    }

    public func insert(_ id: WindowID, near: WindowID?, side: Direction?, in area: CGRect) {
        guard leaf(id) == nil else { return }
        guard let root else { self.root = Node(window: id); return }
        var target = near.flatMap(leaf) ?? root
        // With no hint, use the last window opened, like Hyprland does.
        while target.window == nil, let next = target.second { target = next }

        let r = rect(of: target, in: area)
        let old = Node(window: target.window), new = Node(window: id)
        old.parent = target; new.parent = target
        target.window = nil
        target.ratio = 0.5
        target.sideBySide = side?.isHorizontal ?? (r.width >= r.height)
        let newFirst = side.map { !$0.isForward } ?? false
        target.first = newFirst ? new : old
        target.second = newFirst ? old : new
    }

    public func remove(_ id: WindowID) {
        guard let node = leaf(id) else { return }
        guard let parent = node.parent else { root = nil; return }
        guard let sibling = parent.first === node ? parent.second : parent.first else { return }
        // The sibling takes over the parent's place.
        parent.window = sibling.window
        parent.sideBySide = sibling.sideBySide
        parent.ratio = sibling.ratio
        parent.first = sibling.first
        parent.second = sibling.second
        parent.first?.parent = parent
        parent.second?.parent = parent
    }

    public func swap(_ a: WindowID, _ b: WindowID) {
        guard let x = leaf(a), let y = leaf(b) else { return }
        x.window = b
        y.window = a
    }

    public func replace(_ old: WindowID, with new: WindowID) { leaf(old)?.window = new }

    public func tiles(in area: CGRect) -> [WindowID: CGRect] {
        var out: [WindowID: CGRect] = [:]
        func walk(_ n: Node, _ r: CGRect) {
            if let w = n.window { out[w] = r; return }
            let (a, b) = split(r, n)
            if let f = n.first { walk(f, a) }
            if let s = n.second { walk(s, b) }
        }
        if let root { walk(root, area) }
        return out
    }

    public func moveEdge(_ edge: Direction, of id: WindowID, by delta: CGFloat, in area: CGRect) -> Bool {
        var node = leaf(id)
        // The edge belongs to the nearest split on that axis which has us on the matching side.
        while let n = node, let p = n.parent {
            if p.sideBySide == edge.isHorizontal, (p.first === n) == edge.isForward {
                let r = rect(of: p, in: area)
                let length = edge.isHorizontal ? r.width : r.height
                guard length > 0 else { return false }
                let wanted = p.ratio + delta / length
                p.ratio = min(max(wanted, Self.ratioLimits.lowerBound), Self.ratioLimits.upperBound)
                return true
            }
            node = p
        }
        return false
    }

    public func toggleSplit(_ id: WindowID) { leaf(id)?.parent?.sideBySide.toggle() }

    public func equalize() {
        func walk(_ n: Node?) { n?.ratio = 0.5; n?.first.map(walk); n?.second.map(walk) }
        walk(root)
    }

    public func insertAtEdge(_ id: WindowID, side: Direction) {
        guard leaf(id) == nil else { return }
        let new = Node(window: id)
        guard let old = root else { root = new; return }
        let top = Node(window: nil)
        top.sideBySide = side.isHorizontal
        top.first = side.isForward ? old : new
        top.second = side.isForward ? new : old
        old.parent = top; new.parent = top
        root = top
    }

    public func copy() -> Tiling {
        func clone(_ n: Node?) -> Node? {
            guard let n else { return nil }
            let c = Node(window: n.window)
            c.sideBySide = n.sideBySide; c.ratio = n.ratio
            c.first = clone(n.first); c.second = clone(n.second)
            c.first?.parent = c; c.second?.parent = c
            return c
        }
        let out = DwindleLayout()
        out.root = clone(root)
        return out
    }
}

// MARK: - Master

/// One large window on the left, the rest stacked on the right.
public final class MasterLayout: Tiling {
    var order: [WindowID] = []
    var weights: [WindowID: CGFloat] = [:]
    public var masterRatio: CGFloat

    public init(masterRatio: CGFloat = 0.55) { self.masterRatio = masterRatio }

    public var windows: [WindowID] { order }

    public func insert(_ id: WindowID, near: WindowID?, side: Direction?, in area: CGRect) {
        guard !order.contains(id) else { return }
        if side == .left { order.insert(id, at: 0); return }
        if let near, let i = order.firstIndex(of: near) {
            order.insert(id, at: side == .up ? max(i, 1) : i + 1)
        } else {
            order.append(id)
        }
    }

    public func remove(_ id: WindowID) { order.removeAll { $0 == id }; weights[id] = nil }

    public func swap(_ a: WindowID, _ b: WindowID) {
        guard let i = order.firstIndex(of: a), let j = order.firstIndex(of: b) else { return }
        order.swapAt(i, j)
    }

    public func replace(_ old: WindowID, with new: WindowID) {
        guard let i = order.firstIndex(of: old) else { return }
        order[i] = new
        weights[new] = weights.removeValue(forKey: old)
    }

    private func weight(_ id: WindowID) -> CGFloat { weights[id] ?? 1 }

    public func tiles(in area: CGRect) -> [WindowID: CGRect] {
        guard let master = order.first else { return [:] }
        guard order.count > 1 else { return [master: area] }
        let mw = area.width * masterRatio
        var out = [master: CGRect(x: area.minX, y: area.minY, width: mw, height: area.height)]
        let stack = order.dropFirst()
        let total = stack.reduce(0) { $0 + weight($1) }
        var y = area.minY
        for id in stack {
            let h = area.height * weight(id) / total
            out[id] = CGRect(x: area.minX + mw, y: y, width: area.width - mw, height: h)
            y += h
        }
        return out
    }

    public func moveEdge(_ edge: Direction, of id: WindowID, by delta: CGFloat, in area: CGRect) -> Bool {
        guard order.count > 1, let i = order.firstIndex(of: id) else { return false }
        if edge.isHorizontal {
            guard (edge == .right) == (i == 0), area.width > 0 else { return false }
            masterRatio = min(max(masterRatio + delta / area.width, 0.1), 0.9)
            return true
        }
        guard i > 0 else { return false }
        let j = edge == .down ? i + 1 : i - 1
        guard j >= 1, j < order.count, area.height > 0 else { return false }
        let total = order.dropFirst().reduce(0) { $0 + weight($1) }
        let pair = weight(id) + weight(order[j])
        let change = (edge == .down ? delta : -delta) / area.height * total
        let mine = min(max(weight(id) + change, pair * 0.1), pair * 0.9)
        weights[id] = mine
        weights[order[j]] = pair - mine
        return true
    }

    /// Master has no splits to turn, so this promotes the window to master instead.
    public func toggleSplit(_ id: WindowID) {
        guard let first = order.first, first != id else { return }
        swap(first, id)
    }

    public func equalize() { weights = [:]; masterRatio = 0.5 }

    public func insertAtEdge(_ id: WindowID, side: Direction) {
        guard !order.contains(id) else { return }
        if side == .left { order.insert(id, at: 0) } else if side == .up { order.insert(id, at: min(1, order.count)) } else { order.append(id) }
    }

    public func copy() -> Tiling {
        let out = MasterLayout(masterRatio: masterRatio)
        out.order = order; out.weights = weights
        return out
    }
}
