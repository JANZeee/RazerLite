import Foundation
import Testing
@testable import RazerLiteCore

struct BluetoothIdentityTests {
    @Test func acceptsOnlyCompleteAddressesWithConsistentFormatting() throws {
        let first = try #require(BluetoothIdentity("12:aB:34:cd:56:EF"))
        for raw in ["12Ab34Cd56eF", "12-ab-34-cd-56-ef", "12:AB:34:CD:56:EF"] {
            #expect(BluetoothIdentity.normalized(raw) == "12AB34CD56EF")
            #expect(BluetoothIdentity(raw) == first)
        }
        #expect(BluetoothIdentity("12AB34CD56EE") != first)
        #expect(BluetoothIdentity(nil) == nil)
        for raw in ["", "000000000000", "FF:ff:ff:ff:ff:ff", "00-00-00-00-00-00",
                    "1:2ab:34:cd:56:ef", "12-ab:34-cd-56-ef", "12:ab34cd56ef", "12.ab.34.cd.56.ef",
                    "12ab34cd56eg", "12ab34cd56eF ", "12ab34cd56e", "12ab34cd56eＦ"] {
            #expect(BluetoothIdentity.normalized(raw) == nil)
        }
    }

    @Test func identityAffectsLiveEqualityButIsAbsentFromDiagnostics() throws {
        var plain = BluetoothDiscoveryTests().interface()
        plain.isBuiltIn = false
        plain.reportLayout = HIDReportLayout(reports: [.init(kind: .input, reportID: 1, bitCount: 8)])
        var bound = plain
        bound.bluetoothIdentity = BluetoothIdentity("12:ab:34:cd:56:ef")
        #expect(bound != plain)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let persisted = try encoder.encode(bound)
        let baseline = try encoder.encode(plain)
        #expect(persisted == baseline)
        #expect(try JSONDecoder().decode(HIDInterface.self, from: persisted) == plain)
        let export = String(decoding: try DiagnosticSnapshot(interfaces: [bound]).jsonData(), as: UTF8.self)
        #expect(!export.contains("bluetoothIdentity"))
        #expect(!export.contains("12:ab:34:cd:56:ef"))
        #expect(!export.contains("12AB34CD56EF"))
    }

    @MainActor @Test func sameHIDNodeInvalidatesItsGenerationOnlyWhenIdentityChanges() throws {
        let coordinator = DeviceOperationCoordinator()
        var item = BluetoothDiscoveryTests().interface()
        item.bluetoothIdentity = BluetoothIdentity("12:ab:34:cd:56:ef")
        coordinator.reconcile(DeviceInfo.group([item]))
        let ticket = try #require(coordinator.begin(.battery, for: item.groupID))
        item.bluetoothIdentity = BluetoothIdentity("12AB34CD56EF")
        #expect(coordinator.reconcile(DeviceInfo.group([item])).isEmpty)
        #expect(coordinator.isCurrent(ticket))
        item.bluetoothIdentity = BluetoothIdentity("12AB34CD56EE")
        #expect(coordinator.reconcile(DeviceInfo.group([item])) == [item.groupID])
        #expect(!coordinator.isCurrent(ticket))
        coordinator.finish(ticket)
        item.bluetoothIdentity = nil
        #expect(coordinator.reconcile(DeviceInfo.group([item])) == [item.groupID])
    }

    @Test func bluetoothBatteryRequiresOneRecognizedNodeEvenForRazer() {
        for transport in HIDInterface.bluetoothTransports {
            let first = DeviceTests().interface(id: 1, transport: transport)
            let second = DeviceTests().interface(id: 2, transport: transport)
            let separate = DeviceInfo.group([first, second])
            #expect(separate.count == 2)
            #expect(separate.allSatisfy { SystemBatteryService.canRead($0) })
            let mixed = DeviceInfo(id: "mixed", interfaces: [first, second])
            #expect(!SystemBatteryService.canRead(mixed))
            #expect(BluetoothDiscoveryTests().interface(transport: transport).isRazer)
        }
        let unknown = BluetoothDiscoveryTests().interface(transport: "BluetoothOther")
        #expect(!HIDDiscoveryScope.razer.includes(unknown))
        #expect(!SystemBatteryService.canRead(DeviceInfo.group([unknown])[0]))
        let usbVendor = BluetoothDiscoveryTests().interface(vendor: 0x1532, transport: "BluetoothOther")
        #expect(!SystemBatteryService.canRead(DeviceInfo.group([usbVendor])[0]))
    }

    @Test func missingProductHasAConsistentFallback() {
        #expect(HIDPropertyReader.productName(nil) == "未命名 HID 设备")
        #expect(HIDPropertyReader.productName("") == "未命名 HID 设备")
        #expect(HIDPropertyReader.productName("BSK MOBILE") == "BSK MOBILE")
    }
}
