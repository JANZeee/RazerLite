import Foundation
import Testing
@testable import RazerLiteCore

@MainActor private final class SummaryDiscovery: HIDDiscovering {
    var onChange: (([HIDInterface], String) -> Void)?
    var onError: ((String) -> Void)?
    var interfaces = [MouseReadServiceTests().controlInterface()]
    func start() { refresh() }
    func refresh() { onChange?(interfaces, "测试属性") }
    func stop() {}
}

private struct SummaryMouseReader: MouseStatusReading {
    func read(_ device: DeviceInfo) async -> MouseTelemetry {
        .init(deviceID: device.id, interfaceID: device.interfaces[0].id,
            readAt: Date(timeIntervalSince1970: 1000), batteryPercent: 35,
            dpi: try? ViperV4ReadProtocol.dpiState(ViperReadProtocolTests().dpiPayload()), issues: [])
    }
}

private actor MenuBatteryReader: BatteryReadingService {
    private(set) var calls = 0
    func read(_ device: DeviceInfo) async -> BatteryReading {
        calls += 1
        return .init(deviceID: device.id, interfaceIDs: device.interfaces.map(\.id).sorted(),
                     backend: .viperV4USB, percent: 42, acquiredAt: .now, source: .device, issue: nil)
    }
}

private actor SummaryBatteryReader: BatteryReadingService {
    private var continuation: CheckedContinuation<BatteryReading, Never>?
    private var waiter: CheckedContinuation<Void, Never>?
    private var calls = 0

    func read(_ device: DeviceInfo) async -> BatteryReading {
        calls += 1
        return await withCheckedContinuation {
            continuation = $0
            waiter?.resume(); waiter = nil
        }
    }

    func waitForCall(_ count: Int) async {
        if calls >= count { return }
        await withCheckedContinuation { waiter = $0 }
    }

    func finish(_ reading: BatteryReading) {
        continuation?.resume(returning: reading)
        continuation = nil
    }
}

@Suite(.timeLimit(.minutes(1))) @MainActor
struct BatterySummaryLifecycleTests {
    private func inputInterface() -> HIDInterface {
        .init(id: 4, vendorID: 0x1532, productID: 0x00E6, product: "Viper fixture", manufacturer: nil,
            transport: "USB", locationID: 0, versionNumber: 0x0101, usbDeviceID: 100,
            usbInterfaceNumber: 0, usbDeviceRelease: 0x0101, primaryUsagePage: 1, primaryUsage: 2,
            usages: [], maxInputReportSize: 8, maxOutputReportSize: 0, maxFeatureReportSize: 0,
            registryClass: "Fixture", observedDrivers: [], isVirtual: false)
    }

    @Test func capturedActionsCannotReadAnIdenticalReconnectionOrReplaceItsNewReading() async throws {
        let discovery = SummaryDiscovery(), reader = MenuBatteryReader()
        let manager = DeviceManager(discovery: discovery, batteryReader: reader)
        manager.start()
        defer { manager.stop() }
        let device = try #require(manager.devices.first)
        let old = try #require(manager.batteryTarget(for: device))
        discovery.interfaces = []
        discovery.refresh()
        discovery.interfaces = device.interfaces
        discovery.refresh()
        let current = try #require(manager.batteryTarget(for: device))
        #expect(manager.devices == [device] && current.sessionID != old.sessionID)
        #expect(await manager.readBattery(for: device, target: current, origin: .automatic) == nil)
        #expect(await manager.readBattery(for: device, target: current)?.percent == 42)
        let latest = manager.batterySummary(for: device)
        #expect(await manager.readBattery(for: device, target: old) == nil)
        #expect(manager.batterySummary(for: device) == latest)
        #expect(await reader.calls == 1)
    }

