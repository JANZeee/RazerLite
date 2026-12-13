import Darwin
import Foundation
import Testing
@testable import RazerLiteCore

@MainActor
struct ProfileRecoveryTests {
    private func library() -> ProfileService {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("Recovery-\(UUID())")
        return ProfileService(storageURL: directory.appendingPathComponent("profiles.json"))
    }

    private func remove(_ service: ProfileService) {
        try? FileManager.default.removeItem(at: service.storageURL.deletingLastPathComponent())
    }

    @Test func previousRevisionTracksEditsImportsAndDeletionButNotSelection() throws {
        let service = library()
        defer { remove(service) }
        let keyboard = ReclusaBrightnessFixtures().device()
        let original = try service.save(name: "夜间", for: keyboard, brightnessPercent: 0, pollingHertz: 250)
        let first = try Data(contentsOf: service.storageURL)
        #expect(try Data(contentsOf: service.backupURL) == first)
        let updated = try service.update(original, name: original.name, brightnessPercent: 40, pollingHertz: 500)
        let backup = try service.previewRecovery()
        #expect(backup.profiles.first?.brightnessPercent == 0 && backup.profiles.first?.pollingHertz == 250)
        #expect(backup.selectedProfileIDs[original.target.storageKey] == original.id)
        #expect(try Data(contentsOf: service.backupURL) == first)

        let next = try service.create(name: "日间", target: original.target, brightnessPercent: 80)
        let beforeSelection = try Data(contentsOf: service.backupURL)
        try service.select(next, for: keyboard)
        #expect(try Data(contentsOf: service.backupURL) == beforeSelection)
        let input = try DeviceProfile(name: "游戏", target: .viperV4ProDPI, x: 800, y: 900, pollingHertz: 1000)
        let data = try service.exportData(for: [input])
        let beforeImport = try Data(contentsOf: service.storageURL)
        try service.importPreview(service.inspectImport(data))
        #expect(try Data(contentsOf: service.backupURL) == beforeImport)
        let beforeDelete = try Data(contentsOf: service.storageURL)
        try service.delete(updated)
        #expect(try Data(contentsOf: service.backupURL) == beforeDelete)
        let recoverable = try service.previewRecovery()
        #expect(recoverable.profiles.map(\.id) == [updated.id, next.id, input.id])
    }

    @Test func healthyRestoreCanBeUndoneAndDoesNotReplayTheSamePreview() throws {
        let service = library()
        defer { remove(service) }
        let original = try service.create(name: "鼠标", target: .viperV4ProDPI, x: 800, y: 800)
        let keyboard = ReclusaBrightnessFixtures().device()
        let newer = try service.save(name: "键盘", for: keyboard, brightnessPercent: 10)
        let primary = try Data(contentsOf: service.storageURL)
        let backup = try Data(contentsOf: service.backupURL)
        let preview = try service.previewRecovery()
        #expect(preview.profiles.map(\.id) == [original.id] && preview.selectedProfileIDs.isEmpty)
        #expect(try Data(contentsOf: service.storageURL) == primary)
        #expect(try Data(contentsOf: service.backupURL) == backup)
        #expect(try service.restore(preview) == nil)
        #expect(service.profiles.map(\.id) == [original.id] && service.selectedProfileIDs.isEmpty)
        #expect(throws: (any Error).self) { try service.restore(preview) }
        let undo = try service.previewRecovery()
        #expect(undo.profiles.map(\.id) == [original.id, newer.id])
        #expect(try service.restore(undo) == nil)
        let disk = ProfileService(storageURL: service.storageURL)
        #expect(disk.canModify && disk.profiles.count == 2 && disk.selectedProfile(for: keyboard)?.id == newer.id)
    }

