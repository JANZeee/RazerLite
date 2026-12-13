#if DEBUG
import Foundation
import Testing
@testable import RazerLiteCore

/// Keeps the offline library and a hardware capability list independent.
@MainActor private final class LimitedProfileEffects: HuntsmanEffectControlling {
    var current = HuntsmanEffect.spectrum
    private(set) var reads = 0

    func read(_ device: DeviceInfo) async -> HuntsmanEffectReading {
        reads += 1
        return .init(deviceID: device.id, interfaceID: HuntsmanLightingAdapter.controlInterface(in: device)?.id,
                     readAt: .now, profileID: 1, regionID: 5, regionFormat: 3, supported: [1, 3, 0xFE],
                     effect: current, issue: nil)
    }

    func apply(_ plan: HuntsmanEffectPlan) async -> HuntsmanEffectWriteResult {
        Issue.record("The preset must not enable an unsupported effect")
        return plan.failure(attempted: false, reason: "模拟禁止提交")
    }
}

@MainActor struct HuntsmanProfileReviewTests {
    private let next = HuntsmanEffect.breathing(.init(red: 22, green: 210, blue: 152))

    private func setup() async throws -> (OfflineScenarioSession, DeviceProfilePreview) {
        let session = try OfflineScenarioSession()
        await session.load(.mixedBrands)
        let manager = session.manager, profiles = session.profiles
        let device = try #require(manager.devices.first { $0.productID == 0x02D8 })
        let destination = try #require(manager.profileDestination(for: device))
        let before = await session.operationLog
        let profile = try profiles.create(name: "夜间", target: .huntsmanSignatureUSB, brightnessPercent: 35, effect: next)
        let preview = try profiles.preview(profile, at: destination, manager: manager)
        #expect(await session.operationLog == before)
        return (session, preview)
    }

