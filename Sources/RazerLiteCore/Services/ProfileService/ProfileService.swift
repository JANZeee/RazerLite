import Combine
import Foundation

public struct ProfileImportSummary: Equatable, Sendable {
    public let added: Int
    public let skipped: Int
    public let conflicts: Int
    public init(added: Int, skipped: Int, conflicts: Int = 0) {
        self.added = added
        self.skipped = skipped
        self.conflicts = conflicts
    }
}

public enum ProfileLibraryError: Error, LocalizedError, Equatable, Sendable {
    case unsupportedTarget
    case invalidName
    case invalidDPI
    case invalidBrightness
    case invalidEffect
    case invalidPollingRate
    case emptyProfile
    case unknownField
    case stalePreview
    case storageChanged
    case noBackup
    case invalidBackup
    case incompatibleLibrary
    case staleRecovery
    case unsupportedSchema(Int)
    case duplicateIdentifier
    case tooManyProfiles
    case profileNotFound
    case profileDoesNotMatchDevice
    case malformedSelection
    case profileChanged
    case fileTooLarge
    case invalidImportFile
    case storage(String)

    public var errorDescription: String? {
        switch self {
        case .unsupportedTarget: "该设备或连接方式尚不支持本地档案。"
        case .invalidName: "档案名称不能为空、不能换行，且最多 48 个字符。"
        case .invalidDPI: "档案 DPI 必须在 100–50000 之间，且为 50 的整数倍。"
        case .invalidBrightness: "Reclusa Mini 65% 的亮度范围为 0–100%，Huntsman Signature Edition 为 1–100%。"
        case .invalidEffect: "此档案的灯效或参数不受支持。Huntsman 支持单色常亮、单色呼吸、光谱循环和横向波浪。"
        case .invalidPollingRate: "目标设备不支持所选回报率。"
        case .emptyProfile: "请至少选择一项要保存的设置。"
        case .unknownField: "档案含有此版本无法识别的字段，已停止载入。"
        case .stalePreview: "本地档案已有变化，请重新检查导入文件。"
        case .storageChanged: "磁盘上的档案已变化。请在本地档案中重新载入。"
        case .noBackup: "还没有备份。首次保存后会自动保留一个版本。"
        case .invalidBackup: "备份无法读取或未通过校验。请先在访达中检查或移走备份，原文件已保留。"
        case .incompatibleLibrary: "当前文件的版本或内容不兼容，无法用备份覆盖。"
        case .staleRecovery: "档案或备份已变化，请重新预览。"
        case let .unsupportedSchema(version): "不支持的档案格式版本 \(version)。"
        case .duplicateIdentifier: "档案中包含重复标识。"
        case .tooManyProfiles: "档案数量超过此版本的安全上限。"
        case .profileNotFound: "找不到所选档案。"
        case .profileDoesNotMatchDevice: "该档案不适用于当前设备或连接方式。"
        case .malformedSelection: "档案的已选状态与设备目标不一致。"
        case .profileChanged: "此预设已被修改，请关闭当前操作并重新打开。"
        case .fileTooLarge: "档案文件超过 1 MiB，未载入。"
        case .invalidImportFile: "请选择本机可读取的普通 JSON 文件。"
        case let .storage(message): message
        }
    }
}

public enum ProfileImportAction: Equatable, Sendable { case add, skip, copy }

public struct ProfileImportItem: Equatable, Sendable {
    public let profile: DeviceProfile
    public let action: ProfileImportAction
}

/// Bound to the library state and the exact decoded input used in the review.
/// Installation never reopens the path or lets a different library reuse this plan.
public struct ProfileImportPreview: Sendable {
    public let items: [ProfileImportItem]
    public let summary: ProfileImportSummary
    fileprivate let revision: UUID
    fileprivate let candidate: ProfileLibrary
}

