import Foundation

enum BatteryBatchRoute {
    static func allows(_ device: DeviceInfo, backend: DeviceReadBackend) -> Bool {
        switch backend {
        case .viperV4USB: return ReviewedUSBRoute.matches(device, route: .viperV4)
        case .reclusaMini65USB: return ReviewedUSBRoute.matches(device, route: .reclusaReceiver)
        case .macOSBluetoothBattery: return SystemBatteryService.canRead(device)
        case .blackWidowLowProfileUSB: return false
        }
    }
}

/// Only these observed USB layouts are eligible for batch actions and profile previews.
/// A match doesn't authorize any command. Each operation still uses its own control adapter.
enum ReviewedUSBRoute {
    static func matches(_ device: DeviceInfo, route: PollingRateRoute) -> Bool {
        let control: HIDInterface?
        let version: Int
        let name: String
        switch route {
        case .viperV4:
            control = ViperV4Adapter.controlInterface(in: device)
            version = 0x0101
            name = "Razer Viper V4 Pro"
        case .reclusaReceiver:
            control = ReclusaLightingAdapter.controlInterface(in: device)
            version = 0x0404
            name = "Razer Reclusa Mini 65%"
        }
        // The version attributes are the observed USB revision, not a firmware query.
        guard let control, let parent = control.usbDeviceID, parent != 0,
              control.reportLayout?.reports == [.init(kind: .feature, reportID: 0, bitCount: 720)] else { return false }
        return device.interfaces.allSatisfy {
            $0.usbDeviceID == parent && $0.isBuiltIn != true && !$0.isVirtual &&
                $0.versionNumber == version && $0.usbDeviceRelease == version &&
                $0.product.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(name) == .orderedSame
        }
    }
}
