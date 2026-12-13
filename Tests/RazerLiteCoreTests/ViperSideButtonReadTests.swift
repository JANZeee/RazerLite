import Foundation
import Testing
@testable import RazerLiteCore

/// Synthetic node IDs and the observed 00E6 USB interface sizes. No native I/O.
struct ViperSideButtonFixtures {
    func device() -> DeviceInfo {
        func item(_ number: Int, _ page: Int, _ usage: Int, _ input: Int, _ output: Int, _ feature: Int) -> HIDInterface {
            HIDInterface(id: UInt64(10 + number), vendorID: 0x1532, productID: 0x00E6, product: "Razer Viper V4 Pro",
                manufacturer: nil, transport: "USB", locationID: nil, versionNumber: 0x0101, usbDeviceID: 100,
                usbInterfaceNumber: number, usbDeviceRelease: 0x0101, primaryUsagePage: page, primaryUsage: usage,
                usages: [], maxInputReportSize: input, maxOutputReportSize: output, maxFeatureReportSize: feature,
                registryClass: "Fixture", observedDrivers: [], isVirtual: false,
                reportLayout: number == 3 ? .init(reports: [.init(kind: .feature, reportID: 0, bitCount: 720)]) : nil)
        }
        return DeviceInfo.group([item(0, 1, 2, 8, 0, 0), item(1, 1, 6, 16, 2, 1), item(2, 1, 6, 8, 1, 0),
                                 item(3, 12, 1, 0, 0, 90), item(4, 0xFF13, 1, 62, 62, 62)])[0]
    }

    func changed(_ index: Int, _ fields: [String: Any]) throws -> DeviceInfo {
        let original = device()
        var items = original.interfaces
        let data = try JSONEncoder().encode(items[index])
        var values = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        for (field, value) in fields { values[field] = value }
        items[index] = try JSONDecoder().decode(HIDInterface.self, from: JSONSerialization.data(withJSONObject: values))
        return .init(id: original.id, interfaces: items)
    }

    // Independent golden bytes. Source frame numbers in docs/VIPER_SIDE_BUTTONS.md.
    var query4: [UInt8] { padded([0, 7, 0, 0, 0, 10, 2, 0x8C, 1, 4], crc: 0x81) }
    var query5: [UInt8] { padded([0, 8, 0, 0, 0, 10, 2, 0x8C, 1, 5], crc: 0x80) }
    var rear: [UInt8] { padded([2, 7, 0, 0, 0, 10, 2, 0x8C, 1, 4, 0, 1, 1, 4], crc: 0x85) }
    var front: [UInt8] { padded([2, 8, 0, 0, 0, 10, 2, 0x8C, 1, 5, 0, 1, 1, 5], crc: 0x85) }

    private func padded(_ prefix: [UInt8], crc: UInt8) -> [UInt8] {
        prefix + Array(repeating: 0, count: 88 - prefix.count) + [crc, 0]
    }

    func mutate(_ source: [UInt8], _ changes: [Int: UInt8]) -> [UInt8] {
        var copy = source
        for (index, value) in changes { copy[index] = value }
        copy[88] = copy[2..<88].reduce(0, ^)
        return copy
    }
}

struct ViperSideButtonReadTests {
    let fixture = ViperSideButtonFixtures()

    private func service(_ audit: ReclusaReadAudit, replies: [[UInt8]],
                         failsSend: Bool = false, wait: @escaping @Sendable () -> Void = {},
                         matches: @escaping @Sendable (DeviceInfo) -> Bool = { _ in true }) -> ViperSideButtonReadService {
        .init(factory: { interface in
            #expect(interface.id == 13 && interface.usbInterfaceNumber == 3)
            audit.open()
            return ReclusaReadTransport(replies: replies, audit: audit, failsSend: failsSend)
        }, wait: wait, matchesUSBGroup: matches)
    }

