import Foundation
import IOKit.hid

/// Discard names and unrelated profiler fields. An untyped record can corroborate an
/// exact HID identity, but never creates a mouse or keyboard by itself.
struct BluetoothInputRecord: Sendable {
    let identity: BluetoothIdentity?
    let vendorID: Int?
    let productID: Int?
    let kind: RazerDeviceKind?

    init(fields: [String: Any]) {
        func identifier(_ value: Any?) -> Int? {
            guard let text = value as? String, (3...6).contains(text.utf8.count),
                  text.hasPrefix("0x") || text.hasPrefix("0X") else { return nil }
            let digits = text.dropFirst(2)
            guard digits.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }),
                  let id = Int(digits, radix: 16), id > 0 else { return nil }
            return id
        }
        identity = BluetoothIdentity(fields["device_address"] as? String)
        vendorID = identifier(fields["device_vendorID"])
        productID = identifier(fields["device_productID"])
        switch fields["device_minorType"] as? String {
        case "Mouse": kind = .mouse
        case "Keyboard": kind = .keyboard
        default: kind = nil
        }
    }
}

/// A short-lived comparison, never an adapter or a power reading. Do not persist
/// names, registry IDs, addresses or their session tokens in this report.
public struct BluetoothInputCheck: Encodable, Equatable, Sendable {
    public struct Row: Encodable, Equatable, Sendable {
        public enum Evidence: String, Encodable, Sendable {
            case matched, hidOnly, systemOnly, incomplete, conflict
        }
        public enum Visibility: String, Encodable, Sendable {
            case listed, hiddenByPreference, unavailable
        }
        public let kind: RazerDeviceKind
        public let vendorID: Int?
        public let productID: Int?
        public let evidence: Evidence
        public let visibility: Visibility
    }
    public let rows: [Row]
    public let checkedAt: Date
    public let snapshotIssue: String?
    public var hasHiddenInputs: Bool { rows.contains { $0.visibility == .hiddenByPreference } }

    static func assess(interfaces: [HIDInterface], visible: [HIDInterface], includeOthers: Bool,
                       snapshot: BluetoothBatterySnapshot?, issue: String? = nil) -> Self {
        let hid = HIDInterface.markingBluetoothConflicts(interfaces).filter { $0.isBluetooth && !$0.isVirtual && $0.isBuiltIn != true && $0.hasKeyboardOrMouseUsage }
        let records = snapshot?.inputs ?? []
        var output: [Row] = []
        var represented = Set<Int>()
        for item in hid.sorted(by: { $0.id < $1.id }) {
            let visibility: Row.Visibility
            if visible.contains(where: { $0.id == item.id && $0.bluetoothIdentity == item.bluetoothIdentity
                && $0.vendorID == item.vendorID && $0.productID == item.productID && $0.transport == item.transport }) {
                visibility = .listed
            } else if !includeOthers && !item.isRazer && item.isExternalInput { visibility = .hiddenByPreference }
            else { visibility = .unavailable }
            let evidence: Row.Evidence
            let indices = records.indices.filter { item.bluetoothIdentity != nil && records[$0].identity == item.bluetoothIdentity }
            represented.formUnion(indices)
            if indices.count > 1 || item.hasBluetoothAddressConflict || visible.contains(where: {
                $0.id == item.id && $0.hasBluetoothAddressConflict
            }) {
                evidence = .conflict
            } else if item.bluetoothIdentity == nil || !item.hasCompleteIDs {
                evidence = .incomplete
            } else if indices.isEmpty {
                evidence = .hidOnly
            } else {
                let record = records[indices[0]]
                if record.vendorID == nil || record.productID == nil { evidence = .incomplete }
                else { evidence = item.vendorID == record.vendorID && item.productID == record.productID ? .matched : .conflict }
            }
            output.append(.init(kind: DeviceInfo(id: item.groupID, interfaces: [item]).kind, vendorID: item.vendorID,
                                productID: item.productID, evidence: evidence, visibility: visibility))
        }
        for (index, record) in records.enumerated() where !represented.contains(index) {
            guard let kind = record.kind else { continue }
            output.append(.init(kind: kind, vendorID: record.vendorID, productID: record.productID,
                                evidence: .systemOnly, visibility: .unavailable))
        }
        return .init(rows: output, checkedAt: .now, snapshotIssue: issue)
    }
}

enum BluetoothCheckError: LocalizedError {
    case changed, unavailable
    var errorDescription: String? {
        switch self {
        case .changed: "检查期间连接发生变化，请重新查找。"
        case .unavailable: "当前无法检查蓝牙键鼠。"
        }
    }
}

/// Use a separate, unscheduled one-shot manager. Never change the user's subscriptions,
/// open input devices or attach a system-only record to a control route.
enum BluetoothInputService {
    static func currentInterfaces() -> [HIDInterface] {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOHIDManagerOptions.independentDevices.rawValue)
        IOHIDManagerSetDeviceMatching(manager, nil)
        let devices = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> ?? []
        return devices.compactMap { device in
            guard let transport = IOHIDDeviceGetProperty(device, kIOHIDTransportKey as CFString) as? String,
                  HIDInterface.bluetoothTransports.contains(transport),
                  let item = HIDPropertyReader.read(device), !item.isVirtual, item.isBuiltIn != true else { return nil }
            return item
        }.sorted { $0.id < $1.id }
    }

    static func check(visible: [HIDInterface], includeOthers: Bool,
                      inventory: @Sendable () -> [HIDInterface] = currentInterfaces,
                      loader: any BluetoothSnapshotLoading = SystemProfilerSnapshotLoader()) async throws -> BluetoothInputCheck {
        try Task.checkCancellation()
        let start = inventory()
        var snapshot: BluetoothBatterySnapshot?
        var issue: String?
        do { snapshot = try BluetoothBatterySnapshot(await loader.load()) }
        catch is CancellationError { throw CancellationError() }
        catch let error as SnapshotProcessError { issue = error.localizedDescription }
        catch { issue = SystemBatteryError.invalidSnapshot.localizedDescription }
        try Task.checkCancellation()
        guard start == inventory() else { throw BluetoothCheckError.changed }
        return .assess(interfaces: start, visible: visible, includeOthers: includeOthers, snapshot: snapshot, issue: issue)
    }
}
