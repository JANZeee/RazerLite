import SwiftUI
import RazerLiteCore

@MainActor private final class EffectDraft: ObservableObject {
    struct Preset: Identifiable {
        let id = UUID()
        let effect: HuntsmanEffect
    }
    @Published var preset: Preset?
    @Published var review: HuntsmanEffectPlan?
    @Published var notice: String?
    var queued: UUID?
    var read: Task<Void, Never>?
}

struct HuntsmanEffectPanel: View {
    let device: DeviceInfo
    @ObservedObject var manager: DeviceManager
    @ObservedObject var profiles: ProfileService
    let connection: UUID
    @Environment(\.colorScheme) private var scheme
    @StateObject private var draft = EffectDraft()

    private var current: Bool { manager.huntsmanConnection(for: device) == connection }
    private var pendingID: UUID? { manager.pendingEffectChanges[device.id]?.id }
    private var busy: Bool { !current || manager.isDeviceBusy(device.id) }

    var body: some View {
        let activity = manager.capabilityActivity(for: device.id)
        let reading = manager.huntsmanEffectReadouts[device.id]
        let reviewing = draft.review
        let loading = activity.reading.contains("effect")
        SurfaceCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Image(systemName: "paintpalette").font(.system(size: 19, weight: .regular))
                        .foregroundStyle(RazerTheme(scheme: scheme).accent).accessibilityHidden(true)
                    Text("灯效").font(.headline)
                    Spacer(minLength: 4)
                    if let reading, reading.hasValue, let effect = reading.effect {
                        EffectLabel(effect: effect)
                            .help("配置 1 · 读取于 \(reading.readAt.formatted(date: .abbreviated, time: .standard))")
                            .accessibilityLabel("已读取灯效，\(effect.description)")
                    }
                    Button {
                        guard !busy else { return }
                        draft.notice = nil
                        draft.read = Task { await manager.readHuntsmanEffect(for: device, connection: connection) }
                    } label: {
                        if reading?.hasValue == true && !loading {
                            Image(systemName: "arrow.clockwise").accessibilityLabel("重新读取灯效")
                        } else {
                            Text(loading ? "读取中…" : reading == nil ? "读取灯效" : "重试")
                        }
                    }.disabled(busy).fixedSize()
                        .help("读取配置 1 的灯效，重置当前预览。")
                }
                if let reading {
                    if reading.canReview, let effect = reading.effect {
                        EffectEditor(effect: effect, reading: reading, save: { next in
                            guard !busy, profiles.canModify else { return }
                            draft.preset = .init(effect: next)
                        }, canSave: profiles.canModify) { next in
                            guard !busy else { return }
                            draft.review = manager.prepareHuntsmanEffect(for: device, connection: connection,
                                                                       before: reading, target: next)
                            draft.notice = draft.review == nil ? "设备状态已变化，请重新读取。" : nil
                        }.id(reading.readAt).disabled(busy)
                    } else {
                        Text(reading.issue?.message ?? "未验证的灯效，仅可查看。")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    if let ids = reading.supported {
                        DisclosureGroup("设备灯效清单 · \(ids.count)") {
                            Text(ids.map { HuntsmanEffect.title(for: $0) }.joined(separator: "  ·  "))
                                .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 5)
                                .fixedSize(horizontal: false, vertical: true)
                        }.font(.caption).foregroundStyle(.secondary)
                    }
                }
                if activity.effectWriteBusy {
                    Label("正在核对灯效…", systemImage: "arrow.triangle.2.circlepath").font(.callout)
                } else if let notice = draft.notice {
                    Text(notice).font(.callout).foregroundStyle(.secondary)
                } else if let result = manager.effectWriteResults[device.id] {
                    Label(result.message, systemImage: result.outcome == .verified ? "checkmark.circle" : "exclamationmark.circle")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
        }
        .sheet(item: $draft.preset) { preset in
            LocalProfileEditor(profile: nil, initialTarget: .huntsmanSignatureUSB, initialEffect: preset.effect) { value in
                try profiles.create(name: value.name, target: value.target,
                                    brightnessPercent: value.brightnessPercent, effect: value.effect)
                draft.preset = nil
                draft.notice = "已保存「\(value.name)」。"
            }
        }
        .sheet(item: Binding(get: { draft.review }, set: { value in
            if value == nil, let reviewing { cancel(reviewing) }
        })) { plan in
            EffectConfirmationView(plan: plan, suffix: DeviceDashboard.suffix(for: device, in: manager.physicalDevices),
                simulation: manager.isSimulation, onCancel: { cancel(plan) }, onConfirm: { confirm(plan) })
        }
        .task(id: reviewing?.id) {
            guard let reviewing else { return }
            do { try await Task.sleep(for: reviewing.remainingValidity) } catch { return }
            guard !Task.isCancelled, draft.review?.id == reviewing.id else { return }
            cancel(reviewing)
            draft.notice = "确认已过期，请重新检查。"
        }
        .onChange(of: pendingID) { next in
            if let plan = draft.review, next != plan.id { cancel(plan) }
        }
        .onDisappear {
            draft.read?.cancel()
            if let reviewing { cancel(reviewing) }
            if let queued = draft.queued {
                draft.queued = nil
                manager.cancelHuntsmanEffect(for: device.id, planID: queued)
            }
        }
    }

    private func cancel(_ plan: HuntsmanEffectPlan) {
        guard draft.review?.id == plan.id else { return }
        draft.review = nil
        manager.cancelHuntsmanEffect(for: device.id, planID: plan.id)
    }

    private func confirm(_ plan: HuntsmanEffectPlan) {
        guard draft.review?.id == plan.id else { return }
        guard current, plan.isUsable, pendingID == plan.id else { cancel(plan); return }
        draft.queued = plan.id
        draft.review = nil
        Task { @MainActor in
            guard draft.queued == plan.id else { return }
            draft.queued = nil
            await manager.confirmHuntsmanEffect(for: device.id, planID: plan.id)
        }
    }
}

