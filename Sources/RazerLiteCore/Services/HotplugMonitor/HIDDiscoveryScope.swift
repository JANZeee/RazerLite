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
    var isBluetooth: Bool { Self.bluetoothTransports.contains(transport ?? "") }

    /// Require an OS-reported keyboard or mouse collection, not a hint in the product name.
    /// A USB ancestor also excludes software devices which only advertise USB transport.
    var isExternalInput: Bool {
        guard !isVirtual, isBuiltIn != true, hasKeyboardOrMouseUsage else { return false }
        if transport == "USB" { return usbDeviceID != nil && hasCompleteIDs }
        guard isBluetooth else { return false }
        if hasCompleteIDs { return true }
        // Missing/zero PnP IDs are usable only with a live address binding.
        // Never use these devices for a cross-source battery lookup.
        return bluetoothIdentity != nil && [vendorID, productID].allSatisfy {
            $0.map { (0...0xFFFF).contains($0) } ?? true
        }
    }

    var hasCompleteIDs: Bool {
        guard let vendorID, let productID else { return false }
        return (1...0xFFFF).contains(vendorID) && (1...0xFFFF).contains(productID)
    }

    var hasKeyboardOrMouseUsage: Bool {
        let primary = HIDUsage(page: primaryUsagePage ?? -1, usage: primaryUsage ?? -1)
        func isInput(_ pair: HIDUsage) -> Bool { pair.page == 1 && (pair.usage == 2 || pair.usage == 6) }
        return isInput(primary) || usages.contains(where: isInput)
    }
}
