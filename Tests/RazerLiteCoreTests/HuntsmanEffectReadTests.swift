import Foundation
import Testing
@testable import RazerLiteCore

/// Synthetic device and replies only. The advertised IDs are test data.
struct HuntsmanEffectReadTests {
    private let fixtures = HuntsmanBrightnessFixtures()
    private let frames = ReclusaBrightnessFixtures()
    private var region: [UInt8] { frames.response(0x80, payload: [5, 30, 3, 15, 5], transaction: 0) }
    private var advertised: [UInt8] { [4, 0, 2, 0xEF, 1] }
    private var supported: [UInt8] { frames.response(0x81, payload: [5] + advertised, transaction: 1) }
    private func configured(_ payload: [UInt8]) -> [UInt8] {
        frames.response(0x82, payload: payload, transaction: 2)
    }
    private var replies: [[UInt8]] { [region, supported, configured([1, 5, 1, 0, 0, 1, 0, 0xAA, 0xFF])] }

    private func service(_ audit: ReclusaReadAudit, _ responses: [[UInt8]], failsSend: Bool = false,
                         wait: @escaping @Sendable () -> Void = {},
                         matches: @escaping @Sendable (DeviceInfo) -> Bool = { _ in true }) -> HuntsmanEffectReadService {
        .init(factory: { interface in
            #expect(interface.id == 13 && interface.usbInterfaceNumber == 3)
            audit.open()
            return ReclusaReadTransport(replies: responses, audit: audit, failsSend: failsSend)
        }, wait: wait, matchesUSBGroup: matches)
    }

    @Test func readsExactlyThreeReviewedFramesInOneSession() async throws {
        let device = fixtures.device()
        let audit = ReclusaReadAudit()
        #expect(HuntsmanEffectReadService.canRead(device))
        let reading = await service(audit, replies).read(device)
        #expect(reading.hasValue && reading.issue == nil && reading.matches(device))
        #expect(reading.deviceID == device.id && reading.interfaceID == 13)
        #expect(reading.profileID == 1 && reading.regionID == 5 && reading.regionFormat == 3)
        #expect(reading.supported == advertised)
        let effect = try #require(reading.effect)
        #expect(effect.id == 1 && effect.flags == 0 && effect.rate == 0)
        #expect(effect.colors.map(\.hex) == ["#00AAFF"])

        // Independent full reports, including the declared 80-byte payload, trailing zeros and XOR.
        func request(_ prefix: [UInt8], _ checksum: UInt8) -> [UInt8] {
            prefix + Array(repeating: 0, count: 88 - prefix.count) + [checksum, 0]
        }
        let expected = [
            request([0, 0, 0, 0, 0, 80, 0x0F, 0x80], 0xDF),
            request([0, 1, 0, 0, 0, 80, 0x0F, 0x81, 5], 0xDB),
            request([0, 2, 0, 0, 0, 80, 0x0F, 0x82, 1, 5], 0xD9)
        ]
        let snapshot = audit.snapshot()
        #expect(snapshot.frames == expected)
        #expect(snapshot.opens == 1 && snapshot.receives == 3 && snapshot.closes == 1)
        let replaced = try fixtures.modified(["id": 999])
        #expect(!reading.matches(replaced))
    }

    @Test func unknownConfiguredIDRemainsIndependentOfFirmwareList() async throws {
        let payload: [UInt8] = [1, 5, 0xFE, 7, 9, 2, 255, 0, 1, 2, 0, 3]
        let padded = payload + Array(repeating: 0, count: 80 - payload.count)
        let result = await service(ReclusaReadAudit(), [region, supported, configured(padded)]).read(fixtures.device())
        #expect(result.hasValue && result.supported == advertised)
        let effect = try #require(result.effect)
        #expect(effect.id == 0xFE && effect.flags == 7 && effect.rate == 9)
        #expect(effect.title.contains("0xFE"))
        #expect(effect.colors.map(\.hex) == ["#FF0001", "#020003"])
    }

