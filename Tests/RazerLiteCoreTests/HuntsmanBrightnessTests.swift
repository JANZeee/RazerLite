import Foundation
import Testing
@testable import RazerLiteCore

/// Synthetic HID layout and frames. The observed raw value is a regression input, not a packet capture.
struct HuntsmanBrightnessFixtures {
    func device() -> DeviceInfo {
        func interface(_ number: Int, _ page: Int, _ usage: Int, input: Int = 8, output: Int = 0) -> HIDInterface {
            .init(id: UInt64(number + 10), vendorID: 0x1532, productID: 0x02D8,
                  product: "Razer Huntsman Signature Edition", manufacturer: "Fixture", transport: "USB",
                  locationID: nil, versionNumber: 0x0101, usbDeviceID: 100, usbInterfaceNumber: number,
                  usbDeviceRelease: 0x0101, primaryUsagePage: page, primaryUsage: usage, usages: [],
                  maxInputReportSize: input, maxOutputReportSize: output, maxFeatureReportSize: number == 3 ? 90 : (number == 1 ? 1 : 0),
                  registryClass: "Fixture", observedDrivers: [], isVirtual: false,
                  reportLayout: number == 3 ? .init(reports: [.init(kind: .feature, reportID: 0, bitCount: 720)]) : nil)
        }
        return DeviceInfo(id: "usb-100", interfaces: [
            interface(0, 1, 6, output: 1), interface(1, 1, 6, input: 48, output: 2), interface(2, 1, 2),
            interface(3, 0x0C, 1, input: 0), interface(5, 0xFF00, 0, input: 64, output: 64)
        ])
    }

    func modified(_ fields: [String: Any], number: Int = 3) throws -> DeviceInfo {
        let original = device()
        var interfaces = original.interfaces
        let index = try #require(interfaces.firstIndex { $0.usbInterfaceNumber == number })
        let data = try JSONEncoder().encode(interfaces[index])
        var object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        for (key, value) in fields { object[key] = value }
        interfaces[index] = try JSONDecoder().decode(HIDInterface.self, from: JSONSerialization.data(withJSONObject: object))
        return .init(id: original.id, interfaces: interfaces)
    }
}

struct HuntsmanBrightnessTests {
    private let fixtures = HuntsmanBrightnessFixtures()
    private let frames = ReclusaBrightnessFixtures()
    private var region: [UInt8] { frames.response(0x80, payload: [5, 30, 1, 15, 5], transaction: 0) }

    private func service(_ audit: ReclusaReadAudit, replies: [[UInt8]]) -> KeyboardBrightnessReadService {
        .init(factory: { interface in
            #expect(interface.id == 13 && interface.usbInterfaceNumber == 3)
            audit.open()
            return ReclusaReadTransport(replies: replies, audit: audit, failsSend: false)
        }, wait: {})
    }

    @Test func discoveryManualLightingAndLocalProfilesAreAvailable() async {
        let device = fixtures.device()
        #expect(KeyboardBrightnessReadService.canRead(device))
        #expect(!ReclusaBrightnessReadService.canRead(device))
        #expect(!ReclusaBrightnessControlService.canControl(device))
        #expect(!PollingRateControlService.canControl(device))
        #expect(DeviceReadRegistry.backends(for: device).isEmpty)
        #expect(ProfileDeviceTarget(device: device) == .huntsmanSignatureUSB)
        let assessment = AdapterCatalog.assess(device)
        #expect(assessment.interfaceMatched)
        #expect(assessment.capabilities.filter(\.routeAvailable).map(\.id) == ["discovery", "brightness", "effect", "localProfiles"])
        #expect(assessment.capability("brightness")?.evidence.level == .hardwareValidated)
        #expect(assessment.capability("brightness")?.session.state == .notRead)
        #expect(assessment.capability("brightness")?.session.value == nil)
        #expect(assessment.capability("brightness")?.session.previous == nil)

        // Calling the old model-specific entry point directly cannot initiate a query either.
        let legacy = ReclusaBrightnessReadService(factory: { _ in
            Issue.record("Reclusa transport opened for Huntsman")
            throw DeviceQueryError.deviceChanged
        })
        let result = await legacy.read(device)
        #expect(!result.hasValue)
    }

