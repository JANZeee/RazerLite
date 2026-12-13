import Foundation
import Testing
@testable import RazerLiteCore

/// Synthetic reports only. No native transport, device enumeration or default USB resolver.
struct HuntsmanBrightnessControlTests {
    private let fixtures = HuntsmanBrightnessFixtures()
    private let frames = ReclusaBrightnessFixtures()

    private func service(_ bus: BrightnessControlBus,
                         matches: @escaping @Sendable (DeviceInfo) -> Bool = { _ in true }) -> HuntsmanBrightnessControlService {
        let expected = fixtures.device()
        return .init(factory: { interface in
            #expect(interface == expected.interfaces[3])
            return try bus.open()
        }, wait: {}, matchesUSBGroup: { device in
            #expect(device == expected)
            return matches(device)
        })
    }

    private func reads(_ raw: UInt8, transaction: UInt8 = 0, region: UInt8 = 5) -> [[UInt8]] {
        [frames.response(0x80, payload: [region, 30, 1, 15, 5], transaction: transaction),
         frames.response(0x84, payload: [1, region, raw], transaction: transaction + 1)]
    }

    private func ack(_ raw: UInt8 = 127, status: UInt8 = 2) -> [UInt8] {
        frames.response(4, payload: [1, 0, raw], status: status, transaction: 2)
    }

    private func prepared() async throws -> KeyboardBrightnessPlan {
        try await service(BrightnessControlBus([reads(114)])).prepare(fixtures.device(), percent: 50)
    }

    @Test func twoReadSessionsOneExactSetThenIndependentReadbackEvenWhenBusy() async throws {
        for percent in [1, 50, 100] {
            let raw = UInt8(percent * 255 / 100)
            let busy = frames.response(0x80, payload: [], status: 1, transaction: 0)
            let bus = BrightnessControlBus([[busy] + reads(114),
                reads(114) + [ack(raw, status: 1), ack(raw)] + reads(raw, transaction: 3),
                reads(114)])
            let control = service(bus)
            let plan = try await control.prepare(fixtures.device(), percent: percent)
            #expect(plan.before.hasValue && plan.before.percent == 45 && plan.before.rawBrightness == 114)
            #expect(plan.afterPercent == percent && plan.afterRaw == raw)
            #expect(plan.huntsmanDevice == fixtures.device())
            #expect(bus.snapshot().frames.map { $0[7] } == [0x80, 0x84])

            let result = await control.apply(plan)
            #expect(result.outcome == .verified && result.attemptedWrite)
            let readback = try #require(result.readback)
            #expect(readback.hasValue && readback.interfaceID == 13 && readback.deviceID == fixtures.device().id)
            #expect(readback.profileID == 1 && readback.regionID == 5)
            #expect(readback.rawBrightness == raw && readback.percent == percent)
            let trace = bus.snapshot()
            try #require(trace.frames.count == 7)
            #expect(trace.opens == 2 && trace.closes == 2)
            #expect(trace.frames.map { $0[1] } == [0, 1, 0, 1, 2, 3, 4])
            #expect(trace.frames.map { $0[7] } == [0x80, 0x84, 0x80, 0x84, 4, 0x80, 0x84])
            var set = [UInt8](repeating: 0, count: 90)
            set.replaceSubrange(0..<11, with: [0, 2, 0, 0, 0, 3, 0x0F, 4, 1, 0, raw])
            set[88] = 0x09 ^ raw
            #expect(trace.frames[4] == set)
            for index in [1, 3, 6] {
                #expect(Array(trace.frames[index][5...10]) == [3, 0x0F, 0x84, 1, 5, 0])
            }
            #expect(await control.apply(plan).outcome == .notSent)
            #expect(bus.snapshot().opens == 2 && bus.snapshot().frames == trace.frames)
        }
    }

    @Test func rejectsInvalidTargetsWrongModelsAndModifiedSiblingsBeforeTransport() async throws {
        let bus = BrightnessControlBus([reads(114)])
        let control = service(bus)
        for percent in [Int.min, -1, 0, 101, Int.max] {
            await #expect(throws: (any Error).self) { try await control.prepare(fixtures.device(), percent: percent) }
        }
        let wrong = [
            frames.device(), try fixtures.modified(["versionNumber": 0x0102], number: 5),
            try fixtures.modified(["usbDeviceID": 999], number: 0), try fixtures.modified(["reportLayout": NSNull()])
        ]
        for device in wrong {
            await #expect(throws: (any Error).self) { try await control.prepare(device, percent: 50) }
        }
        #expect(bus.snapshot().opens == 0 && bus.snapshot().frames.isEmpty)
    }

    @Test func noPlanForSameDisplayedPercentOrUnexpectedRegion() async {
        // Raw 113 and 114 both display as 45%. Encoding 45% would set raw 114.
        let cases: [([[UInt8]], [UInt8])] = [
            (reads(113), [0x80, 0x84]), (reads(114), [0x80, 0x84]),
            (reads(255, region: 6), [0x80]), (reads(255, transaction: 0x80), [0x80])
        ]
        for (replies, expected) in cases {
            let bus = BrightnessControlBus([replies])
            await #expect(throws: (any Error).self) { try await service(bus).prepare(fixtures.device(), percent: 45) }
            #expect(bus.snapshot().frames.map { $0[7] } == expected)
            #expect(bus.snapshot().closes == 1)
        }
    }