    @Test func capturedNormalLayerGETsAndRepeatedBusyRepliesHaveExactBytes() async throws {
        let audit = ReclusaReadAudit()
        let device = fixture.device()
        let busy4 = fixture.mutate(fixture.query4, [0: 1])
        let busy5 = fixture.mutate(fixture.query5, [0: 1])
        let reader = service(audit, replies: [busy4, busy4, busy4, fixture.rear, busy5, busy5, busy5, fixture.front])
        let result = await reader.read(device)
        #expect(result.hasValue && result.issue == nil && result.matches(device))
        #expect(result.interfaceID == 13)
        #expect(result.side4Title == "后退" && result.side5Title == "前进")
        #expect(result.summary == "4 后退 · 5 前进")
        let io = audit.snapshot()
        #expect(io.opens == 1 && io.closes == 1 && io.receives == 8)
        #expect(io.frames == [fixture.query4, fixture.query5])
        let encoded = try JSONEncoder().encode(result)
        #expect(try JSONDecoder().decode(ViperSideButtonReading.self, from: encoded) == result)
        let changed = try fixture.changed(0, ["id": 999])
        #expect(!result.matches(changed))
        var swapped = try fixture.changed(0, ["id": 11]).interfaces
        swapped[1] = try fixture.changed(1, ["id": 10]).interfaces[1]
        #expect(!result.matches(.init(id: device.id, interfaces: swapped)))
        #if DEBUG
        #expect(ViperSideButtonReading.fixture(device).summary == result.summary)
        #endif
    }

    @Test func actionIsReadFromResponseRatherThanInferredFromSelector() async {
        let replies = [fixture.mutate(fixture.rear, [13: 5]), fixture.mutate(fixture.front, [13: 4])]
        let result = await service(ReclusaReadAudit(), replies: replies).read(fixture.device())
        #expect(result.hasValue && result.side4Title == "前进" && result.side5Title == "后退")
    }

    @Test func selectorLayerPaddingMalformedActionsAndStaleBusyStopBeforeSecondGET() async {
        var corrupt = fixture.rear
        corrupt[88] ^= 1
        var inputs = [corrupt, Array(fixture.rear.dropLast()), fixture.front, fixture.query4,
                      fixture.mutate(fixture.query4, [0: 1, 9: 5]),
                      fixture.mutate(fixture.query4, [0: 1, 11: 1])]
        let changes: [[Int: UInt8]] = [
            [1: 8], [2: 1], [4: 1], [5: 9], [5: 11], [6: 4], [7: 0x0C], [8: 2], [9: 5], [10: 1],
            [11: 0, 12: 0], [11: 2, 12: 2, 13: 0, 14: 9], [12: 2], [13: 3], [14: 1], [17: 1], [18: 1], [87: 1], [89: 1]
        ]
        inputs += changes.map { fixture.mutate(fixture.rear, $0) }
        for frame in inputs {
            let audit = ReclusaReadAudit()
            let result = await service(audit, replies: [frame, fixture.front]).read(fixture.device())
            #expect(!result.hasValue && result.summary == nil && result.issue?.field == "side4")
            #expect(result.side4Title == nil && result.side5Title == nil)
            let io = audit.snapshot()
            #expect(io.frames == [fixture.query4] && io.receives == 1 && io.closes == 1)
        }
    }

    @Test func partialResultNeverReportsCompleteSuccess() async {
        let timeout = fixture.mutate(fixture.query5, [0: 4])
        let audit = ReclusaReadAudit()
        let result = await service(audit, replies: [fixture.rear, timeout]).read(fixture.device())
        #expect(!result.hasValue && result.summary == nil)
        #expect(result.side4Title == "后退" && result.side5Title == nil)
        #expect(result.issue?.field == "side5" && result.issue?.kind == .timeout && result.issue?.deviceStatus == 4)
        #expect(audit.snapshot().frames == [fixture.query4, fixture.query5])
        let missing = await service(ReclusaReadAudit(), replies: [fixture.rear]).read(fixture.device())
        #expect(!missing.hasValue && missing.side4Title == nil && missing.issue?.kind == .disconnected)
        let lost = ReclusaReadAudit()
        let disconnected = await service(lost, replies: [fixture.rear, timeout], matches: { _ in
            lost.snapshot().receives < 2
        }).read(fixture.device())
        #expect(disconnected.side4Title == nil && disconnected.issue?.kind == .disconnected)
        let stale = fixture.mutate(timeout, [9: 4])
        let mismatch = await service(ReclusaReadAudit(), replies: [fixture.rear, stale]).read(fixture.device())
        #expect(mismatch.issue?.deviceStatus == nil && mismatch.issue?.kind != .timeout)
    }

