import SwiftUI
import RazerLiteCore

/// Both stage selectors present the same review. A dismissal from an older
/// sheet must never cancel its replacement.
struct DPIReviewPresenter: ViewModifier {
    let device: DeviceInfo
    @ObservedObject var manager: DeviceManager

    func body(content: Content) -> some View {
        let id = device.id
        let connection = manager.manualReadConnection(for: device)
        let pending = manager.pendingDPIChanges[id]
        content
            .sheet(item: Binding(get: { manager.pendingDPIChanges[id] }, set: { value in
                if value == nil, let pending { manager.cancelDPIChange(for: id, planID: pending.id) }
            })) { plan in
                DPIConfirmationView(plan: plan, suffix: DeviceDashboard.suffix(for: device, in: manager.physicalDevices),
                                    isSimulation: manager.isSimulation,
                                    onCancel: { manager.cancelDPIChange(for: id, planID: plan.id) },
                                    onConfirm: {
                    Task { @MainActor in
                        guard let connection, manager.manualReadConnection(for: device) == connection else { return }
                        await manager.confirmDPIChange(for: id, planID: plan.id)
                    }
                })
            }
            .task(id: pending?.id) {
                guard let pending else { return }
                do { try await Task.sleep(for: pending.remainingValidity) } catch { return }
                guard !Task.isCancelled else { return }
                manager.expireDPIChange(for: id, planID: pending.id)
            }
            .onDisappear {
                guard let connection, manager.manualReadConnection(for: device) == connection else { return }
                manager.cancelDPIChange(for: id, planID: pending?.id)
            }
    }
}
