#if DEBUG
import Foundation
import Testing
@testable import RazerLiteCore

@MainActor struct QuickControlTests {
    @Test func mouseButtonsAreBoundToTheDisplayedDPIAndConnection() async throws {
        let session = try OfflineScenarioSession()
        let manager = session.manager
        defer { manager.stop() }
        await session.load(.twinMice)
        let a = try #require(manager.physicalDevices.first)
        let b = try #require(manager.physicalDevices.last)
        #expect(a.id != b.id)
        let connection = try #require(manager.manualReadConnection(for: a))
        let baseline = try #require(manager.mouseReadouts[a.id]?.dpi)
        let before = await session.operationLog
        for stage in [-1, 0, baseline.activeStage, baseline.stages.count + 1] {
            await manager.prepareDPIStageSwitch(for: a, connection: connection, baseline: baseline, stage: stage)
        }
        await manager.prepareDPIStageSwitch(for: b, connection: connection, baseline: baseline, stage: 2)
        #expect(await session.operationLog == before)
        await manager.prepareDPIStageSwitch(for: a, connection: connection, baseline: baseline, stage: 2)
        let plan = try #require(manager.pendingDPIChanges[a.id])
        #expect(plan.after.stages == baseline.stages && plan.after.activeStage == 2)
        #expect(plan.remainingValidity > .zero && plan.remainingValidity <= .seconds(60))
        manager.expireDPIChange(for: a.id, planID: plan.id)
        await manager.prepareDPIStageSwitch(for: a, connection: connection, baseline: baseline, stage: 1)
        #expect(await session.operationLog == before + ["prepare-switch:\(a.id)"])
        #expect(manager.pendingDPIChanges[a.id]?.id == plan.id)
        await manager.confirmDPIChange(for: a.id, planID: plan.id)
        #expect(manager.mouseReadouts[a.id]?.dpi == plan.after && manager.mouseReadouts[b.id]?.dpi == baseline)
        await manager.prepareDPIStageSwitch(for: a, connection: connection, baseline: baseline, stage: 1)
        #expect(await session.operationLog == before + ["prepare-switch:\(a.id)", "apply:\(a.id)"])
    }

    @Test func delayedClicksCannotMigrateAcrossSleepOrCancelAnotherReview() async throws {
        let session = try OfflineScenarioSession()
        let manager = session.manager
        defer { manager.stop() }
        await session.load(.mouse)
        let device = try #require(manager.physicalDevices.first)
        let old = try #require(manager.manualReadConnection(for: device))
        let dpi = try #require(manager.mouseReadouts[device.id]?.dpi)
        manager.suspend()
        manager.resume()
        await manager.readMouseState(for: device.id)
        await manager.readPollingRate(for: device.id)
        let fresh = try #require(manager.manualReadConnection(for: device))
        #expect(old != fresh && manager.mouseReadouts[device.id]?.dpi == dpi)
        let before = await session.operationLog
        await manager.prepareDPIStageSwitch(for: device, connection: old, baseline: dpi, stage: 2)
        await manager.preparePollingChange(for: device, connection: old, current: 1000, hertz: 500)
        #expect(await session.operationLog == before)
        await manager.prepareDPIStageSwitch(for: device, connection: fresh, baseline: dpi, stage: 2)
        let first = try #require(manager.pendingDPIChanges[device.id])
        manager.cancelDPIChange(for: device.id, planID: first.id)
        await manager.prepareDPIStageSwitch(for: device, connection: fresh, baseline: dpi, stage: 1)
        let second = try #require(manager.pendingDPIChanges[device.id])
        manager.cancelDPIChange(for: device.id, planID: first.id)
        await manager.confirmDPIChange(for: device.id, planID: first.id)
        #expect(manager.pendingDPIChanges[device.id]?.id == second.id)
        session.disconnect()
        await manager.confirmDPIChange(for: device.id, planID: second.id)
        #expect(manager.pendingDPIChanges.isEmpty && !second.isUsable)
        #expect(await session.operationLog == before + Array(repeating: "prepare-switch:\(device.id)", count: 2))
    }

    @Test func rateButtonsDoNotGuessOrSubmitOnSelection() async throws {
        let session = try OfflineScenarioSession()
        let manager = session.manager
        defer { manager.stop() }
        await session.load(.desktop)
        #expect(manager.physicalDevices.count == 2)
        for device in manager.physicalDevices {
            let connection = try #require(manager.manualReadConnection(for: device))
            let current = try #require(manager.pollingReadouts[device.id]?.configuredHertz)
            let before = await session.operationLog
            for (source, target) in [(current, current), (999, 500), (current, 9999)] {
                await manager.preparePollingChange(for: device, connection: connection, current: source, hertz: target)
            }
            #expect(await session.operationLog == before)
            await manager.preparePollingChange(for: device, connection: connection, current: current, hertz: 500)
            let plan = try #require(manager.pendingPollingChanges[device.id])
            #expect(plan.before == current && plan.after == 500)
            manager.cancelPollingChange(for: device.id, planID: UUID())
            manager.expirePollingChange(for: device.id, planID: plan.id)
            #expect(manager.pendingPollingChanges[device.id]?.id == plan.id)
            manager.cancelPollingChange(for: device.id, planID: plan.id)
            #expect(manager.pendingPollingChanges.isEmpty && !manager.isDeviceBusy(device.id))
            #expect(await session.operationLog == before + ["prepare-polling:\(device.id)"])
        }
    }

