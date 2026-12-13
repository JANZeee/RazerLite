import Foundation

/// Only fixed-size colors can reach the effect codec. Never encode arbitrary report bytes.
public struct LightingRGB: Codable, Equatable, Hashable, Sendable {
    public let red: UInt8
    public let green: UInt8
    public let blue: UInt8

    public init(red: UInt8, green: UInt8, blue: UInt8) {
        self.red = red
        self.green = green
        self.blue = blue
    }
    public var hex: String { String(format: "#%02X%02X%02X", red, green, blue) }
    var bytes: [UInt8] { [red, green, blue] }
}

/// Names describe the wire ID. The keyboard's own 0F/81 response determines
/// its advertised effects. An unknown ID is preserved, never reinterpreted.
public struct HuntsmanEffect: Equatable, Codable, Sendable {
    public let id: UInt8
    public let flags: UInt8
    public let rate: UInt8
    public let colors: [LightingRGB]

    public static func title(for id: UInt8) -> String {
        switch id {
        case 0: "关闭"
        case 1: "常亮"
        case 2: "呼吸"
        case 3: "光谱循环"
        case 4: "波浪"
        case 5: "响应"
        case 6: "涟漪"
        case 7: "星光"
        case 8: "自定义帧"
        case 9: "火焰"
        case 12: "色轮"
        default: "灯效 " + hexID(Int(id), width: 2)
        }
    }

    public var title: String { Self.title(for: id) }
    public var description: String {
        if id == 4, flags == 1 || flags == 2 { return title + (flags == 1 ? " · 向左" : " · 向右") }
        if colors.count == 1 { return title + " · " + colors[0].hex }
        return title
    }
}

enum HuntsmanEffectProtocol {
    static let region: UInt8 = 0x05
    static let profile: UInt8 = 1

    enum Query: UInt8 {
        case regions = 0x80, supported = 0x81, configured = 0x82

        func frame(transaction: UInt8) -> [UInt8] {
            var payload = [UInt8](repeating: 0, count: 80)
            switch self {
            case .regions: break
            case .supported: payload[0] = region
            case .configured: payload[0] = profile; payload[1] = region
            }
            return RazerReportCodec.request(transaction: transaction, commandClass: 0x0F, commandID: rawValue, payload: payload)
        }
    }

    static func regionFormat(_ bytes: [UInt8]) throws -> UInt8 {
        guard bytes.count == 5, bytes.first == region else {
            throw DeviceQueryError.malformed("未检测到唯一的 05 背光区。")
        }
        guard bytes[2] == 3 else { throw DeviceQueryError.malformed("背光区未报告 RGB 格式，停止查询。") }
        return bytes[2]
    }

    static func supportedIDs(_ bytes: [UInt8]) throws -> [UInt8] {
        guard bytes.first == region, bytes.count >= 2, bytes.count <= 80,
              Set(bytes.dropFirst()).count == bytes.count - 1 else {
            throw DeviceQueryError.malformed("灯效清单的区域、数量或编号不匹配。")
        }
        return Array(bytes.dropFirst())
    }

    static func effect(_ bytes: [UInt8]) throws -> HuntsmanEffect {
        guard (6...80).contains(bytes.count), bytes[0] == profile, bytes[1] == region else {
            throw DeviceQueryError.malformed("未收到配置 1、背光区 05 的灯效。")
        }
        let count = Int(bytes[5])
        let end = 6 + count * 3
        guard end <= bytes.count, bytes[end...].allSatisfy({ $0 == 0 }) else {
            throw DeviceQueryError.malformed("灯效颜色数量或尾部数据异常。")
        }
        let colors = stride(from: 6, to: end, by: 3).map {
            LightingRGB(red: bytes[$0], green: bytes[$0 + 1], blue: bytes[$0 + 2])
        }
        return .init(id: bytes[2], flags: bytes[3], rate: bytes[4], colors: colors)
    }
}

// Product 728, region 05, RGB only. Expose typed presets instead of wire flags.
public extension HuntsmanEffect {
    static func solid(_ color: LightingRGB) -> Self { .init(id: 1, flags: 0, rate: 0, colors: [color]) }
    static func breathing(_ color: LightingRGB) -> Self { .init(id: 2, flags: 1, rate: 0, colors: [color]) }
    static var spectrum: Self { .init(id: 3, flags: 0, rate: 0, colors: []) }
    static func wave(left: Bool) -> Self { .init(id: 4, flags: left ? 1 : 2, rate: 40, colors: []) }
}

extension HuntsmanEffect {
    var reviewed: Bool {
        switch id {
        case 1: colors.first.map { self == .solid($0) } ?? false
        case 2: colors.first.map { self == .breathing($0) } ?? false
        case 3: self == .spectrum
        case 4: self == .wave(left: true) || self == .wave(left: false)
        default: false
        }
    }
}

extension HuntsmanEffectProtocol {
    static func setRequest(_ target: HuntsmanEffect) throws -> [UInt8] {
        guard target.reviewed else { throw DeviceQueryError.unsupportedDevice }
        let prefix: [UInt8] = [profile, region, target.id, target.flags, target.rate, UInt8(target.colors.count)]
        return RazerReportCodec.request(transaction: 3, commandClass: 0x0F, commandID: 0x02,
                                        payload: prefix + target.colors.flatMap(\.bytes))
    }

    static func setReply(_ frame: [UInt8], expected: HuntsmanEffect) throws -> RazerReportCodec.Reply {
        let reply = try RazerReportCodec.reply(frame, transaction: 3, commandClass: 0x0F, commandID: 0x02)
        // Deliberately stricter than the documented request. No real SET echo is assumed.
        if case .payload(let bytes) = reply {
            let request = try setRequest(expected)
            guard bytes.elementsEqual(request[8..<(8 + Int(request[5]))]) else {
                throw DeviceQueryError.malformed("灯效设置响应未完整回显目标。")
            }
        }
        return reply
    }
}
