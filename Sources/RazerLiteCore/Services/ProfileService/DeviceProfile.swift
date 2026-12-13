import Foundation

/// Local compatibility only. USB registry IDs, user selections and write permissions
/// are never part of a portable profile.
public struct ProfileDeviceTarget: Codable, Equatable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case viperV4ProDPI = "viper-v4-pro-dpi"
        case reclusaMini65USB = "reclusa-mini-65-usb"
        case huntsmanSignatureUSB = "huntsman-signature-usb"
    }

    public static let viperV4ProDPI = Self(.viperV4ProDPI)
    public static let reclusaMini65USB = Self(.reclusaMini65USB)
    public static let huntsmanSignatureUSB = Self(.huntsmanSignatureUSB)
    public let kind: Kind
    public let vendorID: Int
    public let productID: Int
    public let transport: String

    public var displayName: String {
        switch kind {
        case .viperV4ProDPI: "Viper V4 Pro · USB"
        case .reclusaMini65USB: "Reclusa Mini 65% · USB"
        case .huntsmanSignatureUSB: "Huntsman Signature Edition · USB"
        }
    }

    public var supportedRates: [Int] {
        switch kind {
        case .viperV4ProDPI: PollingRateRoute.viperV4.supportedRates
        case .reclusaMini65USB: PollingRateRoute.reclusaReceiver.supportedRates
        case .huntsmanSignatureUSB: []
        }
    }

    public var brightnessRange: ClosedRange<Int>? {
        switch kind {
        case .viperV4ProDPI: nil
        case .reclusaMini65USB: 0...100
        case .huntsmanSignatureUSB: 1...100
        }
    }

    private init(_ kind: Kind) {
        self.kind = kind
        vendorID = 0x1532
        transport = "USB"
        switch kind {
        case .viperV4ProDPI: productID = 0x00E6
        case .reclusaMini65USB: productID = 0x02F5
        case .huntsmanSignatureUSB: productID = 0x02D8
        }
    }

    public init(kind: Kind, vendorID: Int, productID: Int, transport: String) throws {
        self.init(kind)
        guard vendorID == self.vendorID, productID == self.productID, transport == self.transport else {
            throw ProfileLibraryError.unsupportedTarget
        }
    }

    public init?(device: DeviceInfo) {
        if HuntsmanLightingAdapter.controlInterface(in: device) != nil {
            self = .huntsmanSignatureUSB
            return
        }
        guard let (route, control) = PollingRateRoute.resolve(device),
              let parent = control.usbDeviceID, parent != 0,
              device.interfaces.allSatisfy({ $0.usbDeviceID == parent && !$0.isVirtual && $0.isBuiltIn != true }) else {
            return nil
        }
        if let layout = control.reportLayout,
           layout.reports != [.init(kind: .feature, reportID: 0, bitCount: 720)] { return nil }
        switch route {
        case .viperV4: self = .viperV4ProDPI
        case .reclusaReceiver: self = .reclusaMini65USB
        }
    }

    private enum CodingKeys: String, CodingKey { case kind, vendorID, productID, transport }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.profileContainer(keyedBy: CodingKeys.self)
        let key = try container.decode(String.self, forKey: .kind)
        guard let kind = Kind(rawValue: key) else { throw ProfileLibraryError.unsupportedTarget }
        try self.init(kind: kind, vendorID: container.decode(Int.self, forKey: .vendorID),
                      productID: container.decode(Int.self, forKey: .productID),
                      transport: container.decode(String.self, forKey: .transport))
    }

    public var storageKey: String { "\(kind.rawValue):\(vendorID):\(productID):\(transport)" }

    public func matches(_ device: DeviceInfo) -> Bool { ProfileDeviceTarget(device: device) == self }
}

/// An omitted field means leave it alone. Zero brightness is explicit and Reclusa-only.
public struct DeviceProfile: Codable, Equatable, Identifiable, Sendable {
    public static let maximumNameLength = 48
    public let id: UUID
    public let name: String
    public let target: ProfileDeviceTarget
    public let x: Int?
    public let y: Int?
    public let brightnessPercent: Int?
    public let pollingHertz: Int?
    private let storedEffect: ProfileEffect?
    public var effect: HuntsmanEffect? { storedEffect?.value }
    public let createdAt: Date
    public let updatedAt: Date

    public init(id: UUID = UUID(), name: String, target: ProfileDeviceTarget, x: Int? = nil, y: Int? = nil,
                brightnessPercent: Int? = nil, pollingHertz: Int? = nil, effect: HuntsmanEffect? = nil,
                createdAt: Date = Date(), updatedAt: Date = Date()) throws {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= Self.maximumNameLength, name.rangeOfCharacter(from: .newlines) == nil else {
            throw ProfileLibraryError.invalidName
        }
        if x != nil || y != nil {
            guard target == .viperV4ProDPI, let x, let y,
                  (try? ViperV4DPIProtocol.validateTarget(x: x, y: y)) != nil else {
                throw ProfileLibraryError.invalidDPI
            }
        }
        if let brightnessPercent, target.brightnessRange?.contains(brightnessPercent) != true {
            throw ProfileLibraryError.invalidBrightness
        }
        if let pollingHertz, !target.supportedRates.contains(pollingHertz) {
            throw ProfileLibraryError.invalidPollingRate
        }
        if let effect, (target != .huntsmanSignatureUSB || !effect.reviewed) {
            throw ProfileLibraryError.invalidEffect
        }
        guard x != nil || brightnessPercent != nil || pollingHertz != nil || effect != nil else {
            throw ProfileLibraryError.emptyProfile
        }
        self.id = id
        self.name = trimmed
        self.target = target
        self.x = x
        self.y = y
        self.brightnessPercent = brightnessPercent
        self.pollingHertz = pollingHertz
        self.storedEffect = effect.map { ProfileEffect(value: $0) }
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    func hasSameContent(as other: DeviceProfile) -> Bool {
        name == other.name && target == other.target && x == other.x && y == other.y
            && brightnessPercent == other.brightnessPercent && pollingHertz == other.pollingHertz && effect == other.effect
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, target, x, y, brightnessPercent, pollingHertz, createdAt, updatedAt
        case storedEffect = "effect"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.profileContainer(keyedBy: CodingKeys.self)
        try self.init(id: container.decode(UUID.self, forKey: .id),
                      name: container.decode(String.self, forKey: .name),
                      target: container.decode(ProfileDeviceTarget.self, forKey: .target),
                      x: container.decodeIfPresent(Int.self, forKey: .x),
                      y: container.decodeIfPresent(Int.self, forKey: .y),
                      brightnessPercent: container.decodeIfPresent(Int.self, forKey: .brightnessPercent),
                      pollingHertz: container.decodeIfPresent(Int.self, forKey: .pollingHertz),
                      effect: container.decodeIfPresent(ProfileEffect.self, forKey: .storedEffect)?.value,
                      createdAt: container.decode(Date.self, forKey: .createdAt),
                      updatedAt: container.decode(Date.self, forKey: .updatedAt))
    }
}

public typealias MouseDPIProfile = DeviceProfile
