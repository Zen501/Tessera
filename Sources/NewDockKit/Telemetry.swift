import AppKit
import SwiftUI
import Darwin

/// Samples CPU %, memory used and network speed every 2 seconds (only while a pill is shown).
@MainActor
final class Telemetry: ObservableObject {
    @Published private(set) var cpu: Double = 0          // 0…100
    @Published private(set) var ramUsed: UInt64 = 0      // bytes
    let ramTotal = ProcessInfo.processInfo.physicalMemory
    @Published private(set) var upload: Double = 0       // bytes per second
    @Published private(set) var download: Double = 0

    /// Last ~2 minutes of samples, for the little graphs in the ^ monitor.
    @Published private(set) var cpuHistory: [Double] = []
    @Published private(set) var ramHistory: [Double] = []
    @Published private(set) var diskFree: Int64 = 0
    @Published private(set) var diskTotal: Int64 = 0
    let coreCount = ProcessInfo.processInfo.activeProcessorCount

    /// Pills are showing
    var isActive = false {
        didSet { if isActive && !oldValue { sample() } }
    }
    /// The ^ monitor is open (samples every second while it is)
    var panelOpen = false {
        didSet {
            guard panelOpen != oldValue else { return }
            fastTimer?.invalidate()
            fastTimer = nil
            if panelOpen {
                sample(force: true)
                fastTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                    Task { @MainActor in self?.sample(force: true) }
                }
            }
        }
    }
    private var fastTimer: Timer?

    var ramFraction: Double { ramTotal > 0 ? Double(ramUsed) / Double(ramTotal) : 0 }

    private let host = mach_host_self()
    private var timer: Timer?
    private var lastTicks: [UInt32]?
    private var lastNet: (inBytes: UInt64, outBytes: UInt64, at: Date)?

    init() {
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.sample() }
        }
    }

    func sample(force: Bool = false) {
        guard isActive || panelOpen else { return }
        if panelOpen && !force { return }      // the 1-second timer handles it
        if let c = cpuUsage() { cpu = c }
        if let r = ramUsage() { ramUsed = r }
        sampleNetwork()
        cpuHistory = Array((cpuHistory + [cpu / 100]).suffix(60))
        ramHistory = Array((ramHistory + [ramFraction]).suffix(60))
        if panelOpen { sampleDisk() }
    }

    private func sampleDisk() {
        let keys: Set<URLResourceKey> = [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]
        guard let v = try? URL(fileURLWithPath: "/").resourceValues(forKeys: keys) else { return }
        diskFree = v.volumeAvailableCapacityForImportantUsage ?? 0
        diskTotal = Int64(v.volumeTotalCapacity ?? 0)
    }

    // MARK: CPU (mach host_statistics)

    private func cpuUsage() -> Double? {
        var info = host_cpu_load_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        // user, system, idle, nice
        let ticks = [info.cpu_ticks.0, info.cpu_ticks.1, info.cpu_ticks.2, info.cpu_ticks.3]
        defer { lastTicks = ticks }
        guard let previous = lastTicks else { return nil }
        let delta = zip(ticks, previous).map { Double($0 &- $1) }
        let total = delta.reduce(0, +)
        guard total > 0 else { return nil }
        return (delta[0] + delta[1] + delta[3]) / total * 100
    }

    // MARK: Memory (same idea as Activity Monitor's "Memory Used")

    private func ramUsage() -> UInt64? {
        var stats = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let page = UInt64(vm_kernel_page_size)
        let internalPages = UInt64(stats.internal_page_count)
        let purgeable = UInt64(stats.purgeable_count)
        let appPages = internalPages > purgeable ? internalPages - purgeable : 0
        return (appPages + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)) * page
    }

    // MARK: Network speed (bytes counters of Wi-Fi / Ethernet / cellular interfaces)

    private func sampleNetwork() {
        let (inBytes, outBytes) = Self.interfaceBytes()
        let now = Date()
        if let last = lastNet {
            let dt = now.timeIntervalSince(last.at)
            if dt > 0 {
                download = inBytes >= last.inBytes ? Double(inBytes - last.inBytes) / dt : 0
                upload = outBytes >= last.outBytes ? Double(outBytes - last.outBytes) / dt : 0
            }
        }
        lastNet = (inBytes, outBytes, now)
    }

    nonisolated static func interfaceBytes() -> (UInt64, UInt64) {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return (0, 0) }
        defer { freeifaddrs(list) }
        var inBytes: UInt64 = 0, outBytes: UInt64 = 0
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let p = cursor {
            let ifa = p.pointee
            cursor = ifa.ifa_next
            guard let addr = ifa.ifa_addr, addr.pointee.sa_family == UInt8(AF_LINK),
                  (ifa.ifa_flags & UInt32(IFF_UP)) != 0,
                  let data = ifa.ifa_data else { continue }
            let name = String(cString: ifa.ifa_name)
            guard name.hasPrefix("en") || name.hasPrefix("pdp_ip") else { continue }
            let d = data.assumingMemoryBound(to: if_data.self).pointee
            inBytes += UInt64(d.ifi_ibytes)
            outBytes += UInt64(d.ifi_obytes)
        }
        return (inBytes, outBytes)
    }

    // MARK: Formatting

    static func rate(_ bytesPerSecond: Double) -> String {
        let k = bytesPerSecond / 1024
        if k < 1 { return "0K" }
        if k < 1000 { return "\(Int(k))K" }
        let m = k / 1024
        return m < 10 ? String(format: "%.1fM", m) : "\(Int(m))M"
    }

    static func gigabytes(_ bytes: UInt64) -> String {
        String(format: "%.1fG", Double(bytes) / 1_073_741_824)
    }
}