    @Test func observedBrightnessEnablesOnlyReviewAndRejectsUnrelatedResults() async throws {
        let device = fixtures.device()
        let audit = ReclusaReadAudit()
        let response = frames.response(0x84, payload: [1, 5, 114], transaction: 1)
        let reading = await service(audit, replies: [region, response]).read(device)
        #expect(reading.hasValue && reading.profileID == 1 && reading.regionID == 5)
        #expect(reading.rawBrightness == 114 && reading.percent == 45)
        #expect(audit.snapshot().frames.map { $0[7] } == [0x80, 0x84])

        let unrelatedWrite = KeyboardBrightnessWriteResult(deviceID: device.id, interfaceID: 13, completedAt: .now,
            outcome: .verified, attemptedWrite: true, readback: reading, message: "fixture")
        let assessment = AdapterCatalog.assess(device, keyboardBrightness: reading, brightnessWrite: unrelatedWrite, simulation: true)
        let session = try #require(assessment.capability("brightness")?.session)
        #expect(session.state == .succeeded && session.value == "45%")
        #expect(session.source?.contains("模拟") == true)
        let write = try #require(assessment.capability("brightnessWrite"))
        #expect(write.implementation == .implemented && write.evidence.level == .simulationTested)
        #expect(write.routeAvailable && write.session.state == .notRequested)
        #expect(assessment.capabilities.filter(\.routeAvailable).map(\.id) == ["discovery", "brightness", "brightnessWrite", "effect", "localProfiles"])
    }

    @Test func historicalReadingNeverFillsFailedQueryOrDifferentRevision() async throws {
        let device = fixtures.device()
        let error = frames.response(0x80, payload: [], status: 5, transaction: 0)
        let failure = await service(ReclusaReadAudit(), replies: [error]).read(device)
        let failed = AdapterCatalog.assess(device, keyboardBrightness: failure, simulation: true)
        let session = try #require(failed.capability("brightness")?.session)
        #expect(session.state == .failed && session.value == nil && session.previous == nil)

        let response = frames.response(0x84, payload: [1, 5, 114], transaction: 1)
        let previous = await service(ReclusaReadAudit(), replies: [region, response]).read(device)
        let other = try fixtures.modified(["versionNumber": 0x0102])
        let unmatched = AdapterCatalog.assess(other, keyboardBrightness: previous, simulation: true)
        let read = try #require(unmatched.capability("brightness"))
        #expect(read.evidence.level == .hardwareValidated && !read.routeAvailable)
        #expect(read.session.state == .unavailable && read.session.value == nil)
        #expect(unmatched.capabilities.filter(\.routeAvailable).map(\.id) == ["discovery"])
    }

