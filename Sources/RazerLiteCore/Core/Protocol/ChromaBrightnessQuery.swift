/// Shared GET framing for two independently reviewed USB products (728 and 756/757).
/// The adapter must supply each transaction byte. No mode or write commands.
enum ChromaBrightnessQuery {
    static let profileID: UInt8 = 1

    static func regionsRequest(transaction: UInt8) -> [UInt8] {
        RazerReportCodec.request(transaction: transaction, commandClass: 0x0F,
                                 commandID: 0x80, payload: Array(repeating: 0, count: 80))
    }

    static func brightnessRequest(regionID: UInt8, transaction: UInt8) throws -> [UInt8] {
        guard regionID != 0 else { throw DeviceQueryError.malformed("不能查询未确定的灯区") }
        return RazerReportCodec.request(transaction: transaction, commandClass: 0x0F,
                                       commandID: 0x84, payload: [profileID, regionID, 0])
    }

    static func regionsReply(_ frame: [UInt8], transaction: UInt8) throws -> RazerReportCodec.Reply {
        try RazerReportCodec.reply(frame, transaction: transaction, commandClass: 0x0F, commandID: 0x80)
    }

    static func brightnessReply(_ frame: [UInt8], transaction: UInt8) throws -> RazerReportCodec.Reply {
        try RazerReportCodec.reply(frame, transaction: transaction, commandClass: 0x0F, commandID: 0x84)
    }

    /// Official records have five bytes: ID, update rate, data type, width, height.
    /// This minimal reader accepts one concrete region only; never guesses a default.
    static func singleRegion(_ payload: [UInt8]) throws -> UInt8 {
        guard payload.count == 5, payload[0] != 0 else {
            throw DeviceQueryError.malformed("亮度试读要求唯一非零灯区；灯区列表为空、格式不完整或包含多个灯区")
        }
        return payload[0]
    }

    static func rawBrightness(_ payload: [UInt8], regionID: UInt8) throws -> UInt8 {
        guard regionID != 0, payload.count == 3, payload[0] == profileID, payload[1] == regionID else {
            throw DeviceQueryError.malformed("亮度响应必须为 3 字节，并回显 profile 1 与已查询灯区")
        }
        return payload[2]
    }

    /// Matches the official UI conversion, including rounding upward for nonzero raw values.
    static func percent(_ raw: UInt8) -> Int { (Int(raw) * 100 + 254) / 255 }
}
