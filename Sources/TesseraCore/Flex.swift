import Foundation

/// Hardware you'd like to show off. It only changes what the Task Manager and cpufetch show, never the Mac.
public struct Flex: Equatable, Sendable {
    public var cpu = "", gpu = "", disk = ""
    /// Gigabytes. 0 is the real amount.
    public var memory = 0, diskSize = 0

    public static let memories = [16, 32, 64, 128, 256, 512]
    public static let cpus = ["Apple M5 Max", "Apple M4 Max", "Apple M3 Ultra", "Intel Core Ultra 9 285K", "AMD Ryzen 9 9950X3D", "AMD Threadripper PRO 9995WX"]
    public static let gpus = ["NVIDIA GeForce RTX 5060", "NVIDIA GeForce RTX 5070 Ti", "NVIDIA GeForce RTX 5080", "NVIDIA GeForce RTX 5090", "AMD Radeon RX 9070 XT"]
    public static let disks: [(name: String, size: Int)] = [("Samsung SSD 990 PRO", 4000), ("Samsung SSD 9100 PRO", 8000), ("WD_BLACK SN850X", 8000)]
    /// What brings back the real names and amounts.
    public static let real: [(String, String)] = [("flex:cpu", ""), ("flex:gpu", ""), ("flex:disk", ""), ("flex:memory", "0"), ("flex:disk_size", "0")]

    public init() {}
    public init(_ c: Config) {
        cpu = Self.clean(c.text("flex:cpu")); gpu = Self.clean(c.text("flex:gpu")); disk = Self.clean(c.text("flex:disk"))
        memory = Int(c.number("flex:memory")); diskSize = Int(c.number("flex:disk_size"))
    }
    public var isOn: Bool { self != Flex() }

    /// Without what means something else in the config file.
    public static func clean(_ s: String) -> String {
        String(s.filter { !"#${}\"\\".contains($0) && !$0.isNewline }.prefix(48)).trimmingCharacters(in: .whitespaces)
    }
    /// "256 GB", "1 TB" or just "64". nil when there's no number in it.
    public static func gigabytes(_ s: String) -> Int? {
        let t = s.lowercased(), digits = t.drop { !$0.isNumber }.prefix { $0.isNumber || $0 == "." }
        guard let v = Double(digits), v > 0 else { return nil }
        return min(max(Int(t.contains("tb") ? v * 1000 : v), 1), 99_999)
    }

    /// Memory comes in powers of two, disks in round thousands.
    public func memory(_ real: UInt64) -> UInt64 { memory > 0 ? UInt64(memory) << 30 : real }
    public func diskSize(_ real: UInt64) -> UInt64 { diskSize > 0 ? UInt64(diskSize) * 1_000_000_000 : real }
}

/// How the picture of a chip looks: every generation has its own colors, and the bigger ones shine more.
public struct ChipStyle: Equatable, Sendable {
    public enum Size: Int, Sendable { case base, pro, max, ultra }
    /// 1 for M1. nil for chips from somebody else.
    public var generation: Int?
    public var size = Size.base
    /// 0...1 around the color wheel.
    public var first = 0.58, second = 0.66
    public var glow: Double { 0.35 + 0.18 * Double(size.rawValue) }

    public init(_ name: String) {
        let words = name.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        if words.first == "apple" || words.first?.first == "m", let m = words.first(where: { $0.first == "m" && Int($0.dropFirst()) != nil }), let n = Int(m.dropFirst()), n > 0 {
            generation = n
            size = words.contains("ultra") ? .ultra : words.contains("max") ? .max : words.contains("pro") ? .pro : .base
            // Gold, jade, coral, sky, orchid, and around again.
            first = [0.12, 0.42, 0.03, 0.58, 0.86][(n - 1) % 5]
            // Warm colors go on towards pink, cool ones towards blue. The other way round they'd turn muddy.
            let way = [-1.0, 1, -1, 1, -1][(n - 1) % 5]
            second = (1 + first + way * (0.07 + 0.05 * Double(size.rawValue))).truncatingRemainder(dividingBy: 1)
        } else if words.contains("intel") { first = 0.56; second = 0.62 } else if words.contains("amd") { first = 0.06; second = 0.99 }
    }
}