    @Test func declaredColorCountControlsDecodingIncludingBlackAndZeroColors() throws {
        let wave = try HuntsmanEffectProtocol.effect([1, 5, 4, 1, 2, 0, 0, 0, 0])
        #expect(wave.id == 4 && wave.flags == 1 && wave.rate == 2 && wave.colors.isEmpty)
        let black = try HuntsmanEffectProtocol.effect([1, 5, 1, 0, 0, 1, 0, 0, 0])
        #expect(black.colors.map(\.hex) == ["#000000"])
        let maximum: [UInt8] = [1, 5, 0xFE, 0, 0, 24] + Array(repeating: 0, count: 74)
        #expect(try HuntsmanEffectProtocol.effect(maximum).colors.count == 24)
    }

    @Test func invalidRegionOrListStopsBeforeNextRequest() async {
        let badRegions: [[UInt8]] = [[], [5], [5, 30, 4, 15, 5], [6, 30, 1, 15, 5], [5, 30, 1, 15, 5, 5, 30, 1, 15, 5]]
        let badLists: [[UInt8]] = [[], [5], [6, 1], [5, 1, 2, 1], [5, 0, 0]]
        let cases = badRegions.map { [frames.response(0x80, payload: $0, transaction: 0)] }
            + badLists.map { [region, frames.response(0x81, payload: $0, transaction: 1)] }
        for responses in cases {
            let audit = ReclusaReadAudit()
            let result = await service(audit, responses).read(fixtures.device())
            #expect(!result.hasValue && result.issue?.kind == .invalidData)
            #expect(result.supported == nil && result.effect == nil)
            #expect(audit.snapshot().frames.count == responses.count && audit.snapshot().closes == 1)
        }
    }

    @Test func shortPayloadWrongEchoAndNonzeroColorPaddingNeverPublishAnEffect() async {
        let invalid: [[UInt8]] = [
            [], [1, 5, 1, 0, 0], [2, 5, 0, 0, 0, 0], [1, 6, 0, 0, 0, 0],
            [1, 5, 1, 0, 0, 1, 42, 13], [1, 5, 2, 1, 0, 2, 1, 2, 3],
            [1, 5, 1, 0, 0, 255], [1, 5, 3, 0, 0, 0, 0, 1], [1, 5, 1, 0, 0, 1, 1, 2, 3, 0, 1]
        ]
        for payload in invalid {
            let result = await service(ReclusaReadAudit(), [region, supported, configured(payload)]).read(fixtures.device())
            #expect(!result.hasValue && result.issue?.kind == .invalidData)
            #expect(result.supported == advertised && result.effect == nil)
        }
    }

    @Test func rejectsTruncationChecksumAndWrongReplyAtEveryStep() async {
        for index in replies.indices {
            for position in [1, 6, 7, 88, 89] {
                var responses = replies
                if position == 89 {
                    responses[index].removeLast()
                } else {
                    responses[index][position] ^= 1
                    if position == 6 || position == 7 { responses[index][88] ^= 1 }
                }
                let audit = ReclusaReadAudit()
                let result = await service(audit, responses).read(fixtures.device())
                let expected: ReadFailureKind = position < 88 ? .protocolMismatch : .invalidData
                #expect(result.issue?.kind == expected && result.issue?.deviceStatus == nil)
                #expect(!result.hasValue && result.effect == nil)
                #expect(audit.snapshot().frames.count == index + 1 && audit.snapshot().closes == 1)
            }
        }
    }

    @Test func onlyBusyRepeatsReceiveAndNeverResends() async {
        let busy = frames.response(0x81, payload: [], status: 1, transaction: 1)
        let audit = ReclusaReadAudit()
        let success = await service(audit, [region, busy, busy, supported, replies[2]]).read(fixtures.device())
        #expect(success.hasValue && audit.snapshot().receives == 5)
        #expect(audit.snapshot().frames.map { $0[7] } == [0x80, 0x81, 0x82])

        let timeout = ReclusaReadAudit()
        let exhausted = [region] + Array(repeating: busy, count: 16) + [supported, replies[2]]
        let result = await service(timeout, exhausted).read(fixtures.device())
        #expect(result.issue?.kind == .busy && !result.hasValue && result.supported == nil)
        let snapshot = timeout.snapshot()
        #expect(snapshot.frames.count == 2 && snapshot.receives == 17 && snapshot.closes == 1)
    }