    @Test func expiredCancelledOrInconsistentPlansAndWrongServiceNeverOpen() async throws {
        let real = try await prepared()
        func altered(raw: UInt8 = 127, issuedAt: ContinuousClock.Instant = .now,
                     group: DeviceInfo?) -> KeyboardBrightnessPlan {
            .init(deviceID: real.deviceID, deviceName: real.deviceName, before: real.before,
                  afterPercent: 50, afterRaw: raw, interface: real.interface, issuedAt: issuedAt, huntsmanDevice: group)
        }
        let wrong = try fixtures.modified(["usbDeviceRelease": 0x0102], number: 1)
        let bus = BrightnessControlBus([reads(114), reads(114)])
        let cancelled = try await prepared()
        cancelled.invalidate()
        let expired = altered(issuedAt: .now.advanced(by: .seconds(-61)), group: real.huntsmanDevice)
        let legacy = ReclusaBrightnessControlService(factory: { _ in try bus.open() }, wait: {})
        let legacyBus = BrightnessControlBus([[frames.region, frames.brightness(114)]])
        let legacyPlan = try await ReclusaBrightnessControlService(factory: { _ in try legacyBus.open() }, wait: {})
            .prepare(frames.device(), percent: 50)
        for plan in [legacyPlan, cancelled, expired, altered(group: nil), altered(group: wrong),
                     altered(raw: 128, group: real.huntsmanDevice)] {
            let result = await service(bus).apply(plan)
            #expect(result.outcome == .notSent && !result.attemptedWrite && result.readback == nil)
        }
        #expect(await legacy.apply(real).outcome == .notSent)
        #expect(bus.snapshot().opens == 0 && bus.snapshot().frames.isEmpty)
    }

    @Test func changedBaselineOrRevokedPermitDuringRecheckPreventsSet() async throws {
        for raw in [UInt8(113), 114] {
            let bus = BrightnessControlBus([reads(raw)])
            let plan = try await prepared()
            if raw == 114 { bus.setOnSend { frame in if frame[7] == 0x84 { plan.invalidate() } } }
            let result = await service(bus).apply(plan)
            #expect(result.outcome == .notSent && !result.attemptedWrite && result.readback == nil)
            #expect(bus.snapshot().frames.map { $0[7] } == [0x80, 0x84])
            #expect(bus.snapshot().closes == 1)
        }
        let invalid = BrightnessControlBus([reads(114, region: 6)])
        let plan = try await prepared()
        #expect(await service(invalid).apply(plan).outcome == .notSent)
        #expect(invalid.snapshot().frames.map { $0[7] } == [0x80])
    }

    @Test func checksWholeUSBGroupBeforeEachCommandAndStopsOnChange() async throws {
        for limit in 0..<2 {
            let bus = BrightnessControlBus([reads(114)])
            let control = service(bus) { _ in bus.snapshot().frames.count < limit }
            await #expect(throws: (any Error).self) { try await control.prepare(fixtures.device(), percent: 50) }
            #expect(bus.snapshot().frames.count == limit)
            #expect(bus.snapshot().opens == bus.snapshot().closes)
        }
        for limit in 0..<5 {
            let plan = try await prepared()
            let bus = BrightnessControlBus([reads(114) + [ack()] + reads(127, transaction: 3)])
            let control = service(bus) { _ in bus.snapshot().frames.count < limit }
            let result = await control.apply(plan)
            #expect(result.outcome == (limit > 2 ? .uncertain : .notSent))
            #expect(result.attemptedWrite == (limit > 2) && result.readback == nil)
            #expect(bus.snapshot().frames.count == limit)
            #expect(bus.snapshot().opens == bus.snapshot().closes)
        }
    }

    @Test func badStatusEchoChecksumOrTransactionStopsAtOneSet() async throws {
        var invalidCRC = ack()
        invalidCRC[88] ^= 1
        var failures = [invalidCRC, ack(126), ack(status: 3), ack(status: 4), ack(status: 5),
                        frames.response(4, payload: [1, 0, 127], transaction: 0x82),
                        frames.response(0x84, payload: [1, 0, 127], transaction: 2)]
        let invalidPayloads: [[UInt8]] = [[], [1, 0], [1, 0, 127, 0], [1, 5, 127], [0, 0, 127]]
        for payload in invalidPayloads {
            failures.append(frames.response(4, payload: payload, transaction: 2))
        }
        var cases = failures.map { [$0] }
        cases.append([]) // Disconnected after SET.
        cases.append(Array(repeating: ack(status: 1), count: 16) + [ack()] + reads(127, transaction: 3))
        for replies in cases {
            let plan = try await prepared()
            let bus = BrightnessControlBus([reads(114) + replies, reads(114)])
            let control = service(bus)
            let result = await control.apply(plan)
            #expect(result.attemptedWrite && result.outcome == .uncertain && result.readback == nil)
            #expect(await control.apply(plan).outcome == .notSent)
            #expect(bus.snapshot().frames.map { $0[7] } == [0x80, 0x84, 4])
            #expect(bus.snapshot().opens == 1 && bus.snapshot().closes == 1)
        }
    }

    @Test func failedTransferOrUnverifiedReadbackNeverRetriesOrRollsBack() async throws {
        let invalid = [reads(126, transaction: 3), reads(127, transaction: 3, region: 6), reads(127), []]
        var buses = invalid.map { BrightnessControlBus([reads(114) + [ack()] + $0]) }
        buses.append(BrightnessControlBus([reads(114)], failSetting: true))
        for bus in buses {
            let plan = try await prepared()
            let result = await service(bus).apply(plan)
            #expect(result.attemptedWrite && result.outcome == .uncertain && result.readback == nil)
            let trace = bus.snapshot()
            #expect(trace.frames.filter { $0[7] == 4 }.count == 1 && trace.opens == 1 && trace.closes == 1)
        }
    }
}
