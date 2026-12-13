#if DEBUG
import Foundation
import Testing
@testable import RazerLiteCore

@MainActor struct ProfileReviewTests {
    private func make(_ scenario: OfflineScenario = .desktop) async throws -> OfflineScenarioSession {
        let session = try OfflineScenarioSession()
        await session.load(scenario)
        return session
    }

    private func target(_ session: OfflineScenarioSession, keyboard: Bool) throws -> ProfileDestination {
        let device = try #require(session.manager.devices.first { $0.kind == (keyboard ? .keyboard : .mouse) })
        return try #require(session.manager.profileDestination(for: device))
    }

    @Test func capturingReadingsUsesOnlyVerifiedSettingsAndNoPowerQueries() async throws {
        let s = try await make()
        let before = await s.services.operations
        for keyboard in [false, true] {
            let destination = try target(s, keyboard: keyboard)
            let readings = try #require(s.manager.profileReadings(at: destination))
            let p = try s.profiles.saveReadings(readings, name: "常用", at: destination, manager: s.manager)
            let preview = try s.profiles.preview(p, at: destination, manager: s.manager)
            #expect(p.settingsTitle == (keyboard ? "亮度 60% · 1000 Hz" : "2800 / 3000 DPI · 1000 Hz"))
            #expect(s.manager.adapterAssessment(for: destination.device).capability("localProfiles")?.routeAvailable == true)
            for item in p.settings {
                #expect(readings.current(for: item) == item)
                await #expect(throws: ProfileReviewError.unchanged) {
                    try await preview.prepare(item, in: s.manager, profiles: s.profiles)
                }
            }
        }
        #expect(await s.services.operations == before)
        s.disconnect()
        s.reconnect()
        let kb = try target(s, keyboard: true), mouse = try target(s, keyboard: false)
        #expect(s.manager.profileReadings(at: kb)?.canSave == false)
        await s.manager.refreshProfileReadings(at: kb)
        await s.manager.refreshProfileReadings(at: mouse)
        #expect(await s.services.operations == before + ["brightness:\(kb.device.id)", "polling:\(kb.device.id)",
            "dpi-only:\(mouse.device.id)", "polling:\(mouse.device.id)"])
    }

    @Test func keyboardReviewConfirmsOneSettingAndNeverFiresTheOther() async throws {
        let s = try await make()
        let kb = try target(s, keyboard: true)
        let id = kb.device.id
        let saved = try s.profiles.create(name: "夜间", target: .reclusaMini65USB, brightnessPercent: 0, pollingHertz: 500)
        let initial = try #require(s.manager.profileReadings(at: kb))
        let before = await s.services.operations
        let preview = try s.profiles.preview(saved, at: kb, manager: s.manager)
        #expect(await s.services.operations == before)
        let change = try await preview.prepare(.brightness(0), in: s.manager, profiles: s.profiles)
        #expect(change.isPending(in: s.manager))
        #expect(await s.services.operations == before + ["brightness:\(id)"])
        await #expect(throws: ProfileReviewError.busy) {
            try await preview.prepare(.polling(500), in: s.manager, profiles: s.profiles)
        }
        try await change.confirm(in: s.manager, profiles: s.profiles)
        #expect(s.manager.brightnessWriteResults[id]?.outcome == .verified)
        #expect(s.manager.profileReadings(at: kb)?.brightnessPercent == 0)
        #expect(s.manager.pollingWriteResults[id] == nil)
        await #expect(throws: ProfileReviewError.invalidated) {
            try await change.confirm(in: s.manager, profiles: s.profiles)
        }
        #expect(throws: ProfileLibraryError.profileDoesNotMatchDevice) {
            try s.profiles.saveReadings(initial, name: "旧读数", at: kb, manager: s.manager)
        }
        let rate = try await preview.prepare(.polling(500), in: s.manager, profiles: s.profiles)
        try await rate.confirm(in: s.manager, profiles: s.profiles)
        #expect(s.manager.profileReadings(at: kb)?.pollingHertz == 500)
        #expect(await s.services.operations == before + ["brightness:\(id)", "apply-brightness:\(id)",
            "prepare-polling:\(id)", "apply-polling:\(id)"])
    }

    @Test func twinMiceChooseOneConnectionKeepAllOtherStagesAndNeverAutoSwitch() async throws {
        let s = try await make(.twinMice)
        let targets = s.manager.devices.compactMap { s.manager.profileDestination(for: $0) }
        try #require(Set(targets).count == 2)
        let other = s.manager.mouseReadouts[targets[0].device.id]
        let chosen = targets[1]
        let before = await s.services.operations
        let p = try s.profiles.create(name: "竞技", target: .viperV4ProDPI, x: 900, y: 1000, pollingHertz: 500)
        let preview = try s.profiles.preview(p, at: chosen, manager: s.manager)
        let change = try await preview.prepare(.dpi(x: 900, y: 1000), in: s.manager, profiles: s.profiles)
        guard case .dpi(let plan) = change.change else { Issue.record("非 DPI 变更"); return }
        #expect(plan.changedStages == [3] && plan.after.activeStage == plan.before.activeStage)
        try await change.confirm(in: s.manager, profiles: s.profiles)
        #expect(s.manager.mouseReadouts[chosen.device.id]?.dpi == plan.after)
        #expect(s.manager.mouseReadouts[targets[0].device.id] == other)
        #expect(s.manager.pollingWriteResults.isEmpty)
        #expect(await s.services.operations == before + ["prepare:\(chosen.device.id)", "apply:\(chosen.device.id)"])
    }

    @Test func rateOnlyDoesNotFillDPIAndCannotRequestOtherValues() async throws {
        let s = try await make(.unread)
        let d = try target(s, keyboard: false)
        let rate = try s.profiles.create(name: "回报率", target: .viperV4ProDPI, pollingHertz: 500)
        var draft = DPIProfileDraft()
        draft.input = .init(x: 800, y: 900)
        draft.synchronize(profile: rate, request: DPIProfileLoadRequest(profile: rate), isBusy: false)
        #expect(draft.input.x == "800" && draft.input.y == "900" && draft.loadedProfileID == nil)
        let preview = try s.profiles.preview(rate, at: d, manager: s.manager)
        for invalid in [ProfileSetting.dpi(x: 800, y: 800), .brightness(30), .polling(8000)] {
            await #expect(throws: ProfileReviewError.invalidated) {
                try await preview.prepare(invalid, in: s.manager, profiles: s.profiles)
            }
        }
        #expect(await s.services.operations.isEmpty)
        let plan = try await preview.prepare(.polling(500), in: s.manager, profiles: s.profiles)
        plan.cancel(in: s.manager)
        let newer = try await preview.prepare(.polling(500), in: s.manager, profiles: s.profiles)
        plan.cancel(in: s.manager)
        await #expect(throws: ProfileReviewError.invalidated) { try await plan.confirm(in: s.manager, profiles: s.profiles) }
        #expect(newer.isPending(in: s.manager))
        newer.cancel(in: s.manager)
        #expect(await s.services.operations == Array(repeating: "prepare-polling:\(d.device.id)", count: 2))
    }

    @Test func profileOrConnectionChangesAfterPreparationRevokeTheSpecificReview() async throws {
        for action in 0..<6 {
            let s = try await make(.keyboardLighting)
            let d = try target(s, keyboard: true)
            let p = try s.profiles.create(name: "阅读", target: .reclusaMini65USB, brightnessPercent: 35)
            let preview = try s.profiles.preview(p, at: d, manager: s.manager)
            let plan = try await preview.prepare(.brightness(35), in: s.manager, profiles: s.profiles)
            switch action {
            case 0: _ = try s.profiles.update(p, name: p.name, brightnessPercent: 45)
            case 1: try s.profiles.delete(p)
            case 2: s.disconnect(); s.reconnect()
            case 3: s.manager.suspend(); s.manager.resume()
            case 4: try Data("changed".utf8).write(to: s.profiles.storageURL, options: .atomic)
            default: s.manager.invalidateControlPlans()
            }
            let before = await s.services.operations
            await #expect(throws: (any Error).self) { try await plan.confirm(in: s.manager, profiles: s.profiles) }
            #expect(!plan.isPending(in: s.manager))
            #expect(await s.services.operations == before)
            #expect(!s.manager.isDeviceBusy(d.device.id))
        }
    }

    @Test func inFlightPlanCannotSurviveEditingOrCancellation() async throws {
        for cancel in [false, true] {
            let s = try await make(.keyboardLighting)
            let d = try target(s, keyboard: true)
            let p = try s.profiles.create(name: "工作", target: .reclusaMini65USB, pollingHertz: 250)
            let preview = try s.profiles.preview(p, at: d, manager: s.manager)
            await s.services.configure(.reading)
            let task = Task { try await preview.prepare(.polling(250), in: s.manager, profiles: s.profiles) }
            await s.services.waitForPendingRead()
            if cancel { task.cancel() } else { try s.profiles.delete(p) }
            await s.finishReads()
            await #expect(throws: (any Error).self) { try await task.value }
            #expect(s.manager.pendingPollingChanges.isEmpty && !s.manager.isDeviceBusy(d.device.id))
            #expect(await s.services.operations.allSatisfy { !$0.hasPrefix("apply") })
        }
    }

    @Test func ambiguousOutcomeNeverReportsSuccessOrSchedulesOtherSettings() async throws {
        for outcome in [OfflineDPIOutcome.mismatch, .notSent, .expired] {
            let s = try await make(.mouse)
            let d = try target(s, keyboard: false)
            let p = try s.profiles.create(name: "游戏", target: .viperV4ProDPI, x: 800, y: 800, pollingHertz: 500)
            let preview = try s.profiles.preview(p, at: d, manager: s.manager)
            await s.setDPIOutcome(outcome)
            if outcome == .expired {
                await #expect(throws: ProfileReviewError.invalidated) {
                    try await preview.prepare(.dpi(x: 800, y: 800), in: s.manager, profiles: s.profiles)
                }
                #expect(s.manager.pendingDPIChanges.isEmpty)
            } else {
                let plan = try await preview.prepare(.dpi(x: 800, y: 800), in: s.manager, profiles: s.profiles)
                try await plan.confirm(in: s.manager, profiles: s.profiles)
                #expect(s.manager.dpiWriteResults[d.device.id]?.outcome == (outcome == .mismatch ? .uncertain : .notSent))
                #expect(s.manager.profileReadings(at: d)?.dpi == nil)
            }
            let applied = await s.services.operations.filter { $0.hasPrefix("apply") }
            #expect(applied.count == (outcome == .expired ? 0 : 1))
            #expect(!s.manager.isDeviceBusy(d.device.id))
        }
    }

    @Test func siblingChangeAndReturnDoNotRestoreOldDestinationEvenWithSameGroupID() async throws {
        let s = try await make()
        let keyboard = try target(s, keyboard: true).device
        let discovery = BatchTestDiscovery(keyboard.interfaces)
        let manager = DeviceManager(discovery: discovery)
        manager.start()
        defer { manager.stop() }
        let destination = try #require(manager.profileDestination(for: keyboard))
        discovery.interfaces.removeFirst()
        discovery.refresh()
        discovery.interfaces = keyboard.interfaces
        discovery.refresh()
        #expect(manager.profileDestination(for: keyboard) != destination)
        #expect(manager.profileReadings(at: destination) == nil)
        let p = try s.profiles.create(name: "测试", target: .reclusaMini65USB, brightnessPercent: 50)
        #expect(throws: ProfileLibraryError.profileDoesNotMatchDevice) {
            try s.profiles.preview(p, at: destination, manager: manager)
        }
        await s.load(.mixedBrands)
        let huntsman = try target(s, keyboard: true)
        #expect(throws: ProfileLibraryError.profileDoesNotMatchDevice) {
            try s.profiles.preview(p, at: huntsman, manager: s.manager)
        }
        #expect(s.manager.devices.filter { s.manager.profileDestination(for: $0) != nil } == [huntsman.device])
        for scenario in [OfflineScenario.keyboard, .bluetooth, .unknown] {
            await s.load(scenario)
            #expect(s.manager.devices.allSatisfy { s.manager.profileDestination(for: $0) == nil })
        }
    }
}
#endif