    @Test func sendFailureOrExhaustedBusyNeverRetryARequest() async {
        let busy = fixture.mutate(fixture.query4, [0: 1])
        for failsSend in [true, false] {
            let audit = ReclusaReadAudit()
            let reader = service(audit, replies: Array(repeating: busy, count: 16) + [fixture.rear], failsSend: failsSend)
            let result = await reader.read(fixture.device())
            #expect(result.issue?.kind == (failsSend ? .io : .busy))
            let io = audit.snapshot()
            #expect(io.frames == [fixture.query4] && io.receives == (failsSend ? 0 : 16) && io.closes == 1)
        }
    }

    @Test func onlyFullReceiverWithReviewedRevisionAndLayoutCanOpen() async throws {
        let original = fixture.device()
        let mutations: [(Int, [String: Any])] = [
            (0, ["vendorID": 0x004C]), (1, ["productID": 0x00E5]), (0, ["transport": "Bluetooth LE"]),
            (2, ["usbDeviceID": 101]), (4, ["versionNumber": 0x0102]), (1, ["usbDeviceRelease": 0]),
            (3, ["versionNumber": NSNull()]), (1, ["isBuiltIn": true]), (0, ["isVirtual": true]),
            (2, ["id": 13]), (2, ["usbInterfaceNumber": 4]), (3, ["product": "Razer Viper V3 Pro"]),
            (1, ["maxOutputReportSize": 0]), (2, ["maxInputReportSize": 9]), (0, ["primaryUsage": 6]),
            (4, ["primaryUsagePage": 0xFF00]), (3, ["maxFeatureReportSize": 64]), (3, ["reportLayout": NSNull()]),
            (3, ["reportLayout": ["reports": [["kind": "feature", "reportID": 1, "bitCount": 720]]]])
        ]
        var devices = try mutations.map { try fixture.changed($0.0, $0.1) }
        devices.append(.init(id: "usb-999", interfaces: original.interfaces))
        devices.append(.init(id: original.id, interfaces: Array(original.interfaces.dropLast())))
        devices.append(.init(id: original.id, interfaces: original.interfaces + [original.interfaces[4]]))
        let audit = ReclusaReadAudit()
        for device in devices {
            #expect(!ViperSideButtonReadService.canRead(device))
            let result = await service(audit, replies: []).read(device)
            #expect(!result.hasValue && result.issue?.kind == .unavailable && result.interfaceID == nil)
        }
        #expect(audit.snapshot().opens == 0)
    }

    @Test func eachTopologyCheckCanStopTheReadWithoutPublishingStaleActions() async {
        for phase in 0...3 {
            let audit = ReclusaReadAudit()
            let reader = service(audit, replies: [fixture.rear, fixture.front], matches: { _ in
                let io = audit.snapshot()
                return io.opens + io.receives < phase
            })
            let result = await reader.read(fixture.device())
            let io = audit.snapshot()
            #expect(!result.hasValue && result.side4Title == nil && result.side5Title == nil)
            #expect(result.issue?.kind == .disconnected)
            #expect(io.frames.count == max(phase - 1, 0) && io.closes == io.opens)
        }
    }

    @Test func cancellationBeforeOpenOrDuringWaitSuppressesPendingIO() async {
        for phase in 0...2 {
            let scope = HIDReadScope()
            let audit = ReclusaReadAudit()
            if phase == 0 { scope.cancel() }
            let reader = service(audit, replies: [fixture.rear, fixture.front], wait: {
                if audit.snapshot().frames.count == phase { scope.cancel() }
            })
            let result = await HIDReadScope.$current.withValue(scope) { await reader.read(fixture.device()) }
            let io = audit.snapshot()
            #expect(result.issue?.kind == .cancelled && result.side4Title == nil)
            #expect(io.frames.count == phase && io.receives == max(phase - 1, 0) && io.opens == io.closes)
        }
    }
}
