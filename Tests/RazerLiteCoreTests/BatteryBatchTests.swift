import Combine
import Foundation
import Testing
@testable import RazerLiteCore

@MainActor final class BatchTestDiscovery: HIDDiscovering {
    var interfaces: [HIDInterface]
    var onChange: (([HIDInterface], String) -> Void)?
    var onError: ((String) -> Void)?
    init(_ interfaces: [HIDInterface]) { self.interfaces = interfaces }
    func start() { refresh() }
    func stop() {}
    func refresh() { onChange?(interfaces, "模拟重枚举") }
}

/// Pause one GET. No operation has any way to reach a real device.
private actor BatchGate: BatteryReadingService {
    private let pauseAt: Int
    init(pauseAt: Int = 1) { self.pauseAt = pauseAt }
    private var pending: CheckedContinuation<Void, Never>?
    private var waiter: CheckedContinuation<Void, Never>?
    private(set) var calls: [String] = []
    func read(_ device: DeviceInfo) async -> BatteryReading {
        calls.append(device.id)
        if calls.count == pauseAt {
            await withCheckedContinuation {
                pending = $0
                waiter?.resume()
                waiter = nil
            }
        }
        return .init(deviceID: device.id, interfaceIDs: device.interfaces.map(\.id).sorted(),
            backend: .viperV4USB, percent: 0, acquiredAt: .now, source: .device, issue: nil)
    }
    func wait() async {
        if pending == nil { await withCheckedContinuation { waiter = $0 } }
    }
    func release() { pending?.resume(); pending = nil }
}

@MainActor struct BatteryBatchTests {
    private func mouse(_ id: UInt64, version: Int = 0x0101, name: String = "Razer Viper V4 Pro",
                       reportID: Int = 0) -> HIDInterface {
        .init(id: id, vendorID: 0x1532, productID: 0x00E6, product: name, manufacturer: nil,
              transport: "USB", locationID: nil, versionNumber: version, usbDeviceID: 100 + id,
              usbInterfaceNumber: 3, usbDeviceRelease: version, primaryUsagePage: 12, primaryUsage: 1,
              usages: [], maxInputReportSize: 0, maxOutputReportSize: 0, maxFeatureReportSize: 90,
              registryClass: "Fixture", observedDrivers: [], isVirtual: false,
              reportLayout: .init(reports: [.init(kind: .feature, reportID: reportID, bitCount: 720)]))
    }

    @Test func capturedBatchRejectsMismatchesAndSkipsChangedOrNewConnections() async throws {
        var noLayout = mouse(4)
        noLayout.reportLayout = nil
        let discovery = BatchTestDiscovery([mouse(1), mouse(2), mouse(3, version: 0x0102), noLayout,
            mouse(5, name: "Unknown mouse"), mouse(6, reportID: 1)])
        let reader = BatchGate()
        let manager = DeviceManager(discovery: discovery, batteryReader: reader)
        manager.start()
        defer { manager.stop() }
        let plan = manager.batteryBatchPlan
        try #require(plan.count == 2 && plan.readyCount == 2)
        #expect(await reader.calls.isEmpty)
        let action = Task { await manager.refreshBatteries(plan) }
        await reader.wait()
        #expect(manager.batteryBatchProgress == .init(completed: 0, total: 2))
        #expect(await manager.refreshBatteries(manager.batteryBatchPlan) == nil)
        // The same USB identifiers return. Never transfer a pending action to a new session.
        discovery.interfaces = [mouse(1)]
        discovery.refresh()
        discovery.interfaces = [mouse(1), mouse(2), mouse(7)]
        discovery.refresh()
        await reader.release()
        let result = try #require(await action.value)
        #expect(result.updated == 1 && result.skipped == 1 && result.failed == 0)
        #expect(await reader.calls == ["usb-101"])
        #expect(manager.lastBatteryBatch == nil && manager.batteryBatchProgress == nil)
        #expect(manager.batteryReadouts["usb-101"]?.percent == 0)
        #expect(manager.batteryReadouts.count == 1)
    }

