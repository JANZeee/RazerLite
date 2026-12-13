import Foundation
import Testing
@testable import RazerLiteCore

private struct CheckLoader: BluetoothSnapshotLoading {
    var data: Data?
    func load() async throws -> Data {
        guard let data else { throw SnapshotProcessError.timedOut }
        return data
    }
}

private final class CheckInventory: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [HIDInterface]
    init(_ items: [HIDInterface]) { self.items = items }
    func next() -> [HIDInterface] {
        lock.withLock {
            defer { items = [] }
            return items
        }
    }
}

private struct CheckResolver: SystemBatteryTargetResolving {
    var percent: Int?
    func resolve(_ device: DeviceInfo) throws -> SystemBatteryTarget {
        .init(address: SystemBatteryTests.address, registryPercent: percent)
    }
}

private actor CountLoader: BluetoothSnapshotLoading {
    private(set) var calls = 0
    func load() async throws -> Data {
        calls += 1
        return try SystemBatteryTests.data(connected: [["Fixture": SystemBatteryTests.fields(vendor: "0x1234")]])
    }
}

struct BluetoothInputCheckTests {
    private func hid(_ id: UInt64 = 40, vendor: Int? = 0x1234, pid: Int? = 0x00D5,
                     address: String? = SystemBatteryTests.address, transport: String = "Bluetooth LE",
                     virtual: Bool = false, builtIn: Bool = false, usage: Int = 2) -> HIDInterface {
        HIDInterface(id: id, vendorID: vendor, productID: pid, product: "Private title", manufacturer: nil,
            transport: transport, locationID: nil, versionNumber: 1, usbDeviceID: 81, usbInterfaceNumber: nil,
            usbDeviceRelease: nil, primaryUsagePage: 1, primaryUsage: usage, usages: [],
            maxInputReportSize: 8, maxOutputReportSize: 0, maxFeatureReportSize: 0, registryClass: "Fixture",
            observedDrivers: [], isVirtual: virtual, isBuiltIn: builtIn, bluetoothIdentity: BluetoothIdentity(address))
    }

    private func fields(_ address: String = SystemBatteryTests.address, vendor: String = "0x1234",
                        type: String = "Mouse") -> [String: String] {
        var row = SystemBatteryTests.fields(address: address, vendor: vendor)
        row["device_minorType"] = type
        return row
    }

    @Test func checkDistinguishesHiddenInputsWithoutChangingVisibilityOrExportingPersonalData() async throws {
        let input = hid()
        let data = try SystemBatteryTests.data(connected: [
            ["Personal name": fields()], ["Keyboard": fields("112233445567", type: "Keyboard")],
            ["Headphones": fields("112233445568", type: "Headphones")], ["Mouse": fields("112233445569", type: "")]
        ], disconnected: [["Earlier mouse": fields("112233445577")]])
        let hidden = try await BluetoothInputService.check(visible: [], includeOthers: false,
            inventory: { [input] }, loader: CheckLoader(data: data))
        #expect(hidden.rows.map(\.visibility) == [.hiddenByPreference, .unavailable])
        #expect(hidden.rows.map(\.evidence) == [.matched, .systemOnly])
        #expect(hidden.rows.map(\.kind) == [.mouse, .keyboard])
        #expect(hidden.hasHiddenInputs && hidden.snapshotIssue == nil)
        let visible = try await BluetoothInputService.check(visible: [input], includeOthers: true,
            inventory: { [input] }, loader: CheckLoader(data: data))
        #expect(visible.rows.first?.visibility == .listed && !visible.hasHiddenInputs)
        let text = String(decoding: try JSONEncoder().encode(visible), as: UTF8.self)
        for secret in ["Private title", "Personal name", "Earlier mouse", "11223344", "device_address",
                       "identity", "registry", "percent", "73%", "hid-40"] {
            #expect(!text.contains(secret))
        }
    }

    @Test func duplicatesAndDifferentIDsNeverBecomeMatches() throws {
        let a = hid()
        let b = hid(41)
        for records in [[fields(), fields()], [fields(vendor: "0x1532")], [fields(), fields(type: "Unknown")]] {
            let snapshot = try BluetoothBatterySnapshot(SystemBatteryTests.data(connected: records.map { ["Name": $0] }))
            let report = BluetoothInputCheck.assess(interfaces: [a], visible: [a], includeOthers: true, snapshot: snapshot)
            #expect(report.rows.map(\.evidence) == [.conflict])
        }
        let snapshot = try BluetoothBatterySnapshot(SystemBatteryTests.data(connected: [["A": fields()]]))
        let duplicate = BluetoothInputCheck.assess(interfaces: [a, b], visible: [a, b], includeOthers: true, snapshot: snapshot)
        #expect(duplicate.rows.map(\.evidence) == [.conflict, .conflict])
        let shared = BluetoothInputCheck.assess(interfaces: [a, hid(42, usage: 5)], visible: [a],
                                                includeOthers: true, snapshot: snapshot)
        #expect(shared.rows.map(\.evidence) == [.conflict])
        let replacement = hid(address: "112233445567")
        let different = BluetoothInputCheck.assess(interfaces: [replacement], visible: [a], includeOthers: true, snapshot: snapshot)
        #expect(different.rows.map(\.evidence) == [.hidOnly, .systemOnly])
        #expect(different.rows.allSatisfy { $0.visibility == .unavailable })
    }

