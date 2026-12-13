import SwiftUI
import RazerLiteCore

/// Keep the independent charging query available when battery or DPI failed.
struct ChargingStatusPanel: View {
    let reading: MouseChargingReading?
    let isReading: Bool
    let disabled: Bool
    let onRead: () -> Void

    var body: some View {
        HStack(spacing: 9) {
            Label("充电", systemImage: reading?.state == .charging ? "battery.100.bolt" : "bolt")
                .foregroundStyle(.secondary)
            Spacer(minLength: 4)
            if let reading, let state = reading.state, reading.issue == nil {
                Text(state.title).fontWeight(.medium)
                    .help("读取于 \(reading.readAt.formatted())。未充电不代表已充满。")
            }
            Button(action: onRead) {
                if isReading { Text("读取中…") }
                else if reading?.state != nil && reading?.issue == nil { Image(systemName: "arrow.clockwise") }
                else { Text(reading == nil ? "读取" : "重试") }
            }
            .disabled(disabled || isReading)
            .controlSize(.small)
            .accessibilityLabel("读取充电状态").help("单独查询充电状态")
        }
        if let reading, let issue = reading.issue {
            Text(issue.kind?.title ?? issue.message).font(.caption).foregroundStyle(.orange)
                .help(issue.message + " · " + reading.readAt.formatted())
        }
    }
}
