import Foundation
import Testing
@testable import RazerLiteCore

struct HIDReportLayoutTests {
    private let app: [UInt8] = [0x05, 0x01, 0x09, 0x06, 0xA1, 0x01]
    private let byte: [UInt8] = [0x75, 0x08, 0x95, 0x01]

    @Test func observedUnnumberedFeatureIsExactlyNinetyPayloadBytes() throws {
        // 1532:00E6 and 1532:02F5, USB interface 3. Not a Huntsman sample.
        let observed: [UInt8] = [
            0x05, 0x0C, 0x09, 0x01, 0xA1, 0x01, 0x06, 0x00, 0xFF, 0x09, 0x02,
            0x15, 0x00, 0x25, 0x01, 0x75, 0x08, 0x95, 0x5A, 0xB1, 0x02, 0xC0
        ]
        let layout = try #require(HIDReportLayout.parse(observed))
        #expect(layout.reports == [.init(kind: .feature, reportID: 0, bitCount: 720)])
        let data = try JSONEncoder().encode(layout)
        #expect(try JSONDecoder().decode(HIDReportLayout.self, from: data) == layout)
        for cut in 0..<observed.count {
            #expect(HIDReportLayout.parse(Array(observed.prefix(cut))) == nil)
        }
    }

    @Test func oldDiagnosticsStillDecodeButCannotStandInForACurrentInterface() throws {
        let current = HuntsmanBrightnessFixtures().device().interfaces[3]
        var attributes = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(current)) as? [String: Any])
        attributes.removeValue(forKey: "reportLayout")
        let legacy = try JSONDecoder().decode(HIDInterface.self, from: JSONSerialization.data(withJSONObject: attributes))
        #expect(legacy.reportLayout == nil)
        #expect(!current.matchesSession(legacy) && !legacy.matchesSession(current))
        #expect(current.matchesSession(current))
    }

    @Test func countsConstantPaddingAndDoesNotRoundFieldsOrAddPrefixes() throws {
        let descriptor = app + [
            0x85, 9, 0x75, 1, 0x95, 3, 0x81, 2,           // 3 input bits
            0x75, 5, 0x95, 1, 0x81, 1,                    // 5 padding bits
            0x91, 2, 0xB1, 2,                             // 5 each, same ID
            0x85, 2, 0xA1, 0, 0x75, 8, 0x95, 2, 0x80, 0xC0,
            0x85, 9, 0x81, 2, 0xC0                        // 16 more bits for ID 9
        ]
        let layout = try #require(HIDReportLayout.parse(descriptor))
        #expect(layout.reports == [
            .init(kind: .input, reportID: 2, bitCount: 16),
            .init(kind: .input, reportID: 9, bitCount: 24),
            .init(kind: .output, reportID: 9, bitCount: 5),
            .init(kind: .feature, reportID: 9, bitCount: 5)
        ])
    }

    @Test func pushAndPopRestoreIDSizeAndCountAcrossCollections() throws {
        let descriptor = app + byte + [
            0x85, 1, 0xA4, 0xA1, 2, 0x85, 3,
            0x77, 2, 0, 0, 0, 0x96, 1, 1, 0xB1, 2, // 2 × 257 bits
            0xC0, 0xB4, 0xB1, 2, 0xC0
        ]
        let layout = try #require(HIDReportLayout.parse(descriptor))
        #expect(layout.reports == [
            .init(kind: .feature, reportID: 1, bitCount: 8),
            .init(kind: .feature, reportID: 3, bitCount: 514)
        ])
    }

    @Test func invalidLayoutNeverReturnsAPartialResult() {
        let badBodies: [[UInt8]] = [
            [], [0x85, 0, 0x81, 2], [0x86, 1, 1, 0x81, 2],
            [0x81, 2, 0x85, 1, 0xB1, 2],             // mixed unnumbered and numbered
            [0xA4, 0x85, 1, 0x81, 2, 0xB4, 0x91, 2], // Pop would restore ID 0
            [0x75, 0, 0x81, 0], [0x95, 0, 0xB1, 2],
            [0x81, 2, 0xB4], [0xA4, 0x81, 2], [0x81, 2, 0xA1, 0], [0x81, 2, 0xC0],
            [0x81, 2, 0xFE, 1, 0, 0], [0x81, 2, 0xFC], [0x81, 2, 0x00],
            [0x81, 2, 0x77, 255, 255, 255, 255, 0x97, 255, 255, 255, 255, 0xB1, 2],
            [0x96, 255, 255, 0x81, 2, 0x81, 2]       // exceeds the aggregate limit
        ]
        for body in badBodies {
            #expect(HIDReportLayout.parse(app + byte + body + [0xC0]) == nil)
        }
        #expect(HIDReportLayout.parse(app + [0xB1, 2, 0xC0]) == nil)
        #expect(HIDReportLayout.parse(byte + [0x81, 2]) == nil)
    }

    @Test func excessiveDescriptorsAndNestingAreRejected() {
        let start = app + byte + [0x81, 2]
        #expect(HIDReportLayout.parse(start + Array(repeating: 0x08, count: 65_536) + [0xC0]) == nil)
        let pushes = [UInt8](repeating: 0xA4, count: 65) + [UInt8](repeating: 0xB4, count: 65)
        #expect(HIDReportLayout.parse(start + pushes + [0xC0]) == nil)
        let nested = Array(Array(repeating: [UInt8](arrayLiteral: 0xA1, 0), count: 64).joined())
        #expect(HIDReportLayout.parse(start + nested + Array(repeating: 0xC0, count: 65)) == nil)
    }
}
