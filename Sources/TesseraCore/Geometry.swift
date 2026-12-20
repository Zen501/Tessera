#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

public typealias WindowID = UInt32

/// All rectangles in TesseraCore use the Accessibility coordinate space:
/// origin at the top-left of the primary display, y growing downwards.
public enum Direction: String, CaseIterable, Sendable {
    case left, right, up, down

    public init?(hypr text: String) {
        switch text.lowercased() {
        case "l", "left": self = .left
        case "r", "right": self = .right
        case "u", "up", "t": self = .up
        case "d", "down", "b": self = .down
        default: return nil
        }
    }

    public var isHorizontal: Bool { self == .left || self == .right }
    /// Right and down move towards larger coordinates.
    public var isForward: Bool { self == .right || self == .down }
}

public extension CGRect {
    var center: CGPoint { CGPoint(x: midX, y: midY) }

    /// Shrinks on every side, never producing a negative size.
    func shrunk(by amount: CGFloat) -> CGRect {
        let dx = min(amount, width / 2), dy = min(amount, height / 2)
        return CGRect(x: minX + dx, y: minY + dy, width: width - 2 * dx, height: height - 2 * dy)
    }

    func isClose(to other: CGRect, tolerance: CGFloat = 2) -> Bool {
        abs(minX - other.minX) <= tolerance && abs(minY - other.minY) <= tolerance
            && abs(width - other.width) <= tolerance && abs(height - other.height) <= tolerance
    }

    func rounded() -> CGRect {
        let x = minX.rounded(), y = minY.rounded()
        return CGRect(x: x, y: y, width: maxX.rounded() - x, height: maxY.rounded() - y)
    }

    func interpolated(to other: CGRect, _ t: CGFloat) -> CGRect {
        func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * t }
        return CGRect(x: mix(minX, other.minX), y: mix(minY, other.minY),
                      width: mix(width, other.width), height: mix(height, other.height))
    }

    /// Same size, moved the least distance needed to sit inside `area` (top-left wins if it can't fit).
    func clamped(into area: CGRect) -> CGRect {
        let x = max(area.minX, min(minX, area.maxX - width))
        let y = max(area.minY, min(minY, area.maxY - height))
        return CGRect(x: x, y: y, width: width, height: height)
    }
}

/// Finds the closest rectangle to `origin` in a direction. Candidates have to share some of the
/// perpendicular axis, so "right" never jumps to a window that is only diagonally to the right.
public func neighbor(of origin: CGRect, in direction: Direction,
                     among candidates: [(id: WindowID, frame: CGRect)]) -> WindowID? {
    let slack: CGFloat = 4
    var best: (id: WindowID, distance: CGFloat, overlap: CGFloat)?
    for (id, f) in candidates {
        let distance: CGFloat, overlap: CGFloat
        switch direction {
        case .left: distance = origin.minX - f.maxX
        case .right: distance = f.minX - origin.maxX
        case .up: distance = origin.minY - f.maxY
        case .down: distance = f.minY - origin.maxY
        }
        if direction.isHorizontal {
            overlap = min(origin.maxY, f.maxY) - max(origin.minY, f.minY)
        } else {
            overlap = min(origin.maxX, f.maxX) - max(origin.minX, f.minX)
        }
        guard distance >= -slack, overlap > slack else { continue }
        if let b = best {
            if distance > b.distance + slack { continue }
            if abs(distance - b.distance) <= slack && overlap <= b.overlap { continue }
        }
        best = (id, distance, overlap)
    }
    return best?.id
}
