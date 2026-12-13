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
    private static let palette: [(name: String, rgb: LightingRGB)] = [
        ("荧光绿", .init(red: 68, green: 214, blue: 44)),
        ("薄荷绿", .init(red: 15, green: 195, blue: 133)),
        ("天蓝", .init(red: 0, green: 163, blue: 255)),
        ("紫罗兰", .init(red: 155, green: 107, blue: 255)),
        ("玫红", .init(red: 255, green: 66, blue: 100)),
        ("暖橙", .init(red: 255, green: 193, blue: 130)),
        ("白色", .init(red: 255, green: 255, blue: 255))
    ]

    var body: some View {
        if selection.id == 1 || selection.id == 2 {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) { swatches; customColor }
                VStack(alignment: .leading, spacing: 8) { swatches; customColor }
            }
        } else if selection.id == 4 {
            Picker("方向", selection: $selection.left) {
                Text("向左").tag(true)
                Text("向右").tag(false)
            }.pickerStyle(.segmented).fixedSize()
        }
    }

    private var swatches: some View {
        HStack(spacing: 3) {
            ForEach(Self.palette.indices, id: \.self) { index in
                let swatch = Self.palette[index]
                let selected = selection.color == swatch.rgb
                Button {
                    selection.color = swatch.rgb
                } label: {
                    Circle().fill(swatch.rgb.color)
                        .overlay(Circle().strokeBorder(.primary.opacity(0.18)))
                        .frame(width: 16, height: 16)
                        .padding(3)
                        .overlay { if selected { Circle().strokeBorder(.primary, lineWidth: 1.5) } }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("\(swatch.name) · \(swatch.rgb.hex)")
                .accessibilityLabel(swatch.name)
                .accessibilityValue(swatch.rgb.hex)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }.fixedSize()
    }

    private var customColor: some View {
        HStack(spacing: 8) {
            ColorPicker("颜色", selection: Binding(get: { selection.color.color }, set: {
                if let rgb = LightingRGB($0) { selection.color = rgb }
            }), supportsOpacity: false).labelsHidden().accessibilityLabel("自定义灯光颜色")
            Text(selection.color.hex).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
        }.fixedSize()
    }
}