    @Test func exactCompositeIdentityRevisionAndDescriptorAreRequiredBeforeOpening() async throws {
        let changes: [[String: Any]] = [
            ["vendorID": 0x068E], ["productID": 0x02D9], ["productID": 0x02F5], ["product": "Razer Huntsman V3 Pro"],
            ["transport": "Bluetooth"], ["isVirtual": true], ["isBuiltIn": true],
            ["usbDeviceID": NSNull()], ["usbDeviceID": 101], ["usbInterfaceNumber": 4],
            ["versionNumber": NSNull()], ["usbDeviceRelease": NSNull()],
            ["versionNumber": 0x0102], ["usbDeviceRelease": 0x0102],
            ["primaryUsagePage": 1], ["primaryUsage": 2], ["maxInputReportSize": 1],
            ["maxOutputReportSize": 1], ["maxFeatureReportSize": 89], ["reportLayout": NSNull()]
        ]
        var rejected = try changes.map { try fixtures.modified($0) }
        let siblings: [(Int, [String: Any])] = [
            (0, ["id": 0]), (0, ["maxOutputReportSize": 0]), (1, ["maxInputReportSize": 8]),
            (1, ["maxFeatureReportSize": 0]), (2, ["maxOutputReportSize": 1]), (5, ["maxFeatureReportSize": 64]),
            (0, ["primaryUsage": 2]), (0, ["id": 13]), (0, ["versionNumber": NSNull()]),
            (1, ["usbInterfaceNumber": 0]), (1, ["usages": [["page": 0x59, "usage": 1]]]),
            (2, ["primaryUsage": 6]), (2, ["usbDeviceRelease": 0x0100]),
            (2, ["usbDeviceID": 101]), (5, ["primaryUsagePage": 0xFF01]), (5, ["primaryUsage": 1]),
            (5, ["maxInputReportSize": 63]), (5, ["maxOutputReportSize": 63])
        ]
        for (number, fields) in siblings { rejected.append(try fixtures.modified(fields, number: number)) }
        let source = fixtures.device()
        for number in [0, 1, 2, 3, 5] {
            rejected.append(.init(id: source.id, interfaces: source.interfaces.filter { $0.usbInterfaceNumber != number }))
        }
        rejected.append(.init(id: source.id, interfaces: source.interfaces + [source.interfaces[3]]))
        let feature = HIDReportLayout.Report(kind: .feature, reportID: 0, bitCount: 720)
        let layouts: [[HIDReportLayout.Report]] = [
            [], [.init(kind: .feature, reportID: 1, bitCount: 720)],
            [.init(kind: .feature, reportID: 0, bitCount: 719)],
            [.init(kind: .input, reportID: 0, bitCount: 720)],
            [feature, .init(kind: .output, reportID: 0, bitCount: 8)]
        ]
        for reports in layouts {
            var interfaces = source.interfaces
            interfaces[3].reportLayout = .init(reports: reports)
            rejected.append(.init(id: source.id, interfaces: interfaces))
        }
        let audit = ReclusaReadAudit()
        for device in rejected {
            #expect(!KeyboardBrightnessReadService.canRead(device))
            #expect(AdapterManifestCatalog.huntsman.controlInterface(in: device) == nil)
            let result = await service(audit, replies: []).read(device)
            #expect(!result.hasValue && result.issue != nil && result.percent == nil)
        }
        #expect(audit.snapshot().opens == 0)
    }

    @Test func queuedReadRevalidatesAllInterfacesBeforeEachQuery() async {
        for changedAfterFirst in [false, true] {
            let audit = ReclusaReadAudit()
            let response = region
            let reader = KeyboardBrightnessReadService(factory: { _ in
                audit.open()
                return ReclusaReadTransport(replies: [response], audit: audit, failsSend: false)
            }, wait: {}, matchesUSBGroup: { _ in
                changedAfterFirst && audit.snapshot().receives == 0
            })
            let result = await reader.read(fixtures.device())
            #expect(!result.hasValue && result.issue?.kind == .disconnected)
            let trace = audit.snapshot()
            #expect(trace.frames.count == (changedAfterFirst ? 1 : 0))
            #expect(trace.opens == trace.closes && trace.opens == trace.frames.count)
        }
    }

    @Test func onlyTwoExactQueriesEvenWhenBusy() async {
        var regions = [UInt8](repeating: 0, count: 90)
        regions.replaceSubrange(0..<8, with: [0, 0, 0, 0, 0, 0x50, 0x0F, 0x80])
        regions[88] = 0xDF
        var brightness = [UInt8](repeating: 0, count: 90)
        brightness.replaceSubrange(0..<11, with: [0, 1, 0, 0, 0, 3, 0x0F, 0x84, 1, 5, 0])
        brightness[88] = 0x8C
        for (raw, percent) in [(UInt8(0), 0), (127, 50), (128, 51), (255, 100)] {
            let audit = ReclusaReadAudit()
            let replies = [
                frames.response(0x80, payload: [], status: 1, transaction: 0), region,
                frames.response(0x84, payload: [], status: 1, transaction: 1),
                frames.response(0x84, payload: [1, 5, raw], transaction: 1)
            ]
            let result = await service(audit, replies: replies).read(fixtures.device())
            #expect(result.hasValue && result.interfaceID == 13 && result.issue == nil)
            #expect(result.profileID == 1 && result.regionID == 5 && result.rawBrightness == raw && result.percent == percent)
            let snapshot = audit.snapshot()
            #expect(snapshot.frames == [regions, brightness])
            #expect(snapshot.opens == 1 && snapshot.closes == 1 && snapshot.receives == 4)
        }
    }

