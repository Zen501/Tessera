import Foundation

/// What's inside this Mac's chip, and a picture of it in letters.
public struct Processor: Sendable, Equatable {
    public struct Kind: Sendable, Equatable {
        public var name = "", design = ""
        public var cores = 0, threads = 0
        /// Hz, 0 when unknown.
        public var clock = 0.0
        /// Bytes. The first two per core, the third for a group of cores.
        public var instructions = 0, data = 0, second = 0, sharedBy = 0
    }

    public var name = "", technology = "", family = "", architecture = ""
    public var kinds: [Kind] = []
    public var third = 0
    /// Whether it can run other systems in virtual machines.
    public var virtualizes = false
    public var features: [String] = []
    public var cores: Int { kinds.map(\.cores).reduce(0, +) }

    /// Asks with the names `sysctl` uses. `clocks` are the highest ones, fastest first.
    public init(text: (String) -> String?, number: (String) -> Int?, clocks: [Double] = []) {
        func n(_ s: String) -> Int { max(number(s) ?? 0, 0) }
        name = text("machdep.cpu.brand_string") ?? text("hw.model") ?? ""
        let isApple = n("hw.optional.arm64") == 1, code = UInt32(truncatingIfNeeded: number("hw.cpufamily") ?? 0)
        architecture = isApple ? "arm64" : "x86_64"
        let known = isApple ? Self.families[code] : nil
        family = known?.family ?? ""
        technology = isApple ? Self.technology(name) : ""

        let levels = max(n("hw.nperflevels"), 1)
        for i in 0..<levels {
            var k = Kind()
            let p = "hw.perflevel\(i)."
            if levels > 1 || number(p + "physicalcpu") != nil {
                k.name = text(p + "name") ?? ""
                k.cores = n(p + "physicalcpu"); k.threads = n(p + "logicalcpu")
                k.instructions = n(p + "l1icachesize"); k.data = n(p + "l1dcachesize"); k.second = n(p + "l2cachesize"); k.sharedBy = n(p + "cpusperl2")
                third = max(third, n(p + "l3cachesize"))
            } else {
                k.cores = n("hw.physicalcpu"); k.threads = n("hw.logicalcpu")
                k.instructions = n("hw.l1icachesize"); k.data = n("hw.l1dcachesize"); k.second = n("hw.l2cachesize"); k.sharedBy = 1
            }
            if let d = known?.designs, i < d.count { k.design = d[i] }
            k.clock = i < clocks.count ? clocks[i] : isApple ? 0 : Double(n("hw.cpufrequency_max"))
            if k.cores > 0 { kinds.append(k) }
        }
        third = max(third, n("hw.l3cachesize"))
        virtualizes = n("kern.hv_support") == 1
        features = (isApple ? Self.armFeatures : Self.intelFeatures).filter { $0.keys.contains { n("hw.optional." + $0) == 1 } }.map(\.name)
    }

    /// Apple's names for its chip families, from the system's own headers. Designs only where Apple names the cores there.
    private static let families: [UInt32: (family: String, designs: [String])] = [
        0x1B58_8BB3: ("Firestorm Icestorm", ["Firestorm", "Icestorm"]), 0xDA33_D83D: ("Blizzard Avalanche", ["Avalanche", "Blizzard"]),
        0x8765_EDEA: ("Everest Sawtooth", ["Everest", "Sawtooth"]), 0xFA33_415E: ("Ibiza", []), 0x5F4D_EA93: ("Lobos", []), 0x7201_5832: ("Palma", []),
        0x2876_F5B5: ("Coll", []), 0x6F51_29AC: ("Donan", []), 0x17D5_B93A: ("Brava", []),
    ]

    static func technology(_ name: String) -> String {
        let words = name.split(separator: " ")
        guard let m = words.first(where: { $0.first == "M" && Int($0.dropFirst()) != nil }), let n = Int(m.dropFirst()) else { return "" }
        return n <= 2 ? "5 nm" : n <= 5 ? "3 nm" : ""
    }

