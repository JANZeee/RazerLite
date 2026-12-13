import Foundation
import Testing
@testable import RazerLiteCore

struct DPIProfileDraftTests {
    private let initial = MouseDPIState(activeStage: 1, stages: [.init(x: 2846, y: 2846), .init(x: 800, y: 1600)])

    @Test func deviceValuesArriveLateAndFollowSwitchesWithoutRounding() {
        var draft = DPIProfileDraft()
        draft.synchronizeDevice(nil)
        #expect(draft.input.x.isEmpty && draft.change(for: nil) == nil)
        draft.synchronizeDevice(initial)
        #expect(draft.input == ViperDPIInput(x: 2846, y: 2846))
        #expect(draft.change(for: initial) == nil)
        let switched = MouseDPIState(activeStage: 2, stages: initial.stages)
        draft.synchronizeDevice(switched)
        #expect(draft.input == ViperDPIInput(x: 800, y: 1600))
        draft.input.editY("2000")
        #expect(draft.change(for: switched) == .init(stage: 2, x: 800, y: 2000))
        #expect(draft.change(for: initial) == nil)
    }

    @Test func manualDraftSurvivesSwitchAndRequiresExplicitRetargeting() {
        var draft = DPIProfileDraft()
        draft.synchronizeDevice(initial)
        draft.input.editX("1200")
        let switched = MouseDPIState(activeStage: 2, stages: initial.stages)
        draft.synchronizeDevice(nil)
        draft.synchronizeDevice(switched)
        #expect(draft.input == ViperDPIInput(x: 1200, y: 1200))
        #expect(draft.baseline == initial && draft.change(for: switched) == nil)
        draft.keepInput(for: switched)
        #expect(draft.change(for: switched) == .init(stage: 2, x: 1200, y: 1200))
        draft.loadCurrent(switched)
        draft.synchronizeDevice(initial)
        #expect(draft.input.matches(initial.current))
    }

    @Test func incompleteTextAndLinkPreferenceSurviveRefreshAndConflicts() {
        var draft = DPIProfileDraft()
        draft.input.editX("123")
        draft.input.editX("")
        draft.synchronizeDevice(initial)
        #expect(draft.input.x.isEmpty && draft.input.y.isEmpty)
        draft.loadCurrent(initial)
        draft.input.setLinked(false)
        draft.input.editX("28x")
        let changed = MouseDPIState(activeStage: 1, stages: [.init(x: 1200, y: 1200), initial.stages[1]])
        draft.synchronizeDevice(changed)
        #expect(draft.input.x == "28x" && draft.input.y == "2846" && !draft.input.axesLinked)
        #expect(draft.baseline == initial && draft.change(for: changed) == nil)
    }

    @Test func profileBeforeFirstReadAndAcrossSwitchesStaysAnExplicitTarget() throws {
        let profile = try MouseDPIProfile(name: "办公", target: .viperV4ProDPI, x: 800, y: 1600)
        var draft = DPIProfileDraft()
        draft.synchronize(profile: profile, isBusy: false)
        #expect(draft.change(for: nil) == nil)
        let switched = MouseDPIState(activeStage: 2, stages: initial.stages)
        draft.synchronizeDevice(switched)
        draft.synchronizeDevice(initial)
        #expect(draft.loadedProfileID == profile.id)
        #expect(draft.change(for: initial) == .init(stage: 1, x: 800, y: 1600))
        draft.input.editX("400")
        draft.synchronizeDevice(switched)
        #expect(draft.input.x == "400" && draft.change(for: switched) == nil)
    }

    @Test func successAppliesOnlyToMatchingTextAndCompleteCurrentReadback() {
        var draft = DPIProfileDraft()
        draft.synchronizeDevice(initial)
        draft.input.editX("2800")
        let applied = MouseDPIState(activeStage: 1, stages: [.init(x: 2800, y: 2800), initial.stages[1]])
        let result = MouseDPIWriteResult(deviceID: "test", interfaceID: 1, completedAt: .now, outcome: .verified,
                                         attemptedWrite: true, readback: applied, message: "ok")
        draft.synchronizeDevice(applied)
        #expect(draft.isVerified(result, for: applied))
        #expect(!draft.isVerified(result, for: nil))
        let otherEdit = MouseDPIState(activeStage: 1, stages: [applied.current, .init(x: 800, y: 800)])
        draft.synchronizeDevice(otherEdit)
        #expect(!draft.isVerified(result, for: otherEdit))
        draft.synchronizeDevice(applied)
        draft.input.editX("3200")
        #expect(!draft.isVerified(result, for: applied))
        draft.input.editX("2800")
        #expect(draft.isVerified(result, for: applied))
    }

