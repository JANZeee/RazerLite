import Foundation
import Testing
@testable import RazerLiteCore

/// All paths below use in-memory registry properties and profiler fixtures.
private final class ChangingBatteryNode: SystemBatteryTargetResolving, @unchecked Sendable {
    private let lock = NSLock()
    private let initial: SystemBatteryTarget
    private let current: SystemBatteryTarget
    private var first = true

    init(initial: SystemBatteryTarget = .init(address: SystemBatteryTests.address, registryPercent: nil),
         current: SystemBatteryTarget? = nil) {
        self.initial = initial
        self.current = current ?? initial
    }

    func resolve(_ device: DeviceInfo) throws -> SystemBatteryTarget {
        lock.withLock {
            defer { first = false }
            return first ? initial : current
        }
    }
}

private actor AccuracySnapshotLoader: BluetoothSnapshotLoading {
    let result: Result<Data, any Error>
    let invalidate: HIDReadScope?
    private(set) var calls = 0
    private(set) var inheritedScope = false

    init(_ result: Result<Data, any Error>, invalidate: HIDReadScope? = nil) {
        self.result = result
        self.invalidate = invalidate
    }

    func load() async throws -> Data {
        calls += 1
        inheritedScope = HIDReadScope.current != nil
        invalidate?.cancel()
        try HIDReadScope.current?.checkCancellation()
        return try result.get()
    }
}

struct BluetoothBatteryAccuracyTests {
    private let mouse = SystemBatteryTests.device()

    @Test func resolverRechecksNodeIdentityBeforeAcceptingEvenALocalValue() throws {
        var item = BluetoothDiscoveryTests().interface(vendor: 0x004C)
        var fields: [String: Any] = ["VendorID": 0x004C, "ProductID": 0x00D5, "Product": item.product,
                                     "Transport": "Bluetooth Low Energy", "BatteryPercent": 0]
        func resolve() throws -> SystemBatteryTarget {
            try HIDSystemBatteryResolver.target(for: item) { fields[$0] }
        }
        #expect(try resolve().registryPercent == 0)
        fields["DeviceAddress"] = "11-22-33-44-55-66"
        #expect(throws: SystemBatteryError.deviceChanged) { try resolve() }
        item.bluetoothIdentity = BluetoothIdentity("112233445566")
        #expect(try resolve().address == SystemBatteryTests.address)
        #expect(try resolve().registryPercent == 0)
        fields["Product"] = "Other"
        #expect(throws: SystemBatteryError.deviceChanged) { try resolve() }
        fields["Product"] = item.product
        fields["DeviceAddress"] = "11:22:33:44:55:67"
        #expect(throws: SystemBatteryError.deviceChanged) { try resolve() }
        fields["DeviceAddress"] = nil
        #expect(throws: SystemBatteryError.deviceChanged) { try resolve() }
    }

    @Test func unnamedRegistryNodeDistinguishesZeroMissingAndMalformedValues() throws {
        let item = HIDInterface(id: 2, vendorID: 0x004C, productID: 0x00D5,
            product: HIDPropertyReader.productName(nil), manufacturer: nil, transport: "Bluetooth", locationID: nil,
            versionNumber: nil, usbDeviceID: nil, usbInterfaceNumber: nil, usbDeviceRelease: nil,
            primaryUsagePage: 1, primaryUsage: 2, usages: [], maxInputReportSize: nil, maxOutputReportSize: nil,
            maxFeatureReportSize: nil, registryClass: "Fixture", observedDrivers: [], isVirtual: false)
        var fields: [String: Any] = ["VendorID": 0x004C, "ProductID": 0x00D5, "Transport": "Bluetooth"]
        func resolve() throws -> SystemBatteryTarget {
            try HIDSystemBatteryResolver.target(for: item) { fields[$0] }
        }
        #expect(try resolve().invalidRegistryPercent == false)
        for value in [false, true, -1, 101, 0.5, "50"] as [Any] {
            fields["BatteryPercent"] = value
            let target = try resolve()
            #expect(target.registryPercent == nil && target.invalidRegistryPercent)
        }
        fields["BatteryPercent"] = 0
        #expect(try resolve().registryPercent == 0)
    }

    @Test func placeholderAndMalformedAddressesNeverBindOrStartASnapshot() async throws {
        for raw in ["000000000000", "FF:FF:FF:FF:FF:FF", "11-22:33-44-55-66", "11::2233445566"] {
            let loader = AccuracySnapshotLoader(.success(try SystemBatteryTests.data(
                connected: [["Mouse": SystemBatteryTests.fields(address: raw)]])))
            let service = SystemBatteryService(resolver: ChangingBatteryNode(initial: .init(address: raw, registryPercent: nil)),
                                               loader: loader)
            let reading = await service.read(mouse)
            #expect(reading.percent == nil && reading.source == nil && reading.failureKind == .notPublished)
            #expect(await loader.calls == 0)
        }
    }

