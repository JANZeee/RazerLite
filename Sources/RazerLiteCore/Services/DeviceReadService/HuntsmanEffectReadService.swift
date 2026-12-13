import Foundation

/// One profile's setting. Neither the active profile nor the visible lighting is inferred.
public struct HuntsmanEffectReading: Equatable, Codable, Sendable {
    public let deviceID: String
    public let interfaceID: UInt64?
    public let readAt: Date
    public let profileID: UInt8
    public let regionID: UInt8?
    public let regionFormat: UInt8?
    public let supported: [UInt8]?
    public let effect: HuntsmanEffect?
    public let issue: MouseReadIssue?

    public var hasValue: Bool {
        guard issue == nil, interfaceID != nil, profileID == HuntsmanEffectProtocol.profile,
              regionID == HuntsmanEffectProtocol.region, regionFormat == 3, let supported,
              !supported.isEmpty, supported.count <= 79, Set(supported).count == supported.count,
              let effect, effect.colors.count <= 24 else { return false }
        return true
    }

    public func matches(_ device: DeviceInfo) -> Bool {
        guard let interface = HuntsmanLightingAdapter.controlInterface(in: device) else { return false }
        return deviceID == device.id && interfaceID == interface.id
    }
}

/// One serial session, one request per step. Busy replies only repeat the receive.
struct HuntsmanEffectClient {
    let client: ChromaBrightnessReader
    let device: DeviceInfo
    let interface: HIDInterface
    let matchesUSBGroup: @Sendable (DeviceInfo) -> Bool

    func read(start: UInt8 = 0) -> HuntsmanEffectReading {
        var format: UInt8?
        var supported: [UInt8]?
        var effect: HuntsmanEffect?
        var issue: MouseReadIssue?
        var stage = "灯区"
        func query(_ command: HuntsmanEffectProtocol.Query, _ offset: UInt8) throws -> [UInt8] {
            guard matchesUSBGroup(device) else { throw DeviceQueryError.deviceChanged }
            let transaction = UInt8((Int(start) + Int(offset)) % 31)
            return try client.query(command.frame(transaction: transaction)) {
                try RazerReportCodec.reply($0, transaction: transaction, commandClass: 0x0F, commandID: command.rawValue)
            }
        }
        do {
            format = try HuntsmanEffectProtocol.regionFormat(query(.regions, 0))
            stage = "灯效清单"
            supported = try HuntsmanEffectProtocol.supportedIDs(query(.supported, 1))
            stage = "配置灯效"
            effect = try HuntsmanEffectProtocol.effect(query(.configured, 2))
            guard matchesUSBGroup(device) else { throw DeviceQueryError.deviceChanged }
        } catch {
            effect = nil
            let failure = MouseReadIssue.deviceReadFailure(error, field: "effect")
            if failure.kind == .disconnected || failure.kind == .cancelled { format = nil; supported = nil }
            issue = .init(field: "effect", message: stage + " · " + failure.message, kind: failure.kind,
                          deviceStatus: failure.deviceStatus)
        }
        return .init(deviceID: device.id, interfaceID: interface.id, readAt: .now,
                     profileID: HuntsmanEffectProtocol.profile, regionID: format == nil ? nil : HuntsmanEffectProtocol.region,
                     regionFormat: format, supported: supported, effect: effect, issue: issue)
    }
}

public protocol HuntsmanEffectReadingService: Sendable {
    func read(_ device: DeviceInfo) async -> HuntsmanEffectReading
}

public struct HuntsmanEffectReadService: HuntsmanEffectReadingService {
    let factory: @Sendable (HIDInterface) throws -> any HIDFeatureTransport
    let wait: @Sendable () -> Void
    let matchesUSBGroup: @Sendable (DeviceInfo) -> Bool

    public init() {
        factory = { try NativeHIDFeatureTransport(interface: $0) }
        wait = { Thread.sleep(forTimeInterval: 0.035) }
        matchesUSBGroup = HIDPropertyReader.matchesCurrentUSBGroup
    }

    init(factory: @escaping @Sendable (HIDInterface) throws -> any HIDFeatureTransport,
         wait: @escaping @Sendable () -> Void = {},
         matchesUSBGroup: @escaping @Sendable (DeviceInfo) -> Bool = { _ in true }) {
        self.factory = factory
        self.wait = wait
        self.matchesUSBGroup = matchesUSBGroup
    }

    public static func canRead(_ device: DeviceInfo) -> Bool {
        HuntsmanLightingAdapter.controlInterface(in: device) != nil
    }

    public func read(_ device: DeviceInfo) async -> HuntsmanEffectReading {
        await HIDReadScope.perform { scope in
            let interface = HuntsmanLightingAdapter.controlInterface(in: device)
            do {
                try scope.checkCancellation()
                guard let interface else { throw DeviceQueryError.unavailableInterface }
                guard matchesUSBGroup(device) else { throw DeviceQueryError.deviceChanged }
                let transport = try scope.open(interface, using: factory)
                defer { transport.close() }
                return HuntsmanEffectClient(client: .init(transport: transport, wait: wait),
                    device: device, interface: interface, matchesUSBGroup: matchesUSBGroup).read()
            } catch {
                return .init(deviceID: device.id, interfaceID: interface?.id, readAt: .now,
                             profileID: HuntsmanEffectProtocol.profile, regionID: nil, regionFormat: nil, supported: nil,
                             effect: nil, issue: .deviceReadFailure(error, field: "effect"))
            }
        }
    }
}
