import Foundation

/// Only the two GETs are shared. The selected route never grants write, power or polling access.
enum KeyboardBrightnessReadRoute: Sendable {
    case reclusa(HIDInterface)
    case huntsman(HIDInterface)

    static func resolve(_ device: DeviceInfo) -> Self? {
        if let interface = ReclusaLightingAdapter.controlInterface(in: device) { return .reclusa(interface) }
        return HuntsmanLightingAdapter.controlInterface(in: device).map(Self.huntsman)
    }

    var interface: HIDInterface {
        switch self {
        case let .reclusa(value), let .huntsman(value): value
        }
    }

    var transactions: (regions: UInt8, brightness: UInt8) {
        switch self {
        case .reclusa: (0x80, 0x81)  // DualLink
        case .huntsman: (0x00, 0x01) // Wired rzDevice25
        }
    }

    func accepts(region: UInt8?) -> Bool {
        guard let region, region != 0 else { return false }
        switch self {
        case .reclusa: return true
        case .huntsman: return region == 0x05
        }
    }
}

/// Static product-728 evidence plus the locally observed USB topology. Require
/// the full snapshot, not just a 90-byte maximum. See docs/PHASE017_HUNTSMAN.md.
enum HuntsmanLightingAdapter {
    static func controlInterface(in device: DeviceInfo) -> HIDInterface? {
        let manifest = AdapterManifestCatalog.huntsman
        guard manifest.matchesIdentity(device), let fingerprint = manifest.fingerprint,
              device.interfaces.count == 5, Set(device.interfaces.map(\.id)).count == 5,
              let parent = device.interfaces.first?.usbDeviceID, parent != 0,
              device.interfaces.allSatisfy({
                  $0.id != 0 && $0.usbDeviceID == parent && $0.groupID == device.id && !$0.isVirtual && $0.isBuiltIn != true
                      && $0.versionNumber == 0x0101 && $0.usbDeviceRelease == 0x0101
                      && !$0.usages.contains(where: { $0.page == 0x59 })
              }) else { return nil }

        func matches(_ number: Int, _ page: Int, _ usage: Int, _ input: Int, _ output: Int, _ feature: Int) -> Bool {
            device.interfaces.contains {
                $0.usbInterfaceNumber == number && $0.primaryUsagePage == page && $0.primaryUsage == usage
                    && $0.maxInputReportSize == input && $0.maxOutputReportSize == output && $0.maxFeatureReportSize == feature
            }
        }
        guard matches(0, 1, 6, 8, 1, 0), matches(1, 1, 6, 48, 2, 1),
              matches(2, 1, 2, 8, 0, 0), matches(5, 0xFF00, 0, 64, 64, 0),
              let control = device.interfaces.first(where: fingerprint.matches),
              control.reportLayout?.reports == [.init(kind: .feature, reportID: 0, bitCount: 720)]
        else { return nil }
        return control
    }
}