/// Local-only profile library. It observes no HID input, performs no network
/// requests, and deliberately has no automatic device-apply path.
@MainActor
public final class ProfileService: ObservableObject {
    @Published public private(set) var profiles: [DeviceProfile] = []
    @Published public private(set) var selectedProfileIDs: [String: UUID] = [:]
    @Published public private(set) var lastError: String?
    public let storageURL: URL
    public var backupURL: URL { files.backup }
    private var files: ProfileFiles { ProfileFiles(primary: storageURL, manager: fileManager) }
    private(set) var loadID = UUID()
    @Published public private(set) var missingPrimary = false
    private var needsReload = false

    private var library = ProfileLibrary()
    private var revision = UUID()
    private var storedBytes: Data?
    private let fileManager: FileManager
    private var storageIsUsable = true
    public var canModify: Bool { storageIsUsable && !needsReload }

    public init(storageURL: URL? = nil, fileManager: FileManager = .default) {
        self.fileManager = fileManager
        self.storageURL = storageURL ?? Self.defaultStorageURL(fileManager: fileManager)
        try? reload()
    }

    public func profiles(for device: DeviceInfo) -> [DeviceProfile] {
        guard let target = ProfileDeviceTarget(device: device) else { return [] }
        return profiles.filter { $0.target == target }
    }

    public func selectedProfile(for device: DeviceInfo) -> DeviceProfile? {
        guard let target = ProfileDeviceTarget(device: device), let id = selectedProfileIDs[target.storageKey] else { return nil }
        return profiles.first { $0.id == id && $0.target == target }
    }

    @discardableResult
    public func save(name: String, for device: DeviceInfo, x: Int? = nil, y: Int? = nil,
                     brightnessPercent: Int? = nil, pollingHertz: Int? = nil, effect: HuntsmanEffect? = nil) throws -> DeviceProfile {
        guard let target = ProfileDeviceTarget(device: device) else { throw ProfileLibraryError.unsupportedTarget }
        let profile = try DeviceProfile(name: name, target: target, x: x, y: y,
                                        brightnessPercent: brightnessPercent, pollingHertz: pollingHertz, effect: effect)
        return try insert(profile, selectLocally: true)
    }

    /// An offline target value, never a claim about any connected device's state.
    @discardableResult
    public func create(name: String, target: ProfileDeviceTarget, x: Int? = nil, y: Int? = nil,
                       brightnessPercent: Int? = nil, pollingHertz: Int? = nil, effect: HuntsmanEffect? = nil) throws -> DeviceProfile {
        let profile = try DeviceProfile(name: name, target: target, x: x, y: y,
                                        brightnessPercent: brightnessPercent, pollingHertz: pollingHertz, effect: effect)
        return try insert(profile, selectLocally: false)
    }

    private func insert(_ profile: DeviceProfile, selectLocally: Bool) throws -> DeviceProfile {
        var candidate = library
        guard candidate.profiles.count < ProfileLibrary.maximumProfiles else { throw ProfileLibraryError.tooManyProfiles }
        candidate.profiles.append(profile)
        if selectLocally { candidate.selectedProfileIDs[profile.target.storageKey] = profile.id }
        try commit(candidate)
        return profile
    }

    @discardableResult
    public func update(_ profile: DeviceProfile, name: String, x: Int? = nil, y: Int? = nil,
                       brightnessPercent: Int? = nil, pollingHertz: Int? = nil, effect: HuntsmanEffect? = nil) throws -> DeviceProfile {
        let index = try currentIndex(for: profile)
        let updated = try DeviceProfile(id: profile.id, name: name, target: profile.target, x: x, y: y,
            brightnessPercent: brightnessPercent, pollingHertz: pollingHertz, effect: effect,
            createdAt: library.profiles[index].createdAt, updatedAt: Date())
        var candidate = library
        candidate.profiles[index] = updated
        try commit(candidate)
        return updated
    }

