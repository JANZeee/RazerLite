import Foundation
import Testing
@testable import RazerLiteCore

@MainActor
struct HuntsmanProfileStorageTests {
    private let fixtures = HuntsmanBrightnessFixtures()
    private let huntsman = ProfileDeviceTarget.huntsmanSignatureUSB
    private let amber = LightingRGB(red: 255, green: 193, blue: 130)

    private func temporaryStorage() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("HuntsmanProfiles-\(UUID())")
            .appendingPathComponent("profiles.json")
    }

    private func document(_ data: Data) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test func exactUSBTargetRejectsWrongLayoutAndOtherModelSettings() throws {
        #expect(ProfileDeviceTarget(device: fixtures.device()) == huntsman)
        #expect(huntsman.kind.rawValue == "huntsman-signature-usb")
        #expect(huntsman.vendorID == 0x1532 && huntsman.productID == 0x02D8 && huntsman.transport == "USB")
        let wrongSibling = try fixtures.modified(["maxInputReportSize": 8], number: 1)
        let wrongRevision = try fixtures.modified(["versionNumber": 0x0102])
        #expect(ProfileDeviceTarget(device: wrongSibling) == nil)
        #expect(ProfileDeviceTarget(device: wrongRevision) == nil)
        #expect(throws: ProfileLibraryError.unsupportedTarget) {
            try ProfileDeviceTarget(kind: .huntsmanSignatureUSB, vendorID: 0x1532, productID: 0x02F5, transport: "USB")
        }
        #expect(huntsman.brightnessRange == 1...100 && huntsman.supportedRates.isEmpty)
        #expect(ProfileDeviceTarget.reclusaMini65USB.brightnessRange == 0...100)
        #expect(ProfileDeviceTarget.viperV4ProDPI.brightnessRange == nil)
        #expect(throws: ProfileLibraryError.emptyProfile) { try DeviceProfile(name: "A", target: huntsman) }
        for invalid in [-1, 0, 101] {
            #expect(throws: ProfileLibraryError.invalidBrightness) {
                try DeviceProfile(name: "A", target: huntsman, brightnessPercent: invalid, effect: .spectrum)
            }
        }
        #expect(throws: ProfileLibraryError.invalidDPI) { try DeviceProfile(name: "A", target: huntsman, x: 800, y: 800) }
        #expect(throws: ProfileLibraryError.invalidPollingRate) {
            try DeviceProfile(name: "A", target: huntsman, pollingHertz: 1000, effect: .spectrum)
        }
        for target in [ProfileDeviceTarget.viperV4ProDPI, .reclusaMini65USB] {
            #expect(throws: ProfileLibraryError.invalidEffect) { try DeviceProfile(name: "A", target: target, effect: .spectrum) }
        }
        for invalid in [
            HuntsmanEffect(id: 1, flags: 0, rate: 1, colors: [amber]),
            .init(id: 2, flags: 1, rate: 0, colors: [amber, amber]),
            .init(id: 4, flags: 3, rate: 40, colors: []),
            .init(id: 15, flags: 0, rate: 0, colors: [])
        ] {
            #expect(throws: ProfileLibraryError.invalidEffect) {
                try DeviceProfile(name: "A", target: huntsman, brightnessPercent: 50, effect: invalid)
            }
        }
    }

    @Test func onlyPortableLightingChoicesRoundTripWithNoHardwareIdentifiers() throws {
        let settings: [(HuntsmanEffect, [String: String])] = [
            (.solid(amber), ["mode": "solid", "color": "#FFC182"]),
            (.breathing(.init(red: 0, green: 3, blue: 255)), ["mode": "breathing", "color": "#0003FF"]),
            (.spectrum, ["mode": "spectrum"]),
            (.wave(left: true), ["mode": "wave", "direction": "left"]),
            (.wave(left: false), ["mode": "wave", "direction": "right"])
        ]
        for (effect, expected) in settings {
            let profile = try DeviceProfile(name: "颜色", target: huntsman, effect: effect)
            let data = try DeviceProfileExport(profiles: [profile]).jsonData()
            let export = try document(data)
            let profiles = try #require(export["profiles"] as? [[String: Any]])
            let row = try #require(profiles.first)
            #expect(export["schemaVersion"] as? Int == 3 && export["selectedProfileIDs"] == nil)
            #expect(Set(row.keys) == ["id", "name", "target", "effect", "createdAt", "updatedAt"])
            #expect(row["effect"] as? [String: String] == expected)
            let target = try #require(row["target"] as? [String: Any])
            #expect(Set(target.keys) == ["kind", "vendorID", "productID", "transport"])
            let restored = try #require(DeviceProfileExport.decode(data).profiles.first)
            #expect(restored.hasSameContent(as: profile) && restored.id == profile.id)
        }
    }

    @Test func singleExportIsolatesExactlyOneCurrentRowAndKeepsItsOldestFormat() throws {
        let url = temporaryStorage()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let service = ProfileService(storageURL: url)
        let mouse = try service.create(name: "鼠标", target: .viperV4ProDPI, x: 800, y: 800)
        let key = try service.create(name: "键盘", target: .reclusaMini65USB, brightnessPercent: 70)
        let night = try service.create(name: "暖光", target: huntsman, effect: .solid(amber))
        let original = try Data(contentsOf: url)
        for (index, profile) in [mouse, key, night].enumerated() {
            let data = try service.exportSingleProfile(profile)
            let file = try DeviceProfileExport.decode(data)
            #expect(file.profiles.map(\.id) == [profile.id] && file.schemaVersion == index + 1)
            #expect(file.profiles.first?.hasSameContent(as: profile) == true)
        }
        #expect(try Data(contentsOf: url) == original)
        _ = try service.update(night, name: "新名称", effect: .spectrum)
        #expect(throws: ProfileLibraryError.profileChanged) { try service.exportSingleProfile(night) }
        try service.delete(key)
        #expect(throws: ProfileLibraryError.profileNotFound) { try service.exportSingleProfile(key) }
        _ = try ProfileService(storageURL: url).create(name: "另一个进程", target: huntsman, brightnessPercent: 5)
        #expect(throws: ProfileLibraryError.storageChanged) { try service.exportSingleProfile(mouse) }
    }

    @Test func v3IsUsedOnlyWhenNeededAndSelectionsSurviveMixedLibraries() throws {
        let url = temporaryStorage()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let service = ProfileService(storageURL: url)
        let mouse = try service.create(name: "鼠标", target: .viperV4ProDPI, x: 800, y: 800)
        let reclusa = try service.save(name: "熄灯", for: ReclusaBrightnessFixtures().device(), brightnessPercent: 0)
        let keyboard = fixtures.device()
        let dim = try service.save(name: "夜间", for: keyboard, brightnessPercent: 1)
        #expect(try DeviceProfileExport(profiles: [mouse]).schemaVersion == 1)
        #expect(try DeviceProfileExport(profiles: [reclusa, mouse]).schemaVersion == 2)
        #expect(try DeviceProfileExport(profiles: [dim]).schemaVersion == 3)
        let main = try document(Data(contentsOf: url))
        #expect(main["schemaVersion"] as? Int == 3)
        let reloaded = ProfileService(storageURL: url)
        #expect(reloaded.selectedProfile(for: keyboard)?.brightnessPercent == 1)
        #expect(reloaded.selectedProfile(for: keyboard)?.effect == nil)
        #expect(reloaded.selectedProfile(for: ReclusaBrightnessFixtures().device())?.id == reclusa.id)
        let mixed = try reloaded.exportData(for: reloaded.profiles)
        for version in [1, 2, 4] {
            var root = try document(mixed)
            root["schemaVersion"] = version
            let invalid = try JSONSerialization.data(withJSONObject: root)
            #expect(throws: ProfileLibraryError.unsupportedSchema(version)) { try DeviceProfileExport.decode(invalid) }
        }
        try reloaded.delete(dim)
        let reduced = try document(Data(contentsOf: url))
        #expect(reduced["schemaVersion"] as? Int == 2)
        #expect(reloaded.selectedProfile(for: keyboard) == nil)
        let backup = try reloaded.previewRecovery()
        #expect(backup.profiles.last?.id == dim.id)
        try reloaded.restore(backup)
        #expect(reloaded.selectedProfile(for: keyboard)?.id == dim.id)
    }

    @Test func invalidOrUnexpectedFieldsRejectEntireImportAndPreserveFiles() throws {
        let url = temporaryStorage()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let service = ProfileService(storageURL: url)
        let existing = try service.save(name: "原有", for: fixtures.device(), effect: .wave(left: true))
        let before = try Data(contentsOf: url)
        let backup = try Data(contentsOf: service.backupURL)
        let pointer = try DeviceProfile(name: "不应导入", target: .viperV4ProDPI, x: 800, y: 800)
        let key = try DeviceProfile(name: "日间", target: huntsman, brightnessPercent: 100, effect: .solid(amber))
        let invalid: [Any] = [
            NSNull(), [:] as [String: Any], "spectrum", ["mode": "unknown"],
            ["mode": "solid"], ["mode": "solid", "color": NSNull()] as [String: Any],
            ["mode": "breathing", "color": "#ABC"], ["mode": "solid", "color": "FFFFFFFF"],
            ["mode": "solid", "color": "#+000FF"], ["mode": "solid", "color": "#FFGG00"],
            ["mode": "solid", "color": "#FFFFFF", "direction": "right"],
            ["mode": "spectrum", "color": "#000000"], ["mode": "spectrum", "flags": 0] as [String: Any],
            ["mode": "wave", "direction": "up"], ["mode": "wave"], ["mode": "wave", "direction": "left", "speed": "40"],
            ["id": 1, "flags": 0, "rate": 0, "colors": [["red": 1, "green": 2, "blue": 3]]] as [String: Any]
        ]
        var root = try document(service.exportData(for: [pointer, key]))
        var rows = try #require(root["profiles"] as? [[String: Any]])
        for value in invalid {
            rows[1]["effect"] = value
            root["profiles"] = rows
            let data = try JSONSerialization.data(withJSONObject: root)
            #expect(throws: (any Error).self) { try service.importData(data) }
        }
        #expect(service.profiles == [existing] && service.selectedProfile(for: fixtures.device()) == existing)
        #expect(try Data(contentsOf: url) == before)
        #expect(try Data(contentsOf: service.backupURL) == backup)
        rows[1]["effect"] = ["mode": "solid", "color": "#ffc182"]
        root["profiles"] = rows
        let valid = try service.inspectImport(JSONSerialization.data(withJSONObject: root))
        #expect(valid.items.last?.profile.effect == .solid(amber))
    }

    @Test func effectOnlyChangesSurviveEditDuplicateConflictAndUndo() throws {
        let url = temporaryStorage()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let service = ProfileService(storageURL: url)
        let device = fixtures.device()
        let original = try service.save(name: "夜间", for: device, brightnessPercent: 25, effect: .solid(amber))
        let changed = try service.update(original, name: original.name, brightnessPercent: 25, effect: .breathing(amber))
        #expect(throws: ProfileLibraryError.profileChanged) { try service.delete(original) }
        let preview = try service.previewRecovery()
        #expect(preview.replaced.map(\.effect) == [changed.effect] && preview.profiles.first?.effect == original.effect)
        try service.restore(preview)
        #expect(service.selectedProfile(for: device)?.effect == .solid(amber))
        let copy = try service.duplicate(original)
        #expect(copy.effect == original.effect && copy.brightnessPercent == 25 && copy.id != original.id)
        let data = try service.exportData(for: [changed])
        let incoming = try service.inspectImport(data)
        #expect(incoming.items.map(\.action) == [.copy])
        try service.importPreview(incoming)
        let added = try #require(service.profiles.last)
        #expect(added.id != original.id && added.effect == .breathing(amber) && added.brightnessPercent == 25)
        #expect(service.selectedProfile(for: device)?.effect == .solid(amber))
        #expect(try service.inspectImport(data).items.map(\.action) == [.skip])
        let onlyEffect = try service.update(added, name: added.name, effect: .spectrum)
        #expect(onlyEffect.effect == .spectrum && onlyEffect.brightnessPercent == nil)
    }

    @Test func documentedLightingExamplesImportOnceAndRoundTripWithoutSelectingAProfile() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let data = try ProfileService.readImportFile(root.appendingPathComponent("docs/examples/Huntsman-Lighting.json"))
        let url = temporaryStorage()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let service = ProfileService(storageURL: url)
        let preview = try service.inspectImport(data)
        #expect(service.profiles.isEmpty && !FileManager.default.fileExists(atPath: url.path))
        #expect(preview.summary == .init(added: 4, skipped: 0))
        let expected = preview.items.map(\.profile)
        #expect(expected.map(\.name) == ["阅读暖光", "薄荷呼吸", "光谱循环", "向左波浪"])
        #expect(expected.allSatisfy { $0.target == .huntsmanSignatureUSB })
        #expect(expected.map(\.brightnessPercent) == [30, 45, nil, nil])
        let effects: [HuntsmanEffect?] = [
            .solid(amber), .breathing(.init(red: 15, green: 195, blue: 133)), .spectrum, .wave(left: true)
        ]
        #expect(expected.map(\.effect) == effects)
        #expect(try service.importPreview(preview) == preview.summary)
        let saved = try Data(contentsOf: url)
        let reloaded = ProfileService(storageURL: url)
        let repeatPreview = try reloaded.inspectImport(data)
        #expect(repeatPreview.items.allSatisfy { $0.action == .skip })
        #expect(try reloaded.importPreview(repeatPreview) == .init(added: 0, skipped: 4))
        #expect(try Data(contentsOf: url) == saved)
        #expect(reloaded.selectedProfileIDs.isEmpty && reloaded.selectedProfile(for: fixtures.device()) == nil)
        let exported = try DeviceProfileExport.decode(reloaded.exportData(for: reloaded.profiles))
        #expect(exported.schemaVersion == 3 && exported.profiles.map(\.id) == expected.map(\.id))
        #expect(zip(exported.profiles, expected).allSatisfy { $0.hasSameContent(as: $1) })
    }

    @Test func unknownLightingInstructionsAreNotDowngradedDuringRecovery() throws {
        let url = temporaryStorage()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let service = ProfileService(storageURL: url)
        try service.save(name: "原有", for: fixtures.device(), effect: .spectrum)
        let backup = try Data(contentsOf: service.backupURL)
        var root = try document(backup)
        var rows = try #require(root["profiles"] as? [[String: Any]])
        rows[0]["effect"] = ["mode": "future-lighting"]
        root["profiles"] = rows
        let unknown = try JSONSerialization.data(withJSONObject: root)
        try unknown.write(to: url, options: .atomic)
        let blocked = ProfileService(storageURL: url)
        #expect(!blocked.canModify)
        #expect(throws: ProfileLibraryError.incompatibleLibrary) { try blocked.previewRecovery() }
        #expect(try Data(contentsOf: url) == unknown)
        #expect(try Data(contentsOf: service.backupURL) == backup)
    }
}
