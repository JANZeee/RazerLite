import Foundation
import IOKit
import IOKit.hid

enum HIDPropertyReader {
    static func productName(_ raw: String?) -> String {
        guard let raw, !raw.isEmpty else { return "未命名 HID 设备" }
        return raw
    }

    static func read(_ device: IOHIDDevice) -> HIDInterface? {
        let service = IOHIDDeviceGetService(device)
        guard service != 0, let id = registryID(service) else { return nil }
        func number(_ key: String) -> Int? { (IOHIDDeviceGetProperty(device, key as CFString) as? NSNumber)?.intValue }
        func string(_ key: String) -> String? { IOHIDDeviceGetProperty(device, key as CFString) as? String }
        let ancestors = usbAncestors(service)
        let product = productName(string(kIOHIDProductKey))
        let transport = string(kIOHIDTransportKey)
        let identity = HIDInterface.bluetoothTransports.contains(transport ?? "")
            ? BluetoothIdentity(property(service, "DeviceAddress") as? String) : nil
        let className = registryClass(service)
        let virtual = className.localizedCaseInsensitiveContains("virtual")
            || product.localizedCaseInsensitiveContains("virtual")
        let usages = (IOHIDDeviceGetProperty(device, kIOHIDDeviceUsagePairsKey as CFString) as? [[String: Any]] ?? [])
            .compactMap { pair -> HIDUsage? in
                guard let page = pair[kIOHIDDeviceUsagePageKey] as? Int,
                      let usage = pair[kIOHIDDeviceUsageKey] as? Int else { return nil }
                return HIDUsage(page: page, usage: usage)
            }
        // Only use properties already published by macOS. Nothing is opened or queried.
        let layout = (IOHIDDeviceGetProperty(device, kIOHIDReportDescriptorKey as CFString) as? Data)
            .flatMap { $0.count <= 65_535 ? HIDReportLayout.parse(Array($0)) : nil }
        let drivers = driverNames(service)
        return HIDInterface(id: id, vendorID: number(kIOHIDVendorIDKey), productID: number(kIOHIDProductIDKey),
                            product: product, manufacturer: string(kIOHIDManufacturerKey), transport: transport,
                            locationID: number(kIOHIDLocationIDKey), versionNumber: number(kIOHIDVersionNumberKey),
                            usbDeviceID: ancestors.deviceID, usbInterfaceNumber: ancestors.interfaceNumber,
                            usbDeviceRelease: ancestors.release, primaryUsagePage: number(kIOHIDPrimaryUsagePageKey),
                            primaryUsage: number(kIOHIDPrimaryUsageKey), usages: usages,
                            maxInputReportSize: number(kIOHIDMaxInputReportSizeKey),
                            maxOutputReportSize: number(kIOHIDMaxOutputReportSizeKey),
                            maxFeatureReportSize: number(kIOHIDMaxFeatureReportSizeKey), registryClass: className,
                            observedDrivers: drivers, isVirtual: virtual,
                            isBuiltIn: number(kIOHIDBuiltInKey).map { $0 != 0 }, reportLayout: layout,
                            bluetoothIdentity: identity)
    }

    /// A topology-bound manual read can be queued behind other I/O. Rebuild the USB
    /// group from system attributes on the worker immediately before each query.
    /// This manager never opens devices, watches events or reads input.
    static func matchesCurrentUSBGroup(_ expected: DeviceInfo) -> Bool {
        guard let vendor = expected.vendorID, let parent = expected.interfaces.first?.usbDeviceID else { return false }
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOHIDManagerOptions.independentDevices.rawValue)
        IOHIDManagerSetDeviceMatching(manager, [kIOHIDVendorIDKey: vendor] as CFDictionary)
        guard let devices = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> else { return false }
        let interfaces = devices.compactMap { device -> HIDInterface? in
            let service = IOHIDDeviceGetService(device)
            guard service != 0, usbAncestors(service).deviceID == parent else { return nil }
            return read(device)
        }
        return DeviceInfo.group(interfaces) == [expected]
    }

    static func registryID(_ service: io_registry_entry_t) -> UInt64? {
        var id: UInt64 = 0
        return IORegistryEntryGetRegistryEntryID(service, &id) == KERN_SUCCESS ? id : nil
    }

    private static func registryClass(_ service: io_registry_entry_t) -> String {
        IOObjectCopyClass(service)?.takeRetainedValue() as String? ?? "未知"
    }

    private static func property(_ service: io_registry_entry_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    private static func usbAncestors(_ service: io_registry_entry_t) -> (deviceID: UInt64?, interfaceNumber: Int?, release: Int?) {
        var current = service
        IOObjectRetain(current)
        defer { IOObjectRelease(current) }
        var interfaceNumber: Int?
        // Bounded traversal with a matching release for every acquired registry object.
        for _ in 0..<16 {
            if IOObjectConformsTo(current, "IOUSBHostInterface") != 0 {
                interfaceNumber = (property(current, "bInterfaceNumber") as? NSNumber)?.intValue
            }
            if IOObjectConformsTo(current, "IOUSBHostDevice") != 0 {
                return (registryID(current), interfaceNumber, (property(current, "bcdDevice") as? NSNumber)?.intValue)
            }
            var parent: io_registry_entry_t = 0
            guard IORegistryEntryGetParentEntry(current, kIOServicePlane, &parent) == KERN_SUCCESS else { break }
            IOObjectRelease(current)
            current = parent
        }
        return (nil, interfaceNumber, nil)
    }

    private static func driverNames(_ service: io_registry_entry_t) -> [String] {
        var iterator: io_iterator_t = 0
        guard IORegistryEntryCreateIterator(service, kIOServicePlane, IOOptionBits(kIORegistryIterateRecursively), &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        var result = Set<String>()
        while case let child = IOIteratorNext(iterator), child != 0 {
            if let userClass = property(child, "IOUserClass") as? String, userClass.localizedCaseInsensitiveContains("razer") {
                result.insert(userClass)
            }
            if let bundle = property(child, "CFBundleIdentifier") as? String, bundle.localizedCaseInsensitiveContains("razer") {
                result.insert(bundle)
            }
            IOObjectRelease(child)
        }
        return result.sorted()
    }
}
