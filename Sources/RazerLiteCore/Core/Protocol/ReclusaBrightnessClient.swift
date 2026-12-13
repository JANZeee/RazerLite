import Foundation

/// This client is only instantiated by the Reclusa control services.
struct ReclusaBrightnessClient {
    private let reader: ChromaBrightnessReader

    init(transport: any HIDFeatureTransport, wait: @escaping @Sendable () -> Void) {
        reader = ChromaBrightnessReader(transport: transport, wait: wait)
    }

    func brightness(regionID: UInt8, transaction: UInt8) throws -> UInt8 {
        try reader.brightness(regionID: regionID, transaction: transaction)
    }

    func setBrightness(raw: UInt8, transaction: UInt8 = 0x82) throws {
        let payload = try reader.query(ReclusaBrightnessProtocol.setRequest(raw: raw, transaction: transaction)) {
            try ReclusaBrightnessProtocol.setReply($0, transaction: transaction)
        }
        try ReclusaBrightnessProtocol.validateSetAcknowledgement(payload, raw: raw)
    }

    func read(deviceID: String, interfaceID: UInt64, regionTransaction: UInt8 = 0x80,
              brightnessTransaction: UInt8 = 0x81) throws -> KeyboardBrightnessReading {
        let regionID = try reader.region(transaction: regionTransaction)
        let raw = try brightness(regionID: regionID, transaction: brightnessTransaction)
        return .init(deviceID: deviceID, interfaceID: interfaceID, profileID: ReclusaBrightnessProtocol.profileID,
                     regionID: regionID, rawBrightness: raw, percent: ReclusaBrightnessProtocol.percent(raw),
                     issue: nil, readAt: Date())
    }
}
