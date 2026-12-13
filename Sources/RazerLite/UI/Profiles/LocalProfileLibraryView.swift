import SwiftUI
import RazerLiteCore

private enum LibrarySheet: Identifiable {
    case recovery(ProfileRecoveryPreview)
    case editor(DeviceProfile?), target(DeviceProfile, [ProfileDestination]), importing, exporting(DeviceProfile?)
    var id: String {
        switch self {
        case let .recovery(preview): preview.id.uuidString
        case .editor: "editor"
        case .target: "target"
        case .importing: "import"
        case .exporting(let profile): "export-" + (profile?.id.uuidString ?? "all")
        }
    }
}

extension ProfileDeviceTarget {
    static let editorTargets: [Self] = [.viperV4ProDPI, .reclusaMini65USB, .huntsmanSignatureUSB]

    var localProfileIcon: String { self == .viperV4ProDPI ? "computermouse" : "keyboard" }

    fileprivate var filterTitle: String {
        switch kind {
        case .viperV4ProDPI: "Viper"
        case .reclusaMini65USB: "Reclusa"
        case .huntsmanSignatureUSB: "Huntsman"
        }
    }
}

/// Keep the exact color value visible alongside the swatch in every local summary.
struct LocalProfileSummary: View {
    let profile: DeviceProfile

    var body: some View {
        HStack(spacing: 6) {
            if let color = profile.effect?.colors.first {
                Circle().fill(color.color).frame(width: 12, height: 12)
                    .overlay(Circle().strokeBorder(.primary.opacity(0.18)))
                    .accessibilityHidden(true)
            }
            Text(profile.settingsTitle).monospacedDigit().fixedSize(horizontal: false, vertical: true)
        }
    }
}

@MainActor
private final class LocalLibraryState: ObservableObject {
    @Published var search = ""
    @Published var target: ProfileDeviceTarget?
    @Published var sheet: LibrarySheet?
    @Published var deleting: DeviceProfile?
    @Published var feedback: String?

    func clearFilters() {
        search = ""
        target = nil
    }
}

struct LocalProfileLibraryView: View {
    @ObservedObject var profiles: ProfileService
    @ObservedObject var manager: DeviceManager
    @ObservedObject var workspace: AppWorkspace
    @StateObject private var state = LocalLibraryState()
    @Environment(\.colorScheme) private var scheme
    private var theme: RazerTheme { RazerTheme(scheme: scheme) }

    private var filtered: [DeviceProfile] {
        let query = state.search.trimmingCharacters(in: .whitespacesAndNewlines)
        return profiles.profiles.filter {
            guard state.target == nil || $0.target == state.target else { return false }
            return query.isEmpty || "\($0.name) \($0.target.displayName) \($0.settingsTitle)".localizedCaseInsensitiveContains(query)
        }
    }

    private var matchingConnections: [ProfileDeviceTarget: [ProfileDestination]] {
        var result: [ProfileDeviceTarget: [ProfileDestination]] = [:]
        for device in manager.physicalDevices {
            guard let model = ProfileDeviceTarget(device: device), let destination = manager.profileDestination(for: device) else { continue }
            result[model, default: []].append(destination)
        }
        return result
    }

