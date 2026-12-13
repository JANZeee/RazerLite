import Foundation
import Testing
@testable import RazerLiteCore

struct ExternalInputTests {
    private func input(_ id: UInt64 = 9, vid: Int? = 0x1234, pid: Int? = 0x00E6,
                       transport: String? = "BluetoothLowEnergy", usb: UInt64? = nil,
                       page: Int = 1, usage: Int = 2, pairs: [HIDUsage] = [],
                       builtIn: Bool? = nil, virtual: Bool = false) -> HIDInterface {
        HIDInterface(id: id, vendorID: vid, productID: pid, product: "Razer Viper V4 Pro", manufacturer: nil,
            transport: transport, locationID: nil, versionNumber: nil, usbDeviceID: usb,
            usbInterfaceNumber: 3, usbDeviceRelease: nil, primaryUsagePage: page, primaryUsage: usage,
            usages: pairs, maxInputReportSize: 0, maxOutputReportSize: 0, maxFeatureReportSize: 90,
            registryClass: "IOHIDUserDevice", observedDrivers: [], isVirtual: virtual, isBuiltIn: builtIn)
    }

    @Test func discoveryScopeIsExplicitAndFiltersNonInputs() {
        let inputs = [input(), input(usage: 6), input(transport: "USB", usb: 22),
                      input(page: 12, usage: 1, pairs: [.init(page: 1, usage: 2)])]
        for item in inputs {
            #expect(!HIDDiscoveryScope.razer.includes(item))
            #expect(HIDDiscoveryScope.includingExternalInputs.includes(item))
        }
        for item in [input(builtIn: true), input(virtual: true), input(transport: "SPI"), input(transport: "USB"),
                     input(transport: "BluetoothOther"), input(transport: "USB", usb: 1, builtIn: true),
                     input(vid: nil), input(vid: 0), input(pid: nil), input(pid: 65536),
                     input(page: 12, usage: 1), input(usage: 5), input(page: 0xFF00)] {
            #expect(HIDDiscoveryScope.all.includes(item))
            #expect(!HIDDiscoveryScope.includingExternalInputs.includes(item))
            #expect(DeviceReadRegistry.backends(for: DeviceInfo.group([item])[0]).isEmpty)
        }
        for razer in [input(vid: 0x1532, page: 0xFF00), input(vid: 0x068E), input(vid: 0x1532, virtual: true)] {
            #expect(HIDDiscoveryScope.razer.includes(razer) && HIDDiscoveryScope.includingExternalInputs.includes(razer))
        }
    }

    @Test(arguments: ["Bluetooth", "BluetoothLowEnergy", "Bluetooth LE", "Bluetooth Low Energy"])
    func otherBluetoothMiceGetSystemMetadataOnly(_ transport: String) throws {
        let device = DeviceInfo.group([input(transport: transport)])[0]
        #expect(!device.isRazer && device.kind == .mouse && device.modelReference == nil)
        #expect(DeviceReadRegistry.backends(for: device) == [.macOSBluetoothBattery])
        #expect(ProfileDeviceTarget(device: device) == nil)
        let assessment = AdapterCatalog.assess(device)
        #expect(assessment.adapterID == AdapterManifestCatalog.externalBluetooth.id)
        #expect(assessment.capabilities.filter(\.routeAvailable).map(\.id) == ["discovery", "battery"])
        #expect(assessment.capability("battery")?.evidence.level == .softwareTested)
        #expect(assessment.capability("battery")?.session.state == .notRead)
        let snapshot = DiagnosticSnapshot(interfaces: device.interfaces)
        #expect(snapshot.mode == "discovery-only; no feature queries requested")
        #expect(snapshot.adapterAssessments?[device.id]?.interfaceMatched == true)
    }

    @Test func usbReceiverWithKnownPIDAndControlShapeNeverInheritsPrivateProtocol() {
        for pid in [0x00E6, 0x02F5, 0x02D2, 0x02D8] {
            let usb = [input(3, pid: pid, transport: "USB", usb: 700, page: 12, usage: 1),
                       input(1, pid: pid, transport: "USB", usb: 700, usage: 6),
                       input(2, pid: pid, transport: "USB", usb: 700)]
            let device = DeviceInfo.group(usb)[0]
            #expect(device.kind == .unknown && device.modelReference == nil)
            #expect(DeviceReadRegistry.backends(for: device).isEmpty)
            #expect(!MouseReadService.canRead(device) && !KeyboardPowerReadService.canRead(device))
            #expect(PollingRateReadService.controlInterface(in: device) == nil)
            #expect(!ReclusaBrightnessReadService.canRead(device) && ProfileDeviceTarget(device: device) == nil)
            #expect(AdapterCatalog.assess(device).capabilities.filter(\.routeAvailable).map(\.id) == ["discovery"])
        }
    }

