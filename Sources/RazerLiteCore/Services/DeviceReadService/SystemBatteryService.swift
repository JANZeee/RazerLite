import Foundation
import IOKit
import IOKit.hid
import CoreFoundation

public enum SystemBatterySource: String, Codable, Sendable {
    case hidRegistry
    case macOSBluetoothSnapshot

    public var cacheTitle: String { "\(title) · 系统缓存" }

    public var title: String {
        switch self {
        case .hidRegistry: "macOS HID 属性"
        case .macOSBluetoothSnapshot: "macOS 蓝牙系统快照"
        }
    }
}

/// Values reported by macOS, not a direct device measurement. No Bluetooth address is retained here.
public struct SystemBatteryReading: Codable, Equatable, Sendable {
    public let deviceID: String
    public let interfaceIDs: [UInt64]
    public let acquiredAt: Date
    /// A validated macOS-reported value. Nil is unknown, never a device power-state claim.
    public let percent: Int?
    /// The successful value's stable origin. It is never used to describe a failure.
    public let source: SystemBatterySource?
    /// Existing human-readable diagnostic text.
    public let issue: String?
    /// Stable category for an unsuccessful read; nil keeps older export compatibility.
    public let failureKind: ReadFailureKind?

    public init(deviceID: String, interfaceIDs: [UInt64], acquiredAt: Date,
                percent: Int?, source: SystemBatterySource?, issue: String?,
                failureKind: ReadFailureKind? = nil) {
        self.deviceID = deviceID
        self.interfaceIDs = interfaceIDs
        self.acquiredAt = acquiredAt
        self.percent = percent
        self.source = source
        self.issue = issue
        self.failureKind = failureKind
    }

    public func matches(_ device: DeviceInfo) -> Bool {
        deviceID == device.id && interfaceIDs == device.interfaces.map(\.id).sorted()
            && SystemBatteryService.canRead(device)
    }
}

public protocol SystemBatteryReadingService: Sendable {
    func read(_ device: DeviceInfo) async -> SystemBatteryReading
}

/// The returned reader belongs to a single user action, never the manager's long-lived state.
protocol BatteryBatchReaderProviding: SystemBatteryReadingService {
    func makeBatchReader(scope: HIDReadScope?) -> any SystemBatteryReadingService
}

enum SystemBatteryError: LocalizedError, Equatable {
    case unavailable, deviceChanged, missingAddress, invalidSnapshot, disconnected, ambiguous, identityMismatch, noBattery
    case snapshotMissing, invalidBattery, missingIDs
    var errorDescription: String? {
        switch self {
        case .unavailable: "此连接没有系统蓝牙电量读取后端。"
        case .deviceChanged: "HID 接口已断开或身份发生变化，请刷新设备后重试。"
        case .missingIDs: "系统未发布此接口的电量，且 VID/PID 不完整，无法核对蓝牙快照。"
        case .missingAddress: "系统未提供可用于精确关联的蓝牙地址；未按设备名称猜测电量。"
        case .invalidSnapshot: "无法识别 macOS 蓝牙系统快照格式。"
        case .disconnected: "原 HID 接口已不可用，请刷新设备列表。"
        case .snapshotMissing: "macOS 蓝牙快照中没有匹配的连接记录，暂时无法确认电量。"
        case .invalidBattery: "macOS 提供的电量格式或范围无效，未采用该值。"
        case .ambiguous: "系统返回多个匹配项或冲突的电量，未采用其中任意一个。"
        case .identityMismatch: "系统快照与 HID 的 VID/PID 不一致，已停止关联。"
        case .noBattery: "系统未发布此设备的电量。标准蓝牙服务或厂商查询仍需独立验证。"
        }
    }
}

struct SystemBatteryTarget: Sendable {
    let address: String?
    let registryPercent: Int?
    var invalidRegistryPercent = false
}

protocol SystemBatteryTargetResolving: Sendable {
    func resolve(_ device: DeviceInfo) throws -> SystemBatteryTarget
}

struct HIDSystemBatteryResolver: SystemBatteryTargetResolving {
    /// Recheck the same fields used during discovery, including an address appearing or disappearing.
    /// A valid local percentage is usable without an address when neither observation had one.
    static func target(for interface: HIDInterface, property: (String) -> Any?) throws -> SystemBatteryTarget {
        let raw = property("DeviceAddress") as? String
        guard (property("VendorID") as? NSNumber)?.intValue == interface.vendorID,
              (property("ProductID") as? NSNumber)?.intValue == interface.productID,
              property("Transport") as? String == interface.transport,
              HIDPropertyReader.productName(property("Product") as? String) == interface.product,
              BluetoothIdentity(raw) == interface.bluetoothIdentity else { throw SystemBatteryError.deviceChanged }
        let address = raw.flatMap(BluetoothBatterySnapshot.address)
        let percent = property("BatteryPercent")
        guard BluetoothIdentity(property("DeviceAddress") as? String) == interface.bluetoothIdentity else {
            throw SystemBatteryError.deviceChanged
        }
        guard let propertyValue = percent else {
            return .init(address: address, registryPercent: nil)
        }
        guard let number = propertyValue as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              number.doubleValue == Double(number.intValue), (0...100).contains(number.intValue) else {
            return .init(address: address, registryPercent: nil, invalidRegistryPercent: true)
        }
        return .init(address: address, registryPercent: number.intValue)
    }