    var body: some View {
        let results = filtered
        let connections = matchingConnections
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 10) {
                    Text("本地档案").font(.system(size: 26, weight: .semibold))
                    if profiles.canModify { SmallBadge(title: "\(profiles.profiles.count) 个预设") }
                    Spacer()
                    Menu {
                        Button("导入…") { state.sheet = .importing }.disabled(!profiles.canModify)
                        Button("导出全部…") { state.sheet = .exporting(nil) }.disabled(profiles.profiles.isEmpty)
                        Divider()
                        Button("重新载入", action: reload)
                        Button("恢复备份…", action: previewBackup)
                        Button("在访达中显示档案文件夹") {
                            NSWorkspace.shared.open(profiles.storageURL.deletingLastPathComponent())
                        }
                    } label: {
                        Label("管理", systemImage: "ellipsis.circle")
                    }.fixedSize().accessibilityLabel("导入、导出与备份管理")
                    Button { state.sheet = .editor(nil) } label: { Label("新建预设", systemImage: "plus") }
                        .buttonStyle(.borderedProminent).disabled(!profiles.canModify)
                }
                if !profiles.profiles.isEmpty { filters }
                if !profiles.canModify || profiles.missingPrimary {
                    VStack(alignment: .leading, spacing: 10) {
                        Label(profiles.lastError ?? "未找到原档案，可从本地备份恢复。", systemImage: "exclamationmark.triangle")
                            .font(.system(size: 12)).foregroundStyle(.orange).textSelection(.enabled)
                        HStack {
                            Button("查看备份…", action: previewBackup)
                            Button("重新载入", action: reload)
                        }.controlSize(.small)
                    }
                }
                if let feedback = state.feedback, profiles.canModify || feedback != profiles.lastError {
                    HStack(alignment: .top) {
                        Text(feedback).font(.system(size: 12)).textSelection(.enabled)
                        Spacer()
                        Button { state.feedback = nil } label: { Image(systemName: "xmark") }
                            .buttonStyle(.plain).accessibilityLabel("关闭档案提示")
                    }.foregroundStyle(.secondary)
                }
                if results.isEmpty && profiles.canModify && !profiles.missingPrimary {
                    emptyState
                } else if !results.isEmpty {
                    LazyVStack(spacing: 10) {
                        ForEach(results) { profile in
                            row(profile, destinations: connections[profile.target] ?? [])
                        }
                    }
                    Text("预览不会修改设备，应用时需逐项确认。").font(.caption).foregroundStyle(.secondary)
                }
            }.padding(28).frame(maxWidth: 1060).frame(maxWidth: .infinity)
        }.background(theme.canvas)
        .sheet(item: $state.sheet) { sheet in
            switch sheet {
            case let .recovery(preview):
                ProfileRecoverySheet(preview: preview) {
                    let copy = try profiles.restore(preview)
                    state.sheet = nil
                    state.clearFilters()
                    state.feedback = "已恢复 \(profiles.profiles.count) 个本地预设。" +
                        (copy.map { " 原文件已另存为 \($0.lastPathComponent)。" } ?? "")
                }
            case let .editor(profile):
                LocalProfileEditor(profile: profile, initialTarget: state.target ?? .viperV4ProDPI) { draft in
                    if let profile {
                        try profiles.update(profile, name: draft.name, x: draft.x, y: draft.y,
                                            brightnessPercent: draft.brightnessPercent, pollingHertz: draft.pollingHertz,
                                            effect: draft.effect)
                    } else {
                        try profiles.create(name: draft.name, target: draft.target, x: draft.x, y: draft.y,
                                            brightnessPercent: draft.brightnessPercent, pollingHertz: draft.pollingHertz,
                                            effect: draft.effect)
                    }
                    if state.target != draft.target { state.target = nil }
                    state.search = ""
                    state.sheet = nil
                }
            case let .target(profile, destinations):
                ProfileTargetPicker(profile: profile, destinations: destinations, manager: manager) { destination in
                    try load(profile, at: destination)
                    state.sheet = nil
                }
            case .importing:
                LocalProfileImportSheet(profiles: profiles) { result in
                    state.sheet = nil
                    state.clearFilters()
                    state.feedback = "已导入 \(result.added) 个，含 \(result.conflicts) 个副本，跳过 \(result.skipped) 个重复项。"
                }
            case .exporting(let profile):
                JSONExportSheet.profiles(profiles, only: profile, simulation: manager.isSimulation)
            }
        }
        .confirmationDialog("删除本地预设？", isPresented: Binding(get: { state.deleting != nil }, set: { if !$0 { state.deleting = nil } })) {
            if let profile = state.deleting {
                Button("删除「\(profile.name)」", role: .destructive) {
                    do { try profiles.delete(profile) } catch { state.feedback = error.localizedDescription }
                    state.deleting = nil
                }
            }
            Button("取消", role: .cancel) { state.deleting = nil }
        } message: { Text("仅删除本机预设，不改变设备设置。") }
    }

    private func reload() {
        state.feedback = nil
        do {
            try profiles.reload()
            state.clearFilters()
            if !profiles.missingPrimary { state.feedback = "已重新载入本地档案。" }
        } catch { state.feedback = nil } // The service publishes a persistent recovery prompt.
    }

    private func previewBackup() {
        state.feedback = nil
        do { state.sheet = .recovery(try profiles.previewRecovery()) }
        catch { state.feedback = error.localizedDescription }
    }

    private var filters: some View {
        HStack(spacing: 14) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("搜索名称、型号或参数", text: $state.search).textFieldStyle(.plain)
                    .accessibilityLabel("搜索本地预设")
                if !state.search.isEmpty {
                    Button { state.search = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("清除档案搜索")
                }
            }.padding(10).background(theme.surface, in: RoundedRectangle(cornerRadius: 10))
                .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(theme.line) }
            Picker("筛选预设", selection: $state.target) {
                Text("全部").tag(ProfileDeviceTarget?.none)
                ForEach(ProfileDeviceTarget.editorTargets, id: \.self) { target in
                    Text(target.filterTitle).tag(Optional(target))
                }
            }.labelsHidden().pickerStyle(.segmented).fixedSize().accessibilityLabel("筛选设备型号")
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: profiles.profiles.isEmpty ? "rectangle.stack.badge.plus" : "magnifyingglass")
                .font(.system(size: 32, weight: .light)).foregroundStyle(theme.accent)
            Text(profiles.profiles.isEmpty ? "创建第一个预设" : "没有匹配的预设")
                .font(.system(size: 20, weight: .semibold))
            if profiles.profiles.isEmpty {
                Text("无需连接设备，即可保存 DPI、亮度、灯效和回报率。")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            } else {
                Button("清除筛选") { state.clearFilters() }.controlSize(.small)
            }
        }.frame(maxWidth: .infinity).padding(.vertical, 65)
    }

    private func load(_ profile: DeviceProfile, at destination: ProfileDestination) throws {
        let device = destination.device
        guard !manager.isSuspended, !manager.isDeviceBusy(device.id), manager.physicalDevices.contains(device),
              profile.target.matches(device), manager.profileDestination(for: device) == destination else {
            throw ProfileLibraryError.profileDoesNotMatchDevice
        }
        try workspace.loadProfile(profile, at: destination, manager: manager, profiles: profiles)
    }

    private func row(_ profile: DeviceProfile, destinations: [ProfileDestination]) -> some View {
        SurfaceCard {
            HStack(spacing: 14) {
                Image(systemName: profile.target.localProfileIcon).font(.system(size: 22, weight: .light))
                    .frame(width: 46, height: 46).foregroundStyle(theme.accent)
                    .background(theme.selected, in: RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 6) {
                    Text(profile.name).font(.system(size: 14, weight: .semibold)).lineLimit(2).textSelection(.enabled)
                    LocalProfileSummary(profile: profile).font(.system(size: 12, design: .rounded))
                    Text(profile.target.displayName).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                if profiles.selectedProfileIDs[profile.target.storageKey] == profile.id { SmallBadge(title: "本地已选").fixedSize() }
                Button("预览…") {
                    if destinations.count == 1, let destination = destinations.first {
                        do { try load(profile, at: destination) }
                        catch { state.feedback = error.localizedDescription }
                    } else {
                        state.sheet = .target(profile, destinations)
                    }
                }.disabled(!profiles.canModify || manager.isSuspended || !destinations.contains { !manager.isDeviceBusy($0.device.id) })
                    .help(destinations.isEmpty ? "请先连接匹配的设备" : "在匹配的设备上预览设置")
                Menu {
                    Button("编辑…") { state.sheet = .editor(profile) }
                    Button("复制") {
                        do { _ = try profiles.duplicate(profile) } catch { state.feedback = error.localizedDescription }
                    }
                    Button("仅导出此预设…") { state.sheet = .exporting(profile) }
                    Divider()
                    Button("删除…", role: .destructive) { state.deleting = profile }
                } label: { Image(systemName: "ellipsis") }
                    .menuStyle(.borderlessButton).fixedSize().disabled(!profiles.canModify)
                    .accessibilityLabel("管理预设「\(profile.name)」").help("管理预设「\(profile.name)」")
            }
        }
    }
}

