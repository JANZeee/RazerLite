import SwiftUI
import RazerLiteCore

struct KeyboardPollingPanel: View {
    let device: DeviceInfo
    @ObservedObject var manager: DeviceManager

    var body: some View {
        let connection = manager.manualReadConnection(for: device)
        SurfaceCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Label("回报率配置", systemImage: "waveform.path").font(.headline)
                        .help("仅限 125–1000 Hz，显示值为设备配置。")
                    Spacer()
                    Text(manager.pollingReadouts[device.id]?.configuredHertz.map { String($0) + " Hz" } ?? "未读取")
                        .font(.system(size: 16, weight: .medium, design: .rounded)).monospacedDigit()
                    Button {
                        Task {
                            guard let connection, manager.manualReadConnection(for: device) == connection else { return }
                            await manager.readPollingRate(for: device.id)
                        }
                    } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .disabled(manager.isSuspended || manager.isDeviceBusy(device.id))
                    .accessibilityLabel("刷新回报率")
                }
                if let issue = manager.pollingReadouts[device.id]?.issue {
                    Text(issue.message).font(.system(size: 11)).foregroundStyle(.secondary)
                }
                PollingRateEditorView(device: device, manager: manager)
            }
        }
    }
}