    @Test func expiryReleasesBothEditorsWithoutASubmission() async throws {
        let session = try OfflineScenarioSession()
        let manager = session.manager
        defer { manager.stop() }
        await session.load(.mouse)
        await session.setDPIOutcome(.expired)
        let device = try #require(manager.physicalDevices.first)
        let id = device.id
        let connection = try #require(manager.manualReadConnection(for: device))
        let dpi = try #require(manager.mouseReadouts[id]?.dpi)
        let current = try #require(manager.pollingReadouts[id]?.configuredHertz)
        let before = await session.operationLog
        await manager.prepareDPIStageSwitch(for: device, connection: connection, baseline: dpi, stage: 1)
        let first = try #require(manager.pendingDPIChanges[id])
        #expect(first.remainingValidity == .zero)
        manager.expireDPIChange(for: id, planID: first.id)
        await manager.confirmDPIChange(for: id, planID: first.id)
        #expect(!manager.isDeviceBusy(id) && manager.dpiErrors[id] != nil)
        await manager.preparePollingChange(for: device, connection: connection, current: current, hertz: 500)
        let second = try #require(manager.pendingPollingChanges[id])
        #expect(second.remainingValidity == .zero)
        manager.expirePollingChange(for: id, planID: second.id)
        await manager.confirmPollingChange(for: id, planID: second.id)
        #expect(!manager.isDeviceBusy(id) && manager.pollingWriteErrors[id] != nil)
        #expect(await session.operationLog == before + ["prepare-switch:\(id)", "prepare-polling:\(id)"])
        await manager.readMouseDPI(for: id)
        await manager.readPollingRate(for: id)
        #expect(manager.mouseReadouts[id]?.dpi == dpi && manager.dpiErrors[id] == nil)
        #expect(manager.pollingReadouts[id]?.configuredHertz == current && manager.pollingWriteErrors[id] == nil)
    }

    @Test func successfulRateReviewIsNotDisplayedAfterSwitchingDPI() async throws {
        let session = try OfflineScenarioSession()
        let manager = session.manager
        defer { manager.stop() }
        await session.load(.mouse)
        let device = try #require(manager.physicalDevices.first)
        let id = device.id
        let connection = try #require(manager.manualReadConnection(for: device))
        let current = try #require(manager.pollingReadouts[id]?.configuredHertz)
        await manager.preparePollingChange(for: device, connection: connection, current: current, hertz: 500)
        let rate = try #require(manager.pendingPollingChanges[id])
        await manager.confirmPollingChange(for: id, planID: rate.id)
        let result = try #require(manager.pollingWriteResults[id])
        #expect(result.isRelevant(to: manager.pollingReadouts[id]))
        await manager.readMouseDPI(for: id)
        let dpi = try #require(manager.mouseReadouts[id]?.dpi)
        await manager.prepareDPIStageSwitch(for: device, connection: connection, baseline: dpi, stage: 1)
        let stage = try #require(manager.pendingDPIChanges[id])
        await manager.confirmDPIChange(for: id, planID: stage.id)
        #expect(manager.pollingReadouts[id] == nil && !result.isRelevant(to: manager.pollingReadouts[id]))
        await manager.readPollingRate(for: id)
        #expect(manager.pollingReadouts[id]?.configuredHertz == 500 && !result.isRelevant(to: manager.pollingReadouts[id]))
    }

    @Test func initialLightingReadIsManualAndNeverReplacesAnExistingReading() async throws {
        let session = try OfflineScenarioSession()
        let manager = session.manager
        defer { manager.stop() }
        await session.load(.mixedBrands)
        let keyboard = try #require(manager.physicalDevices.first(where: { $0.productID == 0x02D8 }))
        let target = try #require(manager.profileDestination(for: keyboard))
        let before = await session.operationLog
        #expect(manager.canReadInitialLighting(at: target))
        await manager.readInitialLighting(at: target)
        await manager.readInitialLighting(at: target)
        #expect(!manager.canReadInitialLighting(at: target))
        #expect(manager.huntsmanEffectReadouts[keyboard.id]?.hasValue == true)
        #expect(manager.keyboardBrightnessReadouts[keyboard.id]?.percent == 60)
        #expect(await session.operationLog == before + ["brightness:\(keyboard.id)", "effect:\(keyboard.id)"])
        manager.suspend()
        manager.resume()
        let next = try #require(manager.profileDestination(for: keyboard))
        #expect(next != target && !manager.canReadInitialLighting(at: target))
        await manager.readInitialLighting(at: target)
        await manager.readKeyboardBrightness(for: keyboard.id)
        let log = await session.operationLog
        await manager.readInitialLighting(at: next)
        #expect(await session.operationLog == log)
        #expect(manager.huntsmanEffectReadouts.isEmpty && manager.pendingBrightnessChanges.isEmpty)
    }
}
#endif
