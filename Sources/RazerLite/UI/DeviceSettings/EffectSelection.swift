import SwiftUI
import RazerLiteCore

// Reused by the offline preset editor and the device preview. No HID or manager access.
extension LightingRGB {
    var color: Color { Color(.sRGB, red: Double(red) / 255, green: Double(green) / 255, blue: Double(blue) / 255) }
    init?(_ color: Color) {
        guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return nil }
        func byte(_ value: CGFloat) -> UInt8 { UInt8((min(1, max(0, value)) * 255).rounded()) }
        self.init(red: byte(rgb.redComponent), green: byte(rgb.greenComponent), blue: byte(rgb.blueComponent))
    }
}

@MainActor final class EffectSelection: ObservableObject {
    @Published var id: UInt8
    @Published var left: Bool
    @Published var color: LightingRGB

    init(_ original: HuntsmanEffect) {
        id = original.id
        left = original.flags != 2
        color = original.colors.first ?? .init(red: 255, green: 255, blue: 255)
    }

    var target: HuntsmanEffect? {
        switch id {
        case 1: .solid(color)
        case 2: .breathing(color)
        case 3: .spectrum
        case 4: .wave(left: left)
        default: nil
        }
    }
}

struct EffectModePicker: View {
    @ObservedObject var selection: EffectSelection
    let choices: [UInt8]

    var body: some View {
        Picker("目标灯效", selection: $selection.id) {
            ForEach(choices, id: \.self) { id in Text(HuntsmanEffect.title(for: id)).tag(id) }
        }.labelsHidden().pickerStyle(.segmented).accessibilityLabel("目标灯效")
    }
}

struct EffectParameters: View {
    @ObservedObject var selection: EffectSelection

    var body: some View {
        if selection.id == 1 || selection.id == 2 {
            HStack(spacing: 10) {
                ColorPicker("颜色", selection: Binding(get: { selection.color.color }, set: {
                    if let rgb = LightingRGB($0) { selection.color = rgb }
                }), supportsOpacity: false).labelsHidden().fixedSize().accessibilityLabel("灯光颜色")
                Text(selection.color.hex).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
            }
        } else if selection.id == 4 {
            Picker("方向", selection: $selection.left) {
                Text("向左").tag(true)
                Text("向右").tag(false)
            }.pickerStyle(.segmented).fixedSize()
        }
    }
}
