import Foundation
import IOKit.hid

@MainActor
public protocol HIDDiscovering: AnyObject {
    var onChange: (([HIDInterface], String) -> Void)? { get set }
    var onError: ((String) -> Void)? { get set }
    func start()
    func refresh()
    func stop()
}

@MainActor protocol ScopedHIDDiscovering: HIDDiscovering {
    func setScope(_ scope: HIDDiscoveryScope)
}

/// Discovery only: no Open, GetReport, SetReport, seizure, or input callbacks.
/// All callbacks run on the scheduled main run loop; stop unregisters them before release.
@MainActor
public final class HIDDiscovery: ScopedHIDDiscovering {
    public var onChange: (([HIDInterface], String) -> Void)?
    public var onError: ((String) -> Void)?
    private var scope: HIDDiscoveryScope
    private var manager: IOHIDManager?
    private var records: [UInt64: HIDInterface] = [:]
    private var deviceIDs: [IOHIDDevice: UInt64] = [:]

    public init(scope: HIDDiscoveryScope = .razer) { self.scope = scope }
    public convenience init(razerOnly: Bool) { self.init(scope: razerOnly ? .razer : .all) }

    func setScope(_ scope: HIDDiscoveryScope) {
        guard scope != self.scope else { return }
        self.scope = scope
        guard manager != nil else { return }
        // Replace just the IOKit subscription. Publish one complete snapshot, never
        // a synthetic disconnect that would revoke unchanged Razer sessions.
        stop()
        start()
    }

    isolated deinit { stop() }

    public func start() {
        guard manager == nil else { return }
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOHIDManagerOptions.independentDevices.rawValue)
        self.manager = manager
        if scope != .all {
            // Bluetooth devices can publish Razer's SIG company identifier
            // instead of the USB VID. Filter transport after reading properties.
            var matches: [[String: Any]] = [
                [kIOHIDVendorIDKey: 0x1532],
                [kIOHIDVendorIDKey: 0x068E]
            ]
            if scope == .includingExternalInputs {
                for usage in [2, 6] {
                    matches.append([kIOHIDDeviceUsagePageKey: 1, kIOHIDDeviceUsageKey: usage])
                }
                // Include primary-usage-only nodes. Apply the usual input,
                // virtual and built-in filters after reading properties.
                matches += HIDInterface.bluetoothTransports.map { [kIOHIDTransportKey: $0] }
            }
            IOHIDManagerSetDeviceMatchingMultiple(manager, matches as CFArray)
        } else {
            IOHIDManagerSetDeviceMatching(manager, nil)
        }
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, { context, result, _, device in
            guard let context else { return }
            MainActor.assumeIsolated {
                Unmanaged<HIDDiscovery>.fromOpaque(context).takeUnretainedValue().matched(device, result: result)
            }
        }, context)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, { context, result, _, device in
            guard let context else { return }
            MainActor.assumeIsolated {
                Unmanaged<HIDDiscovery>.fromOpaque(context).takeUnretainedValue().removed(device, result: result)
            }
        }, context)
        // Also deliver removals while native menus track events, so old reads/plans are invalidated promptly.
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        refresh()
    }

    public func refresh() {
        guard let manager else { return }
        let devices = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> ?? []
        records.removeAll(keepingCapacity: true)
        deviceIDs.removeAll(keepingCapacity: true)
        for device in devices {
            if let record = HIDPropertyReader.read(device) {
                guard scope.includes(record) else { continue }
                records[record.id] = record
                deviceIDs[device] = record.id
            } else { onError?("一个 HID 接口的属性已不可用；可能在枚举过程中断开。") }
        }
        publish("只读枚举完成：\(records.count) 个 HID 接口")
    }

    public func stop() {
        guard let manager else { return }
        IOHIDManagerRegisterDeviceMatchingCallback(manager, nil, nil)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, nil, nil)
        IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        self.manager = nil
        records.removeAll()
        deviceIDs.removeAll()
    }

    private func matched(_ device: IOHIDDevice, result: IOReturn) {
        guard result == kIOReturnSuccess else { onError?("HID 匹配失败：\(hexID(Int(UInt32(bitPattern: result)), width: 8))"); return }
        guard let record = HIDPropertyReader.read(device) else { onError?("无法读取新 HID 接口的属性。") ; return }
        guard scope.includes(record) else { return }
        deviceIDs[device] = record.id
        guard records[record.id] != record else { return }
        records[record.id] = record
        publish("接口接入：\(hexID(record.vendorID))/\(hexID(record.productID)) · \(record.id)")
    }

    private func removed(_ device: IOHIDDevice, result: IOReturn) {
        if result != kIOReturnSuccess { onError?("HID 移除通知：\(hexID(Int(UInt32(bitPattern: result)), width: 8))") }
        guard let id = deviceIDs.removeValue(forKey: device), let record = records.removeValue(forKey: id) else { return }
        publish("接口移除：\(hexID(record.vendorID))/\(hexID(record.productID)) · \(id)")
    }

    private func publish(_ reason: String) { onChange?(records.values.sorted { $0.id < $1.id }, reason) }
}
