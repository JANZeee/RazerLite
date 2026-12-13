import SwiftUI
import RazerLiteCore

struct PollingRateConfirmationView: View {
    let plan: PollingRatePlan
    let suffix: String
    let isSimulation: Bool
    let onCancel: () -> Void
    let onConfirm: () -> Void

    var body: some View {
        SettingConfirmation(
            title: isSimulation ? "模拟回报率变更" : "确认修改回报率", symbol: "waveform.path",
            device: plan.deviceName + suffix, isSimulation: isSimulation,
            before: "\(plan.before) Hz", after: "\(plan.after) Hz",
            detail: "本次只修改回报率配置，可能短暂中断无线连接。读回值不代表实际输入频率。",
            onCancel: onCancel, onConfirm: onConfirm)
    }
}

struct BrightnessConfirmationView: View {
    let plan: KeyboardBrightnessPlan
    let suffix: String
    let isSimulation: Bool
    let onCancel: () -> Void
    let onConfirm: () -> Void

    private var scope: String {
        guard let region = plan.before.regionID, let raw = plan.before.rawBrightness else {
            return "灯区信息不完整，请取消并重新检查。"
        }
        var text = "配置 \(plan.before.profileID) · 已读取灯区 \(region)。本次调整全部灯区的亮度。"
        // Different stored steps can round to the same displayed percentage.
        if plan.before.percent == plan.afterPercent {
            text += "显示百分比相同，设备原始值将从 \(raw) 改为 \(plan.afterRaw)。"
        }
        return text
    }

    private var warning: String? {
        if plan.isHuntsman {
            return "实验性调光，尚未通过真机写入验证。取消或关闭此窗口不会写入设备。"
        }
        return plan.afterPercent == 0 ? "0% 的实际关灯效果尚未在真机验证。" : nil
    }

    var body: some View {
        SettingConfirmation(
            title: isSimulation ? "模拟亮度变更" : "确认修改键盘亮度", symbol: "sun.max",
            device: plan.deviceName + suffix, isSimulation: isSimulation,
            before: plan.before.percent.map { "\($0)%" } ?? "—", after: "\(plan.afterPercent)%",
            detail: scope,
            warning: warning,
            canConfirm: plan.before.hasValue && (!plan.isHuntsman || plan.isUsable),
            onCancel: onCancel, onConfirm: onConfirm)
    }
}

private struct SettingConfirmation: View {
    let title: String
    let symbol: String
    let device: String
    let isSimulation: Bool
    let before: String
    let after: String
    let detail: String
    var warning: String? = nil
    var canConfirm = true
    let onCancel: () -> Void
    let onConfirm: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Label(title, systemImage: symbol).font(.system(size: 22, weight: .semibold))
            if isSimulation {
                Text("模拟数据 · 没有真实设备通信。").font(.system(size: 12)).foregroundStyle(.orange)
            }
            Text(device).font(.system(size: 12)).foregroundStyle(.secondary)
            HStack(spacing: 14) {
                Text(before)
                Image(systemName: "arrow.right").foregroundStyle(.secondary)
                Text(after).bold()
            }
            .font(.system(size: 28, weight: .light, design: .rounded)).monospacedDigit()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("从 \(before) 改为 \(after)")
            VStack(alignment: .leading, spacing: 8) {
                Text(detail)
                if let warning { Text(warning).foregroundStyle(.orange) }
                Text("确认后仅写入一次并读回，设置可能保存到设备。重启后能否保留尚未验证。")
            }.font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
            Text("60 秒内有效。写入前重新检查，配置变化即中止。失败后不自动重试或回滚。")
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("取消", action: onCancel).keyboardShortcut(.cancelAction)
                Spacer()
                Button(isSimulation ? "确认模拟应用" : "确认写入设备", action: onConfirm)
                    .buttonStyle(.borderedProminent).disabled(!canConfirm)
            }
        }.padding(28).frame(width: 480)
    }
}
