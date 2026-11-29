import IOBluetooth

/// AirPods listening mode, as IOBluetoothDevice's private `listeningMode`
/// property encodes it.
enum ListeningMode: UInt8, CaseIterable {
    case off = 1
    case noiseCancellation = 2
    case transparency = 3
    case adaptive = 4

    var title: String {
        switch self {
        case .off: "Off"
        case .noiseCancellation: "Noise Cancellation"
        case .transparency: "Transparency"
        case .adaptive: "Adaptive"
        }
    }
}

/// Reads and writes the listening mode through private IOBluetoothDevice
/// methods (`isANCSupported`, `listeningMode`, `setListeningMode:`), reached
/// via KVC so there's nothing to declare.
enum AudioControl {
    /// Connected headphones that support noise cancellation.
    static func devices() -> [IOBluetoothDevice] {
        let paired = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? []
        return paired.filter {
            $0.isConnected() && ($0.value(forKey: "isANCSupported") as? Bool ?? false)
        }
    }

    /// nil when unknown. The getter reports 0 until this process has set a
    /// mode itself, so a fresh launch can't tell what the AirPods are in.
    static func mode(of device: IOBluetoothDevice) -> ListeningMode? {
        guard let raw = device.value(forKey: "listeningMode") as? UInt8 else { return nil }
        return ListeningMode(rawValue: raw)
    }

    static func setMode(_ mode: ListeningMode, for device: IOBluetoothDevice) {
        device.setValue(NSNumber(value: mode.rawValue), forKey: "listeningMode")
    }
}