    @Test func selectingAndCheckingAnUnreadPresetIsLocalAndLeavesNoPlan() async throws {
        let (s, preview) = try await setup()
        let d = preview.destination, manager = s.manager
        let before = await s.operationLog
        await manager.loadMissingSettings(at: d)
        #expect(manager.profileReadings(at: d)?.canSave == false)
        for setting in preview.profile.settings {
            await #expect(throws: ProfileReviewError.self) {
                try await preview.prepare(setting, in: manager, profiles: s.profiles)
            }
        }
        for other in [ProfileSetting.effect(.spectrum), .brightness(70), .polling(500)] {
            await #expect(throws: ProfileReviewError.invalidated) {
                try await preview.prepare(other, in: manager, profiles: s.profiles)
            }
        }
        #expect(await s.operationLog == before)
        #expect(!manager.isDeviceBusy(d.device.id))
    }

    @Test func confirmsEachFieldOnceWithoutTouchingTheOtherAndCapturesReadbacks() async throws {
        let (s, preview) = try await setup()
        let d = preview.destination, manager = s.manager, profiles = s.profiles, id = d.device.id
        let initialLog = await s.operationLog
        await manager.refreshLightingProfileField(.effect(next), at: d)
        let effectOnly = try #require(manager.profileReadings(at: d))
        #expect(effectOnly.effect != nil && effectOnly.brightnessPercent == nil)
        let before = await s.operationLog
        #expect(before == initialLog + ["effect:\(id)"])
        let old = try await preview.prepare(.effect(next), in: manager, profiles: profiles)
        old.cancel(in: manager)
        let review = try await preview.prepare(.effect(next), in: manager, profiles: profiles)
        guard case .effect(let plan) = review.change else { Issue.record("Expected an effect plan"); return }
        #expect(plan.target == next && plan.before.effect == effectOnly.effect && plan.connection == d.connection)
        #expect(review.remainingValidity > .zero && review.remainingValidity <= .seconds(60))
        old.cancel(in: manager)
        await #expect(throws: ProfileReviewError.invalidated) { try await old.confirm(in: manager, profiles: profiles) }
        #expect(review.isPending(in: manager))
        await #expect(throws: ProfileReviewError.busy) {
            try await preview.prepare(.brightness(35), in: manager, profiles: profiles)
        }
        #expect(await s.operationLog == before)
        try await review.confirm(in: manager, profiles: profiles)
        #expect(!review.isPending(in: manager) && manager.effectWriteResults[id]?.outcome == .verified)
        #expect(manager.profileReadings(at: d)?.effect == next && manager.brightnessWriteResults.isEmpty)
        await #expect(throws: ProfileReviewError.invalidated) { try await review.confirm(in: manager, profiles: profiles) }
        await #expect(throws: ProfileReviewError.unavailable("请先手动读取配置 1 的亮度。")) {
            try await preview.prepare(.brightness(35), in: manager, profiles: profiles)
        }
        #expect(await s.operationLog == before + ["effect:\(id)", "applyEffect:\(id)", "effect:\(id)"])

        await manager.refreshLightingProfileField(.brightness(35), at: d)
        let baseline = await s.operationLog
        #expect(baseline == before + ["effect:\(id)", "applyEffect:\(id)", "effect:\(id)", "brightness:\(id)"])
        let change = try await preview.prepare(.brightness(35), in: manager, profiles: profiles)
        guard case .brightness(let brightness) = change.change else { Issue.record("Expected brightness"); return }
        #expect(brightness.isHuntsman && brightness.before.percent == 60 && brightness.afterRaw == 89)
        #expect(await s.operationLog == baseline + ["brightness:\(id)"])
        try await change.confirm(in: manager, profiles: profiles)
        #expect(manager.brightnessWriteResults[id]?.outcome == .verified)
        for item in preview.profile.settings {
            await #expect(throws: ProfileReviewError.unchanged) {
                try await preview.prepare(item, in: manager, profiles: profiles)
            }
        }
        #expect(throws: ProfileLibraryError.profileDoesNotMatchDevice) {
            try profiles.saveReadings(effectOnly, name: "旧读数", at: d, manager: manager)
        }
        let captured = try #require(manager.profileReadings(at: d))
        let saved = try profiles.saveReadings(captured, name: "已验证", at: d, manager: manager)
        #expect(saved.brightnessPercent == 35 && saved.effect == next && saved.pollingHertz == nil)
        #expect(await s.operationLog == baseline + ["brightness:\(id)", "apply-brightness:\(id)"])
    }

    @Test func oldProfilesSessionsAndExternalEditsRevokeTheBoundReview() async throws {
        for action in 0..<6 {
            let (s, preview) = try await setup()
            let d = preview.destination, manager = s.manager, profiles = s.profiles
            await manager.readHuntsmanEffect(for: d.device, connection: d.connection)
            let review = try await preview.prepare(.effect(next), in: manager, profiles: profiles)
            let before = await s.operationLog
            switch action {
            case 0: _ = try profiles.update(preview.profile, name: "夜间", brightnessPercent: 35, effect: .spectrum)
            case 1: try profiles.delete(preview.profile)
            case 2: s.disconnect(); s.reconnect()
            case 3: manager.suspend(); manager.resume()
            case 4: try Data("external".utf8).write(to: profiles.storageURL, options: .atomic)
            default: manager.invalidateControlPlans()
            }
            await #expect(throws: (any Error).self) { try await review.confirm(in: manager, profiles: profiles) }
            #expect(!review.isPending(in: manager) && !manager.isDeviceBusy(d.device.id))
            #expect(await s.operationLog == before)
        }
    }

    @Test func pendingManualPlansCannotBeSubstitutedForTheSelectedPreset() async throws {
        let (s, preview) = try await setup()
        let d = preview.destination, manager = s.manager
        await manager.readHuntsmanEffect(for: d.device, connection: d.connection)
        let current = try #require(manager.huntsmanEffectReadouts[d.device.id])
        let effect = try #require(manager.prepareHuntsmanEffect(for: d.device, connection: d.connection,
                                                               before: current, target: .spectrum))
        let wrong = ProfileReview(preview: preview, change: .effect(effect))
        await #expect(throws: ProfileReviewError.invalidated) {
            try await wrong.confirm(in: manager, profiles: s.profiles)
        }
        await manager.readKeyboardBrightness(for: d.device.id)
        let target = try #require(manager.huntsmanBrightnessTarget(for: d.device))
        let brightness = try #require(await manager.prepareHuntsmanBrightnessChange(target, percent: 80))
        let other = ProfileReview(preview: preview, change: .brightness(brightness))
        await #expect(throws: ProfileReviewError.invalidated) {
            try await other.confirm(in: manager, profiles: s.profiles)
        }
        #expect(!effect.isUsable && !brightness.isUsable && !manager.isDeviceBusy(d.device.id))
        #expect(await s.services.operations.allSatisfy { !$0.hasPrefix("apply") })
    }

    @Test func editingOrCancellingDuringBrightnessRecheckLeavesNoConfirmation() async throws {
        for cancel in [true, false] {
            let (s, preview) = try await setup()
            let id = preview.destination.device.id
            await s.manager.readKeyboardBrightness(for: id)
            await s.services.configure(.reading)
            let check = Task { try await preview.prepare(.brightness(35), in: s.manager, profiles: s.profiles) }
            await s.services.waitForPendingRead()
            if cancel { check.cancel() } else { try s.profiles.delete(preview.profile) }
            await s.finishReads()
            await #expect(throws: (any Error).self) { try await check.value }
            #expect(!s.manager.isDeviceBusy(id) && s.manager.pendingBrightnessChanges.isEmpty)
            #expect(await s.services.operations.allSatisfy { !$0.hasPrefix("apply") })
        }
    }

    @Test func capabilityListAndCurrentFormatOverrideImportedChoice() async throws {
        let (s, preview) = try await setup()
        let device = preview.destination.device
        let reader = LimitedProfileEffects()
        let manager = DeviceManager(discovery: BatchTestDiscovery(device.interfaces), effectReader: reader)
        manager.start()
        defer { manager.stop() }
        let d = try #require(manager.profileDestination(for: device))
        let loaded = try s.profiles.preview(preview.profile, at: d, manager: manager)
        for current in [HuntsmanEffect.spectrum, .init(id: 0xFE, flags: 0, rate: 0, colors: [])] {
            reader.current = current
            await manager.readHuntsmanEffect(for: device, connection: d.connection)
            let message = current == .spectrum ? "这台键盘未报告预设中的灯效，无法应用。" : "当前灯效参数超出已核对的范围，仅可查看。"
            await #expect(throws: ProfileReviewError.unavailable(message)) {
                try await loaded.prepare(.effect(next), in: manager, profiles: s.profiles)
            }
            #expect(manager.pendingEffectChanges.isEmpty && manager.effectWriteResults.isEmpty)
        }
        #expect(reader.reads == 2)
    }

    @Test func expiredOrUnconfirmedBrightnessRequiresFreshReadingAndNeverStartsEffect() async throws {
        for outcome in [OfflineDPIOutcome.expired, .mismatch] {
            let (s, preview) = try await setup()
            let d = preview.destination, manager = s.manager, profiles = s.profiles, id = d.device.id
            await manager.readKeyboardBrightness(for: id)
            await s.setDPIOutcome(outcome)
            let before = await s.operationLog
            if outcome == .expired {
                await #expect(throws: ProfileReviewError.self) {
                    try await preview.prepare(.brightness(35), in: manager, profiles: profiles)
                }
                #expect(await s.operationLog == before + ["brightness:\(id)"])
            } else {
                let review = try await preview.prepare(.brightness(35), in: manager, profiles: profiles)
                try await review.confirm(in: manager, profiles: profiles)
                #expect(manager.brightnessWriteResults[id]?.outcome == .uncertain)
                #expect(await s.operationLog == before + ["brightness:\(id)", "apply-brightness:\(id)"])
            }
            #expect(manager.profileReadings(at: d)?.brightnessPercent == nil)
            #expect(manager.effectWriteResults.isEmpty && !manager.isDeviceBusy(id))
        }
    }
}
#endif
