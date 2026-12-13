import SwiftUI
import RazerLiteCore

/// Opening the overview never sends a query. Keep the hardware shortcuts available
/// even if this connection cannot be verified or returns an unexpected response.
struct HuntsmanBrightnessPanel: View {
    let device: DeviceInfo
    @ObservedObject var manager: DeviceManager
    let showInformation: () -> Void
    @Environment(\.colorScheme) private var scheme

    private var canRead: Bool {
        manager.devices.contains(device) && KeyboardBrightnessReadService.canRead(device)
    }
    private var busy: Bool { manager.isSuspended || manager.isDeviceBusy(device.id) }

    var body: some View {
        let available = canRead
        let reading = available ? manager.keyboardBrightnessReadouts[device.id] : nil
        let inProgress = manager.readingKeyboardBrightnessIDs.contains(device.id)
        SurfaceCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 16) {
                    Image(systemName: "sun.max")
                        .font(.system(size: 23, weight: .light)).foregroundStyle(RazerTheme(scheme: scheme).accent)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Text("灯光亮度").font(.headline)
                            SmallBadge(title: available ? "实验性只读" : "暂不可读")
                        }
                        Text(available ? "配置 1 的亮度值，实际灯光可能不同" : "无法核实 USB 接口或版本，可用下方快捷键调整")
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    if available {
                        if let reading, reading.hasValue, let percent = reading.percent {
                            Text("\(percent)%")
                                .font(.system(size: 22, weight: .medium, design: .rounded)).monospacedDigit()
                                .help("读取于 \(reading.readAt.formatted(date: .abbreviated, time: .standard))")
                        }
                        Button(inProgress ? "读取中…" : reading == nil ? "读取亮度" : "重新读取") {
                            Task {
                                guard canRead, !busy else { return }
                                await manager.readKeyboardBrightness(for: device.id)
                            }
                        }
                        .disabled(busy).fixedSize()
                        .help("手动查询亮度配置，尚待真机验证。不会修改灯光。")
                    } else {
                        Button("查看接口", action: showInformation).fixedSize()
                    }
                }
                if let issue = reading?.issue {
                    Label(issue.message, systemImage: "exclamationmark.circle")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// On-keyboard shortcuts from the Huntsman Signature Edition guide, pp. 9–13.
/// No synthetic keystrokes, HID queries, or assumed current effect.
struct HuntsmanLightingShortcuts: View {
    private let effects = ["关灯", "常亮", "呼吸", "光谱循环", "波浪", "响应", "星光", "涟漪", "滚轮", "放射"]
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        SurfaceCard {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Label("灯光快捷键", systemImage: "sun.max").font(.headline)
                    Spacer()
                    SynapseWebLink().font(.caption)
                }
                HStack(spacing: 12) {
                    Text("在键盘上按").foregroundStyle(.secondary)
                    key("Fn + F11")
                    Text("调暗")
                    key("Fn + F12")
                    Text("调亮")
                }
                Divider()
                HStack(spacing: 10) {
                    key("Fn + 右 Ctrl")
                    Text("按住组合键，再按数字键切换灯效").foregroundStyle(.secondary)
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: 5), spacing: 10) {
                    ForEach(effects.indices, id: \.self) { index in
                        HStack(spacing: 7) {
                            key(String((index + 1) % 10))
                            Text(effects[index]).lineLimit(1)
                        }.accessibilityElement(children: .combine)
                    }
                }
                Text("重复按 2、3、6、7、8、0 的组合键换色，5 或 9 换方向。Safe Mode 固定红光。")
                    .font(.caption).foregroundStyle(.secondary)
            }.font(.system(size: 12))
        }
    }

    private func key(_ title: String) -> some View {
        Text(title).font(.system(size: 12, weight: .medium, design: .monospaced))
            .padding(.horizontal, 9).padding(.vertical, 5)
            .background(RazerTheme(scheme: scheme).elevated, in: RoundedRectangle(cornerRadius: 5))
    }
}