    @Test func capturedActionsRequireAllDisplayedInterfacesEvenWithTheSameController() async throws {
        let discovery = SummaryDiscovery(), reader = MenuBatteryReader()
        let manager = DeviceManager(discovery: discovery, batteryReader: reader)
        manager.start()
        defer { manager.stop() }
        let device = try #require(manager.devices.first)
        let target = try #require(manager.batteryTarget(for: device))
        discovery.interfaces.append(inputInterface())
        discovery.refresh()
        let current = try #require(manager.devices.first)
        #expect(device != current && manager.batteryTarget(for: current) == target)
        #expect(await manager.readBattery(for: device, target: target) == nil)
        #expect(await reader.calls == 0)
        #expect(await manager.readBattery(for: current, target: target)?.percent == 42)
        #expect(await reader.calls == 1)
    }

    private func expectRejected(_ manager: DeviceManager, device: DeviceInfo, oldDPI: MouseDPIState?) throws {
        let reading = try #require(manager.batteryReadouts[device.id])
        #expect(!reading.isValid && reading.percent == nil && reading.matches(device))
        #expect(reading.issue?.kind == .protocolMismatch && reading.issue?.message.contains("已丢弃") == true)
        #expect(manager.batterySummary(for: device) == nil)
        #expect(manager.mouseReadouts[device.id]?.dpi == oldDPI)
        let session = try #require(manager.adapterAssessment(for: device).capability("battery")?.session)
        #expect(session.state == .failed && session.value == nil && session.source == nil)
        #expect(session.previous?.value == "35%")
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        let snapshot = try decoder.decode(DiagnosticSnapshot.self, from: manager.snapshotData())
        #expect(snapshot.batteryReadouts?[device.id]?.percent == nil)
        #expect(snapshot.adapterAssessments?[device.id]?.capability("battery")?.session.state == .failed)
    }

    private func expectZeroRecovery(_ manager: DeviceManager, reader: SummaryBatteryReader, device: DeviceInfo) async {
        let retry = Task { await manager.readBattery(for: device.id) }
        await reader.waitForCall(2)
        await reader.finish(.init(deviceID: device.id, interfaceIDs: device.interfaces.map(\.id).sorted(), backend: .viperV4USB,
            percent: 0, acquiredAt: Date(timeIntervalSince1970: 3000), source: .device, issue: nil))
        let reading = await retry.value
        #expect(reading?.isValid == true && reading?.percent == 0)
        #expect(manager.batterySummary(for: device)?.percent == 0)
        #expect(manager.adapterAssessment(for: device).capability("battery")?.session.state == .succeeded)
    }

