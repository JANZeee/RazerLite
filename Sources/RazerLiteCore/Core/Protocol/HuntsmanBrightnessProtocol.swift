/// Synapse Web product 728, wired rzDevice25. See docs/PHASE020_HUNTSMAN.md.
/// The existing getter resolves AllRegion to a concrete region. The setter
/// explicitly addresses AllRegion and does not iterate over onboard slots.
enum HuntsmanBrightnessProtocol {
    static let backlight: UInt8 = 5
    static let allRegions: UInt8 = 0
    static let profile = ChromaBrightnessQuery.profileID

    static func raw(forPercent percent: Int) throws -> UInt8 {
        guard (1...100).contains(percent) else {
            throw DeviceQueryError.malformed("此键盘暂时仅支持 1% 至 100% 的亮度调整。")
        }
        return UInt8(percent * 255 / 100)
    }

    // Only sent after two successful preflight GETs in this same wired session.
    static func setRequest(raw: UInt8) -> [UInt8] {
        RazerReportCodec.request(transaction: 2, commandClass: 0x0F, commandID: 0x04,
                                 payload: [profile, allRegions, raw])
    }

    static func setReply(_ frame: [UInt8], expectedRaw: UInt8) throws -> RazerReportCodec.Reply {
        let reply = try RazerReportCodec.reply(frame, transaction: 2, commandClass: 0x0F, commandID: 0x04)
        // A conservative acceptance condition, not an observed hardware echo.
        if case let .payload(bytes) = reply, bytes != [profile, allRegions, expectedRaw] {
            throw DeviceQueryError.malformed("亮度响应未完整回显配置、灯区和目标值。")
        }
        return reply
    }
}
