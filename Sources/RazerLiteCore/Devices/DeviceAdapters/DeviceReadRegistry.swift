import Foundation

public enum DeviceReadBackend: String, Codable, Sendable {
    case macOSBluetoothBattery
    case viperV4USB
    case blackWidowLowProfileUSB
    case reclusaMini65USB
}

/// Executable read backends only. A name in RazerModelCatalog never enables a backend.
/// Transport and interface conditions remain separate from product presentation.
public enum DeviceReadRegistry {
    public static func backends(for device: DeviceInfo) -> [DeviceReadBackend] {
        guard !device.isVirtual else { return [] }
        if AdapterManifestCatalog.manifest(for: device)?.usesSystemBattery == true {
            return [.macOSBluetoothBattery]
        }
        guard device.isRazer else { return [] }
        var result: [DeviceReadBackend] = []
        if ViperV4Adapter.controlInterface(in: device) != nil { result.append(.viperV4USB) }
        if let route = KeyboardPowerRoute.resolve(device) { result.append(route.backend) }
        return result
    }
}