    private static let armFeatures: [(name: String, keys: [String])] = [
        ("NEON", ["neon", "AdvSIMD"]), ("AES", ["arm.FEAT_AES"]), ("SHA1", ["arm.FEAT_SHA1"]), ("SHA2", ["arm.FEAT_SHA256"]), ("SHA512", ["arm.FEAT_SHA512", "armv8_2_sha512"]),
        ("SHA3", ["arm.FEAT_SHA3", "armv8_2_sha3"]), ("CRC32", ["armv8_crc32"]), ("FP16", ["arm.FEAT_FP16", "neon_fp16"]), ("DotProd", ["arm.FEAT_DotProd"]),
        ("BF16", ["arm.FEAT_BF16"]), ("I8MM", ["arm.FEAT_I8MM"]), ("LSE", ["arm.FEAT_LSE"]), ("SME", ["arm.FEAT_SME"]), ("SME2", ["arm.FEAT_SME2"]),
    ]
    private static let intelFeatures: [(name: String, keys: [String])] = [
        ("SSE4.2", ["sse4_2"]), ("AVX", ["avx1_0"]), ("AVX2", ["avx2_0"]), ("FMA3", ["fma"]), ("AVX512", ["avx512f"]), ("AES", ["aes"]),
    ]

    /// "192 KB", "12 MB".
    public static func size(_ bytes: Int) -> String {
        guard bytes > 0 else { return "" }
        let k = Double(bytes) / 1024, value = k < 1024 ? k : k / 1024
        return (value == value.rounded() ? String(Int(value)) : String(format: "%.1f", value)) + (k < 1024 ? " KB" : " MB")
    }

    public var facts: [(name: String, value: String)] {
        var out: [(String, String)] = [("Name", name), ("Technology", technology), ("Family", family), ("Architecture", architecture)]
        for (i, k) in kinds.enumerated() {
            let one = kinds.count == 1
            if !one { out.append(("CPU \(i + 1)", k.name)) }
            let space = one ? "" : "  "
            func add(_ name: String, _ value: String) { out.append((space + name, value)) }
            add("Microarchitecture", k.design)
            add("Max Frequency", k.clock > 0 ? String(format: "%.3f GHz", k.clock / 1_000_000_000) : "")
            add("Cores", "\(k.cores) cores" + (k.threads > k.cores ? " (\(k.threads) threads)" : ""))
            add("L1i Size", each(k.instructions, k.cores))
            add("L1d Size", each(k.data, k.cores))
            add("L2 Size", each(k.second, k.sharedBy > 0 ? max(Int((Double(k.cores) / Double(k.sharedBy)).rounded(.up)), 1) : 1))
        }
        out.append(("L3 Size", Self.size(third)))
        // A long list goes on below itself.
        for (i, start) in stride(from: 0, to: features.count, by: 5).enumerated() { out.append((i == 0 ? "Features" : "", features[start..<min(start + 5, features.count)].joined(separator: ","))) }
        return out.filter { !$0.1.isEmpty }.map { (name: $0.0, value: $0.1) }
    }

    private func each(_ size: Int, _ count: Int) -> String {
        size == 0 ? "" : count > 1 ? "\(Self.size(size)) (\(Self.size(size * count)) Total)" : Self.size(size)
    }

    // MARK: The picture

    public enum Paint: Sendable, Equatable { case plain, package, first, second, label, value }
    public struct Piece: Sendable, Equatable {
        public var text: String, paint: Paint
        public init(_ text: String, _ paint: Paint) { self.text = text; self.paint = paint }
    }
    public enum Look: String, Sendable, CaseIterable { case fancy, retro }

