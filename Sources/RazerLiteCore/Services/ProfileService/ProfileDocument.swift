import Foundation

/// Codable normally ignores unrecognized fields. A preset with instructions this
/// version does not understand must be rejected in full instead of partially loaded.
private struct ProfileJSONKey: CodingKey {
    let stringValue: String
    var intValue: Int? { nil }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { return nil }
}

extension Decoder {
    func profileContainer<Key: CodingKey>(keyedBy: Key.Type) throws -> KeyedDecodingContainer<Key> {
        let raw = try container(keyedBy: ProfileJSONKey.self)
        for key in raw.allKeys {
            guard Key(stringValue: key.stringValue) != nil else { throw ProfileLibraryError.unknownField }
            // Missing settings are omitted in every schema. An explicit null is ambiguous.
            guard try !raw.decodeNil(forKey: key) else { throw ProfileLibraryError.invalidImportFile }
        }
        return try container(keyedBy: keyedBy)
    }
}

public struct DeviceProfileExport: Codable, Equatable, Sendable {
    public static let schemaVersion = 3
    public static let maximumDataBytes = 1_048_576
    public let schemaVersion: Int
    public let exportedAt: Date
    public let profiles: [DeviceProfile]

    public init(profiles: [DeviceProfile], exportedAt: Date = Date()) throws {
        try ProfileLibrary.validate(profiles: profiles)
        self.schemaVersion = ProfileLibrary.version(for: profiles)
        self.exportedAt = exportedAt
        self.profiles = profiles
    }

    private enum CodingKeys: String, CodingKey { case schemaVersion, exportedAt, profiles }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.profileContainer(keyedBy: CodingKeys.self)
        schemaVersion = try container.decode(Int.self, forKey: .schemaVersion)
        profiles = try ProfileLibrary.decodeProfiles(container, forKey: .profiles, version: schemaVersion)
        exportedAt = try container.decode(Date.self, forKey: .exportedAt)
    }

    public func jsonData() throws -> Data {
        try ProfileLibrary.encodeDocument(self)
    }

    public static func decode(_ data: Data) throws -> DeviceProfileExport {
        guard data.count <= maximumDataBytes else { throw ProfileLibraryError.fileTooLarge }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(Self.self, from: data)
    }
}

public typealias MouseDPIProfileExport = DeviceProfileExport

/// The local file owns model selections. An export has a separate envelope with
/// an export timestamp and no selection or physical-session identity.
struct ProfileLibrary: Codable, Equatable, Sendable {
    static let maximumProfiles = 128
    var profiles: [DeviceProfile] = []
    var selectedProfileIDs: [String: UUID] = [:]

    init() {}

    private enum CodingKeys: String, CodingKey { case schemaVersion, profiles, selectedProfileIDs }

    init(from decoder: any Decoder) throws {
        let container = try decoder.profileContainer(keyedBy: CodingKeys.self)
        let version = try container.decode(Int.self, forKey: .schemaVersion)
        profiles = try Self.decodeProfiles(container, forKey: .profiles, version: version)
        selectedProfileIDs = try container.decodeIfPresent([String: UUID].self, forKey: .selectedProfileIDs) ?? [:]
        for (key, id) in selectedProfileIDs {
            guard let profile = profiles.first(where: { $0.id == id }), profile.target.storageKey == key else {
                throw ProfileLibraryError.malformedSelection
            }
        }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(Self.version(for: profiles), forKey: .schemaVersion)
        try container.encode(profiles, forKey: .profiles)
        try container.encode(selectedProfileIDs, forKey: .selectedProfileIDs)
    }

    /// Both exports and local libraries use the oldest compatible schema.
    /// A Huntsman brightness-only profile still introduces a new device target.
    static func version(for profiles: [DeviceProfile]) -> Int {
        if profiles.contains(where: { $0.target == .huntsmanSignatureUSB }) { return 3 }
        return profiles.contains { $0.brightnessPercent != nil || $0.pollingHertz != nil } ? 2 : 1
    }

    static func decodeProfiles<Key: CodingKey>(_ container: KeyedDecodingContainer<Key>, forKey key: Key,
                                               version: Int) throws -> [DeviceProfile] {
        guard (1...DeviceProfileExport.schemaVersion).contains(version) else {
            throw ProfileLibraryError.unsupportedSchema(version)
        }
        var values = try container.nestedUnkeyedContainer(forKey: key)
        var result = [DeviceProfile]()
        while !values.isAtEnd {
            guard result.count < maximumProfiles else { throw ProfileLibraryError.tooManyProfiles }
            result.append(try values.decode(DeviceProfile.self))
        }
        try validate(profiles: result)
        guard version == Self.version(for: result) else { throw ProfileLibraryError.unsupportedSchema(version) }
        return result
    }

    static func validate(profiles: [DeviceProfile]) throws {
        guard profiles.count <= maximumProfiles else { throw ProfileLibraryError.tooManyProfiles }
        guard Set(profiles.map(\.id)).count == profiles.count else { throw ProfileLibraryError.duplicateIdentifier }
    }

    static func encodeDocument(_ document: some Encodable) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(document)
        guard data.count <= DeviceProfileExport.maximumDataBytes else { throw ProfileLibraryError.fileTooLarge }
        return data
    }
}
