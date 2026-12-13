#if DEBUG
import Foundation
import Testing
@testable import RazerLiteCore

@MainActor
struct HuntsmanBrightnessSessionTests {
    private func setup() async throws -> (OfflineScenarioSession, DeviceInfo) {
        let session = try OfflineScenarioSession()
        await session.load(.mixedBrands)
        let keyboard = try #require(session.manager.devices.first { $0.productID == 0x02D8 })
        return (session, keyboard)
    }

    @Test func manualReadEnablesReviewOnlyAndNeverEnablesTheLiveSlider() async throws {
        let (session, keyboard) = try await setup()
        let manager = session.manager
        defer { manager.stop() }
        let id = keyboard.id
        let mouse = try #require(manager.devices.first { !$0.isRazer })
        let previous = await session.services.operations
        let connection = try #require(manager.huntsmanConnection(for: keyboard))
        #expect(manager.huntsmanConnection(for: mouse) == nil)
        #expect(manager.huntsmanBrightnessTarget(for: mouse) == nil)
        #expect(manager.huntsmanBrightnessTarget(for: keyboard) == nil)
        #expect(manager.profileDestination(for: keyboard) == nil)

        await manager.readKeyboardBrightness(for: id)
        let target = try #require(manager.huntsmanBrightnessTarget(for: keyboard))
        #expect(target.connection == connection && target.reading == manager.keyboardBrightnessReadouts[id])
        #expect(target.reading.percent == 60 && target.reading.regionID == 5)
        #expect(!manager.canAdjustLiveBrightness(for: id))
        manager.setKeyboardBrightness(for: id, percent: 25)
        await manager.prepareBrightnessChange(for: id, percent: 25)
        for percent in [0, 101, 60] {
            #expect(await manager.prepareHuntsmanBrightnessChange(target, percent: percent) == nil)
        }
        #expect(manager.liveBrightnessTargets.isEmpty && manager.pendingBrightnessChanges.isEmpty)
        #expect(await session.services.operations == previous + ["brightness:\(id)"])

        let plan = try #require(await manager.prepareHuntsmanBrightnessChange(target, percent: 25))
        #expect(plan.huntsmanDevice == keyboard && plan.afterRaw == 63 && plan.before.percent == 60)
        #expect(manager.pendingBrightnessChanges[id]?.id == plan.id && manager.isDeviceBusy(id))
        #expect(manager.adapterAssessment(for: keyboard).capability("brightnessWrite")?.session.state == .awaitingConfirmation)
        #expect(manager.brightnessWriteResults.isEmpty && manager.liveBrightnessTargets.isEmpty)
        #expect(await session.services.operations == previous + ["brightness:\(id)", "brightness:\(id)"])
        manager.cancelBrightnessChange(for: id, planID: plan.id)
        #expect(!plan.isUsable && !manager.isDeviceBusy(id) && manager.pendingBrightnessChanges.isEmpty)
        await manager.confirmBrightnessChange(for: id, planID: plan.id)
        #expect(manager.brightnessWriteResults.isEmpty && manager.keyboardBrightnessReadouts[id]?.percent == 60)
        #expect(await session.services.operations == previous + ["brightness:\(id)", "brightness:\(id)"])
    }

    @Test func lateCancelOrConfirmCannotTouchNewPlanAndConfirmationCannotReplay() async throws {
        let (session, keyboard) = try await setup()
        let manager = session.manager
        defer { manager.stop() }
        let id = keyboard.id
        await manager.readKeyboardBrightness(for: id)
        let first = try #require(manager.huntsmanBrightnessTarget(for: keyboard))
        let old = try #require(await manager.prepareHuntsmanBrightnessChange(first, percent: 20))
        manager.cancelBrightnessChange(for: id, planID: old.id)
        let second = try #require(manager.huntsmanBrightnessTarget(for: keyboard))
        let current = try #require(await manager.prepareHuntsmanBrightnessChange(second, percent: 50))
        let previous = await session.services.operations
        manager.cancelBrightnessChange(for: id, planID: old.id)
        await manager.confirmBrightnessChange(for: id, planID: old.id)
        #expect(manager.pendingBrightnessChanges[id]?.id == current.id && current.isUsable)
        #expect(await session.services.operations == previous)
        await manager.confirmBrightnessChange(for: id, planID: current.id)
        await manager.confirmBrightnessChange(for: id, planID: current.id)
        #expect(await session.services.operations == previous + ["apply-brightness:\(id)"])
        #expect(!current.isUsable && manager.pendingBrightnessChanges.isEmpty && !manager.isDeviceBusy(id))
        #expect(manager.brightnessWriteResults[id]?.outcome == .verified)
        #expect(manager.adapterAssessment(for: keyboard).capability("brightnessWrite")?.session.state == .succeeded)
        let verified = try #require(manager.huntsmanBrightnessTarget(for: keyboard))
        #expect(verified.reading.percent == 50 && verified.reading.rawBrightness == 127)
        #expect(await manager.prepareHuntsmanBrightnessChange(second, percent: 30) == nil)
        #expect(!manager.canAdjustLiveBrightness(for: id))
        #expect(await session.services.operations == previous + ["apply-brightness:\(id)"])
    }

