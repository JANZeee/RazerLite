import Foundation

/// A view captures this at presentation time so a click cannot retarget a replacement device.
/// Neither the snapshot nor the Bluetooth cache is stored in preferences.
public struct BatteryBatchPlan: Sendable {
    struct Entry: Sendable {
        let device: DeviceInfo
        let target: BatteryRefreshTarget
        let revision: UUID?
    }
    let entries: [Entry]
    public var count: Int { entries.count }
    public var readyCount: Int { entries.filter { $0.revision != nil }.count }
    public var names: [String] { entries.map { $0.device.product } }
}

public struct BatteryBatchProgress: Sendable, Equatable {
    public let completed: Int
    public let total: Int
}

/// Counts for the last explicit action. Current percentages live only in the individual readings.
public struct BatteryBatchResult: Sendable, Equatable {
    public internal(set) var updated = 0
    public internal(set) var failed = 0
    public internal(set) var skipped = 0
    public var total: Int { updated + failed + skipped }

    public var summary: String {
        var parts = updated > 0 || total == 0 ? ["已更新 \(updated) 台"] : []
        if failed > 0 { parts.append("\(failed) 台未取得") }
        if skipped > 0 { parts.append("跳过 \(skipped) 台") }
        return parts.joined(separator: " · ")
    }
}
