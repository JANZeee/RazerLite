import SwiftUI
import RazerLiteCore

@MainActor private final class ProfilePageState: ObservableObject {
    @Published var name = ""
    @Published var feedback: String?
    @Published var review: ProfileReview?
    @Published var checking: ProfileSetting?
    var checkTask: Task<Void, Never>?
    var readTask: Task<Void, Never>?
    var queuedConfirmation: ProfileReview?

    func dismissReview(_ manager: DeviceManager) {
        checkTask?.cancel()
        checkTask = nil
        checking = nil
        queuedConfirmation?.cancel(in: manager)
        queuedConfirmation = nil
        review?.cancel(in: manager)
        review = nil
    }
}

/// One physical connection. Merely displaying or selecting a preset never runs any query.
struct ProfileLibraryView: View {
    let destination: ProfileDestination
    @ObservedObject var manager: DeviceManager
    @ObservedObject var profiles: ProfileService
    @Binding var preview: DeviceProfilePreview?
    let onOpenLibrary: () -> Void
    let onEditDPI: (DeviceProfile) -> Void
    @StateObject private var state = ProfilePageState()

    private var device: DeviceInfo { destination.device }
    private var busy: Bool { manager.isDeviceBusy(device.id) || state.checking != nil || manager.isSuspended }
    private var active: DeviceProfilePreview? {
        guard let preview, preview.destination == destination, preview.isCurrent(in: manager, profiles: profiles) else { return nil }
        return preview
    }
    private var reviewID: UUID? {
        guard let review = state.review, review.isPending(in: manager), active == review.preview else { return nil }
        return review.id
    }

