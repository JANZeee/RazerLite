import Foundation

/// Portable lighting choices. The diagnostic HID representation (ID, flags,
/// rate and raw color lists) must never become a valid profile document.
struct ProfileEffect: Codable, Equatable, Sendable {
    let value: HuntsmanEffect
    private enum CodingKeys: String, CodingKey { case mode, color, direction }

    init(value: HuntsmanEffect) { self.value = value }

    init(from decoder: any Decoder) throws {
        let fields = try decoder.profileContainer(keyedBy: CodingKeys.self)
        let mode = try fields.decode(String.self, forKey: .mode)
        switch mode {
        case "solid", "breathing":
            guard !fields.contains(.direction) else { throw ProfileLibraryError.invalidEffect }
            let hex = try fields.decode(String.self, forKey: .color)
            let digits = hex.dropFirst()
            guard hex.utf8.count == 7, hex.first == "#", digits.allSatisfy(\.isHexDigit),
                  let rgb = UInt32(digits, radix: 16) else { throw ProfileLibraryError.invalidEffect }
            let color = LightingRGB(red: UInt8(rgb >> 16), green: UInt8((rgb >> 8) & 255), blue: UInt8(rgb & 255))
            value = mode == "solid" ? .solid(color) : .breathing(color)
        case "spectrum":
            guard !fields.contains(.direction), !fields.contains(.color) else { throw ProfileLibraryError.invalidEffect }
            value = .spectrum
        case "wave":
            guard !fields.contains(.color) else { throw ProfileLibraryError.invalidEffect }
            let direction = try fields.decode(String.self, forKey: .direction)
            guard direction == "left" || direction == "right" else { throw ProfileLibraryError.invalidEffect }
            value = .wave(left: direction == "left")
        default: throw ProfileLibraryError.invalidEffect
        }
    }

    func encode(to encoder: any Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        if let color = value.colors.first, value == .solid(color) || value == .breathing(color) {
            try fields.encode(value == .solid(color) ? "solid" : "breathing", forKey: .mode)
            try fields.encode(color.hex, forKey: .color)
        } else if value == .spectrum {
            try fields.encode("spectrum", forKey: .mode)
        } else if value == .wave(left: true) || value == .wave(left: false) {
            try fields.encode("wave", forKey: .mode)
            try fields.encode(value == .wave(left: true) ? "left" : "right", forKey: .direction)
        } else {
            throw ProfileLibraryError.invalidEffect
        }
    }
}
