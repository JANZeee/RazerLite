#if DEBUG
import Testing
@testable import RazerLiteCore

@MainActor
struct DeviceDashboardTests {
    @Test func onlyOnePhysicalDeviceOpensAutomaticallyAndExplicitSelectionsSurviveHotplug() async throws {
        let session = try OfflineScenarioSession()
        await session.load(.desktop)
        let devices = session.manager.devices
        try #require(devices.count == 2)
        let virtual = HIDInterface(id: 1, vendorID: 0x1532, productID: 0x27DB, product: "Virtual",
            manufacturer: nil, transport: "USB", locationID: nil, versionNumber: nil, usbDeviceID: nil,
            usbInterfaceNumber: nil, usbDeviceRelease: nil, primaryUsagePage: 1, primaryUsage: 4,
            usages: [], maxInputReportSize: 1, maxOutputReportSize: 0, maxFeatureReportSize: 1,
            registryClass: "Fixture", observedDrivers: [], isVirtual: true)
        let system = DeviceInfo.group([virtual])
        #expect(DeviceDashboard.selection(in: system, keeping: nil) == nil)
        #expect(DeviceDashboard.selection(in: devices + system, keeping: nil) == nil)
        #expect(DeviceDashboard.selection(in: devices, keeping: "removed") == nil)
        #expect(DeviceDashboard.selection(in: [devices[1]] + system, keeping: nil) == devices[1].id)
        #expect(DeviceDashboard.selection(in: devices + system, keeping: devices[1].id) == devices[1].id)
        #expect(DeviceDashboard.selection(in: devices + system, keeping: system[0].id) == system[0].id)
    }

    @Test func cardsOnlyProjectSuccessfulSessionReadingsAndNeverStartAnOperation() async throws {
        let session = try OfflineScenarioSession()
        await session.load(.desktop)
        let manager = session.manager
        let before = await session.services.operations
        let mouse = try #require(manager.physicalDevices.first { $0.kind == .mouse })
        let keyboard = try #require(manager.physicalDevices.first { $0.kind == .keyboard })
        let first = manager.cardSummary(for: mouse)
        let second = manager.cardSummary(for: keyboard)
        #expect(first.controls == .performance && first.primary?.value == "X 2800 / Y 3000 DPI")
        #expect(first.battery?.value == "76%" && first.polling?.value == "1000 Hz")
        #expect(second.controls == .lighting && second.primary?.value == "60%")
        #expect(second.battery?.value == "78%" && second.polling?.value == "1000 Hz")
        #expect(await session.services.operations == before)
        await manager.readBattery(for: mouse.id)
        #expect(await session.services.operations == before + ["battery-only:\(mouse.id)"])
        #expect(manager.cardSummary(for: keyboard).batteryPercent == 78)
        #expect(manager.cardSummary(for: mouse).batteryPercent == 15)
        await session.services.configure(.timeout)
        await manager.readBattery(for: mouse.id)
        let failed = manager.cardSummary(for: mouse)
        #expect(failed.batteryPercent == nil)
        #expect(failed.battery?.state == .failed && failed.battery?.value == nil)
        #expect(failed.battery?.previous?.value == "15%" && failed.primary?.value == first.primary?.value)
        manager.suspend()
        let suspended = manager.cardSummary(for: keyboard)
        #expect(suspended.battery?.value == nil && suspended.primary?.value == nil && suspended.polling?.value == nil)
    }

    @Test func unknownAndBluetoothNeverOfferUSBControls() async throws {
        let session = try OfflineScenarioSession()
        for scenario in [OfflineScenario.unknown, .bluetooth] {
            await session.load(scenario)
            let device = try #require(session.manager.physicalDevices.first)
            let card = session.manager.cardSummary(for: device)
            #expect(card.controls == nil && card.primary == nil && card.polling == nil)
            if scenario == .bluetooth { #expect(card.batteryPercent == 0 && card.battery?.value == "0%") }
            else { #expect(card.battery == nil) }
        }
    }

    @Test func twinMouseActionsRemainBoundToOneSession() async throws {
        let session = try OfflineScenarioSession()
        await session.load(.twinMice)
        let devices = session.manager.physicalDevices
        try #require(devices.count == 2)
        #expect(DeviceDashboard.suffix(for: devices[0], in: devices) == " #1")
        #expect(DeviceDashboard.suffix(for: devices[1], in: devices) == " #2")
        #expect(DeviceDashboard.suffix(for: devices[1], in: [devices[1]]) == "")
        await session.manager.readBattery(for: devices[1].id)
        #expect(session.manager.batterySummary(for: devices[0])?.percent == 76)
        #expect(session.manager.batterySummary(for: devices[1])?.percent == 15)
    }

    @Test func productStringDifferencesDoNotHideDuplicateModelNumbers() throws {
        let fixtures = KeyboardPowerFixtures()
        let first = fixtures.interface()
        let second = try fixtures.modified(["id": 4, "usbDeviceID": 400, "product": "KEYBOARD FIXTURE"])
        let devices = DeviceInfo.group([first, second])
        try #require(devices.count == 2 && devices[0].product != devices[1].product)
        #expect(DeviceDashboard.suffix(for: devices[0], in: devices) == " #1")
        #expect(DeviceDashboard.suffix(for: devices[1], in: devices) == " #2")
    }
}
#endif
