#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

/// Lines, blocks and powerline shapes, worked out instead of taken from the font, so they always meet
/// exactly at the edges whatever the font and line height.
public enum BoxDrawing {
    public enum Part: Equatable, Sendable {
        case fill(CGRect, alpha: CGFloat)
        case polygon([CGPoint])
        /// An open line with a width.
        case line([CGPoint], CGFloat)
        /// A quarter turn from one edge to another.
        case curve(CGPoint, control: CGPoint, CGPoint, CGFloat)
    }

    /// Up, right, down, left for U+2500 to U+257F: 1 light, 2 heavy, 3 double. Dots are handled separately.
    private static let arms = Array("0101020210102020................................0110021001200220001100120021002211001200210022001001100220012002111012102110112021202210122022201011101220111021202120121022202201110112021102120121012202210222110111021201120221012102220122021111111212111212211111212121211222111122122122121222212222212222................03033030031001300330001300310033130031003300100330013003131031303330101330313033031301310333130331013303131331313333............................000110000100001000022000020000200201102001022010".utf8)

    public static func covers(_ c: UInt32) -> Bool { (0x2500...0x259F).contains(c) || (0xE0B0...0xE0B3).contains(c) }

    /// Shapes in points, origin at the top left of the cell. `pixel` is the size of one screen pixel.
    public static func parts(_ c: UInt32, _ size: CGSize, pixel: CGFloat) -> [Part] {
        let w = size.width, h = size.height
        func snap(_ v: CGFloat) -> CGFloat { (v / pixel).rounded() * pixel }
        func rect(_ x: CGFloat, _ y: CGFloat, _ x2: CGFloat, _ y2: CGFloat, _ a: CGFloat = 1) -> Part {
            .fill(CGRect(x: snap(x), y: snap(y), width: snap(x2) - snap(x), height: snap(y2) - snap(y)), alpha: a)
        }
        let thin = max(pixel, snap(w / 8)), thick = thin * 2
        let cx = snap((w - thin) / 2) + thin / 2, cy = snap((h - thin) / 2) + thin / 2

        switch c {
        case 0x2504...0x250B, 0x254C...0x254F:
            let vertical = [0x2506, 0x2507, 0x250A, 0x250B, 0x254E, 0x254F].contains(c)
            let count: CGFloat = c >= 0x254C ? 2 : c >= 0x2508 ? 4 : 3, t = c & 1 == 1 ? thick : thin
            return (0..<Int(count)).map { i in
                let length = (vertical ? h : w) / count, a = CGFloat(i) * length + length * 0.2, b = a + length * 0.6
                return vertical ? rect(cx - t / 2, a, cx + t / 2, b) : rect(a, cy - t / 2, b, cy + t / 2)
            }
        case 0x256D...0x2570:
            let right = c == 0x256D || c == 0x2570, down = c == 0x256D || c == 0x256E
            let r = min(w, h) / 2, sx: CGFloat = right ? 1 : -1, sy: CGFloat = down ? 1 : -1
            let side = CGPoint(x: right ? w : 0, y: cy), end = CGPoint(x: cx, y: down ? h : 0)
            let a = CGPoint(x: cx + sx * r, y: cy), b = CGPoint(x: cx, y: cy + sy * r)
            return [.line([side, a], thin), .curve(a, control: CGPoint(x: cx, y: cy), b, thin), .line([b, end], thin)]
        case 0x2571: return [.line([CGPoint(x: 0, y: h), CGPoint(x: w, y: 0)], thin)]
        case 0x2572: return [.line([.zero, CGPoint(x: w, y: h)], thin)]
        case 0x2573: return [.line([CGPoint(x: 0, y: h), CGPoint(x: w, y: 0)], thin), .line([.zero, CGPoint(x: w, y: h)], thin)]
        case 0x2500...0x257F:
            let i = Int(c - 0x2500) * 4
            let up = arms[i] - 48, right = arms[i + 1] - 48, down = arms[i + 2] - 48, left = arms[i + 3] - 48
            func half(_ n: UInt8) -> CGFloat { n == 0 ? 0 : n == 1 ? thin / 2 : n == 2 ? thick / 2 : thin * 1.5 }
            var out: [Part] = []
            /// One arm, from its edge to the middle, reaching just far enough to close the corner.
            func arm(_ n: UInt8, vertical: Bool, start: Bool, _ sideA: UInt8, _ sideB: UInt8, opposite: UInt8) {
                guard n > 0 else { return }
                let middle = vertical ? cy : cx, edge = start ? 0 : (vertical ? h : w), toward: CGFloat = start ? 1 : -1
                func bar(_ offset: CGFloat, _ t: CGFloat, _ reach: CGFloat) {
                    let a = min(edge, middle + toward * reach), b = max(edge, middle + toward * reach)
                    let m = (vertical ? cx : cy) + offset
                    out.append(vertical ? rect(m - t / 2, a, m + t / 2, b) : rect(a, m - t / 2, b, m + t / 2))
                }
                if n != 3 {
                    // Stops at the near line of a double crossing it, unless it goes on through.
                    let double = sideA == 3 || sideB == 3
                    let reach: CGFloat = double ? (opposite > 0 && !(sideA == 3 && sideB == 3) ? thin / 2 : opposite > 0 ? 0 : (sideA == 3) != (sideB == 3) ? thin * 1.5 : -thin / 2) : max(half(sideA), half(sideB))
                    bar(0, n == 1 ? thin : thick, reach)
                } else {
                    for (offset, near, far) in [(-thin, sideA, sideB), (thin, sideB, sideA)] {
                        // Inside a corner the line stops early; outside it goes round.
                        let reach: CGFloat
                        if near == 3 { reach = -thin / 2 } else if near > 0 { reach = opposite == 3 ? 0 : thin / 2 } else if far == 3 && opposite == 0 { reach = thin * 1.5 } else if far > 0 && opposite == 0 { reach = thin / 2 } else { reach = 0 }
                        bar(offset, thin, reach)
                    }
                }
            }
            arm(left, vertical: false, start: true, up, down, opposite: right)
            arm(right, vertical: false, start: false, up, down, opposite: left)
            arm(up, vertical: true, start: true, left, right, opposite: down)
            arm(down, vertical: true, start: false, left, right, opposite: up)
            return out
        case 0x2580: return [rect(0, 0, w, h / 2)]
        case 0x2581...0x2588: return [rect(0, h - h * CGFloat(c - 0x2580) / 8, w, h)]
        case 0x2589...0x258F: return [rect(0, 0, w * CGFloat(0x2590 - c) / 8, h)]
        case 0x2590: return [rect(w / 2, 0, w, h)]
        case 0x2591...0x2593: return [rect(0, 0, w, h, CGFloat(c - 0x2590) / 4)]
        case 0x2594: return [rect(0, 0, w, h / 8)]
        case 0x2595: return [rect(w - w / 8, 0, w, h)]
        case 0x2596...0x259F:
            // Bits: top left, top right, bottom left, bottom right.
            let q = [2, 1, 8, 11, 9, 14, 13, 4, 6, 7][Int(c - 0x2596)]
            return [(8, CGRect(x: 0, y: 0, width: 1, height: 1)), (4, CGRect(x: 1, y: 0, width: 1, height: 1)), (2, CGRect(x: 0, y: 1, width: 1, height: 1)), (1, CGRect(x: 1, y: 1, width: 1, height: 1))]
                .filter { q & $0.0 != 0 }.map { rect($0.1.minX * w / 2, $0.1.minY * h / 2, $0.1.maxX * w / 2, $0.1.maxY * h / 2) }
        case 0xE0B0: return [.polygon([.zero, CGPoint(x: w, y: h / 2), CGPoint(x: 0, y: h)])]
        case 0xE0B1: return [.line([.zero, CGPoint(x: w, y: h / 2), CGPoint(x: 0, y: h)], thin)]
        case 0xE0B2: return [.polygon([CGPoint(x: w, y: 0), CGPoint(x: 0, y: h / 2), CGPoint(x: w, y: h)])]
        case 0xE0B3: return [.line([CGPoint(x: w, y: 0), CGPoint(x: 0, y: h / 2), CGPoint(x: w, y: h)], thin)]
        default: return []
        }
    }
}
