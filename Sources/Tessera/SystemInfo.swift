import AppKit
import AudioToolbox
import CoreAudio
import Darwin
import IOKit.ps
import TesseraCore

struct SystemSample: Sendable, Equatable {
    var cpu = 0.0
    var memory = 0.0
    var download = 0.0, upload = 0.0
    var battery: Int?
    var charging = false
}

/// CPU, memory, network and battery readings. `read()` compares with the previous call, so use one instance per reader.
final class SystemReader: @unchecked Sendable {
    private var lastTicks: (busy: UInt64, total: UInt64)?
    private var lastBytes: (received: UInt64, sent: UInt64, at: TimeInterval)?

    func read() -> SystemSample {
        var s = SystemSample()
        s.cpu = cpu()
        s.memory = memory()
        (s.download, s.upload) = network()
        (s.battery, s.charging) = battery()
        return s
    }

    private func cpu() -> Double {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.stride / MemoryLayout<integer_t>.stride)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let ok = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count) }
        }
        guard ok == KERN_SUCCESS else { return 0 }
        let t = info.cpu_ticks
        let busy = UInt64(t.0) + UInt64(t.1) + UInt64(t.3), total = busy + UInt64(t.2)
        defer { lastTicks = (busy, total) }
        guard let last = lastTicks, total > last.total, busy >= last.busy else { return 0 }
        return Double(busy - last.busy) / Double(total - last.total)
    }

    private func memory() -> Double {
        var info = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let ok = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(host, HOST_VM_INFO64, $0, &count) }
        }
        guard ok == KERN_SUCCESS else { return 0 }
        // The same sum as Activity Monitor's "Memory Used": app + wired + compressed.
        let app = UInt64(info.internal_page_count) - min(UInt64(info.purgeable_count), UInt64(info.internal_page_count))
        let pages = app + UInt64(info.wire_count) + UInt64(info.compressor_page_count)
        let used = Double(pages) * Double(getpagesize())
        return min(used / Double(ProcessInfo.processInfo.physicalMemory), 1)
    }

    private func network() -> (Double, Double) {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0 else { return (0, 0) }
        defer { freeifaddrs(head) }
        var received: UInt64 = 0, sent: UInt64 = 0
        var next = head
        while let p = next {
            next = p.pointee.ifa_next
            guard let address = p.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_LINK), let data = p.pointee.ifa_data,
                  String(cString: p.pointee.ifa_name).hasPrefix("en") else { continue }
            let d = data.assumingMemoryBound(to: if_data.self).pointee
            received += UInt64(d.ifi_ibytes); sent += UInt64(d.ifi_obytes)
        }
        let now = ProcessInfo.processInfo.systemUptime
        defer { lastBytes = (received, sent, now) }
        // Counters are 32-bit and wrap around; skip that sample.
        guard let last = lastBytes, received >= last.received, sent >= last.sent, now > last.at else { return (0, 0) }
        return (Double(received - last.received) / (now - last.at), Double(sent - last.sent) / (now - last.at))
    }

    private func battery() -> (Int?, Bool) {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return (nil, false) }
        for source in list {
            guard let d = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String: Any],
                  d["Type"] as? String == "InternalBattery",
                  let now = d["Current Capacity"] as? Int, let max = d["Max Capacity"] as? Int, max > 0 else { continue }
            return (now * 100 / max, d["Power Source State"] as? String == "AC Power")
        }
        return (nil, false)
    }
}

/// The default output device's volume.
enum Volume {
    private static func address(_ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static var device: AudioObjectID? {
        var id = AudioObjectID(0), size = UInt32(MemoryLayout<AudioObjectID>.size)
        var a = address(kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &id) == noErr, id != 0 else { return nil }
        return id
    }

    /// nil when the output has no software volume, such as many HDMI displays.
    static var level: Double? {
        get {
            guard let device else { return nil }
            var v = Float32(0), size = UInt32(MemoryLayout<Float32>.size)
            var a = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyScopeOutput)
            return AudioObjectGetPropertyData(device, &a, 0, nil, &size, &v) == noErr ? Double(v) : nil
        }
        set {
            guard let device, let newValue else { return }
            var v = Float32(min(max(newValue, 0), 1))
            var a = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyScopeOutput)
            AudioObjectSetPropertyData(device, &a, 0, nil, UInt32(MemoryLayout<Float32>.size), &v)
        }
    }

    static var muted: Bool {
        get {
            guard let device else { return false }
            var v = UInt32(0), size = UInt32(MemoryLayout<UInt32>.size)
            var a = address(kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput)
            return AudioObjectGetPropertyData(device, &a, 0, nil, &size, &v) == noErr && v == 1
        }
        set {
            guard let device else { return }
            var v = UInt32(newValue ? 1 : 0)
            var a = address(kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput)
            AudioObjectSetPropertyData(device, &a, 0, nil, UInt32(MemoryLayout<UInt32>.size), &v)
        }
    }
}

