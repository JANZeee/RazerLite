import Foundation
import Testing
@testable import RazerLiteCore

/// All transports in this suite are in-memory recordings. No native HID factory.
struct HuntsmanEffectControlTests {
    private let device = HuntsmanBrightnessFixtures().device()
    private let frames = ReclusaBrightnessFixtures()
    private let prior: [UInt8] = [1, 5, 1, 0, 0, 1, 255, 193, 130]
    private let supported: [UInt8] = [0, 1, 2, 3, 4, 5, 7, 6, 12, 15]
    private let color = LightingRGB(red: 7, green: 11, blue: 13)

    private func plan(_ target: HuntsmanEffect, expired: Bool = false) -> HuntsmanEffectPlan {
        let before = HuntsmanEffectReading(deviceID: device.id, interfaceID: 13, readAt: .now,
            profileID: 1, regionID: 5, regionFormat: 3, supported: supported,
            effect: .solid(.init(red: 255, green: 193, blue: 130)), issue: nil)
        return .init(device: device, connection: UUID(), before: before, target: target,
                     issuedAt: .now.advanced(by: .seconds(expired ? -61 : 0)))
    }

    private func reads(_ start: UInt8, _ payload: [UInt8]) -> [[UInt8]] {
        [frames.response(0x80, payload: [5, 30, 3, 15, 5], transaction: start),
         frames.response(0x81, payload: [5] + supported, transaction: start + 1),
         frames.response(0x82, payload: payload, transaction: start + 2)]
    }

    private func service(_ audit: ReclusaReadAudit, _ replies: [[UInt8]],
                         wait: @escaping @Sendable () -> Void = {},
                         matches: @escaping @Sendable (DeviceInfo) -> Bool = { _ in true }) -> HuntsmanEffectReadService {
        .init(factory: { interface in
            #expect(interface.id == 13)
            audit.open()
            return ReclusaReadTransport(replies: replies, audit: audit, failsSend: false)
        }, wait: wait, matchesUSBGroup: matches)
    }

    @Test func onlyReviewedPresetsSendOneSettingAndRequireIndependentReadback() async throws {
        let cases: [(HuntsmanEffect, [UInt8])] = [
            (.solid(color), [1, 5, 1, 0, 0, 1, 7, 11, 13]),
            (.breathing(color), [1, 5, 2, 1, 0, 1, 7, 11, 13]),
            (.spectrum, [1, 5, 3, 0, 0, 0]),
            (.wave(left: true), [1, 5, 4, 1, 40, 0]),
            (.wave(left: false), [1, 5, 4, 2, 40, 0])
        ]
        for (target, payload) in cases {
            let pending = plan(target)
            let audit = ReclusaReadAudit()
            let ack = frames.response(2, payload: payload, transaction: 3)
            let controller = service(audit, reads(0, prior) + [ack] + reads(4, payload))
            let result = await controller.apply(pending)
            #expect(result.outcome == .verified && result.readback?.effect == target && result.matches(device))
            let trace = audit.snapshot()
            #expect(trace.frames.map { $0[7] } == [0x80, 0x81, 0x82, 2, 0x80, 0x81, 0x82])
            #expect(trace.frames.map { $0[1] } == [0, 1, 2, 3, 4, 5, 6])
            let request = try #require(trace.frames.first(where: { $0[7] == 2 }))
            #expect(request == frames.response(2, payload: payload, status: 0, transaction: 3))
            #expect(trace.opens == 1 && trace.closes == 1 && trace.receives == 7)
            let replay = await controller.apply(pending)
            #expect(replay.outcome == .notSent && audit.snapshot().opens == 1)
        }
    }

    @Test func noOpUnknownFlagsCountDirectionSpeedAndExpiredPlanNeverOpen() async {
        let audit = ReclusaReadAudit()
        let controller = service(audit, [])
        for effect in [
            HuntsmanEffect(id: 2, flags: 0, rate: 0, colors: [color]),
            .init(id: 1, flags: 0, rate: 0, colors: []),
            .init(id: 2, flags: 1, rate: 0, colors: [color, color]),
            .init(id: 3, flags: 0, rate: 0, colors: [color]),
            .init(id: 4, flags: 3, rate: 40, colors: []),
            .init(id: 4, flags: 1, rate: 41, colors: []),
            .init(id: 15, flags: 0, rate: 0, colors: [])
        ] {
            #expect(throws: DeviceQueryError.self) { try HuntsmanEffectProtocol.setRequest(effect) }
            let result = await controller.apply(plan(effect))
            #expect(result.outcome == .notSent)
        }
        let same = await controller.apply(plan(.solid(.init(red: 255, green: 193, blue: 130))))
        let expired = await controller.apply(plan(.spectrum, expired: true))
        #expect(expired.outcome == .notSent && same.outcome == .notSent && audit.snapshot().opens == 0)
    }

    @Test func changedPreflightCapabilityBaselineFormatOrRevokedPermitStopBeforeSet() async {
        let original = reads(0, prior)
        for idx in 0...4 {
            let audit = ReclusaReadAudit()
            let pending = plan(.spectrum)
            var replies = original
            switch idx {
            case 0: replies[0] = frames.response(0x80, payload: [5, 30, 4, 15, 5], transaction: 0)
            case 1: replies[1] = frames.response(0x81, payload: [5, 1, 3], transaction: 1)
            case 2: replies[2] = frames.response(0x82, payload: [1, 5, 1, 0, 0, 1, 255, 193, 131], transaction: 2)
            default: break
            }
            let number = idx
            let controller = service(audit, replies, wait: {
                if number == 3 && audit.snapshot().frames.count == 3 { pending.invalidate() }
            }, matches: { _ in number != 4 || audit.snapshot().receives < 3 })
            let result = await controller.apply(pending)
            #expect(result.outcome == .notSent && !pending.isUsable)
            #expect(audit.snapshot().frames.allSatisfy { $0[7] >= 0x80 })
        }
    }

    @Test func busyAckOnlyReceivesAgainAndInvalidEvidenceNeverResendsOrRestores() async {
        let payload: [UInt8] = [1, 5, 3, 0, 0, 0]
        let good = frames.response(2, payload: payload, transaction: 3)
        let busy = frames.response(2, payload: payload, status: 1, transaction: 3)
        var checksum = good
        checksum[88] ^= 1
        let bad: [[[UInt8]]] = [
            [], [checksum], [frames.response(2, payload: payload, transaction: 4)],
            [frames.response(2, payload: [], transaction: 3)], [frames.response(2, payload: prior, transaction: 3)],
            [frames.response(2, payload: payload, status: 4, transaction: 3)], Array(repeating: busy, count: 16),
            [good] + reads(4, prior), [good] + reads(4, [1, 5, 3, 0, 1, 0])
        ]
        for tail in bad {
            let audit = ReclusaReadAudit()
            let result = await service(audit, reads(0, prior) + tail).apply(plan(.spectrum))
            #expect(result.outcome == .uncertain && result.readback == nil)
            let trace = audit.snapshot()
            #expect(trace.frames.filter { $0[7] < 128 }.count == 1 && trace.closes == 1)
            #expect(trace.frames.count == (tail.first == good ? 7 : 4))
        }
        let audit = ReclusaReadAudit()
        let result = await service(audit, reads(0, prior) + [busy, good] + reads(4, payload)).apply(plan(.spectrum))
        #expect(result.outcome == .verified && audit.snapshot().frames.count == 7 && audit.snapshot().receives == 8)
    }
}
