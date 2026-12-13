import SwiftUI
import RazerLiteCore

@MainActor
final class DPIEditorState: ObservableObject {
    @Published var draft = DPIProfileDraft()
}

struct DPIEditorView: View {
    let device: DeviceInfo
    @ObservedObject var manager: DeviceManager
    let selectedProfile: MouseDPIProfile?
    var profileLoadRequest: DPIProfileLoadRequest? = nil
    @StateObject private var editor = DPIEditorState()
    @StateObject private var stages = DPIStagesEditorState()
    @Environment(\.colorScheme) private var scheme
    private var busy: Bool { manager.isSuspended || manager.isDeviceBusy(device.id) }
    private var latest: MouseDPIState? { manager.mouseReadouts[device.id]?.dpi }
    private var current: MouseDPIStage? { latest?.current }
    private var unchanged: Bool { current.map { editor.draft.input.matches($0) } ?? false }
    private var result: MouseDPIWriteResult? { manager.dpiWriteResults[device.id] }
    private var verified: Bool { !stages.draft.hasEdits && editor.draft.isVerified(result, for: latest) }
    private var stale: Bool { latest != nil && editor.draft.baseline != latest }
    private var badge: String {
        if verified { return manager.isSimulation ? "模拟读回" : "读回已验证" }
        guard let latest else { return "等待读取" }
        if stale { return "草稿已保留" }
        return unchanged ? "第 \(latest.activeStage) 档 · 当前值" : "第 \(latest.activeStage) 档 · 草稿"
    }

    var body: some View {
        let connection = manager.manualReadConnection(for: device)
        SurfaceCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Label("调整 DPI", systemImage: "slider.horizontal.3").font(.headline)
                    SmallBadge(title: badge, color: verified ? RazerTheme(scheme: scheme).accent : .secondary)
                    Spacer()
                    Toggle("联动 X/Y", isOn: Binding(get: { editor.draft.input.axesLinked }, set: { editor.draft.input.setLinked($0) }))
                        .toggleStyle(.checkbox).font(.callout).disabled(busy)
                        .help("开启时将 Y 设为 X，仅修改草稿。")
                }
                if let selectedProfile, let x = selectedProfile.x, let y = selectedProfile.y {
                    HStack(spacing: 8) {
                        Image(systemName: "rectangle.stack.fill").foregroundStyle(RazerTheme(scheme: scheme).accent)
                        Text("\(selectedProfile.name) · X \(x) / Y \(y) DPI")
                        if !matchesProfile(selectedProfile) { Text("已修改").foregroundStyle(.orange) }
                        Spacer(minLength: 0)
                        Button("重新载入") { load(selectedProfile) }.disabled(busy)
                    }
                    .font(.caption).foregroundStyle(.secondary)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(RazerTheme(scheme: scheme).accent.opacity(0.055), in: RoundedRectangle(cornerRadius: 8))
                }
                HStack(spacing: 12) {
                    axisField(editor.draft.input.axesLinked ? "DPI" : "X", text: Binding(
                        get: { editor.draft.input.x }, set: { editor.draft.input.editX($0) }))
                    if !editor.draft.input.axesLinked {
                        axisField("Y", text: Binding(
                            get: { editor.draft.input.y }, set: { editor.draft.input.editY($0) }))
                    }
                    Spacer(minLength: 0)
                    Button("载入当前值") {
                        guard let latest else { return }
                        editor.draft.loadCurrent(latest)
                    }.disabled(current == nil)
                        .help("以已读取的当前档位替换草稿")
                    Button("检查变更…") {
                        guard let connection, let latest, let change = editor.draft.change(for: latest) else { return }
                        Task { @MainActor in
                            guard manager.manualReadConnection(for: device) == connection,
                                  manager.mouseReadouts[device.id]?.dpi == latest, !busy else { return }
                            await manager.prepareDPIStages(for: device.id, baseline: latest, changes: [change])
                        }
                    }.disabled(connection == nil || editor.draft.change(for: latest) == nil)
                }.disabled(busy)
                if stale, let latest {
                    HStack {
                        Label("档位已变化，草稿未应用。", systemImage: "arrow.clockwise")
                            .foregroundStyle(.orange)
                        Spacer()
                        Button("保留草稿编辑第 \(latest.activeStage) 档") {
                            editor.draft.keepInput(for: latest)
                        }.disabled(busy)
                    }.font(.callout)
                } else if let message = editor.draft.input.validationMessage(preserving: current) {
                    Text(message).font(.callout).foregroundStyle(.orange)
                }
                HStack {
                    Text("100–50,000 DPI · 步进 50")
                        .help("保留设备原值，不自动取整")
                    Spacer()
                    Label("提交全部档位，可能保存到设备", systemImage: "exclamationmark.circle")
                }.font(.caption).foregroundStyle(.secondary)
                DPIStagesEditorView(device: device, manager: manager, busy: busy, editor: stages)
                if let error = manager.dpiErrors[device.id] {
                    Text(error).font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                }
                if let result, result.outcome != .verified || verified,
                   (manager.mouseReadouts[device.id]?.readAt ?? .distantPast) <= result.completedAt {
                    Label(result.message, systemImage: result.outcome == .verified ? "checkmark.circle" : "exclamationmark.triangle")
                        .font(.callout).foregroundStyle(result.outcome == .verified ? RazerTheme(scheme: scheme).accent : .orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .modifier(DPIReviewPresenter(device: device, manager: manager))
        .onAppear { synchronizeSelectedProfile() }
        .onChange(of: latest) { editor.draft.synchronizeDevice($0) }
        .onChange(of: selectedProfile?.id) { _ in synchronizeSelectedProfile() }
        .onChange(of: profileLoadRequest?.id) { _ in synchronizeSelectedProfile() }
    }

    private func axisField(_ title: String, text: Binding<String>) -> some View {
        HStack(spacing: 6) {
            Text(title).font(.callout).foregroundStyle(.secondary)
            TextField("DPI", text: text).textFieldStyle(.roundedBorder)
                .accessibilityLabel(title == "DPI" ? "联动 X 和 Y 轴 DPI" : "\(title) 轴 DPI")
                .frame(minWidth: 68, maxWidth: editor.draft.input.axesLinked ? 134 : 92)
        }
    }

    private func synchronizeSelectedProfile() {
        let writing = manager.dpiBusyIDs.contains(device.id) || manager.pendingDPIChanges[device.id] != nil
        editor.draft.synchronize(profile: selectedProfile, request: profileLoadRequest, isBusy: writing)
        editor.draft.synchronizeDevice(latest)
    }

    private func matchesProfile(_ profile: MouseDPIProfile) -> Bool {
        editor.draft.loadedProfileID == profile.id && Int(editor.draft.input.x) == profile.x && Int(editor.draft.input.y) == profile.y
    }

    private func load(_ profile: MouseDPIProfile) {
        editor.draft.reload(profile, isBusy: busy)
        editor.draft.synchronizeDevice(latest)
    }
}

struct DPIConfirmationView: View {
    let plan: MouseDPIPlan
    let suffix: String
    var isSimulation = false
    let onCancel: () -> Void
    let onConfirm: () -> Void

