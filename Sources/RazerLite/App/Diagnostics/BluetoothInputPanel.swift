import RazerLiteCore
import SwiftUI

@MainActor private final class BluetoothCheckState: ObservableObject {
    @Published var request: UUID?
    @Published var result: BluetoothInputCheck?
    @Published var issue: String?
    @Published var revision: UUID?
    var updatedAt: Date?
}

/// No background check. The task lives only while this panel is visible.
struct BluetoothInputPanel: View {
    @ObservedObject var manager: DeviceManager
    @ObservedObject var preferences: AppPreferences
    @StateObject private var state = BluetoothCheckState()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("蓝牙键鼠", systemImage: "keyboard").font(.system(size: 13, weight: .semibold))
                Spacer()
                if state.request != nil {
                    ProgressView().controlSize(.small)
                    Button("取消") { reset() }
                } else {
                    Button(state.result == nil ? "查找蓝牙键鼠" : "重新查找") {
                        reset()
                        manager.refresh()
                        state.revision = manager.discoveryRevision
                        state.updatedAt = manager.lastUpdated
                        state.request = UUID()
                    }.disabled(!manager.isMonitoring || manager.isSuspended || manager.isSimulation)
                }
            }
            if let result = state.result, state.revision == manager.discoveryRevision {
                BluetoothInputResult(report: result) {
                    preferences.showOtherKeyboardsAndMice = true
                }
            } else {
                Text(state.issue ?? (state.request == nil
                    ? "按需核对各品牌的 HID 接口和系统已连接列表。不会配对设备或修改设置。"
                    : "正在核对系统蓝牙信息…"))
                    .foregroundStyle(.secondary)
            }
        }
        .font(.system(size: 12))
        .fixedSize(horizontal: false, vertical: true)
        .padding(14).background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 12))
        .task(id: state.request) {
            guard let token = state.request else { return }
            defer { if token == state.request { state.request = nil } }
            do {
                let report = try await manager.checkBluetoothInputs(includeOthers: preferences.showOtherKeyboardsAndMice)
                guard !Task.isCancelled, token == state.request, state.revision == manager.discoveryRevision else { return }
                state.result = report
            } catch {
                guard !Task.isCancelled, token == state.request else { return }
                state.issue = error.localizedDescription
            }
        }
        .onChange(of: manager.discoveryRevision) { current in
            if let revision = state.revision, revision != current { invalidate() }
        }
        .onChange(of: manager.lastUpdated) { current in
            if state.revision != nil, state.updatedAt != current { invalidate() }
        }
        .onChange(of: preferences.showOtherKeyboardsAndMice) { _ in reset() }
        .onDisappear { reset() }
    }

    private func invalidate() {
        reset()
        state.issue = "设备列表已更新，请重新查找蓝牙键鼠。"
    }

    private func reset() {
        state.request = nil
        state.result = nil
        state.issue = nil
        state.revision = nil
    }
}

struct BluetoothInputResult: View {
    let report: BluetoothInputCheck
    let enableExternalInputs: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let issue = report.snapshotIssue {
                Label(issue, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
            if report.rows.isEmpty {
                Text(report.snapshotIssue == nil
                        ? "未找到可识别的蓝牙键鼠记录。请确认系统蓝牙已连接，唤醒设备后再试。"
                        : "未发现蓝牙键鼠 HID 接口。")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(report.rows.indices, id: \.self) { index in
                    let row = report.rows[index]
                    HStack(spacing: 10) {
                        Image(systemName: row.kind.symbol)
                            .foregroundStyle(.secondary).frame(width: 22)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(row.kind.title + "  ·  " + hexID(row.vendorID) + " / " + hexID(row.productID))
                                .font(.system(size: 12, weight: .medium))
                            Text(detail(row.evidence)).font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        switch row.visibility {
                        case .listed: SmallBadge(title: "已列出", color: .green)
                        case .hiddenByPreference: SmallBadge(title: "已隐藏", color: .orange)
                        case .unavailable: SmallBadge(title: "未列出", color: .secondary)
                        }
                    }
                }
                if report.rows.contains(where: { $0.evidence == .systemOnly }) {
                    Text("未能匹配的记录可能来自同一台设备。").foregroundStyle(.secondary)
                }
                if report.hasHiddenInputs {
                    Button("显示其他品牌的外接键鼠", action: enableExternalInputs)
                        .help("同时开启设置中的其他品牌 USB 和蓝牙键鼠显示选项")
                }
            }
            Text("检查于 " + report.checkedAt.formatted(date: .omitted, time: .standard) + " · 仅供本次排查")
                .font(.system(size: 10)).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func detail(_ evidence: BluetoothInputCheck.Row.Evidence) -> String {
        switch evidence {
        case .matched: "HID 与蓝牙记录一致。"
        case .hidOnly: "已发现 HID 接口，蓝牙列表中未核对到对应记录。"
        case .systemOnly: "系统列为已连接，未核对到对应 HID 接口。请尝试重新连接。"
        case .incomplete: "系统标识不完整，无法合并记录。"
        case .conflict: "有重复记录或标识冲突，无法唯一匹配。"
        }
    }
}
