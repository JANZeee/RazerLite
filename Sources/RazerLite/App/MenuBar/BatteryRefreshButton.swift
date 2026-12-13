import SwiftUI
import RazerLiteCore

extension CapabilitySession {
    func batteryRetryHint(for device: DeviceInfo) -> String? {
        guard state == .failed, failureKind == .timeout else { return nil }
        switch DeviceReadRegistry.backends(for: device).first {
        case .viperV4USB: return "可先移动鼠标，再重试"
        case .reclusaMini65USB, .blackWidowLowProfileUSB: return "可先唤醒键盘，再重试"
        default: return nil
        }
    }
}

/// The plan binds each item to the connection visible when the action was displayed.
struct BatteryRefreshButton: View {
    @ObservedObject var manager: DeviceManager
    let inMenu: Bool

    var body: some View {
        let plan = manager.batteryBatchPlan
        let progress = manager.batteryBatchProgress
        if progress != nil || plan.count >= (inMenu ? 1 : 2) {
            let title = progress.map { "刷新电量 \($0.completed)/\($0.total)…" }
                ?? (plan.count == 1 ? "刷新电量" : "刷新电量（\(plan.count) 台）")
            Button {
                Task { await manager.refreshBatteries(plan) }
            } label: {
                if inMenu {
                    Text(title)
                } else {
                    Label(title, systemImage: "arrow.clockwise")
                }
            }
            .disabled(progress != nil || plan.readyCount == 0)
            .help("仅读取电量，跳过忙碌的设备。\n" + plan.names.joined(separator: "、"))
        }
    }
}