enum Power {
    static func screenOff() { DispatchQueue.global().async { Shell.tool("/usr/bin/pmset", ["displaysleepnow"]) } }
    static func sleep() { DispatchQueue.global().async { Shell.tool("/usr/bin/pmset", ["sleepnow"]) } }

    /// These go through System Events, so macOS asks once for permission and apps get to save their work.
    static func logOut() { systemEvents("log out") }
    static func restart() { systemEvents("restart") }
    static func shutDown() { systemEvents("shut down") }

    private static func systemEvents(_ verb: String) {
        DispatchQueue.global().async { Shell.tool("/usr/bin/osascript", ["-e", "tell application \"System Events\" to \(verb)"]) }
    }
}

/// Keeps the real Dock out of the way while Tessera's desktop is on, and remembers what was there before.
/// All of this waits for other programs, so it runs on one background queue, in order.
enum DockControl {
    static let queue = DispatchQueue(label: "dev.tessera.system", qos: .userInitiated)
    private static let savedKey = "savedDockSettings"
    private static let app = "com.apple.dock"
    /// What keeps it away: it hides, waits 1000 seconds before it comes back, and no bouncing icon pushes it out.
    private static let wanted: [(key: String, type: String, value: String)] = [
        ("autohide", "-bool", "true"), ("autohide-delay", "-float", "1000"), ("autohide-time-modifier", "-float", "0"), ("no-bouncing", "-bool", "true"),
    ]

    private static var saved: [String: String]? { UserDefaults.standard.dictionary(forKey: savedKey) as? [String: String] }

    static func hide() {
        var old = saved ?? [:]
        // Empty means the key wasn't set at all. Anything saved earlier stays: by now the Dock has Tessera's values.
        for w in wanted where old[w.key] == nil { old[w.key] = Shell.tool("/usr/bin/defaults", ["read", app, w.key]) }
        UserDefaults.standard.set(old, forKey: savedKey)
        check()
    }

    /// Other apps, System Settings and Option-Command-D can all bring the Dock back. This sends it away again.
    static func check() {
        guard saved != nil else { return }
        CFPreferencesAppSynchronize(app as CFString)
        func number(_ key: String) -> Double? { (CFPreferencesCopyAppValue(key as CFString, app as CFString) as? NSNumber)?.doubleValue }
        let wrong = wanted.filter { number($0.key) != ($0.value == "true" ? 1 : Double($0.value)) }
        guard !wrong.isEmpty else { return }
        for w in wrong { Shell.tool("/usr/bin/defaults", ["write", app, w.key, w.type, w.value]) }
        Shell.tool("/usr/bin/killall", ["Dock"])
    }

    static func restore() {
        guard let saved else { return }
        for w in wanted {
            if let old = saved[w.key], !old.isEmpty {
                Shell.tool("/usr/bin/defaults", ["write", app, w.key, w.type, w.type == "-bool" ? (old == "1" ? "true" : "false") : old])
            } else {
                Shell.tool("/usr/bin/defaults", ["delete", app, w.key])
            }
        }
        UserDefaults.standard.removeObject(forKey: savedKey)
        Shell.tool("/usr/bin/killall", ["Dock"])
    }
}

/// Makes the Mac's menu bar hide itself. It still slides in at the top of the screen, so File and Edit stay reachable.
enum MenuBarControl {
    private static let savedKey = "savedMenuBarAutohide"

    private static func ask(_ script: String) -> String {
        Shell.tool("/usr/bin/osascript", ["-e", "tell application \"System Events\" to \(script)"])
    }

    /// Returns false when macOS didn't allow it.
    static func hide() -> Bool {
        if UserDefaults.standard.string(forKey: savedKey) != nil { return true }
        let before = ask("get autohide menu bar of dock preferences")
        guard before == "true" || before == "false" else { return false }
        UserDefaults.standard.set(before, forKey: savedKey)
        if before == "false" { _ = ask("set autohide menu bar of dock preferences to true") }
        return true
    }

    static func restore() {
        guard let before = UserDefaults.standard.string(forKey: savedKey) else { return }
        if before == "false" { _ = ask("set autohide menu bar of dock preferences to false") }
        UserDefaults.standard.removeObject(forKey: savedKey)
    }
}
