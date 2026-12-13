import Foundation

/// Local JSON has a model target. Only an explicit preview binds it to one live connection.
public struct ProfileDestination: Hashable, Sendable {
    public let device: DeviceInfo
    let connection: UUID
    public func hash(into hasher: inout Hasher) {
        hasher.combine(device.id)
        hasher.combine(connection)
    }
}

extension ProfileDeviceTarget {
    func canPreview(on device: DeviceInfo) -> Bool {
        switch kind {
        case .viperV4ProDPI: ReviewedUSBRoute.matches(device, route: .viperV4)
        case .reclusaMini65USB: ReviewedUSBRoute.matches(device, route: .reclusaReceiver)
        }
    }
}

public enum ProfileSetting: Hashable, Sendable {
    case dpi(x: Int, y: Int)
    case brightness(Int)
    case polling(Int)

    public var title: String {
        switch self {
        case .dpi: "当前档 DPI"
        case .brightness: "键盘亮度"
        case .polling: "回报率"
        }
    }

    public var value: String {
        switch self {
        case let .dpi(x, y): x == y ? "\(x) DPI" : "\(x) / \(y) DPI"
        case let .brightness(percent): "\(percent)%"
        case let .polling(rate): "\(rate) Hz"
        }
    }
}

extension DeviceProfile {
    public var settings: [ProfileSetting] {
        var items: [ProfileSetting] = []
        if let x, let y { items.append(.dpi(x: x, y: y)) }
        if let brightnessPercent { items.append(.brightness(brightnessPercent)) }
        if let pollingHertz { items.append(.polling(pollingHertz)) }
        return items
    }

    public var settingsTitle: String {
        settings.map { item in
            if case .brightness = item { return "亮度 " + item.value }
            return item.value
        }.joined(separator: " · ")
    }
}

/// Validated readings for this connection only. Missing values are never substituted.
public struct ProfileReadings: Equatable, Sendable {
    public let dpi: MouseDPIState?
    public let brightnessPercent: Int?
    public let pollingHertz: Int?
    public let target: ProfileDeviceTarget

    public func current(for setting: ProfileSetting) -> ProfileSetting? {
        switch setting {
        case .dpi: dpi.map { .dpi(x: $0.current.x, y: $0.current.y) }
        case .brightness: brightnessPercent.map { .brightness($0) }
        case .polling: pollingHertz.map { .polling($0) }
        }
    }

    /// Device-reported values outside the editable range stay visible, but cannot become a target.
    public var editableDPI: MouseDPIStage? {
        guard let stage = dpi?.current else { return nil }
        return ViperDPIInput(x: stage.x, y: stage.y).target
    }

    public var editableRate: Int? { pollingHertz.flatMap { target.supportedRates.contains($0) ? $0 : nil } }
    public var canSave: Bool { editableDPI != nil || brightnessPercent != nil || editableRate != nil }
}

extension DeviceManager {
    public func profileReadings(at destination: ProfileDestination) -> ProfileReadings? {
        let device = destination.device
        guard profileDestination(for: device) == destination,
              let model = ProfileDeviceTarget(device: device),
              let interface = PollingRateControlService.controlInterface(in: device) else { return nil }
        let mouse = mouseReadouts[device.id]
        let lighting = keyboardBrightnessReadouts[device.id]
        let polling = pollingReadouts[device.id]
        let fields = profileFields(for: device.id)
        let dpi = fields.contains(.dpi) && model == .viperV4ProDPI && mouse?.interfaceID == interface.id &&
            mouse?.issues.contains(where: { $0.field == "dpi" || $0.field == "interface" }) == false ? mouse?.dpi : nil
        let percent = fields.contains(.brightness) && model == .reclusaMini65USB && lighting?.interfaceID == interface.id &&
            lighting?.hasValue == true ? lighting?.percent : nil
        let rate = fields.contains(.polling) && polling?.interfaceID == interface.id && polling?.issue == nil ? polling?.configuredHertz : nil
        return ProfileReadings(dpi: dpi, brightnessPercent: percent, pollingHertz: rate, target: model)
    }

    /// Opening a settings page is not a retry. A previous attempt (even one
    /// that was cancelled) must wait for an explicit action on that field.
    public func loadMissingSettings(at destination: ProfileDestination) async {
        await readSettings(at: destination, onlyMissing: true)
    }

    public func refreshProfileReadings(at destination: ProfileDestination) async {
        await readSettings(at: destination, onlyMissing: false)
    }

    private func readSettings(at destination: ProfileDestination, onlyMissing: Bool) async {
        let device = destination.device
        guard !Task.isCancelled, profileDestination(for: device) == destination,
              let model = ProfileDeviceTarget(device: device) else { return }
        if onlyMissing {
            guard await waitUntilAvailable(for: device.id) else { return }
        }
        guard !Task.isCancelled, profileDestination(for: device) == destination, !isDeviceBusy(device.id) else { return }
        let first = model == .viperV4ProDPI ? "dpi" : "brightness"
        let assessment = adapterAssessment(for: device)
        let state = assessment.capability(first)?.session.state
        if onlyMissing {
            // Merely changing pages after an unanswered query should not send more GETs.
            guard state == .notRead || state == .succeeded,
                  !assessment.hasReceiverTimeout else { return }
        }
        if !onlyMissing || state == .notRead {
            switch model.kind {
            case .viperV4ProDPI: guard await queryMouseDPI(for: device.id) else { return }
            case .reclusaMini65USB: guard await queryKeyboardBrightness(for: device.id) else { return }
            }
        }
        guard !Task.isCancelled, !isDeviceBusy(device.id),
              let values = profileReadings(at: destination),
              model == .viperV4ProDPI ? values.dpi != nil : values.brightnessPercent != nil,
              !onlyMissing || adapterAssessment(for: device).capability("polling")?.session.state == .notRead else { return }
        await readPollingRate(for: device.id)
    }
}

extension ProfileService {
    /// Binds a preview to the exact data the user chose. Selection is local and sends no device query.
    public func preview(_ profile: DeviceProfile, at destination: ProfileDestination,
                        manager: DeviceManager) throws -> DeviceProfilePreview {
        let device = destination.device
        guard manager.profileDestination(for: device) == destination, !manager.isDeviceBusy(device.id),
              profile.target.matches(device) else { throw ProfileLibraryError.profileDoesNotMatchDevice }
        guard profiles.contains(profile) else { throw ProfileLibraryError.profileChanged }
        try select(profile, for: device)
        return DeviceProfilePreview(profile: profile, destination: destination, loadID: loadID)
    }

    @discardableResult
    public func saveReadings(_ readings: ProfileReadings, name: String, at destination: ProfileDestination,
                             manager: DeviceManager) throws -> DeviceProfile {
        let device = destination.device
        guard !manager.isDeviceBusy(device.id), manager.profileReadings(at: destination) == readings else {
            throw ProfileLibraryError.profileDoesNotMatchDevice
        }
        return try save(name: name, for: device, x: readings.editableDPI?.x, y: readings.editableDPI?.y,
                        brightnessPercent: readings.brightnessPercent, pollingHertz: readings.editableRate)
    }
}

public struct DeviceProfilePreview: Identifiable, Equatable, Sendable {
    public let id = UUID()
    public let profile: DeviceProfile
    public let destination: ProfileDestination
    let loadID: UUID

    @MainActor public func isCurrent(in manager: DeviceManager, profiles: ProfileService) -> Bool {
        profiles.canModify && profiles.loadID == loadID &&
            manager.profileDestination(for: destination.device) == destination &&
            profiles.selectedProfile(for: destination.device) == profile
    }
}
