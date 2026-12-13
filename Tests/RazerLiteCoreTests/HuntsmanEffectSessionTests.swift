import Foundation
import Testing
@testable import RazerLiteCore

/// The callback runs after the simulated submission, before the result returns.
/// A late success must still be discarded if the attachment changed in between.
@MainActor private final class SessionEffectController: HuntsmanEffectControlling, KeyboardBrightnessReadingService {
    var current = HuntsmanEffect(id: 1, flags: 0, rate: 0, colors: [.init(red: 0, green: 170, blue: 255)])
    var supported: [UInt8] = [0, 1, 2, 3, 4]
    var outcome: KeyboardBrightnessWriteOutcome = .verified
    var wrongReadback = false
    var afterSubmission: (@MainActor () async -> Void)?
    private(set) var reads = 0
    private(set) var brightnessReads = 0
    private(set) var submissions: [UUID] = []

    func reading(_ device: DeviceInfo, effect: HuntsmanEffect) -> HuntsmanEffectReading {
        .init(deviceID: device.id, interfaceID: 13, readAt: .now, profileID: 1, regionID: 5,
              regionFormat: 3, supported: supported, effect: effect, issue: nil)
    }

    func read(_ device: DeviceInfo) async -> HuntsmanEffectReading {
        reads += 1
        return reading(device, effect: current)
    }

    func read(_ device: DeviceInfo) async -> KeyboardBrightnessReading {
        brightnessReads += 1
        return .init(deviceID: device.id, interfaceID: 13, profileID: 1, regionID: 5,
                     rawBrightness: 255, percent: 100, issue: nil, readAt: .now)
    }

    func apply(_ plan: HuntsmanEffectPlan) async -> HuntsmanEffectWriteResult {
        #expect(plan.isUsable)
        #expect(plan.permit.consume())
        submissions.append(plan.id)
        let action = afterSubmission
        afterSubmission = nil
        await action?()
        let result = reading(plan.device, effect: wrongReadback ? current : plan.target)
        return .init(deviceID: plan.device.id, interfaceID: 13, completedAt: .now, outcome: outcome,
                     message: "模拟灯效操作", readback: outcome == .verified ? result : nil, target: plan.target)
    }
}

@MainActor private struct EffectSession {
    let device: DeviceInfo
    let controller: SessionEffectController
    let discovery: BatchTestDiscovery
    let manager: DeviceManager
    let connection: UUID
    let target = HuntsmanEffect(id: 1, flags: 0, rate: 0, colors: [.init(red: 65, green: 255, blue: 40)])
    var id: String { device.id }

    init() throws {
        let device = HuntsmanBrightnessFixtures().device()
        let discovery = BatchTestDiscovery(device.interfaces)
        let controller = SessionEffectController()
        let manager = DeviceManager(discovery: discovery, brightnessReader: controller, effectReader: controller)
        manager.start()
        self.device = device
        self.discovery = discovery
        self.controller = controller
        self.manager = manager
        self.connection = try #require(manager.manualReadConnection(for: device))
    }

    func read() async throws -> HuntsmanEffectReading {
        let active = try #require(manager.manualReadConnection(for: device))
        await manager.readHuntsmanEffect(for: device, connection: active)
        return try #require(manager.huntsmanEffectReadouts[id])
    }

    func prepare(_ before: HuntsmanEffectReading) -> HuntsmanEffectPlan? {
        manager.prepareHuntsmanEffect(for: device, connection: connection, before: before, target: target)
    }

    func reconnect() {
        discovery.interfaces = []
        discovery.refresh()
        discovery.interfaces = device.interfaces
        discovery.refresh()
    }
}