    @Test func rawInputCheckIsRestrictedToPhysicalBluetoothKeyboardsAndMice() throws {
        let items = [hid(1, virtual: true), hid(2, builtIn: true), hid(3, transport: "USB"),
                     hid(4, address: "112233445567", usage: 5), hid(5, address: nil), hid(6, vendor: 0x068E, usage: 6)]
        let check = BluetoothInputCheck.assess(interfaces: items, visible: [], includeOthers: false, snapshot: nil)
        #expect(check.rows.map(\.evidence) == [.incomplete, .hidOnly])
        #expect(check.rows.map(\.visibility) == [.hiddenByPreference, .unavailable])
    }

    @Test func onlyValidIdentifiersAreMatched() {
        for invalid in ["0x+123", "1234", "0x00000", "0x10000", "0x0", "0xGG", "0x 123", "0x０００１"] {
            #expect(BluetoothInputRecord(fields: fields(vendor: invalid)).vendorID == nil)
        }
        #expect(BluetoothInputRecord(fields: fields(vendor: "0X1")).vendorID == 1)
        #expect(BluetoothInputRecord(fields: fields(vendor: "0x00ab")).vendorID == 0xAB)
    }

    @Test func missingIDsRequireBoundBluetoothAndOnlyAllowLocalPower() async throws {
        let loader = CountLoader()
        for input in [hid(vendor: nil), hid(pid: nil), hid(vendor: nil, pid: nil), hid(pid: 0), hid(vendor: 0)] {
            #expect(!HIDDiscoveryScope.razer.includes(input))
            #expect(HIDDiscoveryScope.includingExternalInputs.includes(input))
            let device = DeviceInfo.group([input])[0]
            #expect(DeviceReadRegistry.backends(for: device) == [.macOSBluetoothBattery])
            #expect(ProfileDeviceTarget(device: device) == nil)
            #expect(AdapterCatalog.assess(device).connectionEvidence.contains("VID/PID"))
            let missing = await SystemBatteryService(resolver: CheckResolver(percent: nil), loader: loader).read(device)
            #expect(missing.failureKind == .notPublished && missing.percent == nil)
            let value = await SystemBatteryService(resolver: CheckResolver(percent: 0), loader: loader).read(device)
            #expect(value.percent == 0 && value.source == .hidRegistry)
        }
        #expect(await loader.calls == 0)
        for input in [hid(vendor: nil, address: nil), hid(pid: 0, address: nil), hid(vendor: nil, transport: "USB"),
                      hid(pid: -1), hid(vendor: 65536), hid(vendor: nil, virtual: true), hid(pid: nil, builtIn: true)] {
            #expect(!input.isExternalInput)
        }
    }

