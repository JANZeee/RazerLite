import SwiftUI
import RazerLiteCore

struct KeyboardPowerPanel: View {
    let device: DeviceInfo
    @ObservedObject var manager: DeviceManager
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let assessment = manager.adapterAssessment(for: device)
        let battery = assessment.capability("battery")?.session
        let charging = assessment.capability("charging")?.session
        let target = manager.batteryTarget(for: device)
        let reclusa = DeviceReadRegistry.backends(for: device).contains(.reclusaMini65USB)
        let summary = manager.batterySummary(for: device)
        SurfaceCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 18) {
                    powerField(.battery, session: battery, summary: summary)
                    Divider().frame(height: 42)
                    powerField(.charging, session: charging)
                    let needRetry = battery?.needsManualRetry == true || charging?.needsManualRetry == true
                    if reclusa && !needRetry && !assessment.hasReceiverTimeout {
                        Button {
                            Task {
                                guard matches(target), !manager.isDeviceBusy(device.id) else { return }
                                await manager.refreshKeyboardPower(for: device.id, onlyMissing: false)
                            }
                        } label: {
                            Label("刷新", systemImage: "arrow.clockwise")
                        }
                        .help("先读取电量，成功后再查询充电状态")
                    } else {
                        // Failures can be retried independently. Experimental routes are always manual.
                        VStack(alignment: .trailing, spacing: 6) {
                            Button(reclusa ? "读取电量" : "试读电量") {
                                Task {
                                    guard let target, matches(target), !manager.isDeviceBusy(device.id) else { return }
                                    await manager.readBattery(for: device, target: target)
                                }
                            }
                            Button(reclusa ? "读取充电状态" : "试读充电状态") {
                                Task {
                                    guard matches(target), !manager.isDeviceBusy(device.id) else { return }
                                    await manager.readKeyboardPower(for: device.id, field: .charging)
                                }
                            }
                        }.controlSize(.small)
                    }
                }
                .disabled(target == nil || manager.isDeviceBusy(device.id))
                if !reclusa {
                    Text("实验性只读 · 待真机验证").font(.caption).foregroundStyle(.secondary)
                }
                failure(.battery, session: battery)
                failure(.charging, session: charging)
            }
        }
        .task(id: target) {
            guard device.isKnownUSBReceiver, target?.backend == .reclusaMini65USB, matches(target) else { return }
            await manager.refreshKeyboardPower(for: device.id, onlyMissing: true)
        }
    }

    private func matches(_ target: BatteryRefreshTarget?) -> Bool {
        guard let target else { return false }
        return manager.devices.contains(device) && manager.batteryTarget(for: device) == target
    }

    private func powerField(_ field: KeyboardPowerField, session: CapabilitySession?, summary: MenuBatterySummary? = nil) -> some View {
        let percent = summary?.percent
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Label(field.title, systemImage: field == .battery ? percent.map(batterySymbol) ?? "battery.0" : "bolt")
                if let session, session.state == .succeeded, let time = session.at {
                    Text(time.formatted(date: .omitted, time: .standard))
                        .monospacedDigit().help(time.formatted(date: .abbreviated, time: .standard))
                }
            }
            .font(.system(size: 11)).foregroundStyle(.secondary)
            if let value = session?.value {
                Text(value).font(.system(size: 18, weight: .medium, design: .rounded)).monospacedDigit()
                    .foregroundStyle(percent.map { RazerTheme(scheme: scheme).batteryColor($0, normal: .primary) } ?? Color.primary)
                if let source = summary?.source {
                    Text(source).font(.system(size: 10)).foregroundStyle(.secondary)
                }
            } else {
                Text(session?.state.title ?? "当前不可用").font(.system(size: 13)).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func failure(_ field: KeyboardPowerField, session: CapabilitySession?) -> some View {
        if let session, session.state == .failed {
            Label("\(field.title) · \(session.readHint(for: device))", systemImage: "exclamationmark.circle")
                .font(.system(size: 11)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