    var body: some View {
        let options = profiles.profiles(for: device)
        let presented = state.review
        let readings = manager.profileReadings(at: destination)
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Label("本地预设", systemImage: "rectangle.stack").font(.headline)
                Spacer()
                if !options.isEmpty {
                    Picker("预览预设", selection: Binding(get: { active?.profile.id }, set: { id in
                        guard let profile = options.first(where: { $0.id == id }) else {
                            preview = nil
                            return
                        }
                        perform { preview = try profiles.preview(profile, at: destination, manager: manager) }
                    })) {
                        Text("选择预设").tag(UUID?.none)
                        ForEach(options) { Text("\($0.name) · \($0.settingsTitle)").tag(Optional($0.id)) }
                    }.labelsHidden().accessibilityLabel("预览本地预设").frame(maxWidth: 260).disabled(busy || !profiles.canModify)
                }
                Button("管理档案…", action: onOpenLibrary)
            }
            if !profiles.canModify {
                Label(profiles.lastError ?? "未能载入本地档案。", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            } else if let selected = active, let readings {
                ProfileComparisonCard(preview: selected, readings: readings, busy: busy, checking: state.checking,
                                      onRead: { read($0, for: selected) },
                                      onCheck: { check($0, preview: selected) },
                                      onEditDPI: { onEditDPI(selected.profile) })
            } else if preview != nil {
                Label("预设或连接已变化，请重新选择。", systemImage: "arrow.clockwise").foregroundStyle(.secondary)
            }
            if let text = state.feedback {
                Label(text, systemImage: "info.circle").font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
            }
            if let readings { captureCard(readings) }
        }
        .sheet(item: Binding(get: { state.review }, set: { value in
            if value == nil, let presented, state.review?.id == presented.id { state.dismissReview(manager) }
        })) { review in
            confirmation(review)
        }
        .task(id: presented?.id) {
            guard let presented else { return }
            do { try await Task.sleep(for: presented.remainingValidity) } catch { return }
            guard !Task.isCancelled, state.review?.id == presented.id else { return }
            state.dismissReview(manager)
            state.feedback = "确认已过期，请重新检查。"
        }
        .onChange(of: reviewID) { id in
            if id == nil, state.review != nil { state.dismissReview(manager) }
        }
        .onChange(of: preview?.id) { id in
            state.dismissReview(manager)
            if id != nil { state.feedback = nil }
        }
        .onDisappear {
            state.readTask?.cancel()
            state.dismissReview(manager)
        }
    }

    private func captureCard(_ readings: ProfileReadings) -> some View {
        SurfaceCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Label("本次连接的读数", systemImage: "tray.and.arrow.down").font(.system(size: 13, weight: .medium))
                    Spacer()
                    Button {
                        guard !busy else { return }
                        state.feedback = nil
                        state.readTask?.cancel()
                        state.readTask = Task { await manager.refreshProfileReadings(at: destination) }
                    } label: {
                        Label(readings.target == .huntsmanSignatureUSB ? "读取亮度与灯效" : "读取设置",
                              systemImage: "arrow.clockwise")
                    }.disabled(busy)
                    .help(readings.target == .huntsmanSignatureUSB ? "仅查询配置 1，亮度未读到时停止" :
                        device.kind == .keyboard ? "只查询亮度与回报率" : "只查询 DPI 与回报率")
                }
                HStack(spacing: 16) {
                    if readings.target == .viperV4ProDPI {
                        current(readings.dpi.map { "第 \($0.activeStage) 档" } ?? "当前档 DPI",
                                value: readings.dpi.map { ProfileSetting.dpi(x: $0.current.x, y: $0.current.y).value },
                                invalid: readings.dpi != nil && readings.editableDPI == nil,
                                issue: manager.mouseReadouts[device.id]?.issues.first { $0.field != "battery" }?.message)
                    } else {
                        current("亮度", value: readings.brightnessPercent.map { "\($0)%" },
                                invalid: readings.brightnessPercent != nil && readings.editableBrightness == nil,
                                issue: manager.keyboardBrightnessReadouts[device.id]?.issue?.message)
                    }
                    Divider().frame(height: 18)
                    if readings.target == .huntsmanSignatureUSB {
                        current("灯效", value: readings.effect?.description,
                                invalid: readings.effect != nil && readings.editableEffect == nil,
                                issue: manager.huntsmanEffectReadouts[device.id]?.issue?.message)
                    } else {
                        current("回报率", value: readings.pollingHertz.map { "\($0) Hz" },
                                invalid: readings.pollingHertz != nil && readings.editableRate == nil,
                                issue: manager.pollingReadouts[device.id]?.issue?.message)
                    }
                    Spacer(minLength: 0)
                }
                if readings.target == .huntsmanSignatureUSB {
                    if let issue = manager.keyboardBrightnessReadouts[device.id]?.issue {
                        Label("亮度 · " + issue.message, systemImage: "exclamationmark.circle").font(.caption)
                    }
                    if let date = readings.previousEffectDate, !busy {
                        HStack {
                            Label("本轮未读取灯效，上次读数（\(date.formatted(date: .abbreviated, time: .standard))）不保存。",
                                  systemImage: "clock").font(.caption).foregroundStyle(.secondary)
                            Button("单独读取灯效") {
                                guard !busy else { return }
                                state.feedback = nil
                                state.readTask?.cancel()
                                state.readTask = Task { @MainActor in
                                    guard !Task.isCancelled, manager.profileDestination(for: device) == destination,
                                          let connection = manager.huntsmanConnection(for: device) else { return }
                                    await manager.readHuntsmanEffect(for: device, connection: connection)
                                }
                            }.controlSize(.small)
                        }
                    }
                    if let issue = manager.huntsmanEffectReadouts[device.id]?.issue {
                        Label("灯效 · " + issue.message, systemImage: "exclamationmark.circle").font(.caption)
                    }
                }
                if readings.canSave {
                    HStack {
                        TextField("预设名称", text: $state.name).textFieldStyle(.roundedBorder)
                            .frame(maxWidth: 250).accessibilityLabel("新预设名称")
                        Button("保存到本地") {
                            perform {
                                _ = try profiles.saveReadings(readings, name: state.name, at: destination, manager: manager)
                                state.name = ""
                                preview = nil
                                state.feedback = "已保存当前可用的设置。"
                            }
                        }.disabled(busy || ProfileNameValidation.message(for: state.name) != nil)
                        Text("仅保存可用项").font(.caption).foregroundStyle(.secondary)
                    }.disabled(!profiles.canModify)
                    if !state.name.isEmpty, let error = ProfileNameValidation.message(for: state.name) {
                        Text(error).font(.caption).foregroundStyle(.orange)
                    }
                } else {
                    Text("读取后可保存设置，也可以在本地档案中新建预设。").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func current(_ title: String, value: String?, invalid: Bool, issue: String?) -> some View {
        HStack(spacing: 6) {
            Text(title).foregroundStyle(.secondary)
            Text(value ?? (issue == nil ? "未读取" : "读取失败")).monospacedDigit()
            if invalid { Text("不保存").foregroundStyle(.orange) }
        }.font(.callout).help(issue ?? (invalid ? "当前值超出可设置范围，不会存入预设。" : title))
    }

    private func perform(_ action: () throws -> Void) {
        state.feedback = nil
        do { try action() } catch { state.feedback = error.localizedDescription }
    }

    private func read(_ setting: ProfileSetting, for selected: DeviceProfilePreview) {
        guard !busy, active == selected else { return }
        state.feedback = nil
        state.readTask?.cancel()
        state.readTask = Task { @MainActor in
            guard !Task.isCancelled, active == selected else { return }
            await manager.refreshLightingProfileField(setting, at: destination)
        }
    }

    private func check(_ setting: ProfileSetting, preview selected: DeviceProfilePreview) {
        guard !busy, active == selected else { return }
        state.feedback = nil
        state.checking = setting
        state.checkTask = Task { @MainActor in
            defer { if !Task.isCancelled { state.checking = nil; state.checkTask = nil } }
            do {
                let review = try await selected.prepare(setting, in: manager, profiles: profiles)
                guard !Task.isCancelled, active == selected else { review.cancel(in: manager); return }
                state.review = review
            } catch {
                if !Task.isCancelled { state.feedback = error.localizedDescription }
            }
        }
    }

    @ViewBuilder private func confirmation(_ review: ProfileReview) -> some View {
        let suffix = DeviceDashboard.suffix(for: device, in: manager.physicalDevices)
        let cancel = {
            if state.review?.id == review.id { state.dismissReview(manager) }
        }
        let confirm = {
            if state.review?.id == review.id {
                state.queuedConfirmation = review
                state.review = nil
                Task { @MainActor in
                    guard state.queuedConfirmation?.id == review.id else { return }
                    state.queuedConfirmation = nil
                    guard active == review.preview else { review.cancel(in: manager); return }
                    do {
                        try await review.confirm(in: manager, profiles: profiles)
                        if active == review.preview { state.feedback = outcome(review) }
                    } catch { state.feedback = error.localizedDescription }
                }
            }
        }
        switch review.change {
        case .dpi(let plan):
            DPIConfirmationView(plan: plan, suffix: suffix, isSimulation: manager.isSimulation, onCancel: cancel, onConfirm: confirm)
        case .brightness(let plan):
            BrightnessConfirmationView(plan: plan, suffix: suffix, isSimulation: manager.isSimulation, onCancel: cancel, onConfirm: confirm)
        case .effect(let plan):
            EffectConfirmationView(plan: plan, suffix: suffix, simulation: manager.isSimulation, onCancel: cancel, onConfirm: confirm)
        case .polling(let plan):
            PollingRateConfirmationView(plan: plan, suffix: suffix, isSimulation: manager.isSimulation, onCancel: cancel, onConfirm: confirm)
        }
    }

    private func outcome(_ review: ProfileReview) -> String {
        let id = device.id
        let unknown = "未取得本次读回，请手动读取设置。"
        switch review.change {
        case .dpi: return manager.dpiErrors[id] ?? manager.dpiWriteResults[id]?.message ?? unknown
        case .brightness: return manager.brightnessWriteErrors[id] ?? manager.brightnessWriteResults[id]?.message ?? unknown
        case .effect: return manager.effectWriteResults[id]?.message ?? unknown
        case .polling: return manager.pollingWriteErrors[id] ?? manager.pollingWriteResults[id]?.message ?? unknown
        }
    }
}