    private func stageTitle(_ state: MouseDPIState) -> String {
        let value = state.current
        let axes = value.x == value.y ? String(value.x) : "\(value.x) / \(value.y)"
        return "第 \(state.activeStage) 档  \(axes) DPI"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 19) {
            Label(isSimulation ? "模拟 DPI 变更" : plan.switchesStage ? "确认切换 DPI 档位" : "确认修改 DPI", systemImage: "slider.horizontal.3").font(.system(size: 23, weight: .semibold))
            if isSimulation {
                Text("模拟数据 · 仅调用假服务，没有真实设备通信。")
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(.orange)
            }
            Text(plan.deviceName + suffix).font(.system(size: 12)).foregroundStyle(.secondary)
            Text(plan.switchesStage
                 ? "\(stageTitle(plan.before))  →  \(stageTitle(plan.after))"
                 : "修改第 \(plan.changedStages.map(String.init).joined(separator: "、")) 档的 X/Y 数值。")
                .font(.system(size: 14, weight: .medium))
            Text("将提交全部 \(plan.before.stages.count) 档，可能保存到设备。")
                .font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 12) {
                HStack {
                    Text("档位").frame(width: 64, alignment: .leading)
                    Text(plan.switchesStage ? "X / Y 保持不变" : "当前 X / Y").frame(maxWidth: .infinity, alignment: .leading)
                    Text(plan.switchesStage ? "使用状态" : "目标 X / Y").frame(maxWidth: .infinity, alignment: .leading)
                }.font(.system(size: 10)).foregroundStyle(.secondary)
                Divider()
                ForEach(plan.before.stages.indices, id: \.self) { index in
                    let highlight = plan.switchesStage ? index + 1 == plan.after.activeStage : plan.changedStages.contains(index + 1)
                    HStack {
                        Text("第 \(index + 1) 档").frame(width: 64, alignment: .leading)
                        Text("\(plan.before.stages[index].x) / \(plan.before.stages[index].y)")
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if plan.switchesStage {
                            Text(highlight ? "切换至此档" : index + 1 == plan.before.activeStage ? "当前档位" : "")
                                .frame(maxWidth: .infinity, alignment: .leading)
                        } else {
                            Text("\(plan.after.stages[index].x) / \(plan.after.stages[index].y)")
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }.font(.system(size: 12, weight: highlight ? .semibold : .regular, design: .monospaced))
                        .foregroundStyle(highlight ? Color.primary : Color.secondary)
                }
            }.padding(17).background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 12))
            Text("60 秒内有效。写入前会再次读取，设备或档位有变化即中止。失败后不自动重试或回滚。实验性写入，重启后能否保留尚待验证。")
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("取消", action: onCancel).keyboardShortcut(.cancelAction)
                Spacer()
                Button(isSimulation ? "确认模拟应用" : "确认写入设备", action: onConfirm).buttonStyle(.borderedProminent)
            }
        }.padding(28).frame(width: 540)
    }
}
