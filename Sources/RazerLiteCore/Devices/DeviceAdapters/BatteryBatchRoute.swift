import Foundation

/// One-click refresh never opts a device into experimental commands. The regular
/// per-device buttons remain available under their original compatibility rules.
enum BatteryBatchRoute {
    static func allows(_ device: DeviceInfo, backend: DeviceReadBackend) -> Bool {
        let control: HIDInterface?
        let version: Int
        let name: String
        switch backend {
        case .viperV4USB:
            control = ViperV4Adapter.controlInterface(in: device)
            version = 0x0101
            name = "Razer Viper V4 Pro"
        case .reclusaMini65USB:
            control = ReclusaLightingAdapter.controlInterface(in: device)
            version = 0x0404
            name = "Razer Reclusa Mini 65%"
        case .macOSBluetoothBattery:
            return SystemBatteryService.canRead(device)
        case .blackWidowLowProfileUSB:
            return false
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