    @Test func newerManualReadSupersedesTheQueuedItemWithoutBeingOverwritten() async throws {
        let reader = BatchGate()
        let manager = DeviceManager(discovery: BatchTestDiscovery([mouse(1), mouse(2)]), batteryReader: reader)
        manager.start()
        defer { manager.stop() }
        let plan = manager.batteryBatchPlan
        try #require(plan.readyCount == 2)
        let action = Task { await manager.refreshBatteries(plan) }
        await reader.wait()
        let later = try #require(await manager.readBattery(for: "usb-102"))
        await reader.release()
        let result = try #require(await action.value)
        #expect(result.updated == 1 && result.skipped == 1)
        #expect(manager.batteryReadouts["usb-102"] == later)
        #expect(await reader.calls == ["usb-101", "usb-102"])
        #expect(await manager.refreshBatteries(plan)?.skipped == 2)
        #expect(await reader.calls.count == 2)
    }

    @Test func replacingAnEarlyResultPreventsPublishingAnOutdatedSummary() async throws {
        let reader = BatchGate(pauseAt: 2)
        let manager = DeviceManager(discovery: BatchTestDiscovery([mouse(1), mouse(2)]), batteryReader: reader)
        manager.start()
        defer { manager.stop() }
        let action = Task { await manager.refreshBatteries(manager.batteryBatchPlan) }
        await reader.wait()
        let newer = await manager.readBattery(for: "usb-101")
        await reader.release()
        #expect(await action.value?.updated == 2)
        #expect(await reader.calls == ["usb-101", "usb-102", "usb-101"])
        #expect(newer != nil && manager.batteryReadouts["usb-101"] == newer)
        #expect(manager.lastBatteryBatch == nil)
    }

    @Test func batteryRetryAfterOpenFailureDoesNotInventAFailedDPIQuery() async throws {
        let reader = MouseReadService(transportFactory: { _ in throw DeviceQueryError.unavailableInterface })
        let manager = DeviceManager(discovery: BatchTestDiscovery([mouse(1)]), mouseReader: reader,
                                    batteryReader: BatchGate(pauseAt: 0))
        manager.start()
        defer { manager.stop() }
        let device = try #require(manager.devices.first)
        await manager.readMouseState(for: device.id)
        #expect(manager.mouseReadouts[device.id]?.issues.first?.field == "interface")
        #expect(await manager.readBattery(for: device.id)?.percent == 0)
        #expect(manager.mouseReadouts[device.id] == nil)
        #expect(manager.cardSummary(for: device).primary?.state == .notRead)
    }

    @Test func cancelledSleepingOrStoppedBatchNeverPublishesIntoANewSession() async throws {
        for event in 0..<3 {
            let reader = BatchGate()
            let manager = DeviceManager(discovery: BatchTestDiscovery([mouse(1), mouse(2)]), batteryReader: reader)
            manager.start()
            defer { manager.stop() }
            let plan = manager.batteryBatchPlan
            try #require(plan.readyCount == 2)
            let task = Task { await manager.refreshBatteries(plan) }
            await reader.wait()
            switch event {
            case 0: task.cancel()
            case 1: manager.suspend(); manager.resume()
            default: manager.stop(); manager.start()
            }
            #expect(manager.isDeviceBusy("usb-101"))
            await reader.release()
            _ = await task.value
            #expect(manager.batteryReadouts.isEmpty && manager.lastBatteryBatch == nil)
            #expect(manager.batteryBatchProgress == nil && !manager.isDeviceBusy("usb-101"))
            #expect(await reader.calls.count == 1)
        }
    }

