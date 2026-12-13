/// Local text and the device snapshot those edits were made against.
public struct DPIStagesDraft: Sendable {
    public private(set) var baseline: MouseDPIState?
    public var rows: [ViperDPIInput] = []

    public init() {}

    public var hasEdits: Bool {
        guard let baseline else { return false }
        return rows.count != baseline.stages.count || rows.indices.contains { !rows[$0].matches(baseline.stages[$0]) }
    }

    public mutating func reload(_ state: MouseDPIState) {
        baseline = state
        rows = state.stages.map { ViperDPIInput(x: $0.x, y: $0.y) }
    }

    /// Switching the active stage must not reset an unfinished edit, even invalid text.
    /// Merge only non-conflicting rows. On conflict keep the entire old snapshot so
    /// a subsequent check cannot submit stale data.
    public mutating func synchronizeDevice(_ latest: MouseDPIState?) {
        guard let latest else { return }
        guard let old = baseline else { return reload(latest) }
        guard rows.count == old.stages.count else { return }
        if rows.count != latest.stages.count {
            if !hasEdits { reload(latest) }
            return
        }
        var next = rows
        for index in rows.indices where old.stages[index] != latest.stages[index] {
            let stage = latest.stages[index]
            if rows[index].matches(stage) { continue }
            guard rows[index].matches(old.stages[index]) else { return }
            next[index] = ViperDPIInput(x: stage.x, y: stage.y)
        }
        rows = next
        baseline = latest
    }

    public func changes(for latest: MouseDPIState?) -> [MouseDPIStageChange]? {
        guard let baseline, latest == baseline, rows.count == baseline.stages.count else { return nil }
        var changes: [MouseDPIStageChange] = []
        for index in rows.indices {
            if rows[index].matches(baseline.stages[index]) { continue }
            guard let target = rows[index].target else { return nil }
            changes.append(.init(stage: index + 1, x: target.x, y: target.y))
        }
        return changes.isEmpty ? nil : changes
    }

    public var validationMessage: String? {
        guard let baseline, rows.count == baseline.stages.count else { return nil }
        for index in rows.indices {
            if rows[index].x.isEmpty && rows[index].y.isEmpty { return "第 \(index + 1) 档：请填写 DPI。" }
            if let message = rows[index].validationMessage(preserving: baseline.stages[index]) {
                return "第 \(index + 1) 档：\(message)"
            }
        }
        return nil
    }
}
