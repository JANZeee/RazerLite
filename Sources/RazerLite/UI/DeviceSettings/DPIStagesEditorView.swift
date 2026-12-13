import SwiftUI
import RazerLiteCore

@MainActor
final class DPIStagesEditorState: ObservableObject {
    @Published var expanded = false
    @Published var draft = DPIStagesDraft()
}

/// Keeps an explicit snapshot so a later read cannot silently overwrite a user's draft.
struct DPIStagesEditorView: View {
    let device: DeviceInfo
    @ObservedObject var manager: DeviceManager
    let busy: Bool
    @ObservedObject var editor: DPIStagesEditorState
    private var baseline: MouseDPIState? { editor.draft.baseline }

    private var latest: MouseDPIState? { manager.mouseReadouts[device.id]?.dpi }

    var body: some View {
        let connection = manager.manualReadConnection(for: device)
        DisclosureGroup("编辑全部档位", isExpanded: $editor.expanded) {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Text(latest == nil ? "请先读取 DPI" : "保留当前档位")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                    Spacer()
                    Button("重新载入全部") {
                        if let latest { editor.draft.reload(latest) }
                    }.disabled(busy || latest == nil)
                        .help("以当前读数替换所有档位的草稿")
                }
                if let baseline {
                    HStack {
                        Text("档位").frame(width: 80, alignment: .leading)
                        Text("X 轴 DPI").frame(maxWidth: .infinity, alignment: .leading)
                        Text("Y 轴 DPI").frame(maxWidth: .infinity, alignment: .leading)
                        Text("联动 X/Y").frame(width: 78)
                    }.font(.system(size: 10)).foregroundStyle(.secondary)
                    ForEach(editor.draft.rows.indices, id: \.self) { index in
                        HStack {
                            Text("\(index + 1)\(index + 1 == latest?.activeStage ? " · 当前" : "")")
                                .font(.system(size: 11)).frame(width: 80, alignment: .leading)
                            TextField("X", text: Binding(get: { editor.draft.rows[index].x }, set: { editor.draft.rows[index].editX($0) }))
                                .accessibilityLabel("第 \(index + 1) 档 X 轴 DPI")
                            TextField("Y", text: Binding(get: { editor.draft.rows[index].y }, set: { editor.draft.rows[index].editY($0) }))
                                .accessibilityLabel("第 \(index + 1) 档 Y 轴 DPI")
                            Toggle("联动", isOn: Binding(get: { editor.draft.rows[index].axesLinked }, set: { editor.draft.rows[index].setLinked($0) }))
                                .toggleStyle(.checkbox).labelsHidden().frame(width: 78)
                                .accessibilityLabel("第 \(index + 1) 档联动 X/Y")
                                .help("开启时将 Y 设为 X；仅修改这一档的草稿。")
                        }.textFieldStyle(.roundedBorder).disabled(busy)
                    }
                    if let latest, baseline != latest {
                        Label("设备值与草稿冲突，重新载入会替换草稿。", systemImage: "arrow.clockwise")
                            .font(.system(size: 11)).foregroundStyle(.orange)
                    }
                    if let message = editor.draft.validationMessage {
                        Text(message).font(.system(size: 11)).foregroundStyle(.orange)
                    }
                    HStack {
                        Text("未改动的数值原样保留")
                            .font(.system(size: 10)).foregroundStyle(.secondary)
                        Spacer()
                        Button("检查档位变更…") {
                            guard let connection, let changes = editor.draft.changes(for: latest) else { return }
                            Task { @MainActor in
                                guard manager.manualReadConnection(for: device) == connection,
                                      manager.mouseReadouts[device.id]?.dpi == baseline,
                                      !manager.isDeviceBusy(device.id) else { return }
                                await manager.prepareDPIStages(for: device.id, baseline: baseline, changes: changes)
                            }
                        }.disabled(busy || connection == nil || editor.draft.changes(for: latest) == nil)
                    }
                }
            }.padding(.top, 12)
        }
        .font(.system(size: 12))
        .onChange(of: editor.expanded) { isExpanded in
            if isExpanded { editor.draft.synchronizeDevice(latest) }
        }
        .onChange(of: latest) { value in
            if editor.expanded || baseline != nil { editor.draft.synchronizeDevice(value) }
        }
    }
}