@MainActor struct HuntsmanEffectSessionTests {
    @Test func reviewRequiresCurrentReadingConnectionAndAnActualSupportedChange() async throws {
        let session = try EffectSession()
        let manager = session.manager, controller = session.controller
        defer { manager.stop() }
        let fabricated = controller.reading(session.device, effect: controller.current)
        #expect(session.prepare(fabricated) == nil)
        #expect(controller.reads == 0 && controller.submissions.isEmpty)
        let before = try await session.read()
        #expect(manager.prepareHuntsmanEffect(for: session.device, connection: UUID(), before: before, target: session.target) == nil)
        let invalid = [controller.current, HuntsmanEffect(id: 0xFE, flags: 0, rate: 0, colors: []),
                       HuntsmanEffect(id: 1, flags: 0, rate: 0, colors: [])]
        for target in invalid {
            #expect(manager.prepareHuntsmanEffect(for: session.device, connection: session.connection,
                                                 before: before, target: target) == nil)
        }
        controller.supported = [0, 1, 2]
        let limited = try await session.read()
        #expect(manager.prepareHuntsmanEffect(for: session.device, connection: session.connection,
                                             before: limited, target: .spectrum) == nil)
        controller.supported.append(0xFE)
        controller.current = .init(id: 0xFE, flags: 0, rate: 0, colors: [])
        let unknown = try await session.read()
        #expect(unknown.hasValue && unknown.effect?.id == 0xFE)
        #expect(session.prepare(before) == nil && session.prepare(unknown) == nil)
        #expect(manager.pendingEffectChanges.isEmpty && controller.submissions.isEmpty && controller.reads == 3)
    }

    @Test func reviewAndCancelAreLocalAndOldCallbacksCannotConsumeANewPlan() async throws {
        let session = try EffectSession()
        let manager = session.manager, controller = session.controller, id = session.id
        defer { manager.stop() }
        let before = try await session.read()
        let old = try #require(session.prepare(before))
        #expect(old.device == session.device && old.connection == session.connection)
        #expect(old.before == before && old.target == session.target && old.isUsable)
        #expect(manager.pendingEffectChanges[id]?.id == old.id && manager.isDeviceBusy(id))
        #expect(manager.adapterAssessment(for: session.device).capability("rgb")?.session.state == .awaitingConfirmation)
        await manager.readKeyboardBrightness(for: id)
        await manager.readHuntsmanEffect(for: session.device, connection: session.connection)
        #expect(controller.reads == 1 && controller.brightnessReads == 0 && controller.submissions.isEmpty)
        manager.cancelHuntsmanEffect(for: id, planID: old.id)
        #expect(!old.isUsable && manager.pendingEffectChanges.isEmpty && !manager.isDeviceBusy(id))
        #expect(manager.huntsmanEffectReadouts[id] == before)
        let current = try #require(session.prepare(before))
        manager.cancelHuntsmanEffect(for: id, planID: old.id)
        await manager.confirmHuntsmanEffect(for: id, planID: old.id)
        #expect(current.isUsable && manager.pendingEffectChanges[id]?.id == current.id)
        #expect(controller.reads == 1 && controller.submissions.isEmpty && manager.effectWriteResults.isEmpty)
    }

    @Test func revokedConfirmationCannotReportThePreviousSuccess() async throws {
        let session = try EffectSession()
        let manager = session.manager, id = session.id
        defer { manager.stop() }
        let before = try await session.read()
        let first = try #require(session.prepare(before))
        await manager.confirmHuntsmanEffect(for: id, planID: first.id)
        let reading = try #require(manager.effectWriteResults[id]?.readback)
        let second = try #require(manager.prepareHuntsmanEffect(for: session.device, connection: session.connection,
                                                               before: reading, target: .spectrum))
        second.invalidate()
        await manager.confirmHuntsmanEffect(for: id, planID: second.id)
        let result = try #require(manager.effectWriteResults[id])
        #expect(result.outcome == .notSent && result.target == .spectrum && result.readback == nil)
        #expect(session.controller.submissions == [first.id] && manager.pendingEffectChanges.isEmpty)
        #expect(manager.huntsmanEffectReadouts[id] == reading)
    }

    @Test func confirmationIsExclusiveAndPublishesOnlyOneVerifiedReadback() async throws {
        let session = try EffectSession()
        let manager = session.manager, controller = session.controller, id = session.id
        defer { manager.stop() }
        let before = try await session.read()
        let plan = try #require(session.prepare(before))
        controller.afterSubmission = {
            #expect(manager.isDeviceBusy(id) && manager.pendingEffectChanges.isEmpty)
            #expect(manager.adapterAssessment(for: session.device).capability("rgb")?.session.state == .working)
            await manager.confirmHuntsmanEffect(for: id, planID: plan.id)
            await manager.readHuntsmanEffect(for: session.device, connection: session.connection)
            await manager.readKeyboardBrightness(for: id)
            #expect(session.prepare(before) == nil)
        }
        await manager.confirmHuntsmanEffect(for: id, planID: plan.id)
        await manager.confirmHuntsmanEffect(for: id, planID: plan.id)
        #expect(controller.submissions == [plan.id] && controller.reads == 1 && controller.brightnessReads == 0)
        #expect(!plan.isUsable && !manager.isDeviceBusy(id) && manager.pendingEffectChanges.isEmpty)
        let result = try #require(manager.effectWriteResults[id])
        #expect(result.outcome == .verified && result.target == session.target)
        #expect(result.readback == manager.huntsmanEffectReadouts[id] && result.readback?.effect == session.target)
        #expect(manager.adapterAssessment(for: session.device).capability("rgb")?.session.state == .succeeded)
        #expect(session.prepare(before) == nil)
    }

    @Test func uncertainOrMismatchedReadbackCannotReuseThePreviousReading() async throws {
        for mismatch in [false, true] {
            let session = try EffectSession()
            let manager = session.manager, controller = session.controller, id = session.id
            defer { manager.stop() }
            let before = try await session.read()
            let plan = try #require(session.prepare(before))
            controller.outcome = mismatch ? .verified : .uncertain
            controller.wrongReadback = mismatch
            await manager.confirmHuntsmanEffect(for: id, planID: plan.id)
            #expect(manager.effectWriteResults[id]?.outcome != .verified)
            #expect(manager.huntsmanEffectReadouts[id] == nil && session.prepare(before) == nil)
            #expect(manager.adapterAssessment(for: session.device).capability("rgb")?.routeAvailable == false)
            await manager.confirmHuntsmanEffect(for: id, planID: plan.id)
            #expect(controller.submissions == [plan.id] && controller.reads == 1)
            let fresh = try await session.read()
            #expect(controller.reads == 2 && manager.effectWriteResults[id] == nil)
            #expect(session.prepare(fresh) != nil)
        }
    }

    @Test func reconnectSleepAndRestartRevokePendingReviewEvenWhenTheReadingMatches() async throws {
        enum Event: CaseIterable { case reconnect, sleep, restart }
        for event in Event.allCases {
            let session = try EffectSession()
            let manager = session.manager, id = session.id
            defer { manager.stop() }
            let before = try await session.read()
            let plan = try #require(session.prepare(before))
            switch event {
            case .reconnect: session.reconnect()
            case .sleep: manager.suspend(); manager.resume()
            case .restart: manager.stop(); manager.start()
            }
            #expect(!plan.isUsable && manager.pendingEffectChanges.isEmpty && manager.huntsmanEffectReadouts.isEmpty)
            let current = try #require(manager.manualReadConnection(for: session.device))
            #expect(current != session.connection && !manager.isDeviceBusy(id))
            await manager.confirmHuntsmanEffect(for: id, planID: plan.id)
            let newReading = try await session.read()
            #expect(newReading.effect == before.effect && session.prepare(newReading) == nil)
            #expect(session.controller.submissions.isEmpty && manager.effectWriteResults.isEmpty)
            #expect(manager.prepareHuntsmanEffect(for: session.device, connection: current,
                                                 before: newReading, target: session.target) != nil)
        }
    }

    @Test func lateSuccessCannotReachAReattachedKeyboardOrReleaseReservationEarly() async throws {
        let session = try EffectSession()
        let manager = session.manager, controller = session.controller, id = session.id
        defer { manager.stop() }
        let before = try await session.read()
        let plan = try #require(session.prepare(before))
        controller.afterSubmission = {
            session.reconnect()
            #expect(manager.drainingOperationIDs.contains(id))
            if let current = manager.manualReadConnection(for: session.device) {
                await manager.readHuntsmanEffect(for: session.device, connection: current)
            }
            #expect(controller.reads == 1)
        }
        await manager.confirmHuntsmanEffect(for: id, planID: plan.id)
        #expect(controller.submissions == [plan.id] && !manager.isDeviceBusy(id))
        #expect(manager.huntsmanEffectReadouts.isEmpty && manager.effectWriteResults.isEmpty)
        #expect(manager.adapterAssessment(for: session.device).capability("effect")?.session.previous == nil)
        #expect(manager.readSummary(for: id).state == .discovered)
    }
}