    func resolve(_ device: DeviceInfo) throws -> SystemBatteryTarget {
        guard SystemBatteryService.canRead(device), device.interfaces.count == 1,
              let interface = device.interfaces.first else { throw SystemBatteryError.unavailable }
        let entry = IOServiceGetMatchingService(kIOMainPortDefault, IORegistryEntryIDMatching(interface.id))
        guard entry != 0 else { throw SystemBatteryError.disconnected }
        defer { IOObjectRelease(entry) }
        let target = try Self.target(for: interface) { key in
            IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
        }
        // A second HID may be outside the preferred brand filter. Inspect only
        // registry IDs and address tokens, never an input or feature report.
        if target.registryPercent == nil, interface.hasCompleteIDs, let identity = interface.bluetoothIdentity {
            let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOHIDManagerOptions.independentDevices.rawValue)
            let criteria = HIDInterface.bluetoothTransports.map { [kIOHIDTransportKey: $0] }
            IOHIDManagerSetDeviceMatchingMultiple(manager, criteria as CFArray)
            guard let devices = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> else {
                throw SystemBatteryError.deviceChanged
            }
            var found = false
            for device in devices {
                let service = IOHIDDeviceGetService(device)
                guard service != 0, let id = HIDPropertyReader.registryID(service) else { continue }
                let value = IORegistryEntryCreateCFProperty(service, "DeviceAddress" as CFString,
                                                             kCFAllocatorDefault, 0)?.takeRetainedValue()
                guard BluetoothIdentity(value as? String) == identity else { continue }
                guard id == interface.id else { throw SystemBatteryError.ambiguous }
                found = true
            }
            guard found else { throw SystemBatteryError.deviceChanged }
        }
        return target
    }
}

/// Discard the complete profiler document as soon as it has been parsed. Only the
/// association key, IDs and charge of connected devices are needed for this action.
struct BluetoothBatterySnapshot: Sendable {
    private struct Entry: Sendable {
        let vendor: Int?
        let product: Int?
        let percent: Result<Int, SystemBatteryError>
    }
    private var connected: [String: [Entry]] = [:]
    private(set) var inputs: [BluetoothInputRecord] = []
    let acquiredAt: Date

    static func address(_ raw: String) -> String? {
        BluetoothIdentity.normalized(raw)
    }

    static func percent(_ data: Data, address target: String, vendorID: Int?, productID: Int?) throws -> Int {
        try Self(data).percent(address: target, vendorID: vendorID, productID: productID)
    }

    init(_ data: Data) throws {
        acquiredAt = .now
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sections = root["SPBluetoothDataType"] as? [[String: Any]],
              !sections.isEmpty else { throw SystemBatteryError.invalidSnapshot }
        // A malformed field belongs to one device and must not poison the entire batch.
        func charge(_ value: Any?) -> Result<Int, SystemBatteryError> {
            guard let value else { return .failure(.noBattery) }
            guard let raw = value as? String, raw.hasSuffix("%") else { return .failure(.invalidBattery) }
            let digits = raw.dropLast()
            guard !digits.isEmpty, digits.utf8.allSatisfy({ (48...57).contains($0) }),
                  let number = Int(digits), (0...100).contains(number) else { return .failure(.invalidBattery) }
            return .success(number)
        }
        for section in sections {
            guard let value = section["device_connected"] else { continue }
            guard let devices = value as? [[String: [String: Any]]] else { throw SystemBatteryError.invalidSnapshot }
            for device in devices {
                for fields in device.values {
                    let input = BluetoothInputRecord(fields: fields)
                    inputs.append(input)
                    guard let raw = fields["device_address"] as? String, let key = Self.address(raw) else { continue }
                    // Keep duplicate entries even when one lacks battery information.
                    connected[key, default: []].append(.init(vendor: input.vendorID, product: input.productID,
                        percent: charge(fields["device_batteryLevelMain"])))
                }
            }
        }
    }

    func percent(address target: String, vendorID: Int?, productID: Int?) throws -> Int {
        guard let key = Self.address(target) else { throw SystemBatteryError.missingAddress }
        guard let matches = connected[key] else { throw SystemBatteryError.snapshotMissing }
        guard matches.count == 1, let fields = matches.first else { throw SystemBatteryError.ambiguous }
        guard let vendorID, let productID, fields.vendor == vendorID, fields.product == productID else {
            throw SystemBatteryError.identityMismatch
        }
        return try fields.percent.get()
    }
}

