import Darwin
import Foundation

/// A read-only preview of one exact pair of files. No device identity or permissions.
public struct ProfileRecoveryPreview: Sendable, Identifiable {
    public enum Current: Sendable { case valid, damaged, missing }
    public let id = UUID()
    public let current: Current
    public let profiles: [DeviceProfile]
    public let selectedProfileIDs: [String: UUID]
    public let replaced: [DeviceProfile]
    public let existingCount: Int
    public let identical: Bool
    let revision: UUID
    let original: Data?
    let backup: Data
    let library: ProfileLibrary

    init(revision: UUID, original: Data?, backup: Data) throws {
        self.revision = revision
        self.original = original
        self.backup = backup
        let previous = try ProfileFiles.decode(backup)
        self.library = previous
        profiles = previous.profiles
        selectedProfileIDs = previous.selectedProfileIDs
        var existing = ProfileLibrary()
        if let original {
            do {
                existing = try ProfileFiles.decode(original)
                current = .valid
            } catch {
                // A future library or an export must never be silently downgraded.
                if let object = try? JSONSerialization.jsonObject(with: original) as? [String: Any] {
                    if let version = object["schemaVersion"] {
                        guard let value = version as? Int, (1...DeviceProfileExport.schemaVersion).contains(value) else {
                            throw ProfileLibraryError.incompatibleLibrary
                        }
                    }
                    guard Set(object.keys).isSubset(of: ["schemaVersion", "profiles", "selectedProfileIDs"]) else {
                        throw ProfileLibraryError.incompatibleLibrary
                    }
                }
                if let failure = error as? ProfileLibraryError,
                   failure == .unknownField || failure == .unsupportedTarget || failure == .invalidEffect {
                    throw ProfileLibraryError.incompatibleLibrary
                }
                current = .damaged
            }
        } else {
            current = .missing
        }
        existingCount = existing.profiles.count
        let saved = Dictionary(uniqueKeysWithValues: previous.profiles.map { ($0.id, $0) })
        replaced = existing.profiles.filter { saved[$0.id]?.hasSameContent(as: $0) != true }
        identical = current == .valid && existing.profiles == previous.profiles &&
            existing.selectedProfileIDs == previous.selectedProfileIDs
    }
}

/// Keep one previous valid library next to the current one. Writers in this
/// version serialize on the containing directory, which survives file swaps.
struct ProfileFiles {
    let primary: URL
    let manager: FileManager
    var backup: URL { primary.appendingPathExtension("bak") }
    private var folder: URL { primary.deletingLastPathComponent() }

    static func decode(_ data: Data) throws -> ProfileLibrary {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(ProfileLibrary.self, from: data)
    }

    /// No directory creation or persistent file handle on launch. Reject links,
    /// directories and pipes before attempting to read the file.
    static func read(_ url: URL) throws -> Data? {
        guard url.isFileURL else { throw ProfileLibraryError.invalidImportFile }
        let fd = open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else {
            if errno == ENOENT { return nil }
            throw ProfileLibraryError.storage("无法打开 \(url.lastPathComponent)，请检查文件类型或读取权限。")
        }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var attributes = stat()
        guard fstat(fd, &attributes) == 0, attributes.st_mode & S_IFMT == S_IFREG else {
            throw ProfileLibraryError.invalidImportFile
        }
        let limit = DeviceProfileExport.maximumDataBytes
        guard attributes.st_size <= limit else { throw ProfileLibraryError.fileTooLarge }
        var data = Data()
        while data.count <= limit {
            guard let chunk = try handle.read(upToCount: min(65_536, limit + 1 - data.count)), !chunk.isEmpty else { break }
            data.append(chunk)
        }
        guard data.count <= limit else { throw ProfileLibraryError.fileTooLarge }
        return data
    }

    private func locked<T>(_ action: () throws -> T) throws -> T {
        let fd = open(folder.path, O_RDONLY | O_CLOEXEC | O_DIRECTORY | O_NOFOLLOW)
        guard fd >= 0 else { throw ProfileLibraryError.storage("无法打开本地档案目录。") }
        defer { close(fd) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            throw ProfileLibraryError.storage("其他进程正在使用档案，请稍后重试。")
        }
        return try action()
    }

    // Stage complete files before making them visible. Never clobber a file that
    // appeared while a previously missing library was being created or recovered.
    private func install(_ data: Data, at url: URL, replacing: Data?) throws {
        let staged = folder.appendingPathComponent(".RazerLite-\(UUID().uuidString).tmp")
        try data.write(to: staged, options: .withoutOverwriting)
        defer { try? manager.removeItem(at: staged) }
        guard try Self.read(url) == replacing else { throw ProfileLibraryError.storageChanged }
        let result = replacing == nil
            ? renamex_np(staged.path, url.path, UInt32(RENAME_EXCL))
            : rename(staged.path, url.path)
        if result != 0 {
            if errno == EEXIST { throw ProfileLibraryError.storageChanged }
            throw ProfileLibraryError.storage("无法安全保存 \(url.lastPathComponent)。请检查存储空间和写入权限。")
        }
    }

    func save(_ data: Data, replacing original: Data?, contentChanged: Bool) throws {
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        try locked {
            guard try Self.read(primary) == original else { throw ProfileLibraryError.storageChanged }
            // Selection alone never rotates a user's last restorable edit.
            let existing: Data?
            do {
                existing = try Self.read(backup)
                if let existing, contentChanged { _ = try Self.decode(existing) }
            } catch { throw ProfileLibraryError.invalidBackup }
            if existing == nil || (contentChanged && original != nil && existing != original) {
                try install(original ?? data, at: backup, replacing: existing)
            }
            try install(data, at: primary, replacing: original)
        }
    }

    func preview(revision: UUID) throws -> ProfileRecoveryPreview {
        let data: Data?
        do { data = try Self.read(backup) }
        catch { throw ProfileLibraryError.invalidBackup }
        guard let data else { throw ProfileLibraryError.noBackup }
        let current = try Self.read(primary)
        do { return try ProfileRecoveryPreview(revision: revision, original: current, backup: data) }
        catch ProfileLibraryError.incompatibleLibrary { throw ProfileLibraryError.incompatibleLibrary }
        catch { throw ProfileLibraryError.invalidBackup }
    }

    /// The user confirms the specific preview. A valid pair is swapped in one
    /// filesystem operation. No delete-and-replace fallback on unsupported volumes.
    func restore(_ preview: ProfileRecoveryPreview) throws -> URL? {
        try locked {
            guard try Self.read(primary) == preview.original, try Self.read(backup) == preview.backup else {
                throw ProfileLibraryError.staleRecovery
            }
            switch preview.current {
            case .valid:
                guard renamex_np(primary.path, backup.path, UInt32(RENAME_SWAP)) == 0 else {
                    throw ProfileLibraryError.storage("无法安全交换当前档案与备份，已停止恢复。")
                }
                return nil
            case .missing:
                try install(preview.backup, at: primary, replacing: nil)
                return nil
            case .damaged:
                guard let original = preview.original else { throw ProfileLibraryError.staleRecovery }
                let copy = primary.appendingPathExtension("damaged-\(UUID().uuidString)")
                try install(original, at: copy, replacing: nil)
                guard try Self.read(copy) == original, try Self.read(primary) == original,
                      try Self.read(backup) == preview.backup else { throw ProfileLibraryError.staleRecovery }
                try install(preview.backup, at: primary, replacing: original)
                return copy
            }
        }
    }
}
