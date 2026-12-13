/// A nil selection shows all physical devices, or the empty state.
/// Discovery must not automatically select a virtual HID or move an open editor.
public enum DeviceDashboard {
    public static func selection(in devices: [DeviceInfo], keeping selected: String?) -> String? {
        if let selected, devices.contains(where: { $0.id == selected }) { return selected }
        let physical = devices.filter { !$0.isVirtual }
        return physical.count == 1 ? physical.first?.id : nil
    }

    /// Ordinals only disambiguate labels in the current list. Actions always use the session ID.
    public static func suffix(for device: DeviceInfo, in devices: [DeviceInfo]) -> String {
        let peers = devices.filter { candidate in
            guard candidate.isVirtual == device.isVirtual else { return false }
            if let vendor = device.vendorID, let product = device.productID {
                return candidate.vendorID == vendor && candidate.productID == product
            }
            return candidate.product == device.product
        }
        guard peers.count > 1, let index = peers.firstIndex(where: { $0.id == device.id }) else { return "" }
        return " #\(index + 1)"
    }
}

/// Display only. Never grants a route or starts a query.
public struct DeviceCardSummary: Sendable {
    public enum Controls: Sendable { case performance, lighting }
    public let battery: CapabilitySession?
    public let batteryPercent: Int?
    public let primary: CapabilitySession?
    public let polling: CapabilitySession?
    public let controls: Controls?

    init(assessment: AdapterAssessment, batteryReading: MenuBatterySummary?) {
        func available(_ key: String) -> CapabilitySession? {
            guard let capability = assessment.capability(key), capability.routeAvailable else { return nil }
            return capability.session
        }
        battery = available("battery")
        batteryPercent = battery?.state == .succeeded ? batteryReading?.percent : nil
        polling = available("polling")
        if let dpi = available("dpi") {
            controls = .performance
            primary = dpi
        } else if let brightness = available("brightness") {
            // Only Reclusa has the separate brightness and polling page.
            // A Huntsman preview lives on the overview, including after a successful read.
            controls = assessment.adapterID == AdapterManifestCatalog.reclusaLighting.id
                && available("brightnessWrite") != nil ? .lighting : nil
            primary = brightness
        } else {
            controls = nil
            primary = nil
        }
    }
}
