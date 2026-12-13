import CryptoKit
import Foundation

/// Opaque process-local comparison only. A registry entry can keep the same
/// name, VID and PID when the Bluetooth peripheral behind it changes.
struct BluetoothIdentity: Hashable, Sendable, CustomStringConvertible {
    private static let key = SymmetricKey(size: .bits256)
    private let token: Data
    var description: String { "<BluetoothIdentity>" }

    init?(_ raw: String?) {
        guard let raw, let address = Self.normalized(raw) else { return nil }
        token = Data(HMAC<SHA256>.authenticationCode(for: Data(address.utf8), using: Self.key))
    }

    /// Accept compact hex or six pairs with one consistent separator. Reject
    /// placeholders and malformed strings instead of repairing an identity.
    static func normalized(_ raw: String) -> String? {
        let count = raw.utf8.count
        guard count == 12 || count == 17 else { return nil }
        let bytes = Array(raw.utf8)
        var digits: [UInt8] = []
        digits.reserveCapacity(12)
        for (index, byte) in bytes.enumerated() {
            if count == 17, index % 3 == 2 {
                guard byte == bytes[2], byte == 0x3A || byte == 0x2D else { return nil }
                continue
            }
            switch byte {
            case 48...57, 65...70: digits.append(byte)
            case 97...102: digits.append(byte - 32)
            default: return nil
            }
        }
        let address = String(decoding: digits, as: UTF8.self)
        guard address != "000000000000", address != "FFFFFFFFFFFF" else { return nil }
        return address
    }
}

extension HIDInterface {
    /// A duplicate address revokes old snapshot reads even if the first node
    /// remains connected. This flag belongs to the current inventory only.
    static func markingBluetoothConflicts(_ interfaces: [HIDInterface]) -> [HIDInterface] {
        var seen = Set<BluetoothIdentity>()
        var repeated = Set<BluetoothIdentity>()
        for item in interfaces where item.isBluetooth && !item.isVirtual && item.isBuiltIn != true {
            guard let identity = item.bluetoothIdentity else { continue }
            if !seen.insert(identity).inserted { repeated.insert(identity) }
        }
        guard !repeated.isEmpty || interfaces.contains(where: \.hasBluetoothAddressConflict) else { return interfaces }
        return interfaces.map { item in
            var next = item
            next.hasBluetoothAddressConflict = item.bluetoothIdentity.map(repeated.contains) ?? false
            return next
        }
    }
}