    @Test func malformedChargeIsLocalToTheMatchedDeviceAndMissingRowsAreNotDisconnects() async throws {
        let data = try SystemBatteryTests.data(connected: [
            ["A": SystemBatteryTests.fields(battery: "101%")],
            ["B": SystemBatteryTests.fields(address: "AA:BB:CC:DD:EE:FF", battery: "0%")],
            ["C": SystemBatteryTests.fields(address: "11-11-22-22-33-33", battery: nil)]
        ])
        let snapshot = try BluetoothBatterySnapshot(data)
        func percent(_ address: String) throws -> Int {
            try snapshot.percent(address: address, vendorID: 0x068E, productID: 0x00D5)
        }
        #expect(throws: SystemBatteryError.invalidBattery) { try percent(SystemBatteryTests.address) }
        #expect(try percent("aabbccddeeff") == 0)
        #expect(throws: SystemBatteryError.noBattery) { try percent("111122223333") }
        #expect(throws: SystemBatteryError.snapshotMissing) { try percent("111122223334") }
        let invalid = SystemBatteryService(resolver: ChangingBatteryNode(), loader: AccuracySnapshotLoader(.success(data)))
        #expect(await invalid.read(mouse).failureKind == .invalidData)
        let missing = try SystemBatteryTests.data(connected: [], disconnected: [["A": SystemBatteryTests.fields()]])
        let service = SystemBatteryService(resolver: ChangingBatteryNode(), loader: AccuracySnapshotLoader(.success(missing)))
        #expect(await service.read(mouse).failureKind == .notPublished)
        #expect(SystemBatteryService.failureKind(for: SystemBatteryError.disconnected) == .disconnected)
    }

    @Test func malformedLocalValueCanUseAnExactFallbackButIsNotAnAbsentProperty() async throws {
        let target = SystemBatteryTarget(address: SystemBatteryTests.address, registryPercent: nil, invalidRegistryPercent: true)
        let valid = try SystemBatteryTests.data(connected: [["A": SystemBatteryTests.fields()]])
        let missing = try SystemBatteryTests.data(connected: [["A": SystemBatteryTests.fields(battery: nil)]])
        let success = SystemBatteryService(resolver: ChangingBatteryNode(initial: target), loader: AccuracySnapshotLoader(.success(valid)))
        let fallback = await success.read(mouse)
        #expect(fallback.percent == 73 && fallback.source == .macOSBluetoothSnapshot)
        let failure = SystemBatteryService(resolver: ChangingBatteryNode(initial: target), loader: AccuracySnapshotLoader(.success(missing)))
        #expect(await failure.read(mouse).failureKind == .invalidData)
    }

    @Test func latestLocalValueWinsOnlyForTheSameIdentityEvenIfProfilerFails() async throws {
        let data = try SystemBatteryTests.data(connected: [["A": SystemBatteryTests.fields()]])
        let fixtures: [Result<Data, any Error>] = [.success(data), .success(Data("{}".utf8)), .failure(SnapshotProcessError.timedOut)]
        for fixture in fixtures {
            let resolver = ChangingBatteryNode(current: .init(address: "11:22:33:44:55:66", registryPercent: 0))
            let result = await SystemBatteryService(resolver: resolver, loader: AccuracySnapshotLoader(fixture)).read(mouse)
            #expect(result.percent == 0 && result.source == .hidRegistry && result.issue == nil)
            let changed = ChangingBatteryNode(current: .init(address: "112233445567", registryPercent: 95))
            let rejected = await SystemBatteryService(resolver: changed, loader: AccuracySnapshotLoader(fixture)).read(mouse)
            #expect(rejected.percent == nil && rejected.source == nil && rejected.failureKind == .disconnected)
        }
        let latest = ChangingBatteryNode(current: .init(address: SystemBatteryTests.address, registryPercent: 0))
        let cancelled = SystemBatteryService(resolver: latest, loader: AccuracySnapshotLoader(.failure(CancellationError())))
        #expect(await cancelled.read(mouse).failureKind == .cancelled)
    }

    @Test func revokingOneDeviceDoesNotRevokeTheSharedLoader() async throws {
        let scope = HIDReadScope()
        let data = try SystemBatteryTests.data(connected: [
            ["A": SystemBatteryTests.fields(battery: "4%")],
            ["B": SystemBatteryTests.fields(address: "AABBCCDDEEFF", battery: "73%")]
        ])
        let loader = AccuracySnapshotLoader(.success(data), invalidate: scope)
        let resolver = ChangingBatteryNode(current: .init(address: "AABBCCDDEEFF", registryPercent: nil))
        let batch = SystemBatteryService(resolver: resolver, loader: loader).makeBatchReader()
        let first = await HIDReadScope.$current.withValue(scope) { await batch.read(mouse) }
        #expect(first.failureKind == .cancelled && first.percent == nil)
        #expect(await loader.inheritedScope == false)
        let second = await HIDReadScope.$current.withValue(HIDReadScope()) { await batch.read(SystemBatteryTests.device(id: 43)) }
        #expect(second.percent == 73 && second.source == .macOSBluetoothSnapshot)
        #expect(await loader.calls == 1)
        let direct = AccuracySnapshotLoader(.success(data))
        let service = SystemBatteryService(resolver: ChangingBatteryNode(), loader: direct)
        let rejected = await HIDReadScope.$current.withValue(scope) { await service.read(mouse) }
        #expect(rejected.failureKind == .cancelled && rejected.percent == nil)
        #expect(await direct.calls == 0)
    }
}
