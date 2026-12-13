import SwiftUI
import RazerLiteCore

/// Keep the state of each physical connection separate, even if a device ID is reused.
struct HuntsmanBrightnessPanel: View {
    let device: DeviceInfo
    @ObservedObject var manager: DeviceManager
    let showInformation: () -> Void

    var body: some View {
        if let connection = manager.huntsmanConnection(for: device) {
            HuntsmanBrightnessEditor(device: device, manager: manager, connection: connection)
                .id(connection)
        } else {
            SurfaceCard {
                HStack(spacing: 14) {
                    Label("亮度", systemImage: "sun.max").font(.headline)
                    Text(manager.isSuspended ? "暂停中" : "USB 未匹配，可用快捷键")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("查看接口", action: showInformation)
                }
            }
        }
    }
}

@MainActor private final class HuntsmanBrightnessDraft: ObservableObject {
    struct Edit {
        let target: HuntsmanBrightnessTarget
        let percent: Int
    }
    @Published var edit: Edit?
    @Published var review: KeyboardBrightnessPlan?
    @Published var checking = false
    @Published var feedback: String?
    var checkTask: Task<Void, Never>?
    var readTask: Task<Void, Never>?
    var queuedConfirmation: UUID?
}

/// No live writes. The slider stages a percentage against one exact, successful reading.
/// An expiring confirmation sheet owns just the plan created by its own check.
private struct HuntsmanBrightnessEditor: View {
    let device: DeviceInfo
    @ObservedObject var manager: DeviceManager
    let connection: UUID
    @StateObject private var draft = HuntsmanBrightnessDraft()
    @Environment(\.colorScheme) private var scheme

    private var current: Bool { manager.huntsmanConnection(for: device) == connection && !manager.isSuspended }
    private var busy: Bool { !current || draft.checking || draft.review != nil || manager.isDeviceBusy(device.id) }
    private var pendingID: UUID? { manager.pendingBrightnessChanges[device.id]?.id }
    private var isReading: Bool { manager.readingKeyboardBrightnessIDs.contains(device.id) }

