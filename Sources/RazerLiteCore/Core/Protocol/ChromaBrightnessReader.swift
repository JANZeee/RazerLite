import Foundation

/// One serial, shared-open HID session. Busy responses are received again, never resent.
struct ChromaBrightnessReader {
    let transport: any HIDFeatureTransport
    let wait: @Sendable () -> Void

    func region(transaction: UInt8) throws -> UInt8 {
        let payload = try query(ChromaBrightnessQuery.regionsRequest(transaction: transaction)) {
            try ChromaBrightnessQuery.regionsReply($0, transaction: transaction)
        }
        return try ChromaBrightnessQuery.singleRegion(payload)
    }

    func brightness(regionID: UInt8, transaction: UInt8) throws -> UInt8 {
        let payload = try query(ChromaBrightnessQuery.brightnessRequest(regionID: regionID, transaction: transaction)) {
            try ChromaBrightnessQuery.brightnessReply($0, transaction: transaction)
        }
        return try ChromaBrightnessQuery.rawBrightness(payload, regionID: regionID)
    }

    func query(_ request: [UInt8], decode: ([UInt8]) throws -> RazerReportCodec.Reply) throws -> [UInt8] {
        try transport.send(request, reportID: 0)
        wait()
        for attempt in 0..<16 {
            switch try decode(transport.receive(reportID: 0, length: RazerReportCodec.length)) {
            case let .payload(payload): return payload
            case .busy:
                if attempt < 15 { wait() }
            }
        }
        throw DeviceQueryError.busyTimeout
    }
}
