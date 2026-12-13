import AppKit
import SwiftUI
import RazerLiteCore

@MainActor
private final class ProfileImportDraft: ObservableObject {
    @Published var path = "" {
        didSet {
            guard path != oldValue else { return }
            preview = nil
            error = nil
            selectedURL = nil
        }
    }
    @Published var preview: ProfileImportPreview?
    @Published var error: String?
    private var selectedURL: URL?

    init(preview: ProfileImportPreview?) { self.preview = preview }

    func chooseFile(with profiles: ProfileService) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "预览"
        panel.message = "选择本地预设 JSON 文件"
        // A type filter can wrongly disable valid JSON files on some macOS versions.
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor [weak self] in
                self?.path = url.path
                self?.selectedURL = url
                self?.inspect(with: profiles)
            }
        }
    }

    func inspect(with profiles: ProfileService) {
        do {
            let expanded = (path as NSString).expandingTildeInPath
            guard expanded.hasPrefix("/"), (expanded as NSString).pathExtension.lowercased() == "json" else {
                throw ProfileLibraryError.invalidImportFile
            }
            let url = selectedURL ?? URL(fileURLWithPath: expanded)
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            preview = try profiles.inspectImport(ProfileService.readImportFile(url))
            error = nil
        } catch {
            preview = nil
            self.error = error.localizedDescription
        }
    }
}

struct LocalProfileImportSheet: View {
    @ObservedObject var profiles: ProfileService
    let onImport: (ProfileImportSummary) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @StateObject private var state: ProfileImportDraft

    init(profiles: ProfileService, preview: ProfileImportPreview? = nil, onImport: @escaping (ProfileImportSummary) -> Void) {
        self.profiles = profiles
        self.onImport = onImport
        _state = StateObject(wrappedValue: ProfileImportDraft(preview: preview))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("导入本地预设").font(.system(size: 22, weight: .semibold))
                Spacer()
                Text("JSON · 上限 1 MiB").font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                TextField("选择文件或输入完整路径", text: $state.path)
                    .textFieldStyle(.roundedBorder).accessibilityLabel("导入文件路径")
                    .onSubmit { state.inspect(with: profiles) }
                Button("选择文件…") { state.chooseFile(with: profiles) }
                Button("检查文件") { state.inspect(with: profiles) }.disabled(state.path.isEmpty)
            }
            if let preview = state.preview {
                importDetails(preview)
            }
            if let error = state.error {
                Text(error).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("导入到本地") {
                    guard let preview = state.preview, preview.summary.added > 0, profiles.canModify else { return }
                    do { onImport(try profiles.importPreview(preview)) } catch {
                        state.preview = nil
                        state.error = error.localizedDescription
                    }
                }.buttonStyle(.borderedProminent)
                    .disabled((state.preview?.summary.added ?? 0) == 0 || !profiles.canModify)
            }
        }.padding(28).frame(width: 600)
    }

    private func importDetails(_ preview: ProfileImportPreview) -> some View {
        let summary = preview.summary
        return VStack(alignment: .leading, spacing: 12) {
            if preview.items.isEmpty {
                Text("文件中没有预设。").font(.callout).foregroundStyle(.secondary)
            } else {
                Text("将导入 \(summary.added) 个，含 \(summary.conflicts) 个副本，跳过 \(summary.skipped) 个重复项。")
                    .font(.callout).fontWeight(.medium)
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(preview.items, id: \.profile.id) { item in
                            HStack(spacing: 12) {
                                Image(systemName: item.profile.target.localProfileIcon)
                                    .font(.system(size: 18, weight: .light)).frame(width: 26).foregroundStyle(.secondary)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.profile.name).fontWeight(.medium).lineLimit(2).textSelection(.enabled)
                                    Text(item.profile.target.displayName).font(.caption).foregroundStyle(.secondary)
                                    Text(item.profile.settingsTitle).font(.callout).monospacedDigit()
                                }
                                Spacer(minLength: 6)
                                actionBadge(item.action).fixedSize()
                            }.padding(.horizontal, 16).padding(.vertical, 10)
                            Divider()
                        }
                    }
                }.frame(height: CGFloat(min(3, preview.items.count)) * 90)
                    .background(RazerTheme(scheme: scheme).surface, in: RoundedRectangle(cornerRadius: 12))
                Text("相同内容将跳过，标识冲突会另存副本。保留已有预设及本地选择。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private func actionBadge(_ action: ProfileImportAction) -> some View {
        switch action {
        case .add: SmallBadge(title: "新增", color: RazerTheme(scheme: scheme).accent)
        case .skip: SmallBadge(title: "跳过重复项")
        case .copy: SmallBadge(title: "另存副本", color: .orange)
        }
    }
}
