import Foundation
import Testing
@testable import RazerLiteCore

@MainActor private final class LightingCaptureProbe: KeyboardBrightnessReadingService, HuntsmanEffectReadingService {
    var raw: UInt8? = 153
    var effect: HuntsmanEffect? = .solid(.init(red: 255, green: 193, blue: 130))
    var calls: [String] = []
    var duringRead: (() -> Void)?
    var timestamp = Date(timeIntervalSince1970: 1_786_000_000)

    func read(_ device: DeviceInfo) async -> KeyboardBrightnessReading {
        calls.append("brightness")
        duringRead?()
        return .init(deviceID: device.id, interfaceID: 13, profileID: 1, regionID: 5, rawBrightness: raw,
                     percent: raw.map(ChromaBrightnessQuery.percent),
                     issue: raw == nil ? .init(field: "brightness", message: "模拟超时", kind: .timeout) : nil,
                     readAt: timestamp)
    }

    func read(_ device: DeviceInfo) async -> HuntsmanEffectReading {
        calls.append("effect")
        return .init(deviceID: device.id, interfaceID: 13, readAt: timestamp, profileID: 1, regionID: 5,
                     regionFormat: 3, supported: [0, 1, 2, 3, 4, 5, 15], effect: effect,
                     issue: effect == nil ? .init(field: "effect", message: "模拟超时", kind: .timeout) : nil)
    }
}

@MainActor struct HuntsmanProfileCaptureTests {
    private let device = HuntsmanBrightnessFixtures().device()

