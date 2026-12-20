#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

/// Where icons sit on the desktop. Coordinates start at the top left.
public struct IconGrid: Sendable {
    /// Counted from the corner the style starts in, so icons keep their order when the style changes.
    public struct Cell: Hashable, Codable, Sendable {
        public var column: Int, row: Int
        public init(_ column: Int, _ row: Int) { self.column = column; self.row = row }
    }
    public enum Flow: Sendable { case downFromLeft, downFromRight, acrossFromLeft }

    public var area: CGRect
    public var size: CGSize
    public var flow: Flow
    /// Places taken by something else, such as widgets.
    public var blocked: [CGRect]
    /// On an infinite desktop, icons can lie outside `area`. New ones still start inside it.
    public var endless: Bool

    public init(area: CGRect, size: CGSize, flow: Flow, blocked: [CGRect] = [], endless: Bool = false) {
        self.area = area; self.size = size; self.flow = flow; self.blocked = blocked; self.endless = endless
    }

    public var columns: Int { max(Int(area.width / size.width), 1) }
    public var rows: Int { max(Int(area.height / size.height), 1) }

    public func frame(_ c: Cell) -> CGRect {
        let x = CGFloat(c.column) * size.width
        return CGRect(x: flow == .downFromRight ? area.maxX - x - size.width : area.minX + x, y: area.minY + CGFloat(c.row) * size.height, width: size.width, height: size.height)
    }

    /// The nearest cell to a point.
    public func cell(at p: CGPoint) -> Cell {
        let x = flow == .downFromRight ? area.maxX - p.x : p.x - area.minX
        let c = Cell(Int((x / size.width).rounded(.down)), Int(((p.y - area.minY) / size.height).rounded(.down)))
        return endless ? c : Cell(min(max(c.column, 0), columns - 1), min(max(c.row, 0), rows - 1))
    }

    private func fits(_ c: Cell) -> Bool {
        (endless || (0..<columns).contains(c.column) && (0..<rows).contains(c.row)) && !blocked.contains { $0.intersects(frame(c).insetBy(dx: 2, dy: 2)) }
    }

    private var order: [Cell] {
        flow == .acrossFromLeft ? (0..<rows).flatMap { r in (0..<columns).map { Cell($0, r) } } : (0..<columns).flatMap { c in (0..<rows).map { Cell(c, $0) } }
    }

    /// Gives every icon a cell: the one it had if possible, otherwise the first free one. Icons that don't fit are left out.
    public func arrange(_ ids: [String], saved: [String: Cell]) -> [String: Cell] {
        var out: [String: Cell] = [:], taken: Set<Cell> = []
        for id in ids { if let c = saved[id], fits(c), taken.insert(c).inserted { out[id] = c } }
        var free = order.filter { fits($0) && !taken.contains($0) }[...]
        for id in ids where out[id] == nil { if let c = free.popFirst() { out[id] = c } }
        return out
    }

    /// Moves some icons together. Where one would land on another icon, it takes the nearest free cell.
    public func move(_ moving: Set<String>, in cells: [String: Cell], from: Cell, to: Cell) -> [String: Cell] {
        var dc = to.column - from.column, dr = to.row - from.row
        let group = moving.compactMap { cells[$0] }
        guard let left = group.map(\.column).min(), let right = group.map(\.column).max(), let top = group.map(\.row).min(), let bottom = group.map(\.row).max() else { return cells }
        if !endless {
            dc = min(max(dc, -left), max(columns - 1 - right, -left))
            dr = min(max(dr, -top), max(rows - 1 - bottom, -top))
        }
        var out = cells.filter { !moving.contains($0.key) }, taken = Set(out.values)
        for id in moving.sorted(by: { (cells[$0]?.row ?? 0, cells[$0]?.column ?? 0, $0) < (cells[$1]?.row ?? 0, cells[$1]?.column ?? 0, $1) }) {
            guard let c = cells[id] else { continue }
            let goal = Cell(c.column + dc, c.row + dr)
            func far(_ a: Cell) -> Int { (a.column - goal.column) * (a.column - goal.column) + (a.row - goal.row) * (a.row - goal.row) }
            let spot = fits(goal) && !taken.contains(goal) ? goal : order.filter { fits($0) && !taken.contains($0) }.min { far($0) < far($1) }
            if let spot { out[id] = spot; taken.insert(spot) }
        }
        return out
    }
}