    #if DEBUG
    @Test func twoMatchingTimeoutRepliesDoNotRetryOrPublishPercentages() async throws {
        let session = try OfflineScenarioSession()
        await session.load(.desktop)
        let discovery = BatchTestDiscovery(session.manager.devices.flatMap(\.interfaces))
        session.manager.stop()
        let audit = ReclusaReadAudit()
        let keyboard = try ReclusaPowerProtocol.request(.battery)
        let mouse = ViperV4ReadProtocol.request(.battery)
        let factory: @Sendable (HIDInterface) throws -> any HIDFeatureTransport = { interface in
            var reply = interface.productID == 0x02F5 ? keyboard : mouse
            reply[0] = 0x04 // synthetic device status, outside the checksum range
            audit.open()
            return ReclusaReadTransport(replies: [reply], audit: audit, failsSend: false)
        }
        let manager = DeviceManager(discovery: discovery,
            keyboardPowerReader: KeyboardPowerReadService(transportFactory: factory, wait: {}),
            batteryReader: ViperBatteryReadService(transportFactory: factory))
        manager.start()
        defer { manager.stop() }
        let result = try #require(await manager.refreshBatteries(manager.batteryBatchPlan))
        #expect(result.failed == 2 && result.total == 2 && result.summary == "2 台未取得")
        let io = audit.snapshot()
        #expect(io.frames == [keyboard, mouse])
        #expect(io.opens == 2 && io.receives == 2 && io.closes == 2 && io.maximumActive == 1)
        for device in manager.physicalDevices {
            let value = try #require(manager.batteryReadouts[device.id])
            #expect(value.percent == nil && value.issue?.kind == .timeout)
            #expect(value.issue?.message.contains("0x04") == true)
            #expect(value.issue?.deviceStatus == 4)
            #expect(manager.cardSummary(for: device).battery?.deviceStatus == 4)
            #expect(manager.connectionCheck().devices[device.id]?.first { $0.id == "battery" }?.detail.contains("接收器有应答") == true)
            #expect(manager.batterySummary(for: device) == nil)
            #expect(manager.cardSummary(for: device).battery?.failureKind == .timeout)
        }
        let noReply = MouseReadIssue.deviceReadFailure(URLError(.timedOut), field: "battery")
        #expect(!noReply.message.contains("0x04"))
    }

    @Test func twoDevicesReadOnlyBatteryAndKeepOtherValuesAndDates() async throws {
        let session = try OfflineScenarioSession()
        await session.load(.desktop)
        let manager = session.manager
        defer { manager.stop() }
        let mouse = try #require(manager.devices.first { $0.kind == .mouse })
        let keyboard = try #require(manager.devices.first { $0.kind == .keyboard })
        let before = await session.services.operations
        let oldMouse = try #require(manager.mouseReadouts[mouse.id])
        let polling = manager.pollingReadouts
        let keyboardCharging = manager.keyboardChargingReadouts
        let charging = manager.chargingReadouts
        let brightness = manager.keyboardBrightnessReadouts
        let result = try #require(await manager.refreshBatteries(manager.batteryBatchPlan))
        #expect(result.updated == 2 && result.failed == 0 && result.skipped == 0)
        #expect(manager.lastBatteryBatch == result && manager.batteryBatchProgress == nil)
        #expect(manager.mouseReadouts[mouse.id]?.dpi == oldMouse.dpi)
        #expect(manager.mouseReadouts[mouse.id]?.readAt == oldMouse.readAt)
        #expect(manager.pollingReadouts == polling && manager.keyboardBrightnessReadouts == brightness)
        #expect(manager.keyboardChargingReadouts == keyboardCharging && manager.chargingReadouts == charging)
        #expect(manager.cardSummary(for: mouse).batteryPercent == 15)
        #expect(manager.cardSummary(for: keyboard).batteryPercent == 78)
        #expect(await session.services.operations == before + ["keyboard-battery:\(keyboard.id)", "battery-only:\(mouse.id)"])
        session.disconnect()
        #expect(manager.lastBatteryBatch == nil && manager.batteryReadouts.isEmpty)
    }