    /// A chip from above. Every tile in it is a core: big ones are fast ones.
    public func picture(_ look: Look = .fancy) -> [[Piece]] {
        let block = look == .fancy ? "█" : "#", inner = 28
        var rows: [[Piece]] = []
        func line(_ middle: [Piece], pin: Bool) {
            let used = middle.map(\.text.count).reduce(0, +), left = max((inner - used) / 2, 0), right = max(inner - used - left, 0)
            let leg = look == .fancy ? "━" : "-", wall = look == .fancy ? "┃" : "|"
            rows.append([Piece(pin ? leg + leg : "  ", .plain), Piece(wall + String(repeating: " ", count: left), .package)] + middle + [Piece(String(repeating: " ", count: right) + wall, .package), Piece(pin ? leg + leg : "  ", .plain)])
        }
        func edge(_ top: Bool) {
            let leg = look == .fancy ? "┃" : "|", bar = look == .fancy ? "━" : "-", corner = look == .fancy ? (top ? ("┏", "┓") : ("┗", "┛")) : ("+", "+")
            let pins = [Piece("   " + String(repeating: "  " + leg, count: 9) + "    ", .plain)], wall = [Piece("  ", .plain), Piece(corner.0 + String(repeating: bar, count: inner) + corner.1, .package), Piece("  ", .plain)]
            rows += top ? [pins, wall] : [wall, pins]
        }
        edge(true)
        line([], pin: false)
        for (i, k) in kinds.enumerated() {
            let paint: Paint = i == 0 ? .first : .second, wide = i == 0 ? 5 : 3, tall = i == 0 && k.cores <= 8 ? 2 : 1, across = i == 0 ? 4 : 6
            for start in stride(from: 0, to: k.cores, by: across) {
                let n = min(across, k.cores - start)
                for t in 0..<tall { line((0..<n).flatMap { c in (c > 0 ? [Piece(" ", .package)] : []) + [Piece(String(repeating: block, count: wide), paint)] }, pin: t == 0) }
                line([], pin: false)
            }
        }
        line([Piece(String(short.prefix(inner - 2)), .label)], pin: true)
        line([], pin: false)
        edge(false)
        return rows
    }

    /// "M4 Pro" for "Apple M4 Pro".
    public var short: String {
        if name.hasPrefix("Apple ") { return String(name.dropFirst(6)) }
        return name.replacingOccurrences(of: "(R)", with: "").replacingOccurrences(of: "(TM)", with: "").components(separatedBy: " @").first ?? name
    }

    /// Picture and facts next to each other, or below each other where it's narrow.
    public func lines(_ look: Look = .fancy, columns: Int = 200) -> [[Piece]] {
        let art = picture(look), width = art.map { $0.map(\.text.count).reduce(0, +) }.max() ?? 0, facts = facts
        let names = (facts.map(\.name.count).max() ?? 0) + 3
        let side: [[Piece]] = facts.map { f in
            [Piece((f.name.isEmpty ? "" : f.name + ":").padding(toLength: names, withPad: " ", startingAt: 0), .label), Piece(f.value, .value)]
        }
        let widest = names + (facts.map(\.value.count).max() ?? 0)
        guard columns >= width + 3 + widest else { return (columns >= width ? art + [[]] : []) + side }
        // The shorter one is centred beside the longer.
        let height = max(art.count, side.count), a = (height - art.count) / 2, s = (height - side.count) / 2
        return (0..<height).map { i in
            let left = art.indices.contains(i - a) ? art[i - a] : [], used = left.map(\.text.count).reduce(0, +)
            guard side.indices.contains(i - s) else { return left }
            return left + [Piece(String(repeating: " ", count: width - used + 3), .plain)] + side[i - s]
        }
    }

    /// The same with a terminal's colors.
    public func text(_ look: Look = .fancy, columns: Int = 200, colors: Bool = true) -> String {
        lines(look, columns: columns).map { line in
            let out = line.map { p -> String in
                guard colors else { return p.text }
                let code: String
                switch p.paint {
                case .plain, .value: return p.text
                case .package: code = "90"
                case .first: code = "34"
                case .second: code = "36"
                case .label: code = "1;34"
                }
                return "\u{1B}[\(code)m\(p.text)\u{1B}[0m"
            }.joined()
            return colors ? out : String(out.reversed().drop { $0 == " " }.reversed())
        }.joined(separator: "\n") + "\n"
    }
}

#if canImport(Darwin)
import Darwin

extension Processor {
    /// This Mac's.
    public static func mine(clocks: [Double]) -> Processor {
        func ask(_ name: String) -> [UInt8]? {
            var size = 0
            guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
            var out = [UInt8](repeating: 0, count: size)
            guard sysctlbyname(name, &out, &size, nil, 0) == 0 else { return nil }
            return Array(out.prefix(size))
        }
        return Processor(text: { ask($0).map { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) } }, number: { name in
            guard let b = ask(name), b.count == 4 || b.count == 8 else { return nil }
            // Both sizes come with the lowest byte first.
            return Int(truncatingIfNeeded: b.enumerated().reduce(UInt64(0)) { $0 | UInt64($1.element) << (8 * UInt64($1.offset)) })
        }, clocks: clocks)
    }
}
#endif
