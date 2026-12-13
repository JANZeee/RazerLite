import Testing
@testable import RazerLiteCore

struct DPIStagesDraftTests {
    private let initial = MouseDPIState(activeStage: 1, stages: [
        .init(x: 400, y: 400), .init(x: 800, y: 800), .init(x: 2846, y: 2846)
    ])

    @Test func delayedReadingAndSwitchPreserveEvenUnfinishedRows() {
        var draft = DPIStagesDraft()
        draft.synchronizeDevice(nil)
        #expect(draft.rows.isEmpty)
        draft.synchronizeDevice(initial)
        #expect(draft.rows[2].matches(initial.stages[2]))
        draft.rows[0].editX("")
        draft.rows[1].setLinked(false)
        draft.rows[1].editY("bad")
        let before = draft.rows
        let switched = MouseDPIState(activeStage: 3, stages: initial.stages)
        draft.synchronizeDevice(nil)
        draft.synchronizeDevice(switched)
        #expect(draft.baseline == switched && draft.rows == before)
        #expect(draft.hasEdits && draft.validationMessage != nil && draft.changes(for: switched) == nil)
        draft.rows[0].editX("600")
        draft.rows[1].editY("1200")
        #expect(draft.validationMessage == nil)
        #expect(draft.changes(for: switched) == [
            .init(stage: 1, x: 600, y: 600), .init(stage: 2, x: 800, y: 1200)
        ])
        #expect(draft.changes(for: nil) == nil && draft.changes(for: initial) == nil)
    }

    @Test func unrelatedChangesMergeAndReadbackClearsOnlySubmittedDifferences() throws {
        var draft = DPIStagesDraft()
        draft.reload(initial)
        draft.rows[1].editX("1200")
        let singleEdit = try ViperV4DPIProtocol.replacingCurrent(in: initial, x: 600, y: 600)
        draft.synchronizeDevice(singleEdit)
        #expect(draft.rows[0].matches(singleEdit.current))
        let changes = try #require(draft.changes(for: singleEdit))
        #expect(changes == [.init(stage: 2, x: 1200, y: 1200)])
        let applied = try ViperV4DPIProtocol.replacingStages(in: singleEdit, changes: changes)
        draft.synchronizeDevice(applied)
        #expect(!draft.hasEdits && draft.baseline == applied && draft.changes(for: applied) == nil)
        #expect(draft.rows[2].x == "2846")
    }

    @Test func conflictingUpdatesLeaveAllRowsIntactAndPreventSubmission() {
        var draft = DPIStagesDraft()
        draft.reload(initial)
        draft.rows[1].editX("1250")
        let before = draft.rows
        let changed = MouseDPIState(activeStage: 1, stages: [
            .init(x: 600, y: 600), .init(x: 1600, y: 1600), initial.stages[2]
        ])
        draft.synchronizeDevice(changed)
        #expect(draft.baseline == initial && draft.rows == before)
        #expect(draft.changes(for: changed) == nil)
        let fewer = MouseDPIState(activeStage: 1, stages: [initial.current])
        draft.synchronizeDevice(fewer)
        #expect(draft.baseline == initial && draft.rows == before && draft.changes(for: fewer) == nil)
        draft.reload(changed)
        #expect(draft.baseline == changed && draft.rows[1].x == "1600")
        draft.synchronizeDevice(fewer)
        #expect(draft.rows.count == 1 && draft.baseline == fewer)
    }
}