/// Compact CPU / RAM / network / battery readouts next to the clock.
struct TelemetryPillsView: View {
    @ObservedObject var telemetry: Telemetry
    @ObservedObject var status: SystemStatus
    @ObservedObject var settings: TaskbarSettings
    @ObservedObject var model: DockModel
    var vertical: Bool

    private var anyPill: Bool {
        settings.showCPUPill || settings.showRAMPill || settings.showNetPill
    }
    private var stack: AnyLayout {
        vertical ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 4))
    }

    var body: some View {
        stack {
            if settings.showCPUPill {
                let cpu = telemetry.cpu
                pill(id: "pill:cpu", help: String(format: "CPU: %.0f%% in use", cpu), action: { openActivityMonitor() }) {
                    label("cpu", "\(Int(cpu.rounded()))%")
                }
                .foregroundStyle(levelColor(cpu))
            }
            if settings.showRAMPill {
                let used = telemetry.ramUsed
                let percent = telemetry.ramTotal > 0 ? Double(used) / Double(telemetry.ramTotal) * 100 : 0
                pill(id: "pill:ram",
                     help: "Memory: \(Telemetry.gigabytes(used)) of \(Telemetry.gigabytes(telemetry.ramTotal)) used",
                     action: { openActivityMonitor() }) {
                    label("memorychip", Telemetry.gigabytes(used))
                }
                .foregroundStyle(levelColor(percent))
            }
            if settings.showNetPill {
                pill(id: "pill:net",
                     help: "Upload \(Telemetry.rate(telemetry.upload))/s · Download \(Telemetry.rate(telemetry.download))/s",
                     action: { model.onToggleQuickSettings?() }) {
                    VStack(alignment: vertical ? .center : .leading, spacing: 0) {
                        HStack(spacing: 2) {
                            Image(systemName: "arrow.up").font(.system(size: 7, weight: .bold))
                            Text(Telemetry.rate(telemetry.upload))
                        }
                        HStack(spacing: 2) {
                            Image(systemName: "arrow.down").font(.system(size: 7, weight: .bold))
                            Text(Telemetry.rate(telemetry.download))
                        }
                    }
                    .font(.system(size: 9, weight: .semibold).monospacedDigit())
                }
            }
            if settings.showBatteryPill, let b = status.battery {
                pill(id: "pill:bat",
                     help: "Battery: \(b.level)%" + (b.charging ? ", charging" : ""),
                     action: { model.onToggleQuickSettings?() }) {
                    label(SystemStatus.batterySymbol(b), "\(b.level)%")
                }
                .foregroundStyle(b.level < 20 && !b.charging ? Color.red : Color.primary)
            }
        }
        .padding(vertical ? .vertical : .horizontal, 4)
        .onAppear { telemetry.isActive = anyPill }
        .onChange(of: anyPill) { telemetry.isActive = $0 }
    }

    // MARK: Pieces

    @ViewBuilder private func label(_ symbol: String, _ value: String) -> some View {
        if vertical {
            VStack(spacing: 1) {
                Image(systemName: symbol).font(.system(size: 8, weight: .semibold))
                Text(value).font(.system(size: 9, weight: .semibold).monospacedDigit())
            }
        } else {
            HStack(spacing: 3) {
                Image(systemName: symbol).font(.system(size: 9, weight: .semibold))
                Text(value).font(.system(size: 10.5, weight: .semibold).monospacedDigit())
            }
        }
    }

    private func pill<Content: View>(id: String, help: String, action: @escaping () -> Void,
                                     @ViewBuilder content: () -> Content) -> some View {
        content()
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, vertical ? 3 : 7)
            .padding(.vertical, vertical ? 4 : 3)
            .frame(maxWidth: vertical ? settings.button - 4 : nil)
            .background(
                RoundedRectangle(cornerRadius: vertical ? 8 : 20, style: .continuous)
                    .fill(Color.primary.opacity(model.hoveredID == id ? 0.16 : 0.08))
            )
            .contentShape(Rectangle())
            .onHover { model.setHover(id, $0) }
            .onTapGesture(perform: action)
            .help(help)
            .animation(.easeOut(duration: 0.15), value: model.hoveredID == id)
    }

    private func levelColor(_ percent: Double) -> Color {
        percent > 85 ? .red : (percent > 60 ? .orange : .primary)
    }

    private func openActivityMonitor() {
        model.launch(URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"))
    }
}
