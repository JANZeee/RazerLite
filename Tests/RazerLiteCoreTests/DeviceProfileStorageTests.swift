import Foundation
import Testing
@testable import RazerLiteCore

@MainActor
struct DeviceProfileStorageTests {
    private func temporaryFile() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Profile-Fixture-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("profiles.json")
    }

    private func document(_ data: Data) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test func oldDPISelectionSurvivesUpgradeAndRemovingTheLastExtendedField() throws {
        let url = try temporaryFile()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        // Hand-authored v1 fixture, including the original selection key.
        let legacy = Data("""
        {"schemaVersion":1,"profiles":[{"id":"00000000-0000-0000-0000-000000000001","name":"Legacy",
        "target":{"kind":"viper-v4-pro-dpi","vendorID":5426,"productID":230,"transport":"USB"},
        "x":800,"y":1600,"createdAt":"2026-01-01T00:00:00Z","updatedAt":"2026-01-01T00:00:00Z"}],
        "selectedProfileIDs":{"viper-v4-pro-dpi:5426:230:USB":"00000000-0000-0000-0000-000000000001"}}
        """.utf8)
        try legacy.write(to: url)
        let service = ProfileService(storageURL: url)
        let original = try #require(service.profiles.first)
        #expect(service.canModify && original.x == 800 && original.y == 1600)
        #expect(try Data(contentsOf: url) == legacy)
        #expect(service.selectedProfileIDs[original.target.storageKey] == original.id)
        let oldExport = try document(service.exportData(for: service.profiles))
        #expect(oldExport["schemaVersion"] as? Int == 1)

        let keyboard = ReclusaBrightnessFixtures().device()
        let extended = try service.save(name: "Night", for: keyboard, brightnessPercent: 0, pollingHertz: 250)
        #expect(service.selectedProfileIDs.count == 2)
        let envelope = try document(Data(contentsOf: url))
        #expect(envelope["schemaVersion"] as? Int == 2)
        let reloaded = ProfileService(storageURL: url)
        let selected = try #require(reloaded.selectedProfile(for: keyboard))
        #expect(selected.id == extended.id && selected.pollingHertz == 250 && selected.brightnessPercent == 0)
        #expect(selected.x == nil && selected.y == nil && reloaded.profiles(for: keyboard).count == 1)
        #expect(reloaded.selectedProfileIDs[original.target.storageKey] == original.id)
        try reloaded.delete(extended)
        let afterRemoval = try document(Data(contentsOf: url))
        #expect(afterRemoval["schemaVersion"] as? Int == 1)
        #expect(ProfileService(storageURL: url).selectedProfileIDs == [original.target.storageKey: original.id])
    }

    @Test func everyCombinationIsTypedAndUsesTheAdaptersWritableRates() throws {
        for target in [ProfileDeviceTarget.viperV4ProDPI, .reclusaMini65USB] {
            #expect(throws: ProfileLibraryError.emptyProfile) { try DeviceProfile(name: "Empty", target: target) }
            for hertz in target.supportedRates {
                let value = try DeviceProfile(name: "Rate", target: target, pollingHertz: hertz)
                #expect(value.x == nil && value.y == nil && value.brightnessPercent == nil)
                #expect(value.pollingHertz == hertz)
            }
        }
        let mouse = ProfileDeviceTarget.viperV4ProDPI
        let keyboard = ProfileDeviceTarget.reclusaMini65USB
        #expect(mouse.supportedRates == [125, 500, 1000, 2000, 4000, 8000])
        #expect(keyboard.supportedRates == [125, 250, 500, 1000])
        #expect(throws: ProfileLibraryError.invalidPollingRate) { try DeviceProfile(name: "A", target: mouse, pollingHertz: 250) }
        #expect(throws: ProfileLibraryError.invalidPollingRate) { try DeviceProfile(name: "A", target: keyboard, pollingHertz: 2000) }
        #expect(throws: ProfileLibraryError.invalidBrightness) { try DeviceProfile(name: "A", target: mouse, brightnessPercent: 50) }
        #expect(throws: ProfileLibraryError.invalidDPI) { try DeviceProfile(name: "A", target: keyboard, x: 800, y: 800) }
        #expect(throws: ProfileLibraryError.invalidDPI) { try DeviceProfile(name: "A", target: mouse, x: 800, pollingHertz: 125) }
        #expect(throws: ProfileLibraryError.invalidDPI) { try DeviceProfile(name: "A", target: mouse, y: 800) }
        for percent in [-1, 101] {
            #expect(throws: ProfileLibraryError.invalidBrightness) {
                try DeviceProfile(name: "A", target: keyboard, brightnessPercent: percent, pollingHertz: 500)
            }
        }
        let maximum = try DeviceProfile(name: "A", target: keyboard, brightnessPercent: 100)
        #expect(maximum.brightnessPercent == 100 && maximum.pollingHertz == nil)
    }

    @Test func previewsArePerItemAndCopyConflictsPreserveUnrelatedFields() throws {
        let url = try temporaryFile()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let service = ProfileService(storageURL: url)
        let initial = try service.create(name: "Desk", target: .viperV4ProDPI, x: 1600, y: 800, pollingHertz: 500)
        let same = try DeviceProfile(name: "Desk", target: initial.target, x: 1600, y: 800, pollingHertz: 500)
        let changed = try DeviceProfile(id: initial.id, name: "Desk", target: initial.target, x: 1600, y: 800, pollingHertz: 1000)
        let keyboard = try DeviceProfile(name: "Desk", target: .reclusaMini65USB, brightnessPercent: 0, pollingHertz: 500)
        let rate = try DeviceProfile(name: "Desk", target: .reclusaMini65USB, pollingHertz: 500)
        let data = try service.exportData(for: [same, changed, keyboard, rate])
        let export = try document(data)
        #expect(export["schemaVersion"] as? Int == 2 && export["selectedProfileIDs"] == nil)
        let before = try Data(contentsOf: url)
        let preview = try service.inspectImport(data)
        #expect(preview.items.map(\.action) == [.skip, .copy, .add, .add])
        #expect(preview.items.map(\.profile.id) == [same.id, changed.id, keyboard.id, rate.id])
        #expect(preview.summary == .init(added: 3, skipped: 1, conflicts: 1))
        #expect(try Data(contentsOf: url) == before)
        #expect(try service.importPreview(preview) == preview.summary)
        #expect(service.selectedProfileIDs.isEmpty && service.profiles.count == 4)
        let copy = try #require(service.profiles.first { $0.pollingHertz == 1000 })
        #expect(copy.id != initial.id && copy.x == 1600 && copy.y == 800)
        #expect(service.profiles.first == initial)
        let duplicate = try service.inspectImport(data)
        #expect(duplicate.items.allSatisfy { $0.action == .skip })
        #expect(throws: ProfileLibraryError.stalePreview) { try service.importPreview(preview) }
    }

    @Test func modelAndUnknownFieldsAreRejectedBeforeAnyMerge() throws {
        let url = try temporaryFile()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let service = ProfileService(storageURL: url)
        _ = try service.create(name: "Keep", target: .viperV4ProDPI, pollingHertz: 500)
        let before = try Data(contentsOf: url)
        let a = try DeviceProfile(name: "Desk", target: .viperV4ProDPI, x: 1600, y: 800)
        let b = try DeviceProfile(name: "Night", target: .reclusaMini65USB, brightnessPercent: 25)
        let base = try document(service.exportData(for: [a, b]))
        for change in 0..<12 {
            var object = base
            var profiles = try #require(object["profiles"] as? [[String: Any]])
            var target = try #require(profiles[1]["target"] as? [String: Any])
            switch change {
            case 0: object["schemaVersion"] = 1
            case 1: object["schemaVersion"] = 3
            case 2: object["selectedProfileIDs"] = ["other": UUID().uuidString]
            case 3: profiles[1]["apply"] = true
            case 4: profiles[1]["brightnessPercent"] = NSNull()
            case 5: profiles[1]["pollingHertz"] = 2000
            case 6: target["transport"] = "Bluetooth"
            case 7: target["productID"] = 0x00E6
            case 8: target["vendorID"] = 0x068E
            case 9: target["kind"] = "unknown-keyboard"
            case 10: target["serialNumber"] = "not-allowed"
            default: profiles[1]["id"] = a.id.uuidString
            }
            profiles[1]["target"] = target
            object["profiles"] = profiles
            let malformed = try JSONSerialization.data(withJSONObject: object)
            #expect(throws: (any Error).self) { try service.inspectImport(malformed) }
            #expect(throws: (any Error).self) { try service.importData(malformed) }
            #expect(service.profiles.count == 1 && service.selectedProfileIDs.isEmpty)
            #expect(try Data(contentsOf: url) == before)
        }
    }

    @Test func previewIsBoundToOneLibraryRevisionAndProtectsExternalChanges() throws {
        let url = try temporaryFile()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let service = ProfileService(storageURL: url)
        let initial = try service.create(name: "Day", target: .reclusaMini65USB, brightnessPercent: 80, pollingHertz: 125)
        let data = try service.exportData(for: [DeviceProfile(name: "Night", target: initial.target, brightnessPercent: 0)])
        let first = try service.inspectImport(data)
        let other = ProfileService(storageURL: url)
        #expect(throws: ProfileLibraryError.stalePreview) { try other.importPreview(first) }
        let edited = try service.update(initial, name: initial.name, brightnessPercent: 50, pollingHertz: 125)
        #expect(throws: ProfileLibraryError.stalePreview) { try service.importPreview(first) }
        #expect(throws: ProfileLibraryError.profileChanged) { try service.delete(initial) }
        let copy = try service.duplicate(edited)
        #expect(copy.brightnessPercent == 50 && copy.pollingHertz == 125 && copy.id != initial.id)
        let preview = try service.inspectImport(data)
        let changed = Data(#"{"schemaVersion":3,"profiles":[]}"#.utf8)
        try changed.write(to: url, options: .atomic)
        #expect(throws: ProfileLibraryError.storageChanged) { try service.importPreview(preview) }
        #expect(throws: ProfileLibraryError.storageChanged) { try service.delete(copy) }
        #expect(try Data(contentsOf: url) == changed)
        #expect(service.profiles.count == 2)
        #expect(!ProfileService(storageURL: url).canModify)
    }

    @Test func keyboardTargetsRejectUnrelatedInterfacesAndCopiesOfOtherModels() throws {
        let fixtures = ReclusaBrightnessFixtures()
        let valid = fixtures.device()
        #expect(ProfileDeviceTarget(device: valid) == .reclusaMini65USB)
        let changes: [[String: Any]] = [
            ["isVirtual": true], ["isBuiltIn": true], ["transport": "Bluetooth"], ["usbDeviceID": 555],
            ["usbInterfaceNumber": 2], ["productID": 0x02D8], ["maxFeatureReportSize": 89]
        ]
        for fields in changes {
            let bad = DeviceInfo(id: valid.id, interfaces: [fixtures.interface(1), try fixtures.modified(fields)])
            #expect(ProfileDeviceTarget(device: bad) == nil)
        }
        var numbered = fixtures.interface(3)
        numbered.reportLayout = .init(reports: [.init(kind: .feature, reportID: 1, bitCount: 720)])
        #expect(ProfileDeviceTarget(device: .init(id: valid.id, interfaces: [fixtures.interface(1), numbered])) == nil)
    }

    #if DEBUG
    @Test func keyboardAndMouseSelectionAndImportDoNotTriggerReadsOrWrites() async throws {
        let session = try OfflineScenarioSession()
        defer { session.manager.stop() }
        await session.load(.desktop)
        let mouse = try #require(session.manager.devices.first { $0.kind == .mouse })
        let keyboard = try #require(session.manager.devices.first { $0.kind == .keyboard })
        let before = await session.services.operations
        let profiles = session.profiles
        let key = try profiles.save(name: "Work", for: keyboard, brightnessPercent: 50, pollingHertz: 250)
        let pointer = try profiles.save(name: "Game", for: mouse, x: 1000, y: 1200, pollingHertz: 2000)
        #expect(throws: ProfileLibraryError.profileDoesNotMatchDevice) { try profiles.select(key, for: mouse) }
        #expect(throws: ProfileLibraryError.profileDoesNotMatchDevice) { try profiles.select(pointer, for: keyboard) }
        let data = try profiles.exportData(for: profiles.profiles)
        let preview = try profiles.inspectImport(data)
        #expect(try profiles.importPreview(preview).added == 0)
        #expect(profiles.selectedProfile(for: keyboard)?.id == key.id && profiles.selectedProfile(for: mouse)?.id == pointer.id)
        #expect(!String(decoding: data, as: UTF8.self).contains("usb-"))
        #expect(await session.services.operations == before)
    }
    #endif
}