struct ProfileComparisonCard: View {
    let preview: DeviceProfilePreview
    let readings: ProfileReadings
    let busy: Bool
    let checking: ProfileSetting?
    let onRead: (ProfileSetting) -> Void
    let onCheck: (ProfileSetting) -> Void
    let onEditDPI: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let accent = RazerTheme(scheme: scheme).accent
        SurfaceCard {
            VStack(alignment: .leading, spacing: 15) {
                HStack {
                    Text(preview.profile.name).font(.system(size: 18, weight: .semibold)).lineLimit(2)
                    SmallBadge(title: "预览", color: accent)
                    Spacer()
                    if preview.profile.x != nil {
                        Button("在性能页编辑 DPI", action: onEditDPI).disabled(busy).controlSize(.small)
                    }
                }
                ForEach(preview.profile.settings, id: \.self) { setting in
                    let current = readings.current(for: setting)
                    Divider()
                    HStack(spacing: 12) {
                        Label(setting.title, systemImage: symbol(setting)).frame(width: 108, alignment: .leading)
                        Spacer(minLength: 0)
                        if current != setting {
                            settingValue(current).foregroundStyle(.secondary)
                            Image(systemName: "arrow.right").font(.caption).foregroundStyle(.secondary)
                        }
                        settingValue(setting).fontWeight(.medium)
                        Spacer(minLength: 0)
                        if current == setting {
                            Label("读数一致", systemImage: "checkmark.circle").foregroundStyle(accent).frame(width: 100)
                        } else if readings.target == .huntsmanSignatureUSB && current == nil {
                            Button("读取" + (isEffect(setting) ? "灯效" : "亮度")) { onRead(setting) }
                                .disabled(busy).frame(width: 100)
                        } else if case let .effect(effect) = setting, !readings.acceptsEffect(effect) {
                            Text("仅可预览").foregroundStyle(.secondary).frame(width: 100)
                                .help("当前参数或设备报告的灯效清单不支持此变更。")
                        } else {
                            Button(checking == setting ? "检查中…" : "检查变更…") { onCheck(setting) }
                                .disabled(busy).frame(width: 100).accessibilityLabel("检查\(setting.title)变更")
                        }
                    }.font(.system(size: 12)).monospacedDigit()
                }
                Text(readings.target == .huntsmanSignatureUSB
                     ? "配置 1 · 亮度和灯效分别确认。设备写入待实测。"
                     : "只修改单独确认的项目。写入前会重新读取设备。").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func isEffect(_ setting: ProfileSetting) -> Bool {
        if case .effect = setting { return true }
        return false
    }

    private func settingValue(_ setting: ProfileSetting?) -> some View {
        HStack(spacing: 5) {
            if case let .effect(effect) = setting, let color = effect.colors.first {
                Circle().fill(color.color).frame(width: 11, height: 11)
                    .overlay(Circle().strokeBorder(.primary.opacity(0.18))).accessibilityHidden(true)
            }
            Text(setting?.value ?? "未读取").fixedSize(horizontal: false, vertical: true)
        }
    }

    private func symbol(_ setting: ProfileSetting) -> String {
        switch setting {
        case .dpi: "scope"
        case .brightness: "sun.max"
        case .effect: "paintpalette"
        case .polling: "waveform.path"
        }
    }
}