    @Test func ordinaryUpdatesPreserveEditedTextIncludingUpdatesToTheSameProfile() throws {
        let profile = try MouseDPIProfile(name: "办公", target: .viperV4ProDPI, x: 800, y: 1600)
        var draft = DPIProfileDraft()
        draft.synchronize(profile: profile, isBusy: false)
        #expect(draft.input.x == "800" && draft.input.y == "1600" && !draft.input.axesLinked)
        draft.input.editX("1200")
        draft.synchronize(profile: profile, isBusy: false)
        let updated = try MouseDPIProfile(id: profile.id, name: profile.name, target: profile.target, x: 2400, y: 2400)
        draft.synchronize(profile: updated, isBusy: false)
        #expect(draft.input.x == "1200" && draft.input.y == "1600")
    }

    @Test func explicitlyChoosingTheSameProfileAgainReplacesTheDraftOnce() throws {
        let profile = try MouseDPIProfile(name: "办公", target: .viperV4ProDPI, x: 800, y: 800)
        var draft = DPIProfileDraft()
        draft.synchronize(profile: profile, isBusy: false)
        draft.input.editX("1600")
        let request = DPIProfileLoadRequest(profile: profile)
        draft.synchronize(profile: profile, request: request, isBusy: false)
        #expect(draft.input.x == "800" && draft.input.y == "800")
        draft.input.editY("2400")
        draft.synchronize(profile: profile, request: request, isBusy: false)
        #expect(draft.input.x == "2400" && draft.input.y == "2400")
        draft.synchronize(profile: profile, request: .init(profile: profile), isBusy: false)
        #expect(draft.input.x == "800" && draft.input.y == "800")
    }

    @Test func busySelectionCannotReplaceTheDraftOrReplayAfterTheOperationFinishes() throws {
        let first = try MouseDPIProfile(name: "办公", target: .viperV4ProDPI, x: 800, y: 800)
        let second = try MouseDPIProfile(name: "游戏", target: .viperV4ProDPI, x: 1600, y: 1600)
        var draft = DPIProfileDraft()
        draft.synchronize(profile: first, isBusy: false)
        draft.input.editX("1200")
        let request = DPIProfileLoadRequest(profile: second)
        draft.synchronize(profile: second, request: request, isBusy: true)
        draft.synchronize(profile: second, request: request, isBusy: false)
        draft.reload(second, isBusy: true)
        #expect(draft.input.x == "1200" && draft.loadedProfileID == first.id)
        draft.synchronize(profile: second, request: .init(profile: second), isBusy: false)
        #expect(draft.input.x == "1600" && draft.loadedProfileID == second.id)
    }

    @Test func mismatchedRequestDoesNotLoadOrFallBackToAnotherSelection() throws {
        let first = try MouseDPIProfile(name: "办公", target: .viperV4ProDPI, x: 800, y: 800)
        let second = try MouseDPIProfile(name: "游戏", target: .viperV4ProDPI, x: 1600, y: 1600)
        var draft = DPIProfileDraft()
        draft.synchronize(profile: first, isBusy: false)
        draft.input.editX("1200")
        let stale = DPIProfileLoadRequest(profile: first)
        draft.synchronize(profile: second, request: stale, isBusy: false)
        draft.synchronize(profile: second, request: stale, isBusy: false)
        #expect(draft.input.x == "1200" && draft.loadedProfileID == first.id)
        // Ordinary navigation clears the request, allowing a genuinely new selection.
        draft.synchronize(profile: second, isBusy: false)
        #expect(draft.input.x == "1600" && draft.loadedProfileID == second.id)
    }
}