    @Test func uncertainResultRequiresNewReadAndCannotBeRetriedWithPreviousPreview() async throws {
        let (session, keyboard) = try await setup()
        let manager = session.manager
        defer { manager.stop() }
        let id = keyboard.id
        await manager.readKeyboardBrightness(for: id)
        let target = try #require(manager.huntsmanBrightnessTarget(for: keyboard))
        await session.setDPIOutcome(.mismatch)
        let plan = try #require(await manager.prepareHuntsmanBrightnessChange(target, percent: 40))
        await manager.confirmBrightnessChange(for: id, planID: plan.id)
        let status = try #require(manager.adapterAssessment(for: keyboard).capability("brightnessWrite"))
        #expect(status.session.state == .unconfirmed && !status.routeAvailable)
        #expect(manager.huntsmanBrightnessTarget(for: keyboard) == nil && manager.keyboardBrightnessReadouts[id] == nil)
        let previous = await session.services.operations
        #expect(await manager.prepareHuntsmanBrightnessChange(target, percent: 45) == nil)
        await manager.confirmBrightnessChange(for: id, planID: plan.id)
        #expect(await session.services.operations == previous)
        await manager.readKeyboardBrightness(for: id)
        #expect(manager.brightnessWriteResults[id] == nil && manager.huntsmanBrightnessTarget(for: keyboard) != nil)
        #expect(manager.adapterAssessment(for: keyboard).capability("brightnessWrite")?.session.state == .notRequested)
        #expect(await session.services.operations == previous + ["brightness:\(id)"])
    }

    @Test func expiredPreflightNeverLeavesAConfirmationOrACachedTarget() async throws {
        let (session, keyboard) = try await setup()
        let manager = session.manager
        defer { manager.stop() }
        await manager.readKeyboardBrightness(for: keyboard.id)
        let target = try #require(manager.huntsmanBrightnessTarget(for: keyboard))
        await session.setDPIOutcome(.expired)
        let before = await session.services.operations
        #expect(await manager.prepareHuntsmanBrightnessChange(target, percent: 35) == nil)
        #expect(manager.pendingBrightnessChanges.isEmpty && !manager.isDeviceBusy(keyboard.id))
        #expect(manager.brightnessWriteErrors[keyboard.id] != nil && manager.huntsmanBrightnessTarget(for: keyboard) == nil)
        #expect(await session.services.operations == before + ["brightness:\(keyboard.id)"])
    }

    @Test func sleepOrReconnectRevokesBothThePlanAndTheCapturedTarget() async throws {
        for sleep in [true, false] {
            let (session, keyboard) = try await setup()
            let manager = session.manager
            defer { manager.stop() }
            await manager.readKeyboardBrightness(for: keyboard.id)
            let target = try #require(manager.huntsmanBrightnessTarget(for: keyboard))
            let plan = try #require(await manager.prepareHuntsmanBrightnessChange(target, percent: 50))
            let previous = await session.services.operations
            if sleep { manager.suspend() } else { session.disconnect() }
            #expect(manager.huntsmanConnection(for: keyboard) == nil)
            #expect(!plan.isUsable && manager.pendingBrightnessChanges.isEmpty)
            if sleep { manager.resume() } else { session.reconnect() }
            let next = try #require(manager.devices.first { $0.productID == 0x02D8 })
            let key = try #require(manager.huntsmanConnection(for: next))
            #expect(key != target.connection && manager.huntsmanBrightnessTarget(for: next) == nil)
            #expect(await manager.prepareHuntsmanBrightnessChange(target, percent: 50) == nil)
            await manager.confirmBrightnessChange(for: keyboard.id, planID: plan.id)
            #expect(await session.services.operations == previous)
            await manager.readKeyboardBrightness(for: next.id)
            let active = try #require(manager.huntsmanBrightnessTarget(for: next))
            #expect(active.connection == key && active.reading.percent == target.reading.percent)
            #expect(await manager.prepareHuntsmanBrightnessChange(target, percent: 50) == nil)
            #expect(manager.brightnessWriteResults.isEmpty && manager.pendingBrightnessChanges.isEmpty)
            #expect(await session.services.operations == previous + ["brightness:\(next.id)"])
        }
    }
}
#endif