private struct EffectLabel: View {
    let effect: HuntsmanEffect
    var body: some View {
        HStack(spacing: 6) {
            if let rgb = effect.colors.first {
                Circle().fill(rgb.color).overlay(Circle().stroke(.primary.opacity(0.18))).frame(width: 13, height: 13)
            }
            Text(effect.description).font(.callout).monospacedDigit()
        }
    }
}

private struct EffectEditor: View {
    @StateObject private var selection: EffectSelection
    let reading: HuntsmanEffectReading
    let save: (HuntsmanEffect) -> Void
    let canSave: Bool
    let review: (HuntsmanEffect) -> Void

    init(effect: HuntsmanEffect, reading: HuntsmanEffectReading, save: @escaping (HuntsmanEffect) -> Void,
         canSave: Bool, review: @escaping (HuntsmanEffect) -> Void) {
        self.save = save
        self.canSave = canSave
        _selection = StateObject(wrappedValue: EffectSelection(effect))
        self.reading = reading
        self.review = review
    }

    var body: some View {
        let choices = (reading.supported ?? []).filter { (1...4).contains($0) }.sorted()
        VStack(alignment: .leading, spacing: 12) {
            EffectModePicker(selection: selection, choices: choices)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    EffectParameters(selection: selection)
                    Spacer(minLength: 0)
                    actions
                }
                VStack(alignment: .leading, spacing: 10) {
                    EffectParameters(selection: selection)
                    actions.frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
        }
        .preference(key: LightingPreviewKey.self, value: LightingPreview(effect: selection.target))
    }

    private var actions: some View {
        HStack(spacing: 10) {
            Button("存为预设…") {
                if let effect = selection.target { save(effect) }
            }.disabled(!canSave || selection.target == nil)
                .help("将当前选择保存到本地，不更改键盘。")
            Button("检查变更…") {
                if let target = selection.target, reading.allows(target) { review(target) }
            }.buttonStyle(.borderedProminent)
                .disabled(selection.target.map { reading.allows($0) } != true)
        }.fixedSize()
    }
}

struct EffectConfirmationView: View {
    let plan: HuntsmanEffectPlan
    let suffix: String
    let simulation: Bool
    let onCancel: () -> Void
    let onConfirm: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(simulation ? "模拟应用灯效" : "确认更改背光灯效").font(.title2.weight(.semibold))
            Text(plan.device.product + suffix + " · 配置 1").foregroundStyle(.secondary)
            HStack(spacing: 14) {
                if let before = plan.before.effect { EffectLabel(effect: before) }
                Image(systemName: "arrow.right").foregroundStyle(.secondary)
                EffectLabel(effect: plan.target)
            }
            Divider()
            Text(simulation ? "仅模拟读回，不访问设备。" :
                 "设置尚未真机验证，可能保存到键盘。复核原值后最多提交一次，响应有效才读回。异常即停止，不自动重试。不会切换配置，实际灯光可能不同。")
                .fixedSize(horizontal: false, vertical: true).foregroundStyle(.secondary)
            HStack {
                Button("取消", action: onCancel).keyboardShortcut(.cancelAction)
                Spacer()
                Button(simulation ? "模拟确认" : "确认应用灯效", action: onConfirm)
                    .buttonStyle(.borderedProminent).disabled(!plan.isUsable)
            }
        }.padding(26).frame(width: 465)
    }
}