    @Test func failedMouseDoesNotHideKeyboardAndWaitingForDPIConfirmationDoesNotGetQueried() async throws {
        let session = try OfflineScenarioSession()
        let manager = session.manager
        defer { manager.stop() }
        await session.load(.desktop)
        let mouse = try #require(manager.devices.first { $0.kind == .mouse })
        let keyboard = try #require(manager.devices.first { $0.kind == .keyboard })
        await manager.prepareDPIChange(for: mouse.id, x: 1600, y: 1600)
        let pending = try #require(manager.pendingDPIChanges[mouse.id])
        let plan = manager.batteryBatchPlan
        #expect(plan.count == 2 && plan.readyCount == 1)
        let before = await session.services.operations
        let one = try #require(await manager.refreshBatteries(plan))
        #expect(one.skipped == 1 && one.updated == 1)
        #expect(manager.pendingDPIChanges[mouse.id]?.id == pending.id)
        #expect(await session.services.operations == before + ["keyboard-battery:\(keyboard.id)"])
        manager.cancelDPIChange(for: mouse.id)
        await session.services.configure(.timeout)
        let failed = try #require(await manager.refreshBatteries(manager.batteryBatchPlan))
        #expect(failed.updated == 1 && failed.failed == 1 && failed.skipped == 0)
        #expect(manager.batterySummary(for: mouse) == nil && manager.batterySummary(for: keyboard)?.percent == 78)
        #expect(manager.cardSummary(for: mouse).battery?.failureKind == .timeout)
        #expect(manager.cardSummary(for: mouse).battery?.previous != nil)
    }

    @Test func noHiddenHardwareReadsAndExperimentalModelsStayManual() async throws {
        let session = try OfflineScenarioSession()
        defer { session.manager.stop() }
        for scenario in [OfflineScenario.unknown, .empty, .keyboard] {
            await session.load(scenario)
            let plan = session.manager.batteryBatchPlan
            let before = await session.services.operations
            #expect(plan.count == 0)
            #expect(await session.manager.refreshBatteries(plan) == nil)
            #expect(await session.services.operations == before)
        }
        await session.load(.mixedBrands)
        let plan = session.manager.batteryBatchPlan
        #expect(plan.count == 1 && plan.entries.first?.target.backend == .macOSBluetoothBattery)
        let result = try #require(await session.manager.refreshBatteries(plan))
        #expect(result.updated == 1 && session.manager.keyboardBrightnessReadouts.isEmpty)
    }

    @Test func independentDPIReadKeepsBatteryAndOwnsOnlyTheDPIFields() async throws {
        let session = try OfflineScenarioSession()
        let manager = session.manager
        defer { manager.stop() }
        await session.load(.unread)
        let mouse = try #require(manager.devices.first)
        var observations = 0
        let sub = manager.batteryObservations.sink { _ in observations += 1 }
        defer { sub.cancel() }
        await manager.readMouseDPI(for: mouse.id)
        #expect(manager.cardSummary(for: mouse).battery?.state == .notRead)
        #expect(manager.mouseReadouts[mouse.id]?.dpi?.activeStage == 3 && observations == 0)
        #expect(await session.services.operations == ["dpi-only:\(mouse.id)"])
        await manager.readMouseState(for: mouse.id)
        let before = try #require(manager.batterySummary(for: mouse))
        await session.services.configure(.timeout)
        await manager.readMouseDPI(for: mouse.id)
        #expect(manager.cardSummary(for: mouse).primary?.failureKind == .timeout)
        #expect(manager.batterySummary(for: mouse) == before && observations == 1)
        #expect(manager.readSummary(for: mouse.id).state == .partial)
    }

    @Test func batteryRetryRemovesEmptyCombinedShellThenOnlyAsksForDPI() async throws {
        let session = try OfflineScenarioSession()
        await session.load(.timeout)
        let manager = session.manager
        defer { manager.stop() }
        let mouse = try #require(manager.devices.first)
        #expect(manager.cardSummary(for: mouse).battery?.failureKind == .timeout)
        await session.services.configure(.mouse)
        let value = try #require(await manager.readBattery(for: mouse.id))
        #expect(manager.mouseReadouts[mouse.id] == nil)
        #expect(manager.cardSummary(for: mouse).primary?.state == .notRead)
        await manager.readMouseDPI(for: mouse.id)
        #expect(manager.batteryReadouts[mouse.id] == value)
        #expect(manager.cardSummary(for: mouse).primary?.state == .succeeded)
        #expect(await session.services.operations.suffix(2) == ["battery-only:\(mouse.id)", "dpi-only:\(mouse.id)"])
    }
    #endif
}
