import AppKit
import AudioToolbox
import Combine
import CoreAudio
import CoreLocation
import CoreWLAN
import Darwin
import IOBluetooth
import IOKit
import NewDockKit

// MARK: - Wi-Fi

/// Scans for networks and joins them.
@MainActor
final class WiFiModel: NSObject, ObservableObject, CLLocationManagerDelegate {
    struct Network: Identifiable, Equatable, Sendable {
        var id: String { name }
        var name: String
        /// 0...1
        var strength: Double
        var secure: Bool
        /// Needs a user name or certificate, which only System Settings can ask for.
        var enterprise: Bool
        var known: Bool
    }
    struct Link: Equatable, Sendable { var name: String?; var address: String?; var speed = 0.0, strength = 0.0 }

    @Published private(set) var exists = true
    @Published private(set) var isOn = false
    @Published private(set) var link = Link()
    @Published private(set) var networks: [Network] = []
    @Published private(set) var scanning = false
    @Published private(set) var joining: String?
    @Published private(set) var problem: (name: String, text: String)?
    /// macOS treats network names as a hint about where you are, so it only shows them with Location turned on.
    @Published private(set) var needsLocation = false

    private let worker = Worker()
    private let location = CLLocationManager()
    private var timer: Timer?
    private var ticks = 0

    /// CoreWLAN's calls can take seconds, so they all happen on one queue of their own.
    private final class Worker: @unchecked Sendable {
        let queue = DispatchQueue(label: "dev.tessera.wifi", qos: .userInitiated)
        var found: [String: CWNetwork] = [:]
        var interface: CWInterface? { CWWiFiClient.shared().interface() }

        static func strength(_ rssi: Int) -> Double { rssi == 0 ? 0 : min(max((Double(rssi) + 90) / 40, 0.05), 1) }

        func link() -> (exists: Bool, on: Bool, link: Link) {
            guard let i = interface else { return (false, false, Link()) }
            return (true, i.powerOn(), Link(name: i.ssid(), address: Self.address(i.interfaceName ?? "en0"), speed: i.transmitRate(), strength: Self.strength(i.rssiValue())))
        }

        func scan() -> [Network] {
            guard let i = interface, let all = try? i.scanForNetworks(withSSID: nil) else { return [] }
            let saved = Set((i.configuration()?.networkProfiles.array as? [CWNetworkProfile] ?? []).compactMap(\.ssid))
            found = [:]
            for n in all {
                guard let name = n.ssid, !name.isEmpty else { continue }
                // Several access points share a name; the nearest one counts.
                if let old = found[name], old.rssiValue >= n.rssiValue { continue }
                found[name] = n
            }
            // By number: 0 is open, 14 is open but encrypted, 7 to 10 and 12 want a user name.
            func has(_ n: CWNetwork, _ kinds: [Int]) -> Bool { kinds.contains { CWSecurity(rawValue: $0).map(n.supportsSecurity) ?? false } }
            return found.map { name, n in
                Network(name: name, strength: Self.strength(n.rssiValue), secure: !has(n, [0, 14, 15]), enterprise: has(n, [7, 8, 9, 10, 12]) && !has(n, [2, 3, 4, 5, 11, 13]), known: saved.contains(name))
            }
        }

        func join(_ name: String, _ password: String?) -> String? {
            guard let i = interface, let n = found[name] else { return "This network is out of reach now. Scan again." }
            do { try i.associate(to: n, password: password); return nil } catch { return error.localizedDescription }
        }

        private static func address(_ interface: String) -> String? {
            var head: UnsafeMutablePointer<ifaddrs>?
            guard getifaddrs(&head) == 0 else { return nil }
            defer { freeifaddrs(head) }
            var next = head
            while let p = next {
                next = p.pointee.ifa_next
                guard let a = p.pointee.ifa_addr, a.pointee.sa_family == UInt8(AF_INET), String(cString: p.pointee.ifa_name) == interface else { continue }
                var text = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(a, socklen_t(a.pointee.sa_len), &text, socklen_t(text.count), nil, 0, NI_NUMERICHOST) == 0 { return String(cString: text) }
            }
            return nil
        }
    }