    @Test func onlyOneBacklightRegionAllowsSecondCommand() async {
        let payloads: [[UInt8]] = [[], [5], [0, 30, 1, 15, 5], [6, 30, 1, 15, 5],
                                  [5, 30, 1, 15, 5, 6, 30, 1, 15, 5]]
        var corrupt = region
        corrupt[88] ^= 1
        let replies = payloads.map { frames.response(0x80, payload: $0, transaction: 0) }
            + [frames.region, corrupt, frames.response(0x80, payload: [], status: 5, transaction: 0)]
        for reply in replies {
            let audit = ReclusaReadAudit()
            let result = await service(audit, replies: [reply]).read(fixtures.device())
            #expect(!result.hasValue && result.issue != nil && result.rawBrightness == nil && result.percent == nil)
            #expect(audit.snapshot().frames.map { $0[7] } == [0x80])
            #expect(audit.snapshot().closes == 1)
        }
    }

    @Test func malformedEchoWrongTransactionOrBusyLimitNeverPublishesAValue() async {
        let payloads: [[UInt8]] = [[1, 5], [2, 5, 100], [1, 6, 100], [1, 5, 100, 0]]
        let busy = frames.response(0x84, payload: [], status: 1, transaction: 1)
        var replies = payloads.map { [region, frames.response(0x84, payload: $0, transaction: 1)] }
        replies.append([region, frames.brightness(100)])
        replies.append([region] + Array(repeating: busy, count: 16))
        for response in replies {
            let audit = ReclusaReadAudit()
            let result = await service(audit, replies: response).read(fixtures.device())
            #expect(!result.hasValue && result.issue != nil && result.percent == nil && result.rawBrightness == nil)
            #expect(audit.snapshot().frames.count == 2 && audit.snapshot().closes == 1)
            #expect(audit.snapshot().receives == response.count)
            if response.count == 17 { #expect(result.issue?.kind == .busy) }
        }
    }

    #if DEBUG
    @MainActor @Test func mixedDesktopRequiresManualReadAndDropsBrightnessOnDisconnect() async throws {
        let session = try OfflineScenarioSession()
        await session.load(.mixedBrands)
        let manager = session.manager
        let keyboard = try #require(manager.devices.first { $0.isRazer })
        let previous = await session.services.operations
        #expect(previous.count == 1 && manager.keyboardBrightnessReadouts.isEmpty)
        #expect(manager.cardSummary(for: keyboard).primary?.state == .notRead)
        #expect(!manager.canAdjustLiveBrightness(for: keyboard.id))
        manager.setKeyboardBrightness(for: keyboard.id, percent: 40)
        await manager.prepareBrightnessChange(for: keyboard.id, percent: 40)
        #expect(manager.pendingBrightnessChanges.isEmpty && manager.liveBrightnessTargets.isEmpty)
        await manager.readKeyboardBrightness(for: keyboard.id)
        #expect(manager.keyboardBrightnessReadouts[keyboard.id]?.percent == 60)
        #expect(manager.cardSummary(for: keyboard).primary?.state == .succeeded)
        #expect(manager.cardSummary(for: keyboard).controls == nil)
        #expect(manager.profileDestination(for: keyboard) != nil)
        await manager.preparePollingChange(for: keyboard.id, hertz: 500)
        await manager.prepareBrightnessChange(for: keyboard.id, percent: 40)
        #expect(manager.pendingPollingChanges.isEmpty && manager.pendingBrightnessChanges.isEmpty)
        #expect(!manager.canAdjustLiveBrightness(for: keyboard.id))
        session.disconnect()
        session.reconnect()
        #expect(manager.keyboardBrightnessReadouts.isEmpty)
        #expect(await session.services.operations == previous + ["brightness:\(keyboard.id)"])
    }
    #endif
}
