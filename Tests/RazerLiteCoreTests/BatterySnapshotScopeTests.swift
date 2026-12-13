import Foundation
import Testing
@testable import RazerLiteCore

private struct BatchResolver: SystemBatteryTargetResolving {
    func resolve(_ device: DeviceInfo) throws -> SystemBatteryTarget {
        switch device.interfaces.first?.id {
        case 42: return .init(address: SystemBatteryTests.address, registryPercent: nil)
        case 43: return .init(address: "AABBCCDDEEFF", registryPercent: nil)
        case 44: return .init(address: nil, registryPercent: 0)
        default: return .init(address: nil, registryPercent: nil)
        }
    }
}

private actor BatchLoader: BluetoothSnapshotLoading {
    private(set) var calls = 0
    private var fixtures: [Result<Data, SnapshotProcessError>]
    init(_ fixtures: [Result<Data, SnapshotProcessError>]) { self.fixtures = fixtures }
    func load() async throws -> Data {
        calls += 1
        guard !fixtures.isEmpty else { throw SnapshotProcessError.failed }
        return try fixtures.removeFirst().get()
    }
}

/// Model a lost registry entry between the initial match and final verification.
private final class ReplacedTarget: SystemBatteryTargetResolving, @unchecked Sendable {
    private let lock = NSLock()
    private var first = true
    func resolve(_ device: DeviceInfo) throws -> SystemBatteryTarget {
        guard device.interfaces.first?.id == 43 else { return try BatchResolver().resolve(device) }
        lock.lock()
        defer { first = false; lock.unlock() }
        return .init(address: first ? "AABBCCDDEEFF" : SystemBatteryTests.address, registryPercent: nil)
    }
}

private actor SuspendedLoader: BluetoothSnapshotLoading {
    private var started = false
    private var waiter: CheckedContinuation<Void, Never>?
    private(set) var cancelled = false
    func waitUntilStarted() async {
        if !started { await withCheckedContinuation { waiter = $0 } }
    }
    func load() async throws -> Data {
        started = true
        waiter?.resume()
        waiter = nil
        do { try await Task.sleep(for: .seconds(5)) }
        catch { cancelled = Task.isCancelled; throw error }
        throw SnapshotProcessError.timedOut
    }
}

struct BatterySnapshotScopeTests {
    private let mouse = SystemBatteryTests.device()
    private let second = SystemBatteryTests.device(id: 43)
    private let registry = SystemBatteryTests.device(id: 44)

    private func data(_ first: String = "31%") throws -> Data {
        try SystemBatteryTests.data(connected: [
            ["Same name": SystemBatteryTests.fields(battery: first)],
            ["Same name": SystemBatteryTests.fields(address: "AA:BB:CC:DD:EE:FF", battery: "95%")]
        ])
    }

    @Test func registryIsPreferredAndOneActionProducesOneSnapshotTimestamp() async throws {
        let loader = BatchLoader([.success(try data()), .success(try data("32%")), .success(try data("33%"))])
        let service = SystemBatteryService(resolver: BatchResolver(), loader: loader)
        let batch = service.makeBatchReader()
        let direct = await batch.read(registry)
        #expect(direct.percent == 0 && direct.source == .hidRegistry)
        #expect(await batch.read(SystemBatteryTests.device(id: 99)).failureKind == .notPublished)
        #expect(await loader.calls == 0)
        let a = await batch.read(mouse)
        let b = await batch.read(second)
        #expect(a.percent == 31 && b.percent == 95 && a.acquiredAt == b.acquiredAt)
        #expect(a.source == .macOSBluetoothSnapshot && b.source == a.source)
        #expect(a.matches(mouse) && b.matches(second))
        #expect(await loader.calls == 1)
        #expect(await service.makeBatchReader().read(mouse).percent == 32)
        #expect(await service.read(mouse).percent == 33)
        #expect(await loader.calls == 3)
        let exported = String(decoding: try JSONEncoder().encode([a, b, direct]), as: UTF8.self)
        #expect(!exported.contains("AA:BB:CC") && !exported.contains("AABBCC"))
        #expect(!exported.contains("Same name") && !exported.contains(SystemBatteryTests.address))
    }

