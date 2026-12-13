import Foundation

/// A profile-scoped configuration value, not a measurement of active keyboard illumination.
public struct KeyboardBrightnessReading: Codable, Equatable, Sendable {
    public let deviceID: String
    public let interfaceID: UInt64?
    public let profileID: UInt8
    public let regionID: UInt8?
    public let rawBrightness: UInt8?
    public let percent: Int?
    public let issue: MouseReadIssue?
    public let readAt: Date

    public var hasValue: Bool {
        guard issue == nil, interfaceID != nil, profileID == ChromaBrightnessQuery.profileID,
              let regionID, regionID != 0, let rawBrightness else { return false }
        return percent == ChromaBrightnessQuery.percent(rawBrightness)
    }
}

public protocol KeyboardBrightnessReadingService: Sendable {
    func read(_ device: DeviceInfo) async -> KeyboardBrightnessReading
}

/// Manual two-command read: enumerate the single lighting region, then read profile 1.
/// No discovery-time query, automatic refresh, setting, mode change or default-region fallback.
public final class KeyboardBrightnessReadService: KeyboardBrightnessReadingService, Sendable {
    private let factory: @Sendable (HIDInterface) throws -> any HIDFeatureTransport
    private let wait: @Sendable () -> Void
    private let matchesUSBGroup: @Sendable (DeviceInfo) -> Bool

    public init() {
        factory = { try NativeHIDFeatureTransport(interface: $0) }
        matchesUSBGroup = HIDPropertyReader.matchesCurrentUSBGroup
        wait = { Thread.sleep(forTimeInterval: 0.035) }
    }

    init(factory: @escaping @Sendable (HIDInterface) throws -> any HIDFeatureTransport,
         wait: @escaping @Sendable () -> Void = { Thread.sleep(forTimeInterval: 0.035) },
         matchesUSBGroup: @escaping @Sendable (DeviceInfo) -> Bool = { _ in true }) {
        self.factory = factory
        self.wait = wait
        self.matchesUSBGroup = matchesUSBGroup
    }

    public static func canRead(_ device: DeviceInfo) -> Bool {
        KeyboardBrightnessReadRoute.resolve(device) != nil
    }

    public func read(_ device: DeviceInfo) async -> KeyboardBrightnessReading {
        await read(device, route: KeyboardBrightnessReadRoute.resolve(device))
    }

    fileprivate func read(_ device: DeviceInfo, route: KeyboardBrightnessReadRoute?) async -> KeyboardBrightnessReading {
        await withCheckedContinuation { continuation in
            HIDOperationExecutor.queue.async {
                let interface = route?.interface
                var regionID: UInt8?
                var raw: UInt8?
                var issue: MouseReadIssue?
                do {
                    guard let interface, let route else { throw DeviceQueryError.unavailableInterface }
                    func checkSession() throws {
                        if case .huntsman = route, !self.matchesUSBGroup(device) {
                            throw DeviceQueryError.deviceChanged
                        }
                    }
                    try checkSession()
                    let transport = try self.factory(interface)
                    defer { transport.close() }
                    let client = ChromaBrightnessReader(transport: transport, wait: self.wait)
                    let region = try client.region(transaction: route.transactions.regions)
                    regionID = region
                    guard route.accepts(region: region) else {
                        throw DeviceQueryError.malformed("灯区与该型号的已知背光区域不符，已停止读取")
                    }
                    try checkSession()
                    raw = try client.brightness(regionID: region, transaction: route.transactions.brightness)
                } catch {
                    raw = nil
                    issue = MouseReadIssue(field: "brightness", message: error.localizedDescription,
                                           kind: ReadFailureClassifier.classify(error))
                }
                continuation.resume(returning: KeyboardBrightnessReading(deviceID: device.id, interfaceID: interface?.id,
                    profileID: ChromaBrightnessQuery.profileID, regionID: regionID, rawBrightness: raw,
                    percent: raw.map(ChromaBrightnessQuery.percent), issue: issue, readAt: Date()))
            }
        }
    }

}

/// Compatibility entry point for Reclusa-only UI, CLI and clients. In particular,
/// a caller using the original public API can never query another keyboard.
public final class ReclusaBrightnessReadService: KeyboardBrightnessReadingService, Sendable {
    private let service: KeyboardBrightnessReadService

    public init() { service = KeyboardBrightnessReadService() }

    init(factory: @escaping @Sendable (HIDInterface) throws -> any HIDFeatureTransport,
         wait: @escaping @Sendable () -> Void = { Thread.sleep(forTimeInterval: 0.035) }) {
        service = KeyboardBrightnessReadService(factory: factory, wait: wait)
    }

    public static func canRead(_ device: DeviceInfo) -> Bool {
        ReclusaLightingAdapter.controlInterface(in: device) != nil
    }

    public func read(_ device: DeviceInfo) async -> KeyboardBrightnessReading {
        let route = ReclusaLightingAdapter.controlInterface(in: device).map(KeyboardBrightnessReadRoute.reclusa)
        return await service.read(device, route: route)
    }
}
