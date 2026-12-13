/// SET is scoped to the Reclusa DualLink keyboard only.
enum ReclusaBrightnessProtocol {
    static let profileID = ChromaBrightnessQuery.profileID
    static func percent(_ raw: UInt8) -> Int { ChromaBrightnessQuery.percent(raw) }

    /// Official lighting runner sets profile 1, all-region selector 0.
    /// This command is only used after a unique concrete region has been read and confirmed.
    static func setRequest(raw: UInt8, transaction: UInt8 = 0x82) -> [UInt8] {
        RazerReportCodec.request(transaction: transaction, commandClass: 0x0F,
                                 commandID: 0x04, payload: [profileID, 0, raw])
    }

    static func setReply(_ frame: [UInt8], transaction: UInt8 = 0x82) throws -> RazerReportCodec.Reply {
        try RazerReportCodec.reply(frame, transaction: transaction, commandClass: 0x0F, commandID: 0x04)
    }

    static func validateSetAcknowledgement(_ payload: [UInt8], raw: UInt8) throws {
        guard payload == [profileID, 0, raw] else {
            throw DeviceQueryError.malformed("亮度设置响应未回显 profile 1、全部灯区与目标值")
        }
    }

    static func raw(forPercent percent: Int) throws -> UInt8 {
        guard (0...100).contains(percent) else { throw DeviceQueryError.malformed("亮度必须在 0–100% 之间") }
        return UInt8(percent * 255 / 100)
    }
}
