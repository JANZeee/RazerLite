import SwiftUI
import RazerLiteCore

/// Both keyboards and mice use a single row of the rates approved for their route.
/// The highlight follows a device reading, never a click or pending plan.
struct PollingRateEditorView: View {
    let device: DeviceInfo
    @ObservedObject var manager: DeviceManager
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let id = device.id
        let reading = manager.pollingReadouts[id]
        let pending = manager.pendingPollingChanges[id]
        let connection = manager.manualReadConnection(for: device)
        VStack(alignment: .leading, spacing: 10) {
            if let connection, let reading, reading.issue == nil, let rate = reading.configuredHertz {
                rateButtons(current: rate, connection: connection)
            }
            if let error = manager.pollingWriteErrors[id] {
                Text(error).font(.caption).foregroundStyle(.red)
            }
            if let result = manager.pollingWriteResults[id], result.isRelevant(to: reading) {
                Label(result.message, systemImage: result.outcome == .verified ? "checkmark.circle" : "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(result.outcome == .verified ? Color.secondary : .orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .sheet(item: Binding(get: { manager.pendingPollingChanges[id] }, set: { value in
            if value == nil, let pending { manager.cancelPollingChange(for: id, planID: pending.id) }
        })) { plan in
            PollingRateConfirmationView(
                plan: plan, suffix: DeviceDashboard.suffix(for: device, in: manager.physicalDevices),
                isSimulation: manager.isSimulation,
                onCancel: { manager.cancelPollingChange(for: id, planID: plan.id) },
                onConfirm: {
                    Task { @MainActor in
                        guard let connection, manager.manualReadConnection(for: device) == connection else { return }
                        await manager.confirmPollingChange(for: id, planID: plan.id)
                    }
                })
        }
        .task(id: pending?.id) {
            guard let pending else { return }
            do { try await Task.sleep(for: pending.remainingValidity) } catch { return }
            guard !Task.isCancelled else { return }
            manager.expirePollingChange(for: id, planID: pending.id)
        }
        .onDisappear {
            guard let connection, manager.manualReadConnection(for: device) == connection else { return }
            manager.cancelPollingChange(for: id, planID: pending?.id)
        }
    }

    private func rateButtons(current: Int, connection: UUID) -> some View {
        let rates = PollingRateControlService.supportedRates(for: device)
        let theme = RazerTheme(scheme: scheme)
        return HStack(spacing: 6) {
            ForEach(rates, id: \.self) { rate in
                let selected = current == rate
                Button {
                    Task { @MainActor in
                        await manager.preparePollingChange(for: device, connection: connection, current: current, hertz: rate)
                    }
                } label: {
                    Text(String(rate) + " Hz").font(.system(size: 12, weight: .medium)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(selected ? theme.selected : theme.elevated, in: RoundedRectangle(cornerRadius: 7))
                        .overlay {
                            if selected { RoundedRectangle(cornerRadius: 7).strokeBorder(theme.accent) }
                        }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .foregroundStyle(selected ? theme.accent : Color.primary)
                    .allowsHitTesting(!selected)
                    .disabled(manager.isDeviceBusy(device.id))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .help(selected ? "当前配置" : "确认后应用，可能短暂中断无线连接。")
            }
        }
    }
}