extension Processor {
    /// Another chip. Known ones come with their own cores and caches. For the others only the name changes, and
    /// what would only fit the real chip is left out.
    public func renamed(_ name: String) -> Processor {
        guard !name.isEmpty, name != self.name else { return self }
        var p = self
        let isApple = ChipStyle(name).generation != nil
        p.name = name
        p.technology = isApple ? Self.technology(name) : ""
        p.family = ""
        p.architecture = isApple ? "arm64" : ["intel", "amd"].contains { name.lowercased().contains($0) } ? "x86_64" : ""
        if !isApple { p.features = [] }
        if let known = Self.known.first(where: { name.localizedCaseInsensitiveContains($0.name) }) {
            p.kinds = known.kinds
            p.third = known.third
        } else {
            var all = Kind()
            all.cores = cores
            all.threads = kinds.map(\.threads).reduce(0, +)
            p.kinds = all.cores > 0 ? [all] : []
            p.third = 0
        }
        return p
    }

    private static func kind(_ name: String, _ cores: Int, threads: Int? = nil, ghz: Double = 0, i: Int = 0, d: Int = 0, second: Int = 0, by: Int = 1) -> Kind {
        var k = Kind()
        k.name = name; k.cores = cores; k.threads = threads ?? cores; k.clock = ghz * 1_000_000_000
        k.instructions = i << 10; k.data = d << 10; k.second = second << 20; k.sharedBy = second > 0 ? by : 0
        return k
    }

    /// From the makers' own data sheets. What they don't publish stays empty.
    private static let known: [(name: String, kinds: [Kind], third: Int)] = [
        ("M5 Max", [kind("Super", 6, ghz: 4.61), kind("Performance", 12)], 0),
        ("M4 Max", [kind("Performance", 12, ghz: 4.51, i: 192, d: 128, second: 16, by: 6), kind("Efficiency", 4, i: 128, d: 64, second: 4, by: 4)], 0),
        ("M3 Ultra", [kind("Performance", 24, ghz: 4.05, i: 192, d: 128, second: 16, by: 6), kind("Efficiency", 8, i: 128, d: 64, second: 4, by: 4)], 0),
        ("Ultra 9 285K", [kind("Performance", 8, ghz: 5.7, i: 64, d: 48, second: 3), kind("Efficiency", 16, ghz: 4.6, i: 64, d: 32, second: 4, by: 4)], 36 << 20),
        ("9950X3D", [kind("", 16, threads: 32, ghz: 5.7, i: 32, d: 48, second: 1)], 128 << 20),
        ("9995WX", [kind("", 96, threads: 192, ghz: 5.4, i: 32, d: 48, second: 1)], 384 << 20),
    ]
}

/// Memory in the parts Windows shows. Together they're always exactly the whole amount.
public struct MemoryParts: Equatable, Sendable {
    public var used: UInt64, standby: UInt64, free: UInt64
    public init(total: UInt64, used: UInt64, cached: UInt64) {
        self.used = min(used, total)
        standby = min(cached, total - self.used)
        free = total - self.used - standby
    }
    public var available: UInt64 { standby + free }
}

/// Where graphics keep their pictures. Cards have memory of their own. A Mac's chip shares the Mac's memory, so
/// there's no such thing as dedicated memory on it.
public struct GraphicsMemory: Equatable, Sendable {
    public struct Part: Equatable, Sendable {
        public var used: UInt64, total: UInt64
        public var share: Double { total > 0 ? min(Double(used) / Double(total), 1) : 0 }
    }
    public var dedicated: Part?, shared: Part

    public init(card: String, used: UInt64, memory: UInt64) {
        if let own = Self.gigabytes(card) {
            let most = UInt64(own) << 30
            dedicated = Part(used: min(used, most), total: most)
            // As in Windows: a card may borrow up to half of the computer's memory once its own is full.
            shared = Part(used: min(used > most ? used - most : 0, memory / 2), total: memory / 2)
        } else { shared = Part(used: min(used, memory), total: memory) }
    }

    /// What a card has on board. nil for the Mac's own graphics and for cards that aren't known.
    public static func gigabytes(_ card: String) -> Int? {
        let t = card.lowercased().replacingOccurrences(of: " ", with: "")
        return known.first { t.contains($0.0) }?.1
    }
    // The longer names come first: a "5070 Ti" is also a "5070".
    private static let known: [(String, Int)] = [
        ("5090", 32), ("5080", 16), ("5070ti", 16), ("5070", 12), ("5060ti", 16), ("5060", 8), ("5050", 8),
        ("4090", 24), ("4080", 16), ("4070tisuper", 16), ("4070", 12), ("4060ti", 8), ("4060", 8), ("3090", 24), ("3080", 10), ("3070", 8), ("3060", 12),
        ("9070gre", 12), ("9070", 16), ("7900xtx", 24), ("7900xt", 20), ("7800xt", 16),
    ]
}