    @Test func damagedOrMissingPrimaryPreservesBackupAndAnyDamagedBytes() throws {
        for damaged in [true, false] {
            let service = library()
            defer { remove(service) }
            let expected = try service.create(name: "保留", target: .reclusaMini65USB, brightnessPercent: 0)
            let good = try Data(contentsOf: service.backupURL)
            let invalid = Data("{truncated".utf8)
            if damaged { try invalid.write(to: service.storageURL, options: .atomic) }
            else { try FileManager.default.removeItem(at: service.storageURL) }
            let reader = ProfileService(storageURL: service.storageURL)
            let preview = try reader.previewRecovery()
            #expect(preview.profiles.map(\.id) == [expected.id])
            if damaged { #expect(try Data(contentsOf: reader.storageURL) == invalid) }
            else { #expect(!FileManager.default.fileExists(atPath: reader.storageURL.path)) }
            let original = try reader.restore(preview)
            if damaged {
                let copy = try #require(original)
                #expect(copy != reader.storageURL && copy != reader.backupURL)
                #expect(try Data(contentsOf: copy) == invalid)
            } else { #expect(original == nil) }
            #expect(reader.canModify && reader.profiles.first?.brightnessPercent == 0)
            #expect(try Data(contentsOf: reader.backupURL) == good)
            #expect(ProfileService(storageURL: reader.storageURL).profiles.first?.id == expected.id)
        }
    }

    @Test func reviewExpiresAcrossServicesLocalChangesAndEitherFileChanging() throws {
        let service = library()
        defer { remove(service) }
        _ = try service.create(name: "A", target: .reclusaMini65USB, brightnessPercent: 80)
        let preview = try service.previewRecovery()
        let other = ProfileService(storageURL: service.storageURL)
        #expect(throws: (any Error).self) { try other.restore(preview) }
        try service.reload()
        #expect(throws: (any Error).self) { try service.restore(preview) }
        let beforeEdit = try service.previewRecovery()
        _ = try service.create(name: "B", target: .viperV4ProDPI, pollingHertz: 500)
        #expect(throws: (any Error).self) { try service.restore(beforeEdit) }
        let primary = try Data(contentsOf: service.storageURL)
        let backup = try Data(contentsOf: service.backupURL)
        #expect(primary != backup)
        // Both replacements are still valid documents. Rechecking only their schema is insufficient.
        for replacePrimary in [true, false] {
            let checked = try service.previewRecovery()
            let changed = replacePrimary ? service.storageURL : service.backupURL
            let replacement = replacePrimary ? backup : primary
            try replacement.write(to: changed, options: .atomic)
            #expect(throws: (any Error).self) { try service.restore(checked) }
            #expect(try Data(contentsOf: service.storageURL) == (replacePrimary ? backup : primary))
            #expect(try Data(contentsOf: service.backupURL) == (replacePrimary ? backup : primary))
            try (replacePrimary ? primary : backup).write(to: changed, options: .atomic)
            try service.reload()
        }
    }

    @Test func malformedOversizedAndDirectoryBackupsCannotBeUsedOrOverwritten() throws {
        let cases: [Data?] = [Data("{".utf8), Data(repeating: 32, count: DeviceProfileExport.maximumDataBytes + 1), nil]
        for invalid in cases {
            let service = library()
            defer { remove(service) }
            let original = try service.create(name: "有效", target: .viperV4ProDPI, pollingHertz: 500)
            let primary = try Data(contentsOf: service.storageURL)
            try FileManager.default.removeItem(at: service.backupURL)
            if let invalid { try invalid.write(to: service.backupURL) }
            else { try FileManager.default.createDirectory(at: service.backupURL, withIntermediateDirectories: false) }
            #expect(throws: (any Error).self) { try service.previewRecovery() }
            #expect(throws: (any Error).self) { try service.delete(original) }
            #expect(try Data(contentsOf: service.storageURL) == primary)
            #expect(service.profiles.first?.id == original.id)
            if let invalid { #expect(try Data(contentsOf: service.backupURL) == invalid) }
            else {
                let info = try service.backupURL.resourceValues(forKeys: [.isDirectoryKey])
                #expect(info.isDirectory == true)
            }
        }
    }

    @Test func oversizedOrDirectoryPrimaryCannotBeReplacedEvenWithAGoodBackup() throws {
        for directory in [true, false] {
            let service = library()
            defer { remove(service) }
            _ = try service.create(name: "旧档案", target: .reclusaMini65USB, brightnessPercent: 10)
            let backup = try Data(contentsOf: service.backupURL)
            let url = service.storageURL
            try FileManager.default.removeItem(at: url)
            if directory { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false) }
            else { try Data(repeating: 32, count: DeviceProfileExport.maximumDataBytes + 1).write(to: url) }
            let reader = ProfileService(storageURL: url)
            #expect(throws: (any Error).self) { try reader.restore(reader.previewRecovery()) }
            let info = try url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
            #expect(info.isDirectory == directory)
            if !directory { #expect(info.fileSize == DeviceProfileExport.maximumDataBytes + 1) }
            #expect(try Data(contentsOf: service.backupURL) == backup)
        }
    }

    @Test func futureSchemaIsNeverDowngradedAndExternalReloadIsReadOnly() throws {
        let service = library()
        defer { remove(service) }
        _ = try service.create(name: "现有", target: .viperV4ProDPI, pollingHertz: 500)
        let other = ProfileService(storageURL: service.storageURL)
        let next = try other.create(name: "新建", target: .reclusaMini65USB, brightnessPercent: 0)
        let primary = try Data(contentsOf: service.storageURL)
        let backup = try Data(contentsOf: service.backupURL)
        try service.reload()
        #expect(service.profiles.last?.id == next.id)
        #expect(try Data(contentsOf: service.storageURL) == primary)
        #expect(try Data(contentsOf: service.backupURL) == backup)
        let future = Data(#"{"schemaVersion":999,"profiles":[],"selectedProfileIDs":{}}"#.utf8)
        try future.write(to: service.storageURL, options: .atomic)
        #expect(throws: (any Error).self) { try service.reload() }
        let reader = ProfileService(storageURL: service.storageURL)
        #expect(throws: (any Error).self) { try reader.restore(reader.previewRecovery()) }
        #expect(try Data(contentsOf: service.storageURL) == future)
        #expect(try Data(contentsOf: service.backupURL) == backup)
    }

    @Test func advisoryLockRefusesToRotateEitherFileAndReleasesCleanly() throws {
        let service = library()
        defer { remove(service) }
        let first = try service.create(name: "保留", target: .viperV4ProDPI, x: 800, y: 800)
        _ = try service.create(name: "新建", target: .reclusaMini65USB, brightnessPercent: 90)
        let primary = try Data(contentsOf: service.storageURL)
        let backup = try Data(contentsOf: service.backupURL)
        let preview = try service.previewRecovery()
        let directory = service.storageURL.deletingLastPathComponent()
        let fd = open(directory.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        try #require(fd >= 0)
        defer { close(fd) }
        try #require(flock(fd, LOCK_EX | LOCK_NB) == 0)
        #expect(throws: (any Error).self) { try service.delete(first) }
        #expect(throws: (any Error).self) { try service.restore(preview) }
        #expect(try Data(contentsOf: service.storageURL) == primary)
        #expect(try Data(contentsOf: service.backupURL) == backup)
        try #require(flock(fd, LOCK_UN) == 0)
        _ = try service.restore(preview)
        #expect(service.profiles.map(\.id) == [first.id])
        let files = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        #expect(Set(files) == [service.storageURL.lastPathComponent, service.backupURL.lastPathComponent])
    }

    @Test func primaryAndBackupLinksAreNotFollowedEvenWhenBytesMatch() throws {
        for usePrimary in [false, true] {
            let service = library()
            defer { remove(service) }
            let item = try service.create(name: "保留", target: .reclusaMini65USB, brightnessPercent: 60)
            let checked = try service.previewRecovery()
            let file = usePrimary ? service.storageURL : service.backupURL
            let linked = file.appendingPathExtension("outside")
            let expected = try Data(contentsOf: file)
            try FileManager.default.moveItem(at: file, to: linked)
            try FileManager.default.createSymbolicLink(at: file, withDestinationURL: linked)
            #expect(throws: (any Error).self) { try service.restore(checked) }
            #expect(throws: (any Error).self) { try service.previewRecovery() }
            #expect(throws: (any Error).self) { try service.delete(item) }
            #expect(try Data(contentsOf: linked) == expected)
            let info = try file.resourceValues(forKeys: [.isSymbolicLinkKey])
            #expect(info.isSymbolicLink == true)
        }
    }

    @Test func missingFileIsDistinguishedFromFirstLaunchAndOldExportIsPreserved() throws {
        let service = library()
        defer { remove(service) }
        #expect(!service.missingPrimary)
        #expect(!FileManager.default.fileExists(atPath: service.storageURL.deletingLastPathComponent().path))
        #expect(throws: ProfileLibraryError.noBackup) { try service.previewRecovery() }
        let item = try service.create(name: "保留", target: .reclusaMini65USB, brightnessPercent: 40)
        let data = try service.exportData(for: [item])
        try data.write(to: service.storageURL, options: .atomic)
        #expect(throws: ProfileLibraryError.incompatibleLibrary) { try service.previewRecovery() }
        #expect(try Data(contentsOf: service.storageURL) == data)
        try FileManager.default.removeItem(at: service.storageURL)
        try service.reload()
        #expect(service.missingPrimary && service.profiles.isEmpty)
        _ = try service.restore(service.previewRecovery())
        #expect(!service.missingPrimary && service.profiles.first?.id == item.id)
    }

    #if DEBUG
    @Test func identicalReloadOrRecoveryInvalidatesPendingApprovalWithoutDeviceIO() async throws {
        for recovering in [false, true] {
            let session = try OfflineScenarioSession()
            let manager = session.manager, profiles = session.profiles
            defer { manager.stop() }
            await session.load(.unread)
            let mouse = try #require(manager.devices.first)
            let destination = try #require(manager.profileDestination(for: mouse))
            // Normalize timestamp precision so identity and values really are unchanged.
            try profiles.reload()
            let profile = try #require(profiles.selectedProfile(for: mouse))
            let preview = try profiles.preview(profile, at: destination, manager: manager)
            let setting = try #require(profile.settings.first)
            let approval = try await preview.prepare(setting, in: manager, profiles: profiles)
            let calls = await session.services.operations
            let pendingImport = try profiles.inspectImport(profiles.exportData(for: [profile]))
            if recovering { _ = try profiles.restore(profiles.previewRecovery()) }
            else { try profiles.reload() }
            #expect(profiles.selectedProfile(for: mouse) == profile)
            #expect(manager.profileDestination(for: mouse) == destination)
            #expect(!preview.isCurrent(in: manager, profiles: profiles))
            #expect(throws: (any Error).self) { try profiles.importPreview(pendingImport) }
            await #expect(throws: (any Error).self) { try await approval.confirm(in: manager, profiles: profiles) }
            #expect(!approval.isPending(in: manager))
            await #expect(throws: (any Error).self) { try await preview.prepare(setting, in: manager, profiles: profiles) }
            #expect(await session.services.operations == calls)
            #expect(manager.dpiWriteResults.isEmpty && !manager.isDeviceBusy(mouse.id))
        }
    }
    #endif
}