    /// Only while the page is open.
    func start() {
        guard timer == nil else { return }
        location.delegate = self
        checkLocation()
        refresh()
        scan()
        timer = every(2) { [weak self] in
            guard let self else { return }
            self.ticks += 1
            self.refresh()
            if self.ticks % 8 == 0 { self.scan() }
        }
    }
    func stop() { timer?.invalidate(); timer = nil }

    private func refresh() {
        let w = worker
        w.queue.async { [weak self] in
            let now = w.link()
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if self.exists != now.exists { self.exists = now.exists }
                    if self.isOn != now.on { self.isOn = now.on }
                    if self.link != now.link { self.link = now.link }
                }
            }
        }
    }

    func scan() {
        guard !scanning else { return }
        scanning = true
        let w = worker
        w.queue.async { [weak self] in
            let found = w.scan()
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.scanning = false
                    let sorted = found.sorted { ($0.known ? 1 : 0, $0.strength, $1.name) > ($1.known ? 1 : 0, $1.strength, $0.name) }
                    if self.networks != sorted { self.networks = sorted }
                }
            }
        }
    }

    func turn(on: Bool) {
        isOn = on
        worker.queue.async { Hardware.setWiFi(on) }
        if on { after(2.5) { [weak self] in self?.scan() } } else { networks = [] }
    }

    /// The password goes straight to macOS. It isn't kept or written down anywhere.
    func join(_ n: Network, password: String? = nil) {
        guard joining == nil else { return }
        joining = n.name
        problem = nil
        let w = worker
        w.queue.async { [weak self] in
            let failed = w.join(n.name, password)
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.joining = nil
                    if let failed { self.problem = (n.name, failed) }
                    self.refresh()
                }
            }
        }
    }

    func leave() {
        let w = worker
        w.queue.async { w.interface?.disassociate() }
        after(0.6) { [weak self] in self?.refresh() }
    }

    // MARK: Location

    private func checkLocation() {
        // 3 and 4 are the two ways of saying yes.
        needsLocation = ![3, 4].contains(location.authorizationStatus.rawValue)
    }

    func askForLocation() {
        if location.authorizationStatus == .notDetermined {
            location.requestWhenInUseAuthorization()
            // On some versions macOS only asks once something wants a position. It's thrown away.
            location.startUpdatingLocation()
        } else if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices") { NSWorkspace.shared.open(url) }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        DispatchQueue.main.async { MainActor.assumeIsolated { self.checkLocation(); self.refresh(); self.scan() } }
    }
    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) { manager.stopUpdatingLocation() }
    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) { manager.stopUpdatingLocation() }
}

// MARK: - Bluetooth

@MainActor
final class BluetoothModel: ObservableObject {
    struct Device: Identifiable, Equatable, Sendable {
        var id: String
        var name: String
        var connected: Bool
        var symbol: String
    }
    @Published private(set) var isOn = false
    @Published private(set) var devices: [Device] = []
    @Published private(set) var busy: Set<String> = []
    @Published private(set) var problem: String?
    private var timer: Timer?

    func start() {
        guard timer == nil else { return }
        refresh()
        timer = every(2) { [weak self] in self?.refresh() }
    }
    func stop() { timer?.invalidate(); timer = nil }

