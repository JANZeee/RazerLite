/// Physical shortcuts in the Reclusa Mini 65% master guide, printed pages 8, 9 and 12.
/// The digits are keyboard legends, never firmware effect codes or HID commands.
public struct ReclusaShortcutGuide: Sendable {
    public struct Effect: Sendable {
        public enum RepeatAction: Equatable, Sendable {
            case color, direction
        }
        public let digit: Int
        public let title: String
        public let repeatAction: RepeatAction?
    }

    public init?(for device: DeviceInfo) {
        guard ReclusaLightingAdapter.controlInterface(in: device) != nil,
              device.interfaces.allSatisfy({ $0.isBuiltIn != true }) else { return nil }
    }

    public let dim = "Fn + ["
    public let brighten = "Fn + ]"
    public let battery = "Fn + 退格键"
    public let effectPrefix = "Fn + 空格键"
    public var effects: [Effect] { Self.legends }
    private static let legends: [Effect] = [
        .init(digit: 1, title: "关灯", repeatAction: nil),
        .init(digit: 2, title: "常亮", repeatAction: .color),
        .init(digit: 3, title: "呼吸", repeatAction: .color),
        .init(digit: 4, title: "光谱循环", repeatAction: nil),
        .init(digit: 5, title: "波浪", repeatAction: .direction),
        .init(digit: 6, title: "响应", repeatAction: .color),
        .init(digit: 7, title: "星光", repeatAction: .color),
        .init(digit: 8, title: "涟漪", repeatAction: .color),
        .init(digit: 9, title: "旋转", repeatAction: .direction),
        .init(digit: 0, title: "向外放射", repeatAction: .color)
    ]

    public func repeatDigits(_ action: Effect.RepeatAction) -> String {
        effects.filter { $0.repeatAction == action }.map { String($0.digit) }.joined(separator: "、")
    }
}
