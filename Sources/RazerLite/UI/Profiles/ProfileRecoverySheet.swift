import SwiftUI
import RazerLiteCore

@MainActor private final class RecoveryState: ObservableObject {
    @Published var failure: String?
}

/// Only the validated local document can be restored. There is no device service here.
struct ProfileRecoverySheet: View {
    let preview: ProfileRecoveryPreview
    let onRestore: () throws -> Void
    @Environment(\.dismiss) private var dismiss
    @StateObject private var state = RecoveryState()

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 10) {
                Image(systemName: "clock.arrow.circlepath").foregroundStyle(.secondary)
                Text("恢复本地档案").font(.system(size: 22, weight: .semibold))
                Spacer()
                Text("仅限本机").font(.caption).foregroundStyle(.secondary)
            }
            Text(summary).font(.callout).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    group("备份中的预设", entries: preview.profiles, showSelection: true)
                    if !preview.replaced.isEmpty {
                        group("将被替换或移除", entries: preview.replaced, showSelection: false)
                    }
                }
            }.frame(height: min(315, 47 + CGFloat(preview.profiles.count + preview.replaced.count) * 64 +
                                (preview.replaced.isEmpty ? 0 : 37)))
            if let failure = state.failure {
                Label(failure, systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button(preview.identical || state.failure != nil ? "关闭" : "取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                if !preview.identical {
                    Button("恢复到本地") {
                        do { try onRestore() }
                        catch { state.failure = error.localizedDescription }
                    }.buttonStyle(.borderedProminent).disabled(state.failure != nil)
                }
            }
        }
        .padding(26).frame(width: 540)
    }

    private var summary: String {
        if preview.identical { return "当前档案与备份一致，无需恢复。" }
        switch preview.current {
        case .valid:
            return "将用备份替换当前的 \(preview.existingCount) 个预设及本地选择。当前版本会留作备份，设备设置不变。"
        case .damaged:
            return "当前档案无法载入。恢复前会将原文件另存到同一文件夹，设备设置不变。"
        case .missing:
            return "未找到当前档案。将用备份重新创建本地档案，设备设置不变。"
        }
    }

    private func group(_ title: String, entries: [DeviceProfile], showSelection: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("\(title) · \(entries.count)").font(.callout.weight(.medium))
                .foregroundStyle(showSelection ? Color.secondary : Color.orange)
            if entries.isEmpty {
                Text("备份为空，恢复后本地不会保留任何预设。").font(.callout).foregroundStyle(.orange)
            } else {
                ForEach(entries) { profile in
                    HStack(spacing: 10) {
                        Image(systemName: profile.target.localProfileIcon).font(.title3).frame(width: 26)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(profile.name).fontWeight(.medium).lineLimit(2)
                            Text(profile.target.displayName).foregroundStyle(.secondary).font(.caption)
                        }
                        Spacer(minLength: 6)
                        if showSelection && preview.selectedProfileIDs[profile.target.storageKey] == profile.id {
                            Text("已选").font(.caption).foregroundStyle(.secondary)
                        }
                        Text(profile.settingsTitle).font(.callout).monospacedDigit().fixedSize()
                    }
                    .padding(.horizontal, 12).padding(.vertical, 9)
                    .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 9))
                }
            }
        }
    }
}
