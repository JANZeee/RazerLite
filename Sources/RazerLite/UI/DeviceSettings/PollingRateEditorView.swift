import SwiftUI
import RazerLiteCore

@MainActor
private final class PollingRateEditorState: ObservableObject {
    @Published var hertz: Int?
}

struct PollingRateEditorView: View {
    let device: DeviceInfo
    @ObservedObject var manager: DeviceManager
    @StateObject private var editor = PollingRateEditorState()
    private var busy: Bool { manager.isSuspended || manager.isDeviceBusy(device.id) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Divider()
            Picker("回报率", selection: Binding(get: { editor.hertz }, set: { hertz in
                editor.hertz = hertz
                guard let hertz else { return }
                Task { await manager.preparePollingChange(for: device.id, hertz: hertz) }
            })) {
                Text("选择回报率").tag(Int?.none)
                ForEach(PollingRateControlService.supportedRates(for: device), id: \.self) { hertz in
                    Text("\(hertz) Hz").tag(Optional(hertz))
                }
                if let hertz = editor.hertz, !PollingRateControlService.supportedRates(for: device).contains(hertz) {
                    Text("\(hertz) Hz · 当前").tag(Optional(hertz))
                }
            }.frame(maxWidth: 280).disabled(busy)
            Text("选择后确认应用，可能短暂中断无线连接。")
                .font(.system(size: 10)).foregroundStyle(.secondary)
            if let error = manager.pollingWriteErrors[device.id] {
                Text(error).font(.system(size: 11)).foregroundStyle(.red)
            }
            if let result = manager.pollingWriteResults[device.id],
               (manager.pollingReadouts[device.id]?.readAt ?? .distantPast) <= result.completedAt {
                Label(result.message, systemImage: result.outcome == .verified ? "checkmark.circle" : "exclamationmark.triangle")
                    .font(.system(size: 11)).foregroundStyle(result.outcome == .verified ? Color.secondary : .orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .sheet(item: Binding(get: { manager.pendingPollingChanges[device.id] }, set: { value in
            if value == nil { manager.cancelPollingChange(for: device.id) }
        })) { plan in
            PollingRateConfirmationView(
                plan: plan, suffix: DeviceDashboard.suffix(for: device, in: manager.physicalDevices),
                isSimulation: manager.isSimulation,
                onCancel: { manager.cancelPollingChange(for: device.id) },
                onConfirm: { Task { await manager.confirmPollingChange(for: device.id, planID: plan.id) } })
        }
        .onAppear {
            if let current = manager.pollingReadouts[device.id]?.configuredHertz { editor.hertz = current }
        }
        .onChange(of: manager.pollingReadouts[device.id]?.configuredHertz) { value in
            if manager.pendingPollingChanges[device.id] == nil { editor.hertz = value }
        }
        .onChange(of: manager.pendingPollingChanges[device.id]?.id) { value in
            if value == nil, let current = manager.pollingReadouts[device.id]?.configuredHertz { editor.hertz = current }
        }
        .onChange(of: manager.pollingWriteErrors[device.id]) { value in
            if value != nil { editor.hertz = nil }
        }
        .onDisappear { manager.cancelPollingChange(for: device.id) }
    }
}
