import Combine
import Foundation
import Testing
@testable import RazerLiteCore

private final class BatteryFeatureFixture: HIDFeatureTransport, @unchecked Sendable {
    var frames: [[UInt8]] = []
    var closes = 0
    let reply: [UInt8]
    init(_ reply: [UInt8]) { self.reply = reply }
    func send(_ bytes: [UInt8], reportID: Int) throws { #expect(reportID == 0); frames.append(bytes) }
    func receive(reportID: Int, length: Int) throws -> [UInt8] { #expect(reportID == 0 && length == 90); return reply }
    func close() { closes += 1 }
}

@MainActor private final class BatteryTestDiscovery: HIDDiscovering {
    var onChange: (([HIDInterface], String) -> Void)?
    var onError: ((String) -> Void)?
    var interfaces = [MouseReadServiceTests().controlInterface()]
    func start() { refresh() }
    func refresh() { onChange?(interfaces, "测试电量接口") }
    func stop() {}
}
private actor BatteryGate: BatteryReadingService {
    private var pending: CheckedContinuation<BatteryReading, Never>?
    private var started: CheckedContinuation<Void, Never>?
    private(set) var calls = 0
    func read(_ device: DeviceInfo) async -> BatteryReading {
        calls += 1
        return await withCheckedContinuation { pending = $0; started?.resume(); started = nil }
    }
    func waitForCall() async { if pending != nil { return }; await withCheckedContinuation { started = $0 } }
    func finish(_ value: BatteryReading) { pending?.resume(returning: value); pending = nil }
}

@Suite(.timeLimit(.minutes(1)))
struct BatteryReadingTests {
    @Test func standaloneBatteryDiagnosticsDescribeActualBackendEvenOnFailure() throws {
        for backend in [DeviceReadBackend.viperV4USB, .blackWidowLowProfileUSB, .macOSBluetoothBattery] {
            for failed in [false, true] {
                let reading = BatteryReading(deviceID: "fixture", interfaceIDs: [1], backend: backend,
                    percent: failed ? nil : 0, acquiredAt: Date(timeIntervalSince1970: 1000),
                    source: backend == .macOSBluetoothBattery ? .systemCache : .device,
                    issue: failed ? .init(field: "battery", message: "fixture timeout", kind: .timeout) : nil)
                let snapshot = DiagnosticSnapshot(interfaces: [], batteryReadouts: ["fixture": reading])
                let expected = backend == .macOSBluetoothBattery
                    ? "system-metadata-read; no feature queries requested" : "manual-status-queries; no setting commands"
                #expect(snapshot.mode == expected)
                let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
                let decoded = try decoder.decode(DiagnosticSnapshot.self, from: snapshot.jsonData())
                #expect(decoded.mode == expected)
                #expect(decoded.batteryReadouts?["fixture"] == reading)
            }
        }
    }

    @Test func batteryDiagnosticModesPreserveOperationPriorityAndEmptyDefaults() {
        func reading(_ backend: DeviceReadBackend) -> BatteryReading {
            .init(deviceID: "fixture", interfaceIDs: [], backend: backend, percent: 50,
                  acquiredAt: .now, source: backend == .macOSBluetoothBattery ? .systemCache : .device, issue: nil)
        }
        let values = ["usb": reading(.viperV4USB), "bluetooth": reading(.macOSBluetoothBattery)]
        #expect(DiagnosticSnapshot(interfaces: [], batteryReadouts: values).mode == "manual-status-queries; no setting commands")
        #expect(DiagnosticSnapshot(interfaces: [], batteryReadouts: values, automaticBatteryRequested: true).mode == "opt-in-battery-and-manual-reads; no setting commands")
        #expect(DiagnosticSnapshot(interfaces: [], batteryReadouts: values, settingRequested: true).mode.hasPrefix("manual-device-operations"))
        #expect(DiagnosticSnapshot(interfaces: [], batteryReadouts: values, simulation: true).mode == "simulation-only; no device communication")
        #expect(DiagnosticSnapshot(interfaces: []).mode == "discovery-only; no feature queries requested")
        #expect(DiagnosticSnapshot(interfaces: [], queriesRequested: true).mode == "manual-status-queries; no setting commands")
    }

    @Test func viperBatteryOnlySendsOneReviewedGetAndClosesWithoutDPIOrCharging() async {
        let device = DeviceInfo.group([MouseReadServiceTests().controlInterface()])[0]
        let transport = BatteryFeatureFixture(ViperReadProtocolTests().response(.battery, payload: [0, 0]))
        let value = await ViperBatteryReadService { _ in transport }.read(device)
        #expect(value.isValid && value.percent == 0 && value.source == .device)
        #expect(transport.frames == [ViperV4ReadProtocol.request(.battery)])
        #expect(transport.closes == 1)
    }
    @Test func timeoutClosesAndUnsupportedModelNeverOpensAFeatureTransport() async {
        let device = DeviceInfo.group([MouseReadServiceTests().controlInterface()])[0]
        let transport = BatteryFeatureFixture(ViperReadProtocolTests().response(.battery, payload: [0, 0], status: 4))
        let value = await ViperBatteryReadService { _ in transport }.read(device)
        #expect(!value.isValid && value.issue?.kind == .timeout && transport.closes == 1 && transport.frames.count == 1)
        let unsupported = DeviceInfo.group([MouseReadServiceTests().controlInterface(pid: 0x00E5)])[0]
        let rejected = await ViperBatteryReadService { _ in Issue.record("Unsupported PID opened transport"); return transport }.read(unsupported)
        #expect(!rejected.isValid && transport.frames.count == 1)
    }
    @Test @MainActor func dedicatedReadDeduplicatesPreservesDPIAndDoesNotBypassAutomaticAcceptance() async throws {
        let discovery = BatteryTestDiscovery(), gate = BatteryGate()
        let manager = DeviceManager(discovery: discovery, batteryReader: gate)
        manager.start()
        let device = try #require(manager.devices.first)
        #expect(await manager.readBattery(for: device.id, origin: .automatic) == nil)
        #expect(await gate.calls == 0)
        let task = Task { await manager.readBattery(for: device.id) }
        await gate.waitForCall()
        #expect(manager.readSummary(for: device.id).state == .reading)
        #expect(await manager.readBattery(for: device.id) == nil)
        #expect(await gate.calls == 1)
        let response = BatteryReading(deviceID: device.id, interfaceIDs: device.interfaces.map(\.id).sorted(), backend: .viperV4USB,
            percent: 0, acquiredAt: Date(timeIntervalSince1970: 2000), source: .device, issue: nil)
        await gate.finish(response)
        #expect(await task.value == response)
        #expect(manager.batterySummary(for: device)?.percent == 0)
        #expect(manager.adapterAssessment(for: device).capability("battery")?.session.value == "0%")
        manager.stop()
    }
    @Test @MainActor func disconnectDiscardsLateBatteryAndCannotGenerateAnObservation() async throws {
        let discovery = BatteryTestDiscovery(), gate = BatteryGate()
        let manager = DeviceManager(discovery: discovery, batteryReader: gate)
        manager.start()
        let device = try #require(manager.devices.first)
        var events = 0
        let subscription = manager.batteryObservations.sink { _ in events += 1 }
        let task = Task { await manager.readBattery(for: device.id) }
        await gate.waitForCall()
        discovery.interfaces = []; discovery.refresh()
        await gate.finish(.init(deviceID: device.id, interfaceIDs: device.interfaces.map(\.id).sorted(), backend: .viperV4USB,
                               percent: 10, acquiredAt: .now, source: .device, issue: nil))
        #expect(await task.value == nil)
        #expect(events == 0 && manager.batteryReadouts.isEmpty)
        subscription.cancel(); manager.stop()
    }
    #if DEBUG
    @Test @MainActor func dpiPreviewAndCancellationKeepTheOriginalBatteryAttemptWithoutAnotherObservation() async throws {
        for scenario in [OfflineScenario.mouse, .partial, .timeout] {
            let session = try OfflineScenarioSession()
            let manager = session.manager
            var observations = 0
            let subscription = manager.batteryObservations.sink { _ in observations += 1 }
            defer { subscription.cancel(); manager.stop() }
            await session.load(scenario)
            let device = try #require(manager.devices.first)
            let sample = try #require(manager.mouseReadouts[device.id])
            let summary = manager.batterySummary(for: device)
            let calls = await session.services.operations
            #expect(observations == 1)

            await manager.prepareDPIChange(for: device.id, x: 1600, y: 1600)
            let plan = try #require(manager.pendingDPIChanges[device.id])
            #expect(manager.batterySummary(for: device) == summary)
            #expect(manager.mouseReadouts[device.id]?.readAt == plan.createdAt)
            manager.cancelDPIChange(for: device.id)

            let battery = try #require(manager.batteryReadouts[device.id])
            #expect(battery.matches(device) && battery.acquiredAt == sample.readAt)
            #expect(battery.percent == sample.batteryPercent && battery.source == .device)
            #expect(manager.batterySummary(for: device) == summary)
            #expect(manager.mouseReadouts[device.id]?.batteryPercent == nil)
            if scenario == .timeout {
                #expect(battery.issue?.kind == .timeout && summary == nil)
                #expect(manager.adapterAssessment(for: device).capability("battery")?.session.state == .failed)
            } else {
                #expect(battery.issue == nil && summary?.percent == 76)
                #expect(summary?.source.contains("模拟") == true)
            }
            #expect(await session.services.operations == calls + ["prepare:\(device.id)"])
            #expect(observations == 1)
            session.disconnect()
            #expect(manager.batteryReadouts.isEmpty)
        }
    }

    @Test @MainActor func dpiStagePreviewKeepsANewerIndependentBatteryReading() async throws {
        let session = try OfflineScenarioSession()
        await session.load(.mouse)
        let manager = session.manager, device = try #require(manager.devices.first)
        let baseline = try #require(manager.mouseReadouts[device.id]?.dpi)
        let independent = await manager.readBattery(for: device.id)
        #expect(independent?.percent == 15)
        await manager.prepareDPIStageSwitch(for: device.id, baseline: baseline, stage: 2)
        let plan = try #require(manager.pendingDPIChanges[device.id])
        #expect(manager.batteryReadouts[device.id] == independent)
        await manager.confirmDPIChange(for: device.id, planID: plan.id)
        #expect(manager.mouseReadouts[device.id]?.dpi?.activeStage == 2)
        #expect(manager.batteryReadouts[device.id] == independent)
        #expect(manager.batterySummary(for: device)?.acquiredAt == independent?.acquiredAt)
    }

    @Test @MainActor func batteryOnlyRefreshKeepsDPITimestampAndDiagnosticsAgreeWithUI() async throws {
        let session = try OfflineScenarioSession()
        await session.load(.mouse)
        let manager = session.manager, device = try #require(session.manager.devices.first)
        let old = try #require(manager.mouseReadouts[device.id])
        await manager.readBattery(for: device.id)
        #expect(manager.mouseReadouts[device.id]?.dpi == old.dpi && manager.mouseReadouts[device.id]?.readAt == old.readAt)
        #expect(manager.batterySummary(for: device)?.percent == 15)
        #expect(manager.adapterAssessment(for: device).capability("battery")?.session.value == "15%")
        #expect(manager.readSummary(for: device.id).state == .deviceResponse)
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        let snapshot = try decoder.decode(DiagnosticSnapshot.self, from: manager.snapshotData())
        #expect(snapshot.batteryReadouts?[device.id]?.percent == 15)
        #expect(snapshot.adapterAssessments?[device.id]?.capability("battery")?.session.value == "15%")
        manager.stop()
    }
    #endif
}
