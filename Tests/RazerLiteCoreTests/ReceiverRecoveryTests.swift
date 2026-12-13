#if DEBUG
import Foundation
import Testing
@testable import RazerLiteCore

private struct WrongPollingRead: MousePollingReadingService {
    func read(_ device: DeviceInfo) async -> MousePollingReading {
        .init(deviceID: "unrelated", interfaceID: MouseReadService.interfaceID(for: device), readAt: .distantFuture,
              configuredHertz: 8000, issue: nil)
    }
}

private struct InvalidChargingRead: MouseChargingReadingService {
    func read(_ device: DeviceInfo) async -> MouseChargingReading {
        .init(deviceID: device.id, interfaceID: MouseReadService.interfaceID(for: device), readAt: .distantFuture,
              state: .charging, issue: .init(field: "charging", message: "invalid", kind: .timeout))
    }
}

@MainActor struct ReceiverRecoveryTests {
    @Test func malformedAndForeignResultsAreExplicitFailuresWithoutBorrowingValuesOrTimestamps() async throws {
        let manager = DeviceManager(discovery: BatchTestDiscovery([MouseReadServiceTests().controlInterface()]),
            pollingReader: WrongPollingRead(), chargingReader: InvalidChargingRead())
        manager.start()
        defer { manager.stop() }
        let device = try #require(manager.devices.first)
        await manager.readPollingRate(for: device.id)
        await manager.readChargingState(for: device.id)
        let assessment = manager.adapterAssessment(for: device)
        #expect(assessment.capability("polling")?.session.failureKind == .protocolMismatch)
        #expect(assessment.capability("charging")?.session.failureKind == .invalidData)
        #expect(manager.chargingReadouts[device.id]?.state == nil && manager.pollingReadouts[device.id]?.configuredHertz == nil)
        #expect(manager.readSummary(for: device.id).state == .unconfirmed)
        #expect(manager.readSummary(for: device.id).lastResultAt != .distantFuture)
    }

    @Test func timeoutDoesNotCascadeOnNavigationAndManualDPIKeepsTheOriginalBatteryFailure() async throws {
        for scenario in [OfflineScenario.receiverOnly, .timeout] {
            let session = try OfflineScenarioSession()
            await session.load(scenario)
            let manager = session.manager
            defer { manager.stop() }
            let device = try #require(manager.devices.first)
            let target = try #require(manager.profileDestination(for: device))
            let original = manager.adapterAssessment(for: device)
            let battery = try #require(original.capability("battery")?.session)
            #expect(original.preferSingleMouseRead && original.hasReceiverTimeout)
            #expect(battery.deviceStatus == (scenario == .receiverOnly ? UInt8(4) : nil))
            #expect(battery.readHint(for: device).contains("接收器返回") == (scenario == .receiverOnly))
            #expect(original.capability("dpi")?.session.state == .notRead)
            await manager.loadMissingSettings(at: target)
            #expect(await session.operationLog == ["mouse:\(device.id)"])
            await session.services.configure(.mouse)
            await manager.readMouseDPI(for: device.id)
            let partial = manager.adapterAssessment(for: device)
            #expect(partial.capability("battery")?.session == battery)
            #expect(partial.capability("dpi")?.session.state == .succeeded && partial.preferSingleMouseRead)
            #expect(manager.readSummary(for: device.id).state == .partial)
            let dpi = try #require(manager.mouseReadouts[device.id])
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let snapshot = try decoder.decode(DiagnosticSnapshot.self, from: manager.snapshotData())
            #expect(snapshot.adapterAssessments?[device.id]?.capability("battery")?.session.deviceStatus == battery.deviceStatus)
            await manager.readBattery(for: device.id)
            #expect(manager.mouseReadouts[device.id] == dpi)
            #expect(manager.batterySummary(for: device)?.percent == 15)
            #expect(!manager.adapterAssessment(for: device).preferSingleMouseRead)
            #expect(await session.operationLog == ["mouse:\(device.id)", "dpi-only:\(device.id)", "battery-only:\(device.id)"])
        }
    }

    @Test func failedDPIRetryKeepsOtherFieldsAndProducesOneDiagnosticForBothDPIDisplays() async throws {
        let session = try OfflineScenarioSession()
        await session.load(.mouse)
        let manager = session.manager
        defer { manager.stop() }
        let device = try #require(manager.devices.first)
        let old = manager.adapterAssessment(for: device)
        let before = await session.operationLog
        await session.services.configure(.receiverOnly)
        await manager.readMouseDPI(for: device.id)
        let failed = manager.adapterAssessment(for: device)
        #expect(failed.preferSingleMouseRead && failed.capability("dpi")?.session.previous != nil)
        for key in ["battery", "charging", "polling"] {
            #expect(old.capability(key)?.session == failed.capability(key)?.session)
        }
        let alerts = try #require(manager.connectionCheck().devices[device.id]?.filter { $0.status == .attention })
        #expect(alerts.map(\.id) == ["dpi"])
        #expect(alerts.first?.detail.contains("接收器有应答") == true)
        #expect(await session.operationLog == before + ["dpi-only:\(device.id)"])
        manager.suspend()
        manager.resume()
        #expect(!manager.adapterAssessment(for: device).preferSingleMouseRead)
        #expect(manager.adapterAssessment(for: device).capability("dpi")?.session.previous == nil)
    }

    @Test func successfulReadOnlyPreflightReplacesAnEarlierCancellation() async throws {
        let session = try OfflineScenarioSession()
        await session.load(.unread)
        let manager = session.manager
        defer { manager.stop() }
        let mouse = try #require(manager.devices.first)
        await session.services.configure(.reading)
        let task = Task { await manager.readMouseDPI(for: mouse.id) }
        await session.services.waitForPendingRead()
        task.cancel()
        await session.services.configure(.mouse)
        await task.value
        #expect(manager.adapterAssessment(for: mouse).capability("dpi")?.session.state == .cancelled)
        await manager.prepareDPIChange(for: mouse.id, x: 1600, y: 1600)
        let plan = try #require(manager.pendingDPIChanges[mouse.id])
        #expect(manager.adapterAssessment(for: mouse).capability("dpi")?.session.state == .succeeded)
        #expect(manager.adapterAssessment(for: mouse).capability("stages")?.session.state == .succeeded)
        manager.cancelDPIChange(for: mouse.id)
        #expect(!plan.isUsable && manager.dpiWriteResults.isEmpty)
    }
}
#endif
