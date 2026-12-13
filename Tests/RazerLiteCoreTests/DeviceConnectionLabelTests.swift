import Foundation
import Testing
@testable import RazerLiteCore

struct DeviceConnectionLabelTests {
    private func mouse(vendor: Int = 0x1532, name: String = "Razer Viper V4 Pro", transport: String = "USB",
                       version: Int = 0x0101, release: Int = 0x0101, virtual: Bool = false,
                       report: Int = 0, builtIn: Bool = false) -> DeviceInfo {
        let interface = HIDInterface(id: 42, vendorID: vendor, productID: 0x00E6, product: name, manufacturer: nil,
            transport: transport, locationID: nil, versionNumber: version, usbDeviceID: 101,
            usbInterfaceNumber: 3, usbDeviceRelease: release, primaryUsagePage: 12, primaryUsage: 1, usages: [],
            maxInputReportSize: 0, maxOutputReportSize: 0, maxFeatureReportSize: 90, registryClass: "Fixture",
            observedDrivers: [], isVirtual: virtual, isBuiltIn: builtIn,
            reportLayout: .init(reports: [.init(kind: .feature, reportID: report, bitCount: 720)]))
        return DeviceInfo.group([interface])[0]
    }

    @Test func receiverRequiresReviewedIdentityVersionAndInterfaceLayout() {
        let valid = mouse()
        #expect(valid.isKnownUSBReceiver && valid.connectionLabel == "USB 接收器")
        for item in [mouse(vendor: 0x1234), mouse(name: "Unknown mouse"), mouse(version: 0x0102),
                     mouse(release: 0x0102), mouse(report: 2), mouse(builtIn: true),
                     HuntsmanBrightnessFixtures().device(), ReclusaBrightnessFixtures().device()] {
            #expect(!item.isKnownUSBReceiver && item.connectionLabel == "USB")
        }
        let duplicate = DeviceInfo(id: valid.id, interfaces: valid.interfaces + valid.interfaces)
        #expect(!duplicate.isKnownUSBReceiver && duplicate.connectionLabel == "USB")
        #expect(mouse(transport: "I2C").connectionLabel == "I2C")
    }

    @Test func virtualAndBluetoothTransportsNeverInheritAReceiverLabel() {
        let success = CapabilitySession(.succeeded, detail: "fixture")
        let virtual = mouse(virtual: true)
        #expect(!virtual.isKnownUSBReceiver && virtual.connectionLabel == "虚拟 HID")
        #expect(virtual.batteryTitle(session: success, percent: 50) == nil)
        for transport in HIDInterface.bluetoothTransports {
            let bluetooth = mouse(transport: transport)
            #expect(!bluetooth.isKnownUSBReceiver && bluetooth.connectionLabel == "蓝牙")
            #expect(bluetooth.batteryTitle(session: success, percent: 0) == "缓存 0%")
        }
    }

    @Test func failedBatteryNeverLabelsTheWholeDeviceOrReusesAnOldValue() {
        let receiver = mouse()
        let previous = CapabilitySample(value: "80%", at: .now, source: "fixture")
        for kind in ReadFailureKind.allCases {
            let failed = CapabilitySession(.failed, failureKind: kind, detail: "fixture", previous: previous)
            let title = receiver.batteryTitle(session: failed, percent: 80)
            #expect(title?.contains("电量") == true)
            #expect(title?.contains("%") == false && title?.contains("已断开") == false)
            if kind == .timeout { #expect(title == "电量读取超时") }
        }
        let success = CapabilitySession(.succeeded, detail: "fixture")
        #expect(receiver.batteryTitle(session: success, percent: 0) == "0%")
        #expect(receiver.batteryTitle(session: success, percent: 101) == "电量未取得")
        #expect(receiver.batteryTitle(session: .init(.notRead, detail: ""), percent: 15) == nil)
        #expect(receiver.batteryTitle(session: .init(.reading, detail: ""), percent: 15) == "电量读取中…")
        #expect(receiver.batteryTitle(session: .init(.cancelled, detail: ""), percent: 15) == "电量读取已取消")
        #expect(receiver.batteryTitle(session: .init(.suspended, detail: ""), percent: 15) == nil)
    }

    #if DEBUG
    @MainActor @Test func passiveLabelsForBothReceiversSurviveAFieldTimeout() async throws {
        let session = try OfflineScenarioSession()
        defer { session.manager.stop() }
        await session.load(.desktop)
        let devices = session.manager.physicalDevices
        try #require(devices.count == 2)
        let before = await session.services.operations
        for device in devices {
            let card = session.manager.cardSummary(for: device)
            #expect(device.connectionLabel == "USB 接收器")
            #expect(device.batteryTitle(session: card.battery, percent: card.batteryPercent)?.contains("%") == true)
        }
        #expect(await session.services.operations == before)
        _ = await session.simulateBatteryTimeouts()
        let after = await session.services.operations
        for device in devices {
            let card = session.manager.cardSummary(for: device)
            #expect(device.connectionLabel == "USB 接收器" && card.battery?.previous != nil)
            #expect(device.batteryTitle(session: card.battery, percent: card.batteryPercent) == "电量读取超时")
            #expect(card.primary?.value != nil && card.batteryPercent == nil)
        }
        #expect(await session.services.operations == after)
    }
    #endif
}
