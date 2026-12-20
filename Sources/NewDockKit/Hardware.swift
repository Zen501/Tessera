import CoreGraphics
import Foundation
import IOBluetooth

/// The switches NewDock's Quick Settings uses, for the rest of Tessera.
public enum Hardware {
    /// nil for displays macOS can't dim, such as most external ones.
    public static func brightness(_ display: CGDirectDisplayID) -> Double? { DisplayBrightness.get(display).map(Double.init) }
    public static func setBrightness(_ value: Double, _ display: CGDirectDisplayID) { DisplayBrightness.set(Float(value), display) }

    public static func setWiFi(_ on: Bool) { WiFiControl.setOn(on) }

    public static var bluetoothIsOn: Bool { IOBluetoothHostController.default()?.powerState == kBluetoothHCIPowerStateON }
    public static var canSwitchBluetooth: Bool { BluetoothControl.canToggle }
    public static func setBluetooth(_ on: Bool) { BluetoothControl.setOn(on) }
}