    var body: some View {
        let reading = manager.keyboardBrightnessReadouts[device.id]
        let reviewed = draft.review
        SurfaceCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Image(systemName: "sun.max").font(.system(size: 19, weight: .regular))
                        .foregroundStyle(RazerTheme(scheme: scheme).accent).accessibilityHidden(true)
                    Text("亮度").font(.headline)
                    Spacer(minLength: 0)
                    if let reading, reading.hasValue, let percent = reading.percent,
                       percent == 0 || (draft.edit?.target.reading == reading && draft.edit?.percent != percent) {
                        Text("已读 \(percent)%").font(.callout).monospacedDigit()
                            .help("配置 1 · 读取于 \(reading.readAt.formatted(date: .abbreviated, time: .standard))")
                    }
                    Button(action: read) {
                        if reading?.hasValue == true && !isReading {
                            Image(systemName: "arrow.clockwise").accessibilityLabel("重新读取亮度")
                        } else {
                            Text(isReading ? "读取中…" : reading == nil ? "读取亮度" : "重试")
                        }
                    }.disabled(busy).fixedSize()
                        .help("仅查询配置 1 的背光亮度，不切换配置或调整灯光。")
                }
                if let target = manager.huntsmanBrightnessTarget(for: device), let percent = target.reading.percent {
                    controls(target, currentPercent: percent)
                } else if !draft.checking && manager.brightnessWriteBusyIDs.contains(device.id) {
                    Label("正在应用并核对读数…", systemImage: "arrow.triangle.2.circlepath").font(.callout)
                }
                feedback(reading)
            }
        }
        .sheet(item: Binding(get: { draft.review }, set: { value in
            if value == nil, let reviewed { cancel(reviewed) }
        })) { plan in
            BrightnessConfirmationView(plan: plan, suffix: DeviceDashboard.suffix(for: device, in: manager.physicalDevices),
                isSimulation: manager.isSimulation, onCancel: { cancel(plan) }, onConfirm: { confirm(plan) })
        }
        .task(id: reviewed?.id) {
            guard let reviewed else { return }
            do { try await Task.sleep(for: reviewed.remainingValidity) } catch { return }
            guard !Task.isCancelled, draft.review?.id == reviewed.id else { return }
            cancel(reviewed)
            draft.feedback = "确认已过期，请重新检查变更。"
        }
        .onChange(of: pendingID) { _ in
            if let plan = draft.review, pendingID != plan.id { cancel(plan) }
        }
        .onDisappear {
            draft.readTask?.cancel()
            draft.checkTask?.cancel()
            draft.checking = false
            if let plan = draft.review { cancel(plan) }
            if let id = draft.queuedConfirmation {
                draft.queuedConfirmation = nil
                manager.cancelBrightnessChange(for: device.id, planID: id)
            }
            draft.edit = nil
        }
    }

    private func controls(_ target: HuntsmanBrightnessTarget, currentPercent: Int) -> some View {
        let edited = draft.edit.flatMap { $0.target == target ? $0.percent : nil }
        let percent = edited ?? max(1, currentPercent)
        let noDraft = currentPercent == 0 && edited == nil
        return HStack(spacing: 12) {
            Slider(value: Binding(get: { Double(percent) }, set: { value in
                guard !busy, manager.huntsmanBrightnessTarget(for: device) == target else { return }
                let next = Int(value.rounded())
                guard edited != next else { return }
                draft.feedback = nil
                draft.edit = .init(target: target, percent: next)
            }), in: 1...100)
                .tint(RazerTheme(scheme: scheme).accent)
                .help("拖动仅预览 1%–100%，确认后才写入。")
                .accessibilityLabel("预览目标亮度").accessibilityValue(noDraft ? "未调整" : "\(percent)%")
            Text(noDraft ? "未调整" : percent == currentPercent ? "\(percent)%" : "预览 \(percent)%").font(.callout)
                .monospacedDigit().frame(width: 74, alignment: .trailing)
                .help("配置 1 · 读取于 \(target.reading.readAt.formatted(date: .abbreviated, time: .standard))")
            Button(draft.checking ? "检查中…" : "检查变更…") { check(target, percent: percent) }
                .buttonStyle(.borderedProminent).disabled(edited == nil || percent == currentPercent)
        }
        .preference(key: LightingPreviewKey.self, value: LightingPreview(percent: noDraft ? currentPercent : percent))
        .disabled(busy)
    }

    @ViewBuilder private func feedback(_ reading: KeyboardBrightnessReading?) -> some View {
        if let error = reading?.issue?.message ?? manager.brightnessWriteErrors[device.id] {
            Label(error, systemImage: "exclamationmark.circle").font(.caption).foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        } else if let message = draft.feedback {
            Text(message).font(.caption).foregroundStyle(.secondary)
        } else if let result = manager.brightnessWriteResults[device.id], !isReading,
                  (reading?.readAt ?? .distantPast) <= result.completedAt {
            Label(result.message, systemImage: result.outcome == .verified ? "checkmark.circle" : "exclamationmark.triangle")
                .font(.caption).foregroundStyle(result.outcome == .verified ? Color.secondary : .orange)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func read() {
        guard !busy else { return }
        draft.edit = nil
        draft.feedback = nil
        draft.readTask?.cancel()
        draft.readTask = Task { @MainActor in
            guard !Task.isCancelled, !busy else { return }
            await manager.readKeyboardBrightness(for: device.id)
        }
    }

    private func check(_ target: HuntsmanBrightnessTarget, percent: Int) {
        guard !busy, draft.edit?.target == target, draft.edit?.percent == percent,
              (1...100).contains(percent), percent != target.reading.percent,
              manager.huntsmanBrightnessTarget(for: device) == target else { return }
        draft.feedback = nil
        draft.checking = true
        draft.checkTask = Task { @MainActor in
            defer { if !Task.isCancelled { draft.checking = false; draft.checkTask = nil } }
            guard !Task.isCancelled, current,
                  let plan = await manager.prepareHuntsmanBrightnessChange(target, percent: percent) else { return }
            guard !Task.isCancelled, current, plan.isHuntsman, plan.isUsable,
                  pendingID == plan.id, plan.afterPercent == percent,
                  let fresh = manager.huntsmanBrightnessTarget(for: device), fresh.reading == plan.before else {
                manager.cancelBrightnessChange(for: device.id, planID: plan.id)
                return
            }
            // The preflight refreshed the timestamp. Keep the target if the user cancels the sheet.
            draft.edit = .init(target: fresh, percent: percent)
            draft.review = plan
        }
    }

    private func cancel(_ plan: KeyboardBrightnessPlan) {
        guard draft.review?.id == plan.id else { return }
        draft.review = nil
        manager.cancelBrightnessChange(for: device.id, planID: plan.id)
    }

    private func confirm(_ plan: KeyboardBrightnessPlan) {
        guard draft.review?.id == plan.id else { return }
        guard current, plan.isHuntsman, plan.isUsable, pendingID == plan.id else {
            cancel(plan)
            draft.feedback = "确认已失效，请重新检查变更。"
            return
        }
        // Consume the UI action synchronously. A second click cannot enqueue another task.
        draft.queuedConfirmation = plan.id
        draft.review = nil
        draft.edit = nil
        Task { @MainActor in
            guard draft.queuedConfirmation == plan.id else { return }
            draft.queuedConfirmation = nil
            guard current, plan.isUsable, pendingID == plan.id else {
                manager.cancelBrightnessChange(for: device.id, planID: plan.id)
                return
            }
            await manager.confirmBrightnessChange(for: device.id, planID: plan.id)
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
            DisclosureGroup {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 10) {
                        key("Fn + F11")
                        Text("调暗")
                        key("Fn + F12").padding(.leading, 8)
                        Text("调亮")
                        Spacer()
                        SynapseWebLink().font(.caption)
                    }
                    Divider()
                    HStack(spacing: 10) {
                        key("Fn + 右 Ctrl")
                        Text("按住后按数字键切换灯效").foregroundStyle(.secondary)
                    }
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: 5), spacing: 10) {
                        ForEach(effects.indices, id: \.self) { index in
                            let digit = (index + 1) % 10
                            HStack(spacing: 7) {
                                key(String(digit))
                                Text(effects[index]).lineLimit(1)
                            }.accessibilityElement(children: .ignore)
                                .accessibilityLabel("Fn + 右 Ctrl + \(digit)，\(effects[index])")
                        }
                    }
                    Text("重复按 2、3、6、7、8、0 的组合键换色，5 或 9 换方向。Safe Mode 固定红光。")
                        .font(.caption).foregroundStyle(.secondary)
                }.font(.system(size: 12)).padding(.top, 12)
            } label: {
                Label("灯光快捷键", systemImage: "keyboard").font(.headline)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func key(_ title: String) -> some View {
        Text(title).font(.system(size: 12, weight: .medium, design: .monospaced))
            .padding(.horizontal, 9).padding(.vertical, 5)
            .background(RazerTheme(scheme: scheme).elevated, in: RoundedRectangle(cornerRadius: 5))
    }
}
