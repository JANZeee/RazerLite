import SwiftUI

/// On-keyboard shortcuts from the Huntsman Signature Edition guide, pp. 9–13.
/// No synthetic keystrokes, HID queries, or assumed current effect.
struct HuntsmanLightingShortcuts: View {
    private let effects = ["关灯", "常亮", "呼吸", "光谱循环", "波浪", "响应", "星光", "涟漪", "滚轮", "放射"]
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        SurfaceCard {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Label("灯光快捷键", systemImage: "sun.max").font(.headline)
                    Spacer()
                    SynapseWebLink().font(.caption)
                }
                HStack(spacing: 12) {
                    Text("在键盘上按").foregroundStyle(.secondary)
                    key("Fn + F11")
                    Text("调暗")
                    key("Fn + F12")
                    Text("调亮")
                }
                Divider()
                HStack(spacing: 10) {
                    key("Fn + 右 Ctrl")
                    Text("按住组合键，再按数字键切换灯效").foregroundStyle(.secondary)
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: 5), spacing: 10) {
                    ForEach(effects.indices, id: \.self) { index in
                        HStack(spacing: 7) {
                            key(String((index + 1) % 10))
                            Text(effects[index]).lineLimit(1)
                        }.accessibilityElement(children: .combine)
                    }
                }
                Text("重复按 2、3、6、7、8、0 的组合键换色，5 或 9 换方向。Safe Mode 固定红光。")
                    .font(.caption).foregroundStyle(.secondary)
            }.font(.system(size: 12))
        }
    }

    private func key(_ title: String) -> some View {
        Text(title).font(.system(size: 12, weight: .medium, design: .monospaced))
            .padding(.horizontal, 9).padding(.vertical, 5)
            .background(RazerTheme(scheme: scheme).elevated, in: RoundedRectangle(cornerRadius: 5))
    }
}
