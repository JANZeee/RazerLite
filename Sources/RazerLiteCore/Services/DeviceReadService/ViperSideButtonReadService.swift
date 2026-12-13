import Foundation

/// A point-in-time profile 1 configuration, not an observation of mouse input.
public struct ViperSideButtonReading: Codable, Equatable, Sendable {
    public let deviceID: String
    public let interfaceID: UInt64?
    public let readAt: Date
    public let issue: MouseReadIssue?
    private let interfaceIDs: [UInt64]
    private let side4: ViperSideButton?
    private let side5: ViperSideButton?

    public var side4Title: String? { side4?.title }
    public var side5Title: String? { side5?.title }
    public var hasValue: Bool { issue == nil && interfaceID != nil && side4 != nil && side5 != nil }
    public var summary: String? {
        guard hasValue, let side4Title, let side5Title else { return nil }
        return "4 \(side4Title) · 5 \(side5Title)"
    }

    public func matches(_ device: DeviceInfo) -> Bool {
        deviceID == device.id && interfaceID != nil
            && interfaceID == ViperSideButtonReadService.controlInterface(in: device)?.id
            && interfaceIDs == Self.idsByInterfaceNumber(device)
    }

    private static func idsByInterfaceNumber(_ device: DeviceInfo) -> [UInt64] {
        device.interfaces.sorted { ($0.usbInterfaceNumber ?? -1) < ($1.usbInterfaceNumber ?? -1) }.map(\.id)
    }

    init(_ device: DeviceInfo, side4: ViperSideButton?, side5: ViperSideButton?, issue: MouseReadIssue?) {
        deviceID = device.id
        interfaceID = ViperSideButtonReadService.controlInterface(in: device)?.id
        interfaceIDs = Self.idsByInterfaceNumber(device)
        readAt = .now
        self.issue = issue
        self.side4 = side4
        self.side5 = side5
    }

    #if DEBUG
    public static func fixture(_ device: DeviceInfo) -> Self {
        guard ViperSideButtonReadService.canRead(device) else {
            return .init(device, side4: nil, side5: nil,
                issue: .deviceReadFailure(DeviceQueryError.unavailableInterface, field: "side4"))
        }
        return .init(device, side4: .rear, side5: .front, issue: nil)
    }
    #endif
}

public protocol ViperSideButtonReadingService: Sendable {
    func read(_ device: DeviceInfo) async -> ViperSideButtonReading
}

/// Manual read of two side buttons. The transport opens only the known control interface.
public struct ViperSideButtonReadService: ViperSideButtonReadingService {
    private let factory: @Sendable (HIDInterface) throws -> any HIDFeatureTransport
    private let wait: @Sendable () -> Void
    private let matchesUSBGroup: @Sendable (DeviceInfo) -> Bool

    public init() {
        factory = { try NativeHIDFeatureTransport(interface: $0) }
        wait = { Thread.sleep(forTimeInterval: 0.035) }
        matchesUSBGroup = HIDPropertyReader.matchesCurrentUSBGroup
    }

    init(factory: @escaping @Sendable (HIDInterface) throws -> any HIDFeatureTransport,
         wait: @escaping @Sendable () -> Void,
         matchesUSBGroup: @escaping @Sendable (DeviceInfo) -> Bool) {
        self.factory = factory
        self.wait = wait
        self.matchesUSBGroup = matchesUSBGroup
    }

    public static func canRead(_ device: DeviceInfo) -> Bool { controlInterface(in: device) != nil }

    public static func controlInterface(in device: DeviceInfo) -> HIDInterface? {
        guard ReviewedUSBRoute.matches(device, route: .viperV4),
              let control = ViperV4Adapter.controlInterface(in: device), device.id == control.groupID,
              device.interfaces.count == 5, Set(device.interfaces.map(\.id)).count == 5,
              device.interfaces.allSatisfy({ $0.id != 0 }) else { return nil }
        func matches(_ number: Int, _ page: Int, _ usage: Int, _ input: Int, _ output: Int, _ feature: Int) -> Bool {
            device.interfaces.contains {
                $0.usbInterfaceNumber == number && $0.primaryUsagePage == page && $0.primaryUsage == usage
                    && $0.maxInputReportSize == input && $0.maxOutputReportSize == output
                    && $0.maxFeatureReportSize == feature
            }
        }
        guard matches(0, 1, 2, 8, 0, 0), matches(1, 1, 6, 16, 2, 1),
              matches(2, 1, 6, 8, 1, 0), matches(4, 0xFF13, 1, 62, 62, 62) else { return nil }
        return control
    }

    public func read(_ device: DeviceInfo) async -> ViperSideButtonReading {
        await HIDReadScope.perform { scope in
            var side4: ViperSideButton?
            var field = ViperSideButton.rear.field
            func validate() throws {
                try scope.checkCancellation()
                guard self.matchesUSBGroup(device) else { throw DeviceQueryError.deviceChanged }
                try scope.checkCancellation()
            }
            do {
                guard let interface = Self.controlInterface(in: device) else { throw DeviceQueryError.unavailableInterface }
                try validate()
                let transport = try scope.open(interface, using: self.factory)
                defer { transport.close() }
                try validate()
                side4 = try self.query(.rear, transport: transport)
                field = ViperSideButton.front.field
                try validate()
                let side5 = try self.query(.front, transport: transport)
                try validate()
                return .init(device, side4: side4, side5: side5, issue: nil)
            } catch {
                var issue = MouseReadIssue.deviceReadFailure(error, field: field)
                if issue.kind == .cancelled || issue.kind == .disconnected {
                    side4 = nil
                } else if side4 != nil {
                    do { try validate() }
                    catch {
                        issue = .deviceReadFailure(error, field: field)
                        side4 = nil
                    }
                }
                return .init(device, side4: side4, side5: nil, issue: issue)
            }
        }
    }

    private func query(_ button: ViperSideButton, transport: any HIDFeatureTransport) throws -> ViperSideButton {
        try transport.send(button.request, reportID: 0)
        for _ in 0..<16 {
            wait()
            let reply = try transport.receive(reportID: 0, length: RazerReportCodec.length)
            if let action = try button.decode(reply) { return action }
        }
        throw DeviceQueryError.busyTimeout
    }
}