    private func refresh() {
        let on = Hardware.bluetoothIsOn
        if on != isOn { isOn = on }
        let found = ((IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? []).map { d in
            Device(id: d.addressString ?? d.name ?? "?", name: d.name ?? d.addressString ?? "Unknown device", connected: d.isConnected(), symbol: Self.symbol(Int(d.deviceClassMajor), Int(d.deviceClassMinor)))
        }
        let sorted = found.sorted { ($0.connected ? 0 : 1, $0.name) < ($1.connected ? 0 : 1, $1.name) }
        if sorted != devices { devices = sorted }
    }

    /// From the numbers every Bluetooth device says it is.
    private static func symbol(_ major: Int, _ minor: Int) -> String {
        switch major {
        case 1: return "laptopcomputer"
        case 2: return "iphone"
        case 4: return minor == 5 ? "hifispeaker" : "headphones"
        case 5: return minor & 0x30 == 0x10 ? "keyboard" : minor & 0x30 == 0x20 ? "computermouse" : "gamecontroller"
        case 7: return "applewatch"
        default: return "dot.radiowaves.left.and.right"
        }
    }

    func turn(on: Bool) {
        isOn = on
        Hardware.setBluetooth(on)
        after(1.5) { [weak self] in self?.refresh() }
    }

    func toggle(_ d: Device) {
        guard busy.insert(d.id).inserted else { return }
        problem = nil
        let id = d.id, connect = !d.connected
        // Waits for the device, which can take a while.
        DispatchQueue.global(qos: .userInitiated).async {
            let device = IOBluetoothDevice(addressString: id), result = connect ? device?.openConnection() : device?.closeConnection()
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.busy.remove(id)
                    if result != kIOReturnSuccess { self.problem = connect ? "\(d.name) didn't answer. Check that it's on and nearby." : "\(d.name) couldn't be disconnected." }
                    self.refresh()
                }
            }
        }
    }
}

// MARK: - Sound

@MainActor
final class AudioModel: ObservableObject {
    struct Device: Identifiable, Equatable { var id: AudioObjectID; var name: String }
    @Published private(set) var outputs: [Device] = []
    @Published private(set) var inputs: [Device] = []
    @Published private(set) var output: AudioObjectID = 0
    @Published private(set) var input: AudioObjectID = 0
    private var timer: Timer?

    func start() {
        guard timer == nil else { return }
        refresh()
        timer = every(2) { [weak self] in self?.refresh() }
    }
    func stop() { timer?.invalidate(); timer = nil }

    func use(_ d: Device, forInput: Bool) {
        var id = d.id
        var a = Self.address(forInput ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, UInt32(MemoryLayout<AudioObjectID>.size), &id)
        refresh()
    }

    private static func address(_ s: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: s, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static func chosen(_ s: AudioObjectPropertySelector) -> AudioObjectID {
        var id = AudioObjectID(0), size = UInt32(MemoryLayout<AudioObjectID>.size), a = address(s)
        return AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &id) == noErr ? id : 0
    }

    private func refresh() {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var a = Self.address(kAudioHardwarePropertyDevices), size = UInt32(0)
        guard AudioObjectGetPropertyDataSize(system, &a, 0, nil, &size) == noErr else { return }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &a, 0, nil, &size, &ids) == noErr else { return }
        func streams(_ id: AudioObjectID, _ scope: AudioObjectPropertyScope) -> Bool {
            var a = Self.address(kAudioDevicePropertyStreams, scope), size = UInt32(0)
            return AudioObjectGetPropertyDataSize(id, &a, 0, nil, &size) == noErr && size > 0
        }
        func name(_ id: AudioObjectID) -> String? {
            var a = Self.address(kAudioObjectPropertyName), text: Unmanaged<CFString>?, size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, &text) == noErr else { return nil }
            return text?.takeRetainedValue() as String?
        }
        let all = ids.compactMap { id in name(id).map { Device(id: id, name: $0) } }
        let out = all.filter { streams($0.id, kAudioDevicePropertyScopeOutput) }, mic = all.filter { streams($0.id, kAudioDevicePropertyScopeInput) }
        if out != outputs { outputs = out }
        if mic != inputs { inputs = mic }
        let o = Self.chosen(kAudioHardwarePropertyDefaultOutputDevice), i = Self.chosen(kAudioHardwarePropertyDefaultInputDevice)
        if o != output { output = o }
        if i != input { input = i }
    }
}
