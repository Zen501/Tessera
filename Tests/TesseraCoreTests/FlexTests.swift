@testable import TesseraCore
import XCTest

final class FlexTests: XCTestCase {
    func testFromTheConfigAndBack() {
        XCTAssertFalse(Flex(Config()).isOn)
        var text = defaultConfig
        for (k, v) in [("flex:cpu", "Apple M5 Max"), ("flex:gpu", "NVIDIA GeForce RTX 5090"), ("flex:memory", "256"), ("flex:disk", "WD_BLACK SN850X"), ("flex:disk_size", "8000")] { text = ConfigWriter.set(k, to: v, in: text) }
        let c = Config(text), f = Flex(c)
        XCTAssertEqual(c.problems, [])
        XCTAssertTrue(f.isOn); XCTAssertEqual(f.cpu, "Apple M5 Max"); XCTAssertEqual(f.gpu, "NVIDIA GeForce RTX 5090")
        XCTAssertEqual(f.memory(1), 274_877_906_944); XCTAssertEqual(f.diskSize(1), 8_000_000_000_000)
        for (k, v) in Flex.real { text = ConfigWriter.set(k, to: v, in: text) }
        XCTAssertEqual(Flex(Config(text)), Flex()); XCTAssertEqual(Config(text).problems, [])
        XCTAssertEqual(Flex().memory(18), 18); XCTAssertEqual(Flex().diskSize(5), 5)
        for name in Flex.cpus + Flex.gpus + Flex.disks.map(\.name) { XCTAssertEqual(Flex.clean(name), name) }
    }

    func testTyped() {
        XCTAssertEqual(Flex.gigabytes("256 GB"), 256); XCTAssertEqual(Flex.gigabytes("64"), 64); XCTAssertEqual(Flex.gigabytes("2tb"), 2000)
        XCTAssertNil(Flex.gigabytes("")); XCTAssertNil(Flex.gigabytes("much")); XCTAssertNil(Flex.gigabytes("0")); XCTAssertEqual(Flex.gigabytes("999999999"), 99_999)
        XCTAssertEqual(Flex.clean(" my #1 ${gpu}\n"), "my 1 gpu"); XCTAssertEqual(Flex.clean(String(repeating: "x", count: 99)).count, 48)
    }

    func testNumbersAddUp() {
        let g: UInt64 = 1 << 30
        let m = MemoryParts(total: 128 * g, used: 10 * g, cached: 5 * g)
        XCTAssertEqual(m.free, 113 * g); XCTAssertEqual(m.available, 118 * g)
        for (total, used, cached) in [(18, 10, 6), (8, 10, 6), (12, 10, 6), (16, 0, 0)] as [(UInt64, UInt64, UInt64)] {
            let m = MemoryParts(total: total * g, used: used * g, cached: cached * g)
            XCTAssertEqual(m.used + m.standby + m.free, total * g)
        }
        let card = GraphicsMemory(card: "NVIDIA GeForce RTX 5090", used: 2 * g, memory: 128 * g)
        XCTAssertEqual(card.dedicated, .init(used: 2 * g, total: 32 * g)); XCTAssertEqual(card.shared, .init(used: 0, total: 64 * g))
        XCTAssertEqual(GraphicsMemory(card: "NVIDIA GeForce RTX 5060", used: 9 * g, memory: 64 * g).shared, .init(used: g, total: 32 * g))
        let mac = GraphicsMemory(card: "Apple M3 Pro", used: 2 * g, memory: 18 * g)
        XCTAssertNil(mac.dedicated); XCTAssertEqual(mac.shared, .init(used: 2 * g, total: 18 * g))
        XCTAssertEqual(Flex.gpus.map { GraphicsMemory.gigabytes($0) }, [8, 16, 16, 32, 16])
        XCTAssertEqual(GraphicsMemory.gigabytes("RTX 5070"), 12); XCTAssertNil(GraphicsMemory.gigabytes("my own card"))
    }

    func testChips() {
        XCTAssertEqual(ChipStyle("Apple M3 Pro").generation, 3); XCTAssertEqual(ChipStyle("Apple M3 Pro").size, .pro)
        XCTAssertEqual(ChipStyle("Apple M1").size, .base); XCTAssertEqual(ChipStyle("M5 Max").generation, 5); XCTAssertEqual(ChipStyle("Apple M2 Ultra").size, .ultra)
        XCTAssertNil(ChipStyle("Intel(R) Core(TM) i7-9750H CPU @ 2.60GHz").generation); XCTAssertNil(ChipStyle("AMD Ryzen 9 9950X3D").generation); XCTAssertNil(ChipStyle("").generation)
        // Every chip from M1 to M5 looks different, in all four sizes.
        let all = (1...5).flatMap { n in ["", " Pro", " Max", " Ultra"].map { ChipStyle("Apple M\(n)\($0)") } }
        XCTAssertEqual(Set(all.map { "\($0.first) \($0.second)" }).count, 20)
        XCTAssertTrue(all.allSatisfy { (0..<1).contains($0.first) && (0..<1).contains($0.second) })
        var p = Processor(text: { _ in "Apple M3 Pro" }, number: { ["hw.optional.arm64": 1, "hw.physicalcpu": 11][$0] })
        p.family = "Lobos"
        XCTAssertEqual(p.renamed("Apple M5 Max").technology, "3 nm"); XCTAssertEqual(p.renamed("Apple M5 Max").family, ""); XCTAssertEqual(p.renamed("AMD Ryzen 9 9950X3D").technology, "")
        XCTAssertEqual(p.renamed("").family, "Lobos"); XCTAssertEqual(p.renamed("X").cores, 11)
        let ryzen = p.renamed("AMD Ryzen 9 9950X3D")
        XCTAssertEqual(ryzen.cores, 16); XCTAssertEqual(ryzen.kinds.map(\.threads), [32]); XCTAssertEqual(ryzen.architecture, "x86_64"); XCTAssertEqual(ryzen.features, [])
        XCTAssertTrue(ryzen.facts.contains { $0.name == "L3 Size" && $0.value == "128 MB" })
        // Everything on the quick list is known, with nothing of the real chip left in it.
        for name in Flex.cpus { let c = p.renamed(name); XCTAssertNotEqual(c.cores, 11, name); XCTAssertFalse(c.picture().isEmpty) }
    }
}