    @Test @MainActor func managerKeepsPerDeviceSourceAndReleasesSnapshotAfterEachClick() async throws {
        let loader = BatchLoader([.success(try data()), .success(try data("32%"))])
        let service = SystemBatteryService(resolver: BatchResolver(), loader: loader)
        let manager = DeviceManager(discovery: BatchTestDiscovery([mouse, second, registry].flatMap(\.interfaces)),
                                    systemBatteryReader: service)
        manager.start()
        defer { manager.stop() }
        let first = try #require(await manager.refreshBatteries(manager.batteryBatchPlan))
        #expect(first.updated == 3 && first.failed == 0 && first.skipped == 0)
        #expect(await loader.calls == 1)
        #expect(manager.batterySummary(for: mouse)?.percent == 31 && manager.batterySummary(for: second)?.percent == 95)
        #expect(manager.batterySummary(for: registry)?.percent == 0)
        #expect(manager.batterySummary(for: registry)?.source == SystemBatterySource.hidRegistry.cacheTitle)
        #expect(manager.batterySummary(for: second)?.source == SystemBatterySource.macOSBluetoothSnapshot.cacheTitle)
        #expect(manager.readSummary(for: registry.id).state == .systemMetadata)
        let raw = try manager.snapshotData()
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let snapshot = try decoder.decode(DiagnosticSnapshot.self, from: raw)
        #expect(snapshot.mode == "system-metadata-read; no feature queries requested")
        #expect(snapshot.batteryReadouts?[mouse.id]?.systemSource == .macOSBluetoothSnapshot)
        #expect(snapshot.adapterAssessments?[registry.id]?.capability("battery")?.session.source == SystemBatterySource.hidRegistry.cacheTitle)
        let text = String(decoding: raw, as: UTF8.self)
        #expect(!text.contains(SystemBatteryTests.address) && !text.contains("AA:BB:CC") && !text.contains("AABBCC"))
        #expect(!text.contains("Same name"))
        await manager.refreshBatteries(manager.batteryBatchPlan)
        #expect(await loader.calls == 2 && manager.batterySummary(for: mouse)?.percent == 32)
    }

    @Test func concurrentRequestsDoNotLaunchMultipleProcesses() async throws {
        let loader = BatchLoader([.success(try data())])
        let batch = SystemBatteryService(resolver: BatchResolver(), loader: loader).makeBatchReader()
        async let a = batch.read(mouse)
        async let b = batch.read(second)
        let results = await [a, b]
        #expect(results.map(\.percent) == [31, 95])
        #expect(await loader.calls == 1)
    }

    @Test func loaderFailuresDoNotRetryOrAffectRegistryAndNextBatchIsFresh() async throws {
        let loader = BatchLoader([.failure(.timedOut), .success(Data("{}".utf8)), .success(try data())])
        let service = SystemBatteryService(resolver: BatchResolver(), loader: loader)
        for failure in [ReadFailureKind.timeout, .invalidData] {
            let batch = service.makeBatchReader()
            for device in [mouse, second] {
                let result = await batch.read(device)
                #expect(result.percent == nil && result.source == nil && result.failureKind == failure)
            }
            #expect(await batch.read(registry).percent == 0)
        }
        #expect(await loader.calls == 2)
        #expect(await service.makeBatchReader().read(second).percent == 95)
        #expect(await loader.calls == 3)
    }

    @Test func cachedSnapshotStillRequiresPerDeviceRevalidation() async throws {
        let loader = BatchLoader([.success(try data())])
        let batch = SystemBatteryService(resolver: ReplacedTarget(), loader: loader).makeBatchReader()
        #expect(await batch.read(mouse).percent == 31)
        let mismatched = await batch.read(SystemBatteryTests.device(pid: 0x00E6))
        #expect(mismatched.percent == nil && mismatched.failureKind == .protocolMismatch)
        let changed = await batch.read(second)
        #expect(changed.percent == nil && changed.source == nil && changed.failureKind == .disconnected)
        #expect(await loader.calls == 1)
    }

    @Test func cancellingActionStopsItsInFlightSnapshot() async {
        let loader = SuspendedLoader()
        let batch = SystemBatteryService(resolver: BatchResolver(), loader: loader).makeBatchReader()
        let task = Task { await batch.read(mouse) }
        await loader.waitUntilStarted()
        task.cancel()
        let result = await task.value
        #expect(result.failureKind == .cancelled && result.percent == nil && result.source == nil)
        #expect(await loader.cancelled)
    }
}
