/// Which system-published interfaces to show. This never selects a vendor protocol.
public enum HIDDiscoveryScope: Sendable {
    case razer
    case includingExternalInputs
    case all

    func includes(_ item: HIDInterface) -> Bool {
        switch self {
        case .razer: item.isRazer
        case .includingExternalInputs: item.isRazer || item.isExternalInput
        case .all: true
        }
    }
}

extension HIDInterface {
    static let bluetoothTransports = ["Bluetooth", "BluetoothLowEnergy", "Bluetooth Low Energy", "Bluetooth LE"]

    /// Require an OS-reported keyboard or mouse collection, not a hint in the product name.
    /// A USB ancestor also excludes software devices which only advertise USB transport.
    var isExternalInput: Bool {
        guard !isVirtual, isBuiltIn != true, let vendorID, let productID,
              (1...0xFFFF).contains(vendorID), (1...0xFFFF).contains(productID),
              let transport, transport == "USB" ? usbDeviceID != nil : Self.bluetoothTransports.contains(transport)
        else { return false }
        let primary = HIDUsage(page: primaryUsagePage ?? -1, usage: primaryUsage ?? -1)
        func isInput(_ pair: HIDUsage) -> Bool { pair.page == 1 && (pair.usage == 2 || pair.usage == 6) }
        return isInput(primary) || usages.contains(where: isInput)
    }
}