    @discardableResult
    public func duplicate(_ profile: DeviceProfile) throws -> DeviceProfile {
        _ = try currentIndex(for: profile)
        var suffix = " 副本"
        var number = 2
        let names = Set(library.profiles.map(\.name))
        while names.contains(String(profile.name.prefix(DeviceProfile.maximumNameLength - suffix.count)) + suffix) {
            suffix = " 副本 \(number)"
            number += 1
        }
        let name = String(profile.name.prefix(DeviceProfile.maximumNameLength - suffix.count)) + suffix
        return try create(name: name, target: profile.target, x: profile.x, y: profile.y,
                          brightnessPercent: profile.brightnessPercent, pollingHertz: profile.pollingHertz, effect: profile.effect)
    }

    private func currentIndex(for profile: DeviceProfile) throws -> Int {
        guard let index = library.profiles.firstIndex(where: { $0.id == profile.id }) else { throw ProfileLibraryError.profileNotFound }
        let current = library.profiles[index]
        guard current.hasSameContent(as: profile) else {
            throw ProfileLibraryError.profileChanged
        }
        return index
    }

    public func select(_ profile: DeviceProfile, for device: DeviceInfo) throws {
        guard profile.target.matches(device) else { throw ProfileLibraryError.profileDoesNotMatchDevice }
        _ = try currentIndex(for: profile)
        if selectedProfileIDs[profile.target.storageKey] == profile.id { return try checkStorage() }
        var candidate = library
        candidate.selectedProfileIDs[profile.target.storageKey] = profile.id
        try commit(candidate, contentChanged: false)
    }

    public func delete(_ profile: DeviceProfile) throws {
        var candidate = library
        _ = try currentIndex(for: profile)
        candidate.profiles.removeAll { $0.id == profile.id }
        candidate.selectedProfileIDs = candidate.selectedProfileIDs.filter { $0.value != profile.id }
        try commit(candidate)
    }

    public func exportData(for profiles: [DeviceProfile]) throws -> Data {
        try DeviceProfileExport(profiles: profiles).jsonData()
    }

    /// The item selected in the row menu is the only one the user chose to share.
    public func exportSingleProfile(_ profile: DeviceProfile) throws -> Data {
        try checkStorage()
        let index = try currentIndex(for: profile)
        return try exportData(for: [library.profiles[index]])
    }

    @discardableResult
    public func importData(_ data: Data) throws -> ProfileImportSummary {
        try importPreview(inspectImport(data))
    }

    @discardableResult
    public func importPreview(_ preview: ProfileImportPreview) throws -> ProfileImportSummary {
        guard preview.revision == revision else { throw ProfileLibraryError.stalePreview }
        if preview.summary.added > 0 { try commit(preview.candidate) }
        else { try checkStorage() }
        return preview.summary
    }

    /// Validation and conflict analysis only; neither files nor selection change.
    public func previewImport(_ data: Data) throws -> ProfileImportSummary {
        try inspectImport(data).summary
    }

    /// Read at most the configured limit + 1 byte, before decoding a user-selected file.
    public static func readImportFile(_ url: URL) throws -> Data {
        guard let data = try ProfileFiles.read(url) else { throw ProfileLibraryError.invalidImportFile }
        return data
    }

