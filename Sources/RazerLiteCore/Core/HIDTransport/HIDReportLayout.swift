/// USB HID 1.11 §§6.2.2, 8.1. Describes declared fields only, including constant
/// padding, without the report ID prefix. No usages, report data or raw descriptor
/// bytes are retained. A layout alone never grants access to a command.
public struct HIDReportLayout: Equatable, Sendable, Codable {
    public enum Kind: String, Codable, Sendable, CaseIterable { case input, output, feature }

    public struct Report: Codable, Equatable, Sendable {
        public let kind: Kind
        /// Zero denotes an unnumbered report.
        public let reportID: Int
        public let bitCount: Int
    }

    public let reports: [Report]

    private struct Globals {
        var size = 0
        var count = 0
        var id = 0
    }

    /// A bounded short-item parser for system-published descriptors. Unsupported
    /// extensions or inconsistent framing invalidate the entire summary.
    public static func parse(_ bytes: [UInt8]) -> HIDReportLayout? {
        guard !bytes.isEmpty, bytes.count <= 65_535 else { return nil }
        let bitLimit = 65_535 * 8
        var globals = Globals()
        var stack: [Globals] = []
        var depth = 0
        var numbered = false
        var totals: [Kind: [Int: Int]] = [:]
        var index = 0
        while index < bytes.count {
            let prefix = bytes[index]
            index += 1
            let sizeCode = Int(prefix & 3)
            let width = sizeCode == 3 ? 4 : sizeCode
            guard index + width <= bytes.count else { return nil }
            var value = 0
            for offset in 0..<width {
                value |= Int(bytes[index + offset]) << (8 * offset)
            }
            index += width

            let tag = prefix & 0xFC
            switch tag {
            case 0xA0: // Collection
                guard width == 1, depth < 64, depth > 0 || value == 1,
                      value <= 6 || value >= 0x80 else { return nil }
                depth += 1
            case 0xC0: // End collection
                guard width == 0, depth > 0 else { return nil }
                depth -= 1
            case 0x74: globals.size = value
            case 0x94: globals.count = value
            case 0x84: // An ID declaration affects the entire descriptor, even across Pop.
                guard width == 1, value != 0, numbered || totals.isEmpty else { return nil }
                numbered = true
                globals.id = value
            case 0xA4: // Push
                guard width == 0, stack.count < 64 else { return nil }
                stack.append(globals)
            case 0xB4: // Pop
                guard width == 0, let previous = stack.popLast() else { return nil }
                globals = previous
            case 0x80, 0x90, 0xB0:
                guard depth > 0, !numbered || globals.id != 0,
                      globals.size > 0, globals.count > 0 else { return nil }
                let kind: Kind = tag == 0x80 ? .input : tag == 0x90 ? .output : .feature
                let previous = totals[kind]?[globals.id] ?? 0
                // Bound the multiplication first, including two hostile 32-bit operands.
                guard globals.count <= (bitLimit - previous) / globals.size else { return nil }
                totals[kind, default: [:]][globals.id] = previous + globals.count * globals.size
            case 0x04, 0x14, 0x24, 0x34, 0x44, 0x54, 0x64, // Other globals
                 0x08, 0x18, 0x28, 0x38, 0x48, 0x58, 0x78, 0x88, 0x98: // Local metadata
                continue
            default: return nil // Long, reserved or unsupported items
            }
        }
        guard depth == 0, stack.isEmpty, !totals.isEmpty else { return nil }
        var reports: [Report] = []
        for kind in Kind.allCases {
            guard let group = totals[kind] else { continue }
            for (id, bits) in group.sorted(by: { $0.key < $1.key }) {
                reports.append(Report(kind: kind, reportID: id, bitCount: bits))
            }
        }
        return HIDReportLayout(reports: reports)
    }
}