@MainActor
private final class ProfileTargetState: ObservableObject {
    @Published var selected: ProfileDestination?
    @Published var error: String?
}

/// The list is captured when the user opens the picker. Reconnection must never
/// silently retarget a selection even if macOS reuses a registry identifier.
private struct ProfileTargetPicker: View {
    let profile: DeviceProfile
    let destinations: [ProfileDestination]
    @ObservedObject var manager: DeviceManager
    let onLoad: (ProfileDestination) throws -> Void
    @StateObject private var state = ProfileTargetState()
    @Environment(\.dismiss) private var dismiss

    private func isCurrent(_ destination: ProfileDestination) -> Bool {
        let device = destination.device
        return !manager.isSuspended && manager.physicalDevices.contains(device) && profile.target.matches(device)
            && manager.profileDestination(for: device) == destination
    }

    var body: some View {
        let selected = state.selected
        VStack(alignment: .leading, spacing: 18) {
            Text("预览「\(profile.name)」").font(.system(size: 21, weight: .semibold)).lineLimit(2)
            LocalProfileSummary(profile: profile).font(.system(size: 14, design: .rounded))
            Picker("目标设备", selection: $state.selected) {
                Text("选择当前连接").tag(ProfileDestination?.none)
                ForEach(destinations, id: \.self) { destination in
                    let device = destination.device
                    Text("\(device.presentation.name) · \(device.id)").tag(Optional(destination))
                        .disabled(!isCurrent(destination))
                }
            }.help("连接标识只用于区分当前设备，不会写入档案")
            if let selected, !isCurrent(selected) {
                Text("连接已变化，请重新打开预览。").font(.caption).foregroundStyle(.orange)
            } else if let selected, manager.isDeviceBusy(selected.device.id) {
                Text("设备正在处理其他操作，请稍后再试。").font(.caption).foregroundStyle(.secondary)
            } else {
                Text("仅载入本地预设，应用时需逐项确认。").font(.caption).foregroundStyle(.secondary)
            }
            if let error = state.error { Text(error).font(.caption).foregroundStyle(.red) }
            HStack {
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("打开预览") {
                    guard let selected, isCurrent(selected), !manager.isDeviceBusy(selected.device.id) else {
                        state.error = "设备不可用，请重新选择。"
                        return
                    }
                    do { try onLoad(selected) } catch { state.error = error.localizedDescription }
                }.buttonStyle(.borderedProminent)
                    .disabled(selected.map { !isCurrent($0) || manager.isDeviceBusy($0.device.id) } ?? true)
            }
        }.padding(28).frame(width: 500)
        .onChange(of: selected) { _ in state.error = nil }
    }
}