    @Test func cancelledOrFailedBatteryRefreshCannotRestoreAnOlderCombinedReading() async throws {
        for cancelled in [false, true] {
            let reader = SummaryBatteryReader()
            let manager = DeviceManager(discovery: SummaryDiscovery(), mouseReader: SummaryMouseReader(), batteryReader: reader)
            manager.start()
            let device = try #require(manager.devices.first)
            #expect(manager.batterySummary(for: device) == nil)
            await manager.readMouseState(for: device.id)
            #expect(manager.batterySummary(for: device)?.percent == 35)
            let old = try #require(manager.mouseReadouts[device.id])

            let refresh = Task { await manager.readBattery(for: device.id) }
            await reader.waitForCall(1)
            #expect(manager.batterySummary(for: device) == nil)
            if cancelled { refresh.cancel() }
            await reader.finish(.init(deviceID: device.id, interfaceIDs: device.interfaces.map(\.id).sorted(), backend: .viperV4USB,
                percent: cancelled ? 80 : nil, acquiredAt: Date(timeIntervalSince1970: 2000), source: .device,
                issue: cancelled ? nil : .init(field: "battery", message: "模拟超时", kind: .timeout)))
            let attempt = await refresh.value
            if cancelled { #expect(attempt == nil) }
            else { #expect(attempt?.issue?.kind == .timeout) }

            #expect(manager.mouseReadouts[device.id]?.batteryPercent == nil)
            #expect(manager.mouseReadouts[device.id]?.dpi == old.dpi)
            #expect(manager.batterySummary(for: device) == nil)
            let session = try #require(manager.adapterAssessment(for: device).capability("battery")?.session)
            #expect(session.state == (cancelled ? .cancelled : .failed))
            #expect(session.value == nil && session.previous?.value == "35%")
            let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
            let snapshot = try decoder.decode(DiagnosticSnapshot.self, from: manager.snapshotData())
            #expect(snapshot.adapterAssessments?[device.id]?.capability("battery")?.session == session)

            let retry = Task { await manager.readBattery(for: device.id) }
            await reader.waitForCall(2)
            await reader.finish(.init(deviceID: device.id, interfaceIDs: device.interfaces.map(\.id).sorted(), backend: .viperV4USB,
                percent: 0, acquiredAt: Date(timeIntervalSince1970: 3000), source: .device, issue: nil))
            #expect(await retry.value?.percent == 0)
            #expect(manager.batterySummary(for: device)?.percent == 0)
            #expect(manager.batterySummary(for: device)?.acquiredAt == Date(timeIntervalSince1970: 3000))
            #expect(manager.adapterAssessment(for: device).capability("battery")?.session.state == .succeeded)
            #expect(manager.mouseReadouts[device.id]?.dpi == old.dpi)
            manager.stop()
        }
    }

    @Test func interfaceChangeAfterSuccessfulReadExpiresTheSampleEvenIfOriginalInterfacesReturn() async throws {
        let discovery = SummaryDiscovery(), reader = SummaryBatteryReader()
        let manager = DeviceManager(discovery: discovery, batteryReader: reader)
        manager.start()
        defer { manager.stop() }
        let original = try #require(manager.devices.first)
        let task = Task { await manager.readBattery(for: original.id) }
        await reader.waitForCall(1)
        await reader.finish(.init(deviceID: original.id, interfaceIDs: original.interfaces.map(\.id).sorted(),
            backend: .viperV4USB, percent: 63, acquiredAt: .now, source: .device, issue: nil))
        #expect(await task.value?.percent == 63)
        discovery.refresh()
        #expect(manager.cardSummary(for: original).batteryPercent == 63)
        for interfaces in [original.interfaces + [inputInterface()], original.interfaces] {
            discovery.interfaces = interfaces
            discovery.refresh()
            let current = try #require(manager.devices.first)
            #expect(manager.batteryReadouts[original.id] == nil)
            #expect(manager.readSummary(for: original.id).state == .discovered)
            let card = manager.cardSummary(for: current)
            #expect(card.batteryPercent == nil && card.battery?.previous?.value == "63%")
        }
    }

    @Test func anotherHIDInterfaceArrivingDuringBatteryReadCannotRestoreOldBattery() async throws {
        let discovery = SummaryDiscovery(), reader = SummaryBatteryReader()
        let manager = DeviceManager(discovery: discovery, mouseReader: SummaryMouseReader(), batteryReader: reader)
        manager.start()
        defer { manager.stop() }
        let device = try #require(manager.devices.first)
        await manager.readMouseState(for: device.id)
        let oldDPI = manager.mouseReadouts[device.id]?.dpi
        let sessionID = manager.batteryTargets.first?.sessionID
        let refresh = Task { await manager.readBattery(for: device.id) }
        await reader.waitForCall(1)
        discovery.interfaces.append(inputInterface())
        discovery.refresh()
        let current = try #require(manager.devices.first)
        #expect(current.id == device.id && current.interfaces.count == 2)
        #expect(manager.batteryTargets.first?.sessionID == sessionID) // Control route remains unchanged.
        await reader.finish(.init(deviceID: device.id, interfaceIDs: device.interfaces.map(\.id).sorted(), backend: .viperV4USB,
            percent: 88, acquiredAt: .distantFuture, source: .device, issue: nil))
        let rejected = await refresh.value
        #expect(rejected?.percent == nil && rejected?.acquiredAt != .distantFuture)
        try expectRejected(manager, device: current, oldDPI: oldDPI)
        // Another non-control interface change must not expose the old combined
        // value when the failure record's full interface list no longer matches.
        discovery.interfaces.removeAll { $0.id == 4 }
        discovery.refresh()
        let changedAgain = try #require(manager.devices.first)
        #expect(manager.batterySummary(for: changedAgain) == nil)
        #expect(manager.adapterAssessment(for: changedAgain).capability("battery")?.session.value == nil)
        #expect(manager.mouseReadouts[device.id]?.batteryPercent == nil)
        #expect(manager.lastSuccessfulReadings[device.id]?["battery"]?.value == "35%")
        await expectZeroRecovery(manager, reader: reader, device: changedAgain)
        #expect(manager.mouseReadouts[device.id]?.dpi == oldDPI)
    }

    @Test func incorrectDeviceInterfaceOrBackendBecomesAnExplicitFailure() async throws {
        for mismatch in ["device", "interface", "backend"] {
            let reader = SummaryBatteryReader()
            let manager = DeviceManager(discovery: SummaryDiscovery(), mouseReader: SummaryMouseReader(), batteryReader: reader)
            manager.start()
            defer { manager.stop() }
            let device = try #require(manager.devices.first)
            await manager.readMouseState(for: device.id)
            let oldDPI = manager.mouseReadouts[device.id]?.dpi
            let refresh = Task { await manager.readBattery(for: device.id) }
            await reader.waitForCall(1)
            await reader.finish(.init(deviceID: mismatch == "device" ? "wrong-device" : device.id,
                interfaceIDs: mismatch == "interface" ? [999] : device.interfaces.map(\.id).sorted(),
                backend: mismatch == "backend" ? .blackWidowLowProfileUSB : .viperV4USB,
                percent: 99, acquiredAt: .distantFuture, source: .device, issue: nil))
            let rejected = await refresh.value
            #expect(rejected?.percent == nil && rejected?.acquiredAt != .distantFuture)
            try expectRejected(manager, device: device, oldDPI: oldDPI)
            await expectZeroRecovery(manager, reader: reader, device: device)
        }
    }

    @Test func invalidatedReadCannotPublishAMismatchFailureIntoTheNextSession() async throws {
        for transition in ["reconnect", "wake", "restart"] {
            let discovery = SummaryDiscovery(), reader = SummaryBatteryReader()
            let manager = DeviceManager(discovery: discovery, mouseReader: SummaryMouseReader(), batteryReader: reader)
            manager.start()
            defer { manager.stop() }
            let device = try #require(manager.devices.first)
            await manager.readMouseState(for: device.id)
            let oldSession = manager.batteryTargets.first?.sessionID
            let refresh = Task { await manager.readBattery(for: device.id) }
            await reader.waitForCall(1)
            switch transition {
            case "reconnect":
                let original = discovery.interfaces
                discovery.interfaces = []; discovery.refresh()
                discovery.interfaces = original; discovery.refresh()
            case "wake": manager.suspend(); manager.resume()
            default: manager.stop(); manager.start()
            }
            #expect(manager.batteryTargets.first?.sessionID != oldSession)
            await reader.finish(.init(deviceID: "wrong-device", interfaceIDs: [999], backend: .blackWidowLowProfileUSB,
                percent: 99, acquiredAt: .distantFuture, source: .device, issue: nil))
            #expect(await refresh.value == nil)
            #expect(manager.batteryReadouts[device.id] == nil && manager.batterySummary(for: device) == nil)
            #expect(manager.adapterAssessment(for: device).capability("battery")?.session.state == .notRead)
            #expect(manager.lastSuccessfulReadings[device.id] == nil)
            await expectZeroRecovery(manager, reader: reader, device: device)
        }
    }

    #if DEBUG
    @Test func independentReadSupersedesLegacyKeyboardAndSystemBatteryButKeepsCharging() async throws {
        for scenario in [OfflineScenario.keyboard, .bluetooth] {
            let session = try OfflineScenarioSession()
            await session.load(scenario)
            defer { session.manager.stop() }
            let manager = session.manager, device = try #require(manager.devices.first)
            let charging = manager.keyboardChargingReadouts[device.id]
            if scenario == .keyboard { #expect(manager.keyboardBatteryReadouts[device.id] != nil) }
            else { #expect(manager.systemBatteryReadings[device.id] != nil) }
            let result = await manager.readBattery(for: device.id)
            #expect(result?.isValid == true)
            #expect(manager.keyboardBatteryReadouts[device.id] == nil)
            #expect(manager.systemBatteryReadings[device.id] == nil)
            #expect(manager.keyboardChargingReadouts[device.id] == charging)
            #expect(manager.batterySummary(for: device)?.percent == result?.percent)
        }
    }
    #endif
}
