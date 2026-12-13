import RazerLiteCore
import SwiftUI

/// This guide is deliberately independent of the manager, the input stream and device writes.
struct ReclusaShortcutsCard: View {
    let guide: ReclusaShortcutGuide

    var body: some View {
        SurfaceCard {
            DisclosureGroup {
                ReclusaShortcutsContent(guide: guide).padding(.top, 14)
            } label: {
                HStack(spacing: 10) {
                    Label("键盘快捷键", systemImage: "keyboard").font(.system(size: 13, weight: .medium))
                    Spacer()
                    Text("灯效 · 亮度 · 电量").font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct ReclusaShortcutsContent: View {
    let guide: ReclusaShortcutGuide
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text("在键盘上按住")
                key(guide.effectPrefix)
                Text("再按数字键切换灯效")
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: 5), spacing: 8) {
                ForEach(guide.effects, id: \.digit) { effect in
                    HStack(spacing: 7) {
                        key(String(effect.digit))
                        Text(effect.title)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(guide.effectPrefix) + \(effect.digit)，\(effect.title)")
                }
            }
            Text("重复按 \(guide.repeatDigits(.color)) 的组合键换色，\(guide.repeatDigits(.direction)) 换方向。")
                .font(.caption).foregroundStyle(.secondary)
            Divider()
            HStack(spacing: 8) {
                key(guide.dim)
                Text("调暗")
                key(guide.brighten).padding(.leading, 8)
                Text("调亮")
                Spacer()
                Text("短按")
                key(guide.battery)
                Text("查看电量")
            }
            Text("数字键指示电量，红色 ≤20%、橙色 21–50%、黄色 51–70%、绿色 >70%。")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Label("查看电量请短按。长按 3 秒会切换节能模式，启用后会关灯并降低回报率。", systemImage: "info.circle")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 12))
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func key(_ legend: String) -> some View {
        Text(legend)
            .font(.system(size: 12, weight: .medium, design: .monospaced))
            .padding(.horizontal, 9).padding(.vertical, 5)
            .background(RazerTheme(scheme: scheme).elevated, in: RoundedRectangle(cornerRadius: 5))
    }
}