    @Test func missingTransportDoesNotHideAConflictingUSBIdentity() throws {
        let mouse = MouseReadServiceTests().controlInterface()
        let other = input(4, vid: 0x1532, pid: 0xEEEE, transport: nil, usb: mouse.usbDeviceID)
        let devices = DeviceInfo.group([other, mouse])
        #expect(devices.count == 1)
        let device = try #require(devices.first)
        #expect(DeviceReadRegistry.backends(for: device).isEmpty)
        #expect(ProfileDeviceTarget(device: device) == nil)
    }

    @Test func sharedBluetoothAdapterDoesNotMergePeripheralsOrTransferBattery() {
        let devices = DeviceInfo.group([input(1, usb: 90), input(2, usb: 90)])
        guard devices.count == 2 else { Issue.record("Bluetooth peripherals merged"); return }
        let sample = SystemBatteryReading(deviceID: devices[0].id, interfaceIDs: [1], acquiredAt: .now,
                                          percent: 0, source: .hidRegistry, issue: nil)
        #expect(sample.matches(devices[0]) && !sample.matches(devices[1]))
        #expect(AdapterCatalog.assess(devices[0], systemBattery: sample).capability("battery")?.session.value == "0%")
        #expect(AdapterCatalog.assess(devices[1], systemBattery: sample).capability("battery")?.session.state == .notRead)
        let mixed = DeviceInfo(id: "mixed", interfaces: devices.flatMap(\.interfaces))
        #expect(!SystemBatteryService.canRead(mixed))
    }

    @MainActor @Test func liveScopeChangesPreserveMouseSessionsAndDiscardHiddenBattery() async throws {
        let mouse = MouseReadServiceTests().controlInterface()
        let discovery = ScopeFixture([mouse, input(9, usage: 6)])
        let manager = DeviceManager(discovery: discovery, systemBatteryReader: ScopeBattery())
        manager.start()
        defer { manager.stop() }
        let initial = try #require(manager.batteryTargets.first)
        #expect(manager.devices.count == 1)
        manager.showOtherKeyboardsAndMice(true)
        let other = try #require(manager.devices.first { !$0.isRazer })
        #expect(manager.batteryTargets.contains(initial) && manager.batteryReadouts.isEmpty)
        #expect(other.kind == .keyboard)
        let value = await manager.readBattery(for: other.id)
        #expect(value?.source == .systemCache && value?.percent == 61)
        #expect(manager.batterySummary(for: other)?.percent == 61)
        #expect(!manager.logs.contains { $0.message.contains(other.product) })
        manager.showOtherKeyboardsAndMice(false)
        #expect(manager.batteryTargets == [initial] && manager.batteryReadouts.isEmpty)
        #expect(manager.devices.count == 1)
        manager.showOtherKeyboardsAndMice(true)
        #expect(manager.batterySummary(for: other) == nil)
    }

    #if DEBUG
    @MainActor @Test func mixedDesktopOnlyReadsTheBluetoothMouse() async throws {
        let session = try OfflineScenarioSession()
        await session.load(.mixedBrands)
        let mouse = try #require(session.manager.devices.first { !$0.isRazer })
        let keyboard = try #require(session.manager.devices.first { $0.isRazer })
        #expect(ObservedModelCatalog.lookup(keyboard)?.productID == 0x02D8)
        #expect(session.manager.cardSummary(for: keyboard).controls == nil)
        #expect(session.manager.cardSummary(for: mouse).batteryPercent == 64)
        #expect(session.manager.batteryTargets.map(\.deviceID) == [mouse.id])
        #expect(await session.services.operations.count == 1)
        session.disconnect()
        session.reconnect()
        #expect(session.manager.devices.allSatisfy { session.manager.cardSummary(for: $0).batteryPercent == nil })
        #expect(await session.services.operations.count == 1)
    }
    #endif
}

@MainActor private final class ScopeFixture: ScopedHIDDiscovering {
    var onChange: (([HIDInterface], String) -> Void)?
    var onError: ((String) -> Void)?
    let items: [HIDInterface]
    private var scope = HIDDiscoveryScope.razer
    init(_ items: [HIDInterface]) { self.items = items }
    func setScope(_ scope: HIDDiscoveryScope) { self.scope = scope; refresh() }
    func start() { refresh() }
    func refresh() { onChange?(items.filter { scope.includes($0) }, "fixture") }
    func stop() {}
}

private struct ScopeBattery: SystemBatteryReadingService {
    func read(_ device: DeviceInfo) async -> SystemBatteryReading {
        .init(deviceID: device.id, interfaceIDs: device.interfaces.map(\.id), acquiredAt: .now,
              percent: 61, source: .hidRegistry, issue: nil)
    }
}
