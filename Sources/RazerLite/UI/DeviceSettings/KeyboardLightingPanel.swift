import SwiftUI
import RazerLiteCore

@MainActor
private final class KeyboardLightingDraft: ObservableObject {
    @Published var deviceID: String?
}

struct KeyboardLightingPanel: View {
    let device: DeviceInfo
    @ObservedObject var manager: DeviceManager
    @Environment(\.colorScheme) private var scheme
    @StateObject private var draft = KeyboardLightingDraft()

    private var theme: RazerTheme { RazerTheme(scheme: scheme) }
    private var reading: KeyboardBrightnessReading? { manager.keyboardBrightnessReadouts[device.id] }
    private var currentPercent: Int? { reading?.hasValue == true ? reading?.percent : nil }
    private var target: Int? { manager.liveBrightnessTargets[device.id] }
    private var displayed: Double? { target.map(Double.init) ?? currentPercent.map(Double.init) }
    private var busy: Bool { !manager.canAdjustLiveBrightness(for: device.id) }
    private var isReading: Bool { manager.readingKeyboardBrightnessIDs.contains(device.id) }

    var body: some View {
        let connection = manager.manualReadConnection(for: device)
        SurfaceCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 14) {
                    Image(systemName: "sun.max")
                        .font(.system(size: 19)).foregroundStyle(theme.accent)
                    HStack(spacing: 10) {
                        Text("亮度").font(.headline)
                        if target != nil || isReading || currentPercent != nil {
                            Text(target != nil ? "应用中…" : isReading ? "读取中…" : "拖动即应用")
                                .font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    if let displayed {
                        Text("\(Int(displayed))%").font(.headline).monospacedDigit()
                        Button("关闭灯光") {
                            guard let connection, manager.manualReadConnection(for: device) == connection else { return }
                            manager.setKeyboardBrightness(for: device.id, percent: 0)
                        }.disabled(busy || displayed == 0)
                    }
                    Button {
                        Task {
                            guard let connection, manager.manualReadConnection(for: device) == connection else { return }
                            await manager.readKeyboardBrightness(for: device.id)
                        }
                    } label: {
                        if displayed == nil { Text(reading == nil ? "读取亮度" : "重试亮度") }
                        else { Image(systemName: "arrow.clockwise") }
                    }
                    .disabled(manager.isSuspended || manager.isDeviceBusy(device.id))
                    .help("重新读取设备亮度").accessibilityLabel("刷新亮度")
                    Image(systemName: "info.circle").foregroundStyle(.secondary)
                        .help("修改会直接应用，可能保存到设备。连续拖动会合并请求；停止后读回确认最终值。")
                }.font(.callout)
                if let displayed {
                    HStack(spacing: 12) {
                        Image(systemName: "sun.min").foregroundStyle(.secondary)
                        Slider(value: Binding(get: { self.displayed ?? displayed }, set: { value in
                            guard let connection, manager.manualReadConnection(for: device) == connection else { return }
                            manager.setKeyboardBrightness(for: device.id, percent: Int(value.rounded()))
                        }), in: 0...100)
                        .tint(theme.accent).disabled(busy)
                        .accessibilityLabel("灯光亮度，拖动立即应用")
                        .accessibilityValue("\(Int(displayed))%")
                        Image(systemName: "sun.max").foregroundStyle(.secondary)
                    }.font(.system(size: 13))
                }
                feedback
            }
        }
        .task(id: device.id) {
            if draft.deviceID != device.id {
                if let previous = draft.deviceID { manager.cancelLiveBrightness(for: previous) }
                draft.deviceID = device.id
            }
        }
        .onDisappear {
            if let id = draft.deviceID { manager.cancelLiveBrightness(for: id) }
        }
    }

    @ViewBuilder private var feedback: some View {
        if let issue = reading?.issue {
            Text(issue.message).font(.system(size: 11)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        if let error = manager.brightnessWriteErrors[device.id] {
            Label(error, systemImage: "exclamationmark.circle")
                .font(.system(size: 11)).foregroundStyle(.red)
        } else if target == nil, let result = manager.brightnessWriteResults[device.id], result.outcome != .verified,
                  reading?.hasValue != true || (reading?.readAt ?? .distantPast) <= result.completedAt {
            Label(result.message, systemImage: "exclamationmark.triangle")
                .font(.system(size: 11)).foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
