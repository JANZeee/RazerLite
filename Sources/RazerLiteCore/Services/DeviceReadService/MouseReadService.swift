import Foundation

public struct MouseReadIssue: Codable, Equatable, Sendable {
    public let field: String
    public let message: String
    /// Stable category when this issue came from a failed read; nil keeps older export compatibility.
    public let kind: ReadFailureKind?

    public init(field: String, message: String, kind: ReadFailureKind? = nil) {
        self.field = field
        self.message = message
        self.kind = kind
    }

    /// A matching status reply is distinct from an IOKit timeout with no reply.
    static func deviceReadFailure(_ error: any Error, field: String) -> Self {
        let statusTimeout = field == "battery" && (error as? DeviceQueryError) == .rejected(0x04)
        return .init(field: field,
                     message: statusTimeout ? "设备返回电量查询超时（0x04），可唤醒外设后重试。" : error.localizedDescription,
                     kind: ReadFailureClassifier.classify(error))
    }
}

public struct MouseTelemetry: Codable, Equatable, Sendable {
    public let deviceID: String
    public let interfaceID: UInt64?
    public let readAt: Date
    public let batteryPercent: Int?
    public let dpi: MouseDPIState?
    public let issues: [MouseReadIssue]
    public var isComplete: Bool { batteryPercent != nil && dpi != nil && issues.isEmpty }
}

public protocol MouseStatusReading: Sendable {
    func read(_ device: DeviceInfo) async -> MouseTelemetry
}

/// Only readers that can issue a standalone DPI query may refresh the editor independently.
protocol MouseDPIReading: MouseStatusReading {
    func readDPI(_ device: DeviceInfo) async -> MouseTelemetry
}

/// Explicit queries, serialized across this process, with bounded busy retries.
/// Synchronous IOKit transfers run on this worker; their underlying timeouts belong to the OS/driver.
public final class MouseReadService: MouseStatusReading, Sendable {
    private let transportFactory: @Sendable (HIDInterface) throws -> any HIDFeatureTransport

    public init() { transportFactory = { try NativeHIDFeatureTransport(interface: $0) } }
    init(transportFactory: @escaping @Sendable (HIDInterface) throws -> any HIDFeatureTransport) {
        self.transportFactory = transportFactory
    }

    public static func canRead(_ device: DeviceInfo) -> Bool { DeviceReadRegistry.backends(for: device).contains(.viperV4USB) }
    public static func interfaceID(for device: DeviceInfo) -> UInt64? { ViperV4Adapter.controlInterface(in: device)?.id }

    static func failureKind(for error: any Error) -> ReadFailureKind { ReadFailureClassifier.classify(error) }

    public func read(_ device: DeviceInfo) async -> MouseTelemetry {
        await read(device, includeBattery: true)
    }

    private func read(_ device: DeviceInfo, includeBattery: Bool) async -> MouseTelemetry {
        await withCheckedContinuation { continuation in
            HIDOperationExecutor.queue.async {
                continuation.resume(returning: Self.performRead(device, includeBattery: includeBattery, factory: self.transportFactory))
            }
        }
    }

    private static func performRead(_ device: DeviceInfo, includeBattery: Bool,
                                    factory: (HIDInterface) throws -> any HIDFeatureTransport) -> MouseTelemetry {
        let interface = ViperV4Adapter.controlInterface(in: device)
        var battery: Int?
        var dpi: MouseDPIState?
        var issues: [MouseReadIssue] = []
        // A failed standalone attempt must not invalidate a previous battery reading.
        var field = includeBattery ? "interface" : "dpi"
        do {
            guard let interface else { throw MouseQueryError.unavailableInterface }
            let transport = try factory(interface)
            defer { transport.close() }
            let client = ViperV4ControlClient(transport: transport)
            if includeBattery {
                field = "battery"
                battery = try ViperV4ReadProtocol.batteryPercent(client.query(.battery))
            }
            field = "dpi"
            dpi = try ViperV4ReadProtocol.dpiState(client.query(.dpiStages))
        } catch {
            // On any transport/protocol failure stop issuing further commands; preserve validated partial data.
            issues.append(.deviceReadFailure(error, field: field))
        }
        return MouseTelemetry(deviceID: device.id, interfaceID: interface?.id, readAt: Date(),
                              batteryPercent: battery, dpi: dpi, issues: issues)
    }
}

extension MouseReadService: MouseDPIReading {
    func readDPI(_ device: DeviceInfo) async -> MouseTelemetry {
        await read(device, includeBattery: false)
    }
}