/// One lazy result, including errors. Cancellation reaches the actual process
/// even while a second caller is awaiting the same snapshot.
private actor BatteryBatchSnapshot {
    private var request: Task<BluetoothBatterySnapshot, any Error>?
    private let scope: HIDReadScope?

    init(scope: HIDReadScope?) { self.scope = scope }

    func load(using loader: any BluetoothSnapshotLoading) async throws -> BluetoothBatterySnapshot {
        try Task.checkCancellation()
        try HIDReadScope.current?.checkCancellation()
        // The loader belongs to the whole action, not the device that happened to request it first.
        let task = request ?? HIDReadScope.$current.withValue(scope) {
            Task {
                try Task.checkCancellation()
                let data = try await loader.load()
                try Task.checkCancellation()
                return try BluetoothBatterySnapshot(data)
            }
        }
        request = task
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }
}

/// Explicit OS metadata reads only: no HID reports, Bluetooth scanning, private API or polling timer.
public struct SystemBatteryService: SystemBatteryReadingService {
    private let resolver: any SystemBatteryTargetResolving
    private let loader: any BluetoothSnapshotLoading
    private var batchSnapshot: BatteryBatchSnapshot?

    public init() { resolver = HIDSystemBatteryResolver(); loader = SystemProfilerSnapshotLoader() }
    init(resolver: any SystemBatteryTargetResolving, loader: any BluetoothSnapshotLoading) {
        self.resolver = resolver; self.loader = loader
    }
    public static func canRead(_ device: DeviceInfo) -> Bool {
        DeviceReadRegistry.backends(for: device).contains(.macOSBluetoothBattery)
    }

    static func failureKind(for error: any Error) -> ReadFailureKind { ReadFailureClassifier.classify(error) }

    private func checkCancellation() throws {
        try Task.checkCancellation()
        try HIDReadScope.current?.checkCancellation()
    }

    private func loadSnapshot() async throws -> BluetoothBatterySnapshot {
        try checkCancellation()
        if let batchSnapshot { return try await batchSnapshot.load(using: loader) }
        let data = try await loader.load()
        try checkCancellation()
        return try BluetoothBatterySnapshot(data)
    }

    public func read(_ device: DeviceInfo) async -> SystemBatteryReading {
        var value: Int?
        var source: SystemBatterySource?
        var issue: String?
        var failureKind: ReadFailureKind?
        var acquiredAt: Date?
        do {
            try checkCancellation()
            let target = try resolver.resolve(device)
            if let percent = target.registryPercent {
                value = percent; source = .hidRegistry
            } else {
                if device.interfaces.first?.hasBluetoothAddressConflict == true { throw SystemBatteryError.ambiguous }
                guard device.interfaces.count == 1, device.interfaces.first?.hasCompleteIDs == true else {
                    if target.invalidRegistryPercent { throw SystemBatteryError.invalidBattery }
                    throw SystemBatteryError.missingIDs
                }
                guard let address = target.address.flatMap(BluetoothBatterySnapshot.address) else {
                    if target.invalidRegistryPercent { throw SystemBatteryError.invalidBattery }
                    throw SystemBatteryError.missingAddress
                }
                let result: Result<BluetoothBatterySnapshot, any Error>
                do { result = .success(try await loadSnapshot()) }
                catch is CancellationError { throw CancellationError() }
                catch { result = .failure(error) }
                try checkCancellation()
                // Recheck the live node even if the snapshot lacks this device or could not be loaded.
                let current = try resolver.resolve(device)
                guard current.address.flatMap(BluetoothBatterySnapshot.address) == address else {
                    throw SystemBatteryError.deviceChanged
                }
                if let percent = current.registryPercent {
                    value = percent; source = .hidRegistry
                } else {
                    let snapshot = try result.get()
                    do {
                        value = try snapshot.percent(address: address, vendorID: device.vendorID, productID: device.productID)
                    } catch let error as SystemBatteryError where (error == .noBattery || error == .snapshotMissing)
                        && (current.invalidRegistryPercent || target.invalidRegistryPercent) {
                        throw SystemBatteryError.invalidBattery
                    }
                    source = .macOSBluetoothSnapshot
                    acquiredAt = snapshot.acquiredAt
                }
            }
            try checkCancellation()
        } catch {
            value = nil
            source = nil
            issue = error.localizedDescription
            failureKind = Self.failureKind(for: error)
        }
        return SystemBatteryReading(deviceID: device.id, interfaceIDs: device.interfaces.map(\.id).sorted(),
                                    acquiredAt: acquiredAt ?? .now, percent: value, source: source, issue: issue, failureKind: failureKind)
    }
}

extension SystemBatteryService: BatteryBatchReaderProviding {
    func makeBatchReader(scope: HIDReadScope? = nil) -> any SystemBatteryReadingService {
        var scoped = self
        scoped.batchSnapshot = BatteryBatchSnapshot(scope: scope)
        return scoped
    }
}
