import SwiftUI
import RazerLiteCore

struct PerformancePanel: View {
    let device: DeviceInfo
    var telemetry: MouseTelemetry? = nil
    var polling: MousePollingReading? = nil
    var manager: DeviceManager? = nil
    var isReadingPolling = false
    var pollingDisabled = false
    var onReadPolling: () -> Void = {}

    var body: some View {
        let status = manager?.adapterAssessment(for: device).capability("dpi")?.session.state
        SurfaceCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("DPI 档位", systemImage: "scope").font(.headline)
                    Spacer()
                    if let dpi = telemetry?.dpi {
                        SmallBadge(title: "第 \(dpi.activeStage) 档")
                    } else {
                        SmallBadge(title: status?.title ?? "尚未读取")
                    }
                }
                if !MouseReadService.canRead(device) {
                    Text("此型号暂不支持性能查询。").font(.callout).foregroundStyle(.secondary)
                } else if let dpi = telemetry?.dpi {
                    DPIStageStrip(device: device, dpi: dpi, manager: manager)
                }
                Divider()
                HStack {
                    Label("回报率配置", systemImage: "waveform.path").font(.headline)
                        .help("设备配置值，非实测输入频率")
                    Spacer()
                    if let reading = polling {
                        Text(reading.readAt.formatted(date: .omitted, time: .standard))
                            .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                            .help((reading.issue == nil ? "取得于 " : "尝试于 ") + reading.readAt.formatted())
                    }
                    if let hertz = polling?.configuredHertz {
                        Text(String(hertz) + " Hz").font(.headline).monospacedDigit()
                    }
                    if PollingRateReadService.canRead(device) {
                        Button(action: onReadPolling) {
                            if isReadingPolling {
                                Text("读取中…")
                            } else if polling?.configuredHertz != nil {
                                Image(systemName: "arrow.clockwise")
                            } else {
                                Text(polling?.issue == nil ? "读取回报率" : "重试回报率")
                            }
                        }
                        .accessibilityLabel("读取回报率").help("单独读取回报率配置")
                        .disabled(isReadingPolling || pollingDisabled)
                    } else {
                        SmallBadge(title: "不可用")
                    }
                }
                if let manager, PollingRateReadService.canRead(device) {
                    PollingRateEditorView(device: device, manager: manager)
                }
                if let issue = polling?.issue {
                    HStack {
                        if let kind = issue.kind { SmallBadge(title: kind.title, color: .orange) }
                        Text(issue.message).font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }
}

/// The overview and performance page share one stage selector. A click can
/// only prepare a review for the same attachment and complete DPI table.
struct DPIStageStrip: View {
    let device: DeviceInfo
    let dpi: MouseDPIState
    let manager: DeviceManager?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let connection = manager?.manualReadConnection(for: device)
        let theme = RazerTheme(scheme: scheme)
        HStack(spacing: 8) {
            ForEach(dpi.stages.indices, id: \.self) { index in
                let stage = dpi.stages[index]
                let selected = dpi.activeStage == index + 1
                Button {
                    guard !selected, let manager, let connection else { return }
                    Task { @MainActor in
                        await manager.prepareDPIStageSwitch(for: device, connection: connection, baseline: dpi, stage: index + 1)
                    }
                } label: {
                    VStack(spacing: 5) {
                        HStack(spacing: 4) {
                            if selected { Image(systemName: "checkmark").fontWeight(.bold) }
                            Text("\(index + 1) 档")
                        }.font(.caption).foregroundStyle(selected ? theme.accent : Color.secondary)
                        Text(stage.x == stage.y ? String(stage.x) : String(stage.x) + " / " + String(stage.y))
                            .font(.system(size: 14, weight: .semibold, design: .rounded))
                            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.68)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 8).padding(.horizontal, 5)
                    .background(selected ? theme.selected : theme.elevated, in: RoundedRectangle(cornerRadius: 9))
                    .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(selected ? theme.accent : theme.line) }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(selected ? theme.accent : Color.primary)
                .allowsHitTesting(!selected)
                .disabled(connection == nil || manager?.isDeviceBusy(device.id) == true)
                .accessibilityLabel("第 \(index + 1) 档，X \(stage.x) / Y \(stage.y) DPI")
                .accessibilityAddTraits(selected ? .isSelected : [])
                .help(selected ? "当前档位" : "切换到第 \(index + 1) 档，确认后应用")
            }
        }
    }
}

struct ButtonMappingPanel: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        SurfaceCard {
            VStack(spacing: 22) {
                HStack(spacing: 10) {
                    ForEach(["command", "option", "shift"], id: \.self) { symbol in
                        Image(systemName: symbol).font(.system(size: 26, weight: .light))
                            .foregroundStyle(RazerTheme(scheme: scheme).accent)
                            .frame(width: 64, height: 64)
                            .background(RazerTheme(scheme: scheme).elevated, in: RoundedRectangle(cornerRadius: 12))
                    }
                }
                VStack(spacing: 10) {
                    Text("按键映射").font(.system(size: 24, weight: .semibold))
                    Text("按键映射与宏暂未开放。")
                        .font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center).lineSpacing(5)
                }
            }.padding(.vertical, 64).frame(maxWidth: .infinity)
        }
    }
}
