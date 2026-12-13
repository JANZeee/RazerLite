import SwiftUI
import RazerLiteCore

struct KeyboardPowerPanel: View {
    let device: DeviceInfo
    @ObservedObject var manager: DeviceManager

    var body: some View {
        let assessment = manager.adapterAssessment(for: device)
        let battery = assessment.capability("battery")?.session
        let charging = assessment.capability("charging")?.session
        SurfaceCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 18) {
                    powerField(.battery, session: battery)
                    Divider().frame(height: 42)
                    powerField(.charging, session: charging)
                    Button {
                        Task { await manager.refreshKeyboardPower(for: device.id, onlyMissing: false) }
                    } label: {
                        Label("刷新", systemImage: "arrow.clockwise")
                    }
                    .disabled(manager.isSuspended || manager.isDeviceBusy(device.id))
                    .help("重新读取电量和充电状态")
                }
                failure(.battery, session: battery)
                failure(.charging, session: charging)
            }
        }
        .task(id: "\(device.id)-\(manager.isSuspended)") {
            await manager.refreshKeyboardPower(for: device.id, onlyMissing: true)
        }
    }

    private func powerField(_ field: KeyboardPowerField, session: CapabilitySession?) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Label(field.title, systemImage: field == .battery ? "battery.100" : "bolt")
                if let session, session.state == .succeeded, let time = session.at {
                    Text(time.formatted(date: .omitted, time: .standard))
                        .monospacedDigit().help(time.formatted(date: .abbreviated, time: .standard))
                }
            }
            .font(.system(size: 11)).foregroundStyle(.secondary)
            if let value = session?.value {
                Text(value).font(.system(size: 18, weight: .medium, design: .rounded)).monospacedDigit()
            } else {
                Text(session?.state.title ?? "当前不可用").font(.system(size: 13)).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func failure(_ field: KeyboardPowerField, session: CapabilitySession?) -> some View {
        if let session, session.state == .failed {
            Label("\(field.title) · \(session.detail)", systemImage: "exclamationmark.circle")
                .font(.system(size: 11)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
