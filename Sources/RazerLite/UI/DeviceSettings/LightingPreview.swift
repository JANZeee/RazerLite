import SwiftUI
import RazerLiteCore

/// The two editors emit independent, view-local values. No timer, stored draft,
/// or callback to the device is involved in drawing the preview.
struct LightingPreview: Equatable, Sendable {
    var effect: HuntsmanEffect?
    var percent: Int?
}

enum LightingPreviewKey: PreferenceKey {
    static let defaultValue = LightingPreview()
    static func reduce(value: inout LightingPreview, nextValue: () -> LightingPreview) {
        let next = nextValue()
        value.effect = next.effect ?? value.effect
        value.percent = next.percent ?? value.percent
    }
}

struct KeyboardPreview: View {
    let preview: LightingPreview
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let effect = preview.effect
        let color = effect?.colors.first?.color ?? (effect == nil ? .gray : .cyan)
        let multicolor = effect?.id == 3 || effect?.id == 4
        let intensity = Double(preview.percent ?? 76) / 100
        ZStack {
            RoundedRectangle(cornerRadius: 15).fill(RazerTheme(scheme: scheme).surface)
            RadialGradient(colors: [color.opacity(intensity * 0.16), .clear], center: .center,
                           startRadius: 8, endRadius: 235)
            DeviceArtwork(keyboard: true, color: color, brightness: intensity, rainbow: multicolor,
                          straight: true)
                .frame(height: 146)
            if effect != nil || preview.percent != nil {
                Text("预览").font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(13)
            }
        }
        .frame(height: 146)
        .clipShape(RoundedRectangle(cornerRadius: 15))
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("键盘灯光示意")
        .accessibilityValue([effect?.description, preview.percent.map { "\($0)%" }].compactMap { $0 }.joined(separator: "，"))
    }
}
