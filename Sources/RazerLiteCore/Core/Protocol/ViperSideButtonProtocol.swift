/// Only the standard-layer, profile 1 reads captured on 1532:00E6.
/// See docs/VIPER_SIDE_BUTTONS.md. No generic command or mapping encoder.
enum ViperSideButton: UInt8, Codable, Sendable {
    case rear = 4
    case front = 5

    var field: String { self == .rear ? "side4" : "side5" }
    var title: String { self == .rear ? "后退" : "前进" }

    // Keep the distinct transaction bytes in the two reviewed requests.
    private var transaction: UInt8 { self == .rear ? 0x07 : 0x08 }
    private var selector: [UInt8] { [1, rawValue, 0] }

    var request: [UInt8] {
        RazerReportCodec.request(transaction: transaction, commandClass: 0x02, commandID: 0x8C,
                                 payload: selector + [0, 0, 0, 0, 0, 0, 0])
    }

    /// nil indicates a validated busy echo. Errors never advance to another button.
    func decode(_ frame: [UInt8]) throws -> ViperSideButton? {
        guard frame.count == RazerReportCodec.length, frame[5] == 10, frame[8..<11].elementsEqual(selector),
              frame[18..<88].allSatisfy({ $0 == 0 }) else {
            throw DeviceQueryError.malformed("侧键响应的长度、配置槽、按键、层或填充不匹配。")
        }
        switch try RazerReportCodec.reply(frame, transaction: transaction, commandClass: 0x02, commandID: 0x8C) {
        case .busy:
            guard frame[11..<18].allSatisfy({ $0 == 0 }) else {
                throw DeviceQueryError.malformed("侧键忙碌响应未回显原查询。")
            }
            return nil
        case let .payload(bytes):
            // Only two single-byte mouse actions have evidence on this receiver.
            guard bytes[3] == 1, bytes[4] == 1, let action = Self(rawValue: bytes[5]),
                  bytes[6...].allSatisfy({ $0 == 0 }) else {
                throw DeviceQueryError.malformed("侧键 \(rawValue) 的映射格式尚未确认，已停止读取。")
            }
            return action
        }
    }
}