    private func withSession(_ body: (DeviceManager, ProfileService, LightingCaptureProbe, ProfileDestination) async throws -> Void) async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let service = ProfileService(storageURL: folder.appendingPathComponent("profiles.json"))
        let reader = LightingCaptureProbe()
        let manager = DeviceManager(discovery: BatchTestDiscovery(device.interfaces), brightnessReader: reader, effectReader: reader)
        manager.start()
        defer { manager.stop() }
        let destination = try #require(manager.profileDestination(for: device))
        try await body(manager, service, reader, destination)
    }

    @Test func explicitCaptureReadsOnlyTheTwoIntendedFieldsAndSavesPortableValues() async throws {
        try await withSession { manager, service, reader, destination in
            await manager.loadMissingSettings(at: destination)
            await manager.refreshLightingProfileField(.polling(500), at: destination)
            #expect(reader.calls.isEmpty)
            await manager.refreshProfileReadings(at: destination)
            let snapshot = try #require(manager.profileReadings(at: destination))
            let saved = try service.saveReadings(snapshot, name: "暖光", at: destination, manager: manager)
            #expect(saved.settingsTitle == "亮度 60% · 常亮 · #FFC182")
            #expect(saved.effect == reader.effect && saved.pollingHertz == nil && saved.x == nil)
            #expect(service.selectedProfile(for: device) == saved)
            #expect(reader.calls == ["brightness", "effect"])
            #expect(manager.pollingReadouts.isEmpty && manager.keyboardBatteryReadouts.isEmpty)
            let data = try service.exportData(for: [saved])
            let json = String(decoding: data, as: UTF8.self)
            #expect(!json.contains(destination.connection.uuidString) && !json.contains(device.id))
            #expect(!json.contains("readAt") && !json.contains("interfaceID") && !json.contains("flags"))
        }
    }

    @Test func leavingLightingDuringBrightnessSkipsEffect() async throws {
        try await withSession { manager, _, reader, destination in
            reader.duringRead = { withUnsafeCurrentTask { $0?.cancel() } }
            let read = Task { @MainActor in await manager.readInitialLighting(at: destination) }
            await read.value
            #expect(reader.calls == ["brightness"])
            #expect(manager.huntsmanEffectReadouts.isEmpty)
            #expect(!manager.isDeviceBusy(destination.device.id))
        }
    }

    @Test func initialLightingTimeoutDoesNotTriggerEffectOrSilentRetries() async throws {
        try await withSession { manager, _, reader, destination in
            reader.raw = nil
            await manager.readInitialLighting(at: destination)
            #expect(!manager.canReadInitialLighting(at: destination))
            reader.raw = 153
            await manager.readInitialLighting(at: destination)
            #expect(reader.calls == ["brightness"] && manager.huntsmanEffectReadouts.isEmpty)
            await manager.refreshLightingProfileField(.effect(.spectrum), at: destination)
            #expect(reader.calls == ["brightness", "effect"])
        }
    }

    @Test func failureStopsTheChainAndIndependentRecoveryDoesNotReadUnrelatedFields() async throws {
        try await withSession { manager, service, reader, destination in
            reader.raw = nil
            await manager.refreshProfileReadings(at: destination)
            await manager.loadMissingSettings(at: destination)
            #expect(reader.calls == ["brightness"])
            #expect(manager.profileReadings(at: destination)?.canSave == false)
            await manager.refreshLightingProfileField(.effect(.spectrum), at: destination)
            #expect(reader.calls == ["brightness", "effect"])
            let snapshot = try #require(manager.profileReadings(at: destination))
            let saved = try service.saveReadings(snapshot, name: "仅灯效", at: destination, manager: manager)
            #expect(saved.brightnessPercent == nil && saved.effect == reader.effect)
            reader.raw = 153
            reader.effect = nil
            await manager.refreshProfileReadings(at: destination)
            let fresh = try #require(manager.profileReadings(at: destination))
            #expect(fresh.canSave && fresh.effect == nil)
            let next = try service.saveReadings(fresh, name: "仅亮度", at: destination, manager: manager)
            #expect(next.brightnessPercent == 60 && next.effect == nil)
        }
    }

    @Test func interruptedCaptureExcludesEarlierEffectUntilExplicitRefresh() async throws {
        try await withSession { manager, service, reader, destination in
            let target = ProfileSetting.effect(.spectrum)
            await manager.refreshLightingProfileField(target, at: destination)
            let prior = try #require(manager.profileReadings(at: destination))
            reader.raw = nil
            await manager.refreshProfileReadings(at: destination)
            let stopped = try #require(manager.profileReadings(at: destination))
            #expect(reader.calls == ["effect", "brightness"])
            #expect(stopped.previousEffectDate == reader.timestamp && !stopped.canSave)
            #expect(stopped.current(for: target) == nil && !stopped.acceptsEffect(.spectrum))
            #expect(manager.huntsmanEffectReadouts[destination.device.id]?.effect == reader.effect)
            #expect(throws: ProfileLibraryError.profileDoesNotMatchDevice) {
                try service.saveReadings(prior, name: "过期", at: destination, manager: manager)
            }
            await manager.refreshLightingProfileField(target, at: destination)
            let latest = try #require(manager.profileReadings(at: destination))
            #expect(latest.previousEffectDate == nil && latest.editableEffect == reader.effect)
            #expect(reader.calls == ["effect", "brightness", "effect"])
        }
    }

    @Test func unsupportedSettingsAreDisplayedAndExcludedWithoutCoercion() async throws {
        try await withSession { manager, service, reader, destination in
            reader.raw = 0
            reader.effect = .init(id: 15, flags: 0, rate: 0, colors: [])
            await manager.refreshProfileReadings(at: destination)
            let snapshot = try #require(manager.profileReadings(at: destination))
            #expect(snapshot.brightnessPercent == 0 && snapshot.effect?.id == 15)
            #expect(snapshot.editableBrightness == nil && snapshot.editableEffect == nil && !snapshot.canSave)
            #expect(!snapshot.acceptsEffect(.spectrum))
            #expect(throws: ProfileLibraryError.emptyProfile) {
                try service.saveReadings(snapshot, name: "未知", at: destination, manager: manager)
            }
            reader.effect = .wave(left: false)
            await manager.refreshLightingProfileField(.effect(.spectrum), at: destination)
            let fresh = try #require(manager.profileReadings(at: destination))
            let p = try service.saveReadings(fresh, name: "波浪", at: destination, manager: manager)
            #expect(p.effect == .wave(left: false) && p.brightnessPercent == nil)
        }
    }

    @Test func identicalValuesNeverRebindOldCaptureToANewSession() async throws {
        try await withSession { manager, service, reader, destination in
            await manager.refreshProfileReadings(at: destination)
            let initial = try #require(manager.profileReadings(at: destination))
            manager.suspend()
            manager.resume()
            let next = try #require(manager.profileDestination(for: device))
            await manager.refreshProfileReadings(at: next)
            let fresh = try #require(manager.profileReadings(at: next))
            #expect(initial.brightnessReading == fresh.brightnessReading && initial.effectReading == fresh.effectReading)
            #expect(initial != fresh && next != destination)
            #expect(throws: ProfileLibraryError.profileDoesNotMatchDevice) {
                try service.saveReadings(initial, name: "旧连接", at: next, manager: manager)
            }
            reader.timestamp.addTimeInterval(1)
            await manager.refreshLightingProfileField(.brightness(60), at: next)
            #expect(throws: ProfileLibraryError.profileDoesNotMatchDevice) {
                try service.saveReadings(fresh, name: "旧读数", at: next, manager: manager)
            }
            #expect(service.profiles.isEmpty)
        }
    }

    @Test func invalidationDuringBrightnessStopsBeforeEffectAndDiscardsLateReply() async throws {
        try await withSession { manager, _, reader, destination in
            reader.duringRead = { [weak manager] in manager?.suspend(); manager?.resume() }
            await manager.refreshProfileReadings(at: destination)
            await manager.refreshLightingProfileField(.effect(.spectrum), at: destination)
            #expect(reader.calls == ["brightness"])
            let next = try #require(manager.profileDestination(for: device))
            #expect(next != destination && manager.profileReadings(at: next)?.canSave == false)
            #expect(manager.keyboardBrightnessReadouts.isEmpty && manager.huntsmanEffectReadouts.isEmpty)
        }
    }
}
