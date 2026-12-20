import AppKit
import Network
import IOKit.ps
import IOBluetooth
import CoreWLAN

/// Live network / Bluetooth / battery state for the taskbar tray (like Windows).
@MainActor
final class SystemStatus: ObservableObject {
    struct Battery: Equatable {
        var level: Int
        var charging: Bool
        var onAC: Bool
    }
    enum NetworkKind: Equatable { case wifi, ethernet, other, none }
    enum Pane { case wifi, network, bluetooth, battery }

    @Published private(set) var battery: Battery?
    @Published private(set) var network: NetworkKind = .none
    @Published private(set) var wifiStrength: Double = 1      // 0…1
    @Published private(set) var bluetoothOn = false
    @Published private(set) var bluetoothConnected = 0

    /// Only touch Bluetooth when it's shown (it triggers a permission prompt).
    var bluetoothEnabled = false {
        didSet { if bluetoothEnabled && !oldValue { updateBluetooth() } }
    }

    private let monitor = NWPathMonitor()
    private var timer: Timer?

    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let kind: NetworkKind
            if path.status != .satisfied { kind = .none }
            else if path.usesInterfaceType(.wifi) { kind = .wifi }
            else if path.usesInterfaceType(.wiredEthernet) { kind = .ethernet }
            else { kind = .other }
            Task { @MainActor in
                guard let self else { return }
                if self.network != kind { self.network = kind }
                self.updateWifi()
            }
        }
        monitor.start(queue: DispatchQueue(label: "newdock.network"))

        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    func refresh() {
        updateBattery()
        updateWifi()
        if bluetoothEnabled { updateBluetooth() }
    }

    // MARK: Battery (IOKit)

    private func updateBattery() {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [AnyObject] else {
            if battery != nil { battery = nil }
            return
        }
        for source in list {
            guard let desc = IOPSGetPowerSourceDescription(blob, source as CFTypeRef)?
                    .takeUnretainedValue() as? [String: Any],
                  (desc[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType else { continue }
            let current = desc[kIOPSCurrentCapacityKey] as? Int ?? 0
            let maximum = desc[kIOPSMaxCapacityKey] as? Int ?? 100
            let b = Battery(level: maximum > 0 ? min(100, current * 100 / maximum) : current,
                            charging: desc[kIOPSIsChargingKey] as? Bool ?? false,
                            onAC: (desc[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue)
            if b != battery { battery = b }
            return
        }
        if battery != nil { battery = nil }   // desktop Mac: no battery
    }

    // MARK: Wi-Fi signal (CoreWLAN)

    private func updateWifi() {
        guard network == .wifi, let iface = CWWiFiClient.shared().interface() else { return }
        let rssi = iface.rssiValue()
        let s: Double
        switch rssi {
        case 0:            s = 1
        case (-55)...:     s = 1
        case (-67)...:     s = 0.66
        case (-78)...:     s = 0.33
        default:           s = 0.1
        }
        if s != wifiStrength { wifiStrength = s }
    }

    // MARK: Bluetooth (IOBluetooth)

    private func updateBluetooth() {
        let on = IOBluetoothHostController.default()?.powerState == kBluetoothHCIPowerStateON
        let devices = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? []
        let connected = on ? devices.filter { $0.isConnected() }.count : 0
        if on != bluetoothOn { bluetoothOn = on }
        if connected != bluetoothConnected { bluetoothConnected = connected }
    }

    // MARK: Helpers

    static func batterySymbol(_ b: Battery) -> String {
        if b.charging { return "battery.100.bolt" }
        switch b.level {
        case ..<13: return "battery.0"
        case ..<38: return "battery.25"
        case ..<63: return "battery.50"
        case ..<88: return "battery.75"
        default:    return "battery.100"
        }
    }

    static func openSettings(_ pane: Pane) {
        let id: String
        switch pane {
        case .wifi:      id = "com.apple.wifi-settings-extension"
        case .network:   id = "com.apple.Network-Settings.extension"
        case .bluetooth: id = "com.apple.BluetoothSettings"
        case .battery:   id = "com.apple.Battery-Settings.extension"
        }
        if let url = URL(string: "x-apple.systempreferences:" + id) {
            NSWorkspace.shared.open(url)
        }
    }
}