    public func inspectImport(_ data: Data) throws -> ProfileImportPreview {
        let imported = try DeviceProfileExport.decode(data)
        try checkStorage()
        var candidate = library
        var items = [ProfileImportItem]()
        var conflicts = 0
        for profile in imported.profiles {
            if candidate.profiles.contains(where: { $0.hasSameContent(as: profile) }) {
                items.append(.init(profile: profile, action: .skip))
                continue
            }
            guard candidate.profiles.count < ProfileLibrary.maximumProfiles else { throw ProfileLibraryError.tooManyProfiles }
            let conflict = candidate.profiles.contains(where: { $0.id == profile.id })
            if conflict { conflicts += 1 }
            items.append(.init(profile: profile, action: conflict ? .copy : .add))
            candidate.profiles.append(try DeviceProfile(id: conflict ? UUID() : profile.id,
                name: profile.name, target: profile.target, x: profile.x, y: profile.y,
                brightnessPercent: profile.brightnessPercent, pollingHertz: profile.pollingHertz, effect: profile.effect,
                createdAt: profile.createdAt, updatedAt: Date()))
        }
        let added = candidate.profiles.count - library.profiles.count
        if added > 0 {
            try ProfileLibrary.validate(profiles: candidate.profiles)
            _ = try ProfileLibrary.encodeDocument(candidate)
        }
        let summary = ProfileImportSummary(added: added, skipped: items.count - added, conflicts: conflicts)
        return ProfileImportPreview(items: items, summary: summary, revision: revision, candidate: candidate)
    }

    public func clearError() { lastError = nil }

    /// Reloading never writes either file. Even a byte-identical reload
    /// invalidates pending imports, recovery previews and hardware previews.
    public func reload() throws {
        loadID = UUID()
        revision = UUID()
        do {
            let bytes = try ProfileFiles.read(storageURL)
            let candidate = try bytes.map(ProfileFiles.decode) ?? ProfileLibrary()
            adopt(candidate, bytes: bytes)
        } catch {
            storageIsUsable = false
            needsReload = true
            let message: String
            if let failure = error as? ProfileLibraryError {
                message = failure.localizedDescription
            } else {
                message = "档案格式不完整，原文件已保留。请检查备份或修复后重新载入。"
            }
            lastError = message
            throw ProfileLibraryError.storage(message)
        }
    }

    public func previewRecovery() throws -> ProfileRecoveryPreview {
        try files.preview(revision: revision)
    }

    /// Returns the preserved original's location only when it was damaged.
    @discardableResult
    public func restore(_ preview: ProfileRecoveryPreview) throws -> URL? {
        guard preview.revision == revision else { throw ProfileLibraryError.staleRecovery }
        let savedOriginal = try files.restore(preview)
        loadID = UUID()
        adopt(preview.library, bytes: preview.backup)
        return savedOriginal
    }

    private func adopt(_ candidate: ProfileLibrary, bytes: Data?) {
        storedBytes = bytes
        library = candidate
        revision = UUID()
        storageIsUsable = true
        needsReload = false
        missingPrimary = bytes == nil && fileManager.fileExists(atPath: backupURL.path)
        profiles = library.profiles
        selectedProfileIDs = library.selectedProfileIDs
        lastError = nil
    }

    func checkStorage() throws {
        guard storageIsUsable else {
            throw ProfileLibraryError.storage("现有档案未通过校验，已保留原文件。请重新载入或检查备份。")
        }
        do {
            guard !needsReload, try ProfileFiles.read(storageURL) == storedBytes else {
                throw ProfileLibraryError.storageChanged
            }
        } catch {
            needsReload = true
            lastError = error.localizedDescription
            throw error
        }
    }

    private func commit(_ candidate: ProfileLibrary, contentChanged: Bool = true) throws {
        do {
            try ProfileLibrary.validate(profiles: candidate.profiles)
            let data = try ProfileLibrary.encodeDocument(candidate)
            try checkStorage()
            try files.save(data, replacing: storedBytes, contentChanged: contentChanged)
            adopt(candidate, bytes: data)
        } catch {
            let wrapped = error as? ProfileLibraryError ?? .storage(error.localizedDescription)
            if wrapped == .storageChanged { needsReload = true }
            lastError = wrapped.localizedDescription
            throw wrapped
        }
    }

    private static func defaultStorageURL(fileManager: FileManager) -> URL {
        let directory = (try? fileManager.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                              appropriateFor: nil, create: false))
            ?? fileManager.urls(for: .libraryDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: "/tmp", isDirectory: true)
        return directory.appendingPathComponent("RazerLite", isDirectory: true).appendingPathComponent("profiles.json")
    }
}