    @Test func inventoryChangeRejectsReportAndProfilerFailureKeepsOnlyHIDEvidence() async throws {
        let a = hid()
        let changing = CheckInventory([a])
        await #expect(throws: BluetoothCheckError.self) {
            try await BluetoothInputService.check(visible: [a], includeOthers: true,
                inventory: { changing.next() }, loader: CheckLoader())
        }
        let report = try await BluetoothInputService.check(visible: [a], includeOthers: true,
            inventory: { [a] }, loader: CheckLoader())
        #expect(report.rows.map(\.evidence) == [.hidOnly])
        #expect(report.snapshotIssue == SnapshotProcessError.timedOut.localizedDescription)
        let bad = try await BluetoothInputService.check(visible: [], includeOthers: false,
            inventory: { [] }, loader: CheckLoader(data: Data("bad".utf8)))
        #expect(bad.rows.isEmpty && bad.snapshotIssue == SystemBatteryError.invalidSnapshot.localizedDescription)
    }

    @Test @MainActor func changingOnlyTheAddressRevokesTargetsBatchesAndViews() async throws {
        let original = hid()
        let replaced = hid(address: "112233445567")
        let discovery = BatchTestDiscovery([original])
        let manager = DeviceManager(discovery: discovery,
            systemBatteryReader: SystemBatteryService(resolver: CheckResolver(percent: 53), loader: CountLoader()))
        manager.start()
        defer { manager.stop() }
        let old = try #require(manager.devices.first)
        let target = try #require(manager.batteryTarget(for: old))
        let revision = manager.discoveryRevision
        await manager.readSystemBattery(for: old.id)
        #expect(manager.batterySummary(for: old)?.percent == 53)
        manager.refresh()
        #expect(manager.discoveryRevision == revision)
        _ = await manager.refreshBatteries(manager.batteryBatchPlan)
        let batch = manager.batteryBatchPlan
        #expect(manager.lastBatteryBatch?.updated == 1)
        discovery.interfaces = [replaced]
        manager.refresh()
        let current = try #require(manager.devices.first)
        #expect(manager.discoveryRevision != revision && manager.lastBatteryBatch == nil)
        #expect(manager.batteryTarget(for: old) == nil && manager.batteryTarget(for: current) != target)
        #expect(manager.batteryReadouts.isEmpty && manager.lastSuccessfulReadings.isEmpty)
        #expect(await manager.readBattery(for: old, target: target) == nil)
        #expect(await manager.refreshBatteries(batch)?.skipped == 1)
        #expect(manager.batterySummary(for: current) == nil)
        await manager.readSystemBattery(for: current.id)
        #expect(manager.cardSummary(for: current).batteryPercent == 53)
        #expect(manager.cardSummary(for: old).batteryPercent == nil)
        #expect(manager.batterySummary(for: old) == nil)
        #expect(manager.adapterAssessment(for: old).capability("battery")?.session.state == .notRead)
        let exported = String(decoding: try manager.snapshotData(), as: UTF8.self)
        #expect(!exported.contains("11223344") && !exported.contains("bluetoothIdentity"))
        discovery.interfaces = [original]
        manager.refresh()
        #expect(manager.batteryTarget(for: old) != target)
        #expect(manager.systemBatteryReadings.isEmpty)
    }

    @Test @MainActor func duplicateAddressRevokesTheCacheAndBlocksBothSnapshotRoutesUntilRemoved() async throws {
        let first = hid()
        let second = hid(41)
        let discovery = BatchTestDiscovery([first])
        let loader = CountLoader()
        let manager = DeviceManager(discovery: discovery,
            systemBatteryReader: SystemBatteryService(resolver: CheckResolver(percent: nil), loader: loader))
        manager.start()
        defer { manager.stop() }
        let old = try #require(manager.devices.first)
        let target = try #require(manager.batteryTarget(for: old))
        await manager.readSystemBattery(for: old.id)
        #expect(manager.batterySummary(for: old)?.percent == 73)
        #expect(await loader.calls == 1)
        discovery.interfaces = [first, second]
        manager.refresh()
        #expect(manager.lastSuccessfulReadings.isEmpty && manager.systemBatteryReadings.isEmpty)
        #expect(manager.batteryTarget(for: old) == nil)
        for device in manager.devices {
            #expect(device.interfaces.first?.hasBluetoothAddressConflict == true)
            await manager.readSystemBattery(for: device.id)
            #expect(manager.systemBatteryReadings[device.id]?.failureKind == .invalidData)
            let local = await SystemBatteryService(resolver: CheckResolver(percent: 17), loader: loader).read(device)
            #expect(local.percent == 17 && local.source == .hidRegistry)
        }
        let batch = await manager.refreshBatteries(manager.batteryBatchPlan)
        #expect(batch?.failed == 2 && batch?.updated == 0)
        #expect(await loader.calls == 1)
        discovery.interfaces = [first]
        manager.refresh()
        #expect(manager.batteryTarget(for: old) != target)
        #expect(manager.batterySummary(for: old) == nil)
        await manager.readSystemBattery(for: old.id)
        #expect(manager.batterySummary(for: old)?.percent == 73)
        #expect(await loader.calls == 2)
    }

    @Test func changedAddressDuringLocalPropertyReadInvalidatesPercentage() {
        let item = hid()
        var address = SystemBatteryTests.address
        #expect(throws: SystemBatteryError.deviceChanged) {
            try HIDSystemBatteryResolver.target(for: item) { key in
                switch key {
                case "DeviceAddress": return address
                case "VendorID": return item.vendorID
                case "ProductID": return item.productID
                case "Transport": return item.transport
                case "Product": return item.product
                case "BatteryPercent":
                    address = "112233445567"
                    return 70
                default: return nil
                }
            }
        }
        #expect(address == "112233445567")
    }

    @Test func lookupCannotLaunchAfterItsScopeIsRevoked() async throws {
        let scope = HIDReadScope()
        scope.cancel()
        var loader = SystemProfilerSnapshotLoader()
        loader.executable = URL(fileURLWithPath: "/usr/bin/false")
        loader.arguments = []
        await #expect(throws: CancellationError.self) {
            try await HIDReadScope.$current.withValue(scope) { try await loader.load() }
        }
    }

    @Test func scopeRevocationAlsoStopsAnActiveSnapshotProcess() async throws {
        let scope = HIDReadScope()
        var loader = SystemProfilerSnapshotLoader()
        loader.executable = URL(fileURLWithPath: "/bin/sleep")
        loader.arguments = ["30"]
        let start = ContinuousClock.now
        let task = Task { try await HIDReadScope.$current.withValue(scope) { try await loader.load() } }
        try await Task.sleep(for: .milliseconds(120))
        scope.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(start.duration(to: .now) < .seconds(5))
    }

    #if DEBUG
    @Test @MainActor func offlineViewsCannotStartRealDiscovery() async throws {
        let session = try OfflineScenarioSession()
        await session.load(.mixedBrands)
        await #expect(throws: BluetoothCheckError.self) { try await session.manager.checkBluetoothInputs(includeOthers: true) }
        let check = try OfflineScenarioSession.bluetoothCheckFixture()
        #expect(check.hasHiddenInputs && check.rows.map(\.evidence) == [.matched, .systemOnly])
    }
    #endif
}