    @Test func firstSendFailureOrDeviceRejectionEndsSession() async {
        let audit = ReclusaReadAudit()
        let failed = await service(audit, replies, failsSend: true).read(fixtures.device())
        #expect(!failed.hasValue && failed.issue?.kind == .io)
        let snapshot = audit.snapshot()
        #expect(snapshot.frames.count == 1 && snapshot.receives == 0 && snapshot.closes == 1)
        for index in replies.indices {
            var responses = replies
            responses[index][0] = 5
            let rejected = ReclusaReadAudit()
            let reading = await service(rejected, responses).read(fixtures.device())
            #expect(!reading.hasValue && reading.issue?.kind == .unsupported && reading.issue?.deviceStatus == 5)
            #expect(rejected.snapshot().frames.count == index + 1 && rejected.snapshot().closes == 1)
        }
    }

    @Test func cancellationPreventsOpenOrNextReceiveAndDropsPartialResults() async {
        for sent in 0...3 {
            let scope = HIDReadScope()
            let audit = ReclusaReadAudit()
            if sent == 0 { scope.cancel() }
            let reader = service(audit, replies, wait: {
                if audit.snapshot().frames.count == sent { scope.cancel() }
            })
            let reading = await HIDReadScope.$current.withValue(scope) { await reader.read(fixtures.device()) }
            #expect(reading.issue?.kind == .cancelled && !reading.hasValue)
            #expect(reading.regionID == nil && reading.supported == nil && reading.effect == nil)
            let snapshot = audit.snapshot()
            #expect(snapshot.frames.count == sent && snapshot.receives == max(0, sent - 1))
            #expect(snapshot.opens == (sent == 0 ? 0 : 1) && snapshot.closes == snapshot.opens)
        }
    }

    @Test func changedUSBGroupInvalidatesResultsEvenAfterFinalReply() async {
        for received in 0...3 {
            let audit = ReclusaReadAudit()
            let reader = service(audit, replies, matches: { _ in audit.snapshot().receives < received })
            let result = await reader.read(fixtures.device())
            #expect(result.issue?.kind == .disconnected && !result.hasValue)
            #expect(result.regionFormat == nil && result.supported == nil && result.effect == nil)
            let snapshot = audit.snapshot()
            #expect(snapshot.frames.count == received && snapshot.receives == received)
            #expect(snapshot.opens == (received == 0 ? 0 : 1) && snapshot.closes == snapshot.opens)
        }
    }

    @Test func nonAllowlistedDevicesNeverOpen() async throws {
        let rejected = try [
            frames.device(), fixtures.modified(["productID": 0x02D9]), fixtures.modified(["vendorID": 0x9999]),
            fixtures.modified(["versionNumber": 0x0102]), fixtures.modified(["usbDeviceRelease": NSNull()]),
            fixtures.modified(["transport": "Bluetooth"]), fixtures.modified(["isVirtual": true]),
            fixtures.modified(["usbInterfaceNumber": 4]), fixtures.modified(["reportLayout": NSNull()]),
            fixtures.modified(["maxFeatureReportSize": 89]), fixtures.modified(["usbDeviceID": 101], number: 5)
        ]
        let audit = ReclusaReadAudit()
        for device in rejected {
            #expect(!HuntsmanEffectReadService.canRead(device))
            let reading = await service(audit, replies).read(device)
            #expect(!reading.hasValue && reading.issue?.kind == .unavailable && reading.interfaceID == nil)
        }
        #expect(audit.snapshot().opens == 0 && audit.snapshot().frames.isEmpty)
    }
}
