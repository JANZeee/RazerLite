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
        case .huntsmanSignatureUSB: HuntsmanLightingAdapter.controlInterface(in: device) != nil
        }
    }
}

public enum ProfileSetting: Hashable, Sendable {
    case dpi(x: Int, y: Int)
    case brightness(Int)
    case effect(HuntsmanEffect)
    case polling(Int)

    public var title: String {
        switch self {
        case .dpi: "当前档 DPI"
        case .brightness: "键盘亮度"
        case .effect: "背光灯效"
        case .polling: "回报率"
        }
    }

    public var value: String {
        switch self {
        case let .dpi(x, y): x == y ? "\(x) DPI" : "\(x) / \(y) DPI"
        case let .brightness(percent): "\(percent)%"
        case let .effect(value): value.description
        case let .polling(rate): "\(rate) Hz"
        }
    }
}

extension DeviceProfile {
    public var settings: [ProfileSetting] {
        var items: [ProfileSetting] = []
        if let x, let y { items.append(.dpi(x: x, y: y)) }
        if let brightnessPercent { items.append(.brightness(brightnessPercent)) }
        if let effect { items.append(.effect(effect)) }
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
    // Distinguish identical values read from different attachments when saving.
    let connection: UUID
    let brightnessReading: KeyboardBrightnessReading?
    // Keep the original response: unknown effects may be displayed, never saved
    // as a known preset. The capability list belongs to this exact observation.
    let effectReading: HuntsmanEffectReading?
    /// The separate lighting panel can still show the previous observation.
    /// It may not be compared, saved or reviewed as part of this capture.
    public let previousEffectDate: Date?
    public var effect: HuntsmanEffect? { effectReading?.effect }
    public var editableEffect: HuntsmanEffect? { effectReading?.canReview == true ? effect : nil }
    public var editableBrightness: Int? {
        guard let brightnessPercent, target.brightnessRange?.contains(brightnessPercent) == true else { return nil }
        return brightnessPercent
    }

    public func acceptsEffect(_ value: HuntsmanEffect) -> Bool {
        effectReading?.canReview == true && value.reviewed && effectReading?.supported?.contains(value.id) == true
    }

    public func current(for setting: ProfileSetting) -> ProfileSetting? {
        switch setting {
        case .dpi: dpi.map { .dpi(x: $0.current.x, y: $0.current.y) }
        case .brightness: brightnessPercent.map { .brightness($0) }
        case .effect: effect.map { .effect($0) }
        case .polling: pollingHertz.map { .polling($0) }
        }
    }

    /// Device-reported values outside the editable range stay visible, but cannot become a target.
    public var editableDPI: MouseDPIStage? {
        guard let stage = dpi?.current else { return nil }
        return ViperDPIInput(x: stage.x, y: stage.y).target
    }

    public var editableRate: Int? { pollingHertz.flatMap { target.supportedRates.contains($0) ? $0 : nil } }
    public var canSave: Bool { editableDPI != nil || editableBrightness != nil || editableRate != nil || editableEffect != nil }
}

extension DeviceManager {
    public func profileReadings(at destination: ProfileDestination) -> ProfileReadings? {
        let device = destination.device
        guard profileDestination(for: device) == destination,
              let model = ProfileDeviceTarget(device: device) else { return nil }
        let fields = profileFields(for: device.id)
        if model == .huntsmanSignatureUSB {
            let brightness = fields.contains(.brightness) ? huntsmanBrightnessTarget(for: device)?.reading : nil
            let lighting = huntsmanEffectReadouts[device.id].flatMap { reading in
                reading.matches(device) && reading.hasValue ? reading : nil
            }
            return ProfileReadings(dpi: nil, brightnessPercent: brightness?.percent, pollingHertz: nil,
                                   target: model, connection: destination.connection, brightnessReading: brightness,
                                   effectReading: fields.contains(.effect) ? lighting : nil,
                                   previousEffectDate: fields.contains(.effect) ? nil : lighting?.readAt)
        }
        guard let interface = PollingRateControlService.controlInterface(in: device) else { return nil }
        let mouse = mouseReadouts[device.id]
        let lighting = keyboardBrightnessReadouts[device.id]
        let polling = pollingReadouts[device.id]
        let dpi = fields.contains(.dpi) && model == .viperV4ProDPI && mouse?.interfaceID == interface.id &&
            mouse?.issues.contains(where: { $0.field == "dpi" || $0.field == "interface" }) == false ? mouse?.dpi : nil
        let percent = fields.contains(.brightness) && model == .reclusaMini65USB && lighting?.interfaceID == interface.id &&
            lighting?.hasValue == true ? lighting?.percent : nil
        let rate = fields.contains(.polling) && polling?.interfaceID == interface.id && polling?.issue == nil ? polling?.configuredHertz : nil
        return ProfileReadings(dpi: dpi, brightnessPercent: percent, pollingHertz: rate, target: model,
                               connection: destination.connection, brightnessReading: percent == nil ? nil : lighting,
                               effectReading: nil, previousEffectDate: nil)
    }

    /// Opening a settings page is not a retry. A previous attempt (even one
    /// that was cancelled) must wait for an explicit action on that field.
    public func loadMissingSettings(at destination: ProfileDestination) async {
        await readSettings(at: destination, onlyMissing: true)
    }

    public func refreshProfileReadings(at destination: ProfileDestination) async {
        await readSettings(at: destination, onlyMissing: false)
    }

    /// The combined button is for a fresh lighting page only. Never replace a
    /// reading (or a local draft based on one) that appeared after this click.
    public func canReadInitialLighting(at destination: ProfileDestination) -> Bool {
        let device = destination.device
        return huntsmanConnection(for: device) == destination.connection
            && keyboardBrightnessReadouts[device.id] == nil && huntsmanEffectReadouts[device.id] == nil
            && brightnessWriteResults[device.id] == nil && effectWriteResults[device.id] == nil
    }

    public func readInitialLighting(at destination: ProfileDestination) async {
        guard canReadInitialLighting(at: destination) else { return }
        await refreshProfileReadings(at: destination)
    }

    /// A comparison row can request its own baseline without touching the other setting.
    public func refreshLightingProfileField(_ setting: ProfileSetting, at destination: ProfileDestination) async {
        let device = destination.device
        guard !Task.isCancelled, profileDestination(for: device) == destination,
              huntsmanConnection(for: device) == destination.connection, !isDeviceBusy(device.id) else { return }
        switch setting {
        case .brightness: await readKeyboardBrightness(for: device.id)
        case .effect: await readHuntsmanEffect(for: device, connection: destination.connection)
        default: return
        }
    }

    private func readSettings(at destination: ProfileDestination, onlyMissing: Bool) async {
        let device = destination.device
        guard !Task.isCancelled, profileDestination(for: device) == destination,
              let model = ProfileDeviceTarget(device: device) else { return }
        // No implicit reads on wired Huntsman. Explicit capture stops at the first failure.
        if model == .huntsmanSignatureUSB {
            guard !onlyMissing, !isDeviceBusy(device.id), await queryKeyboardBrightness(for: device.id, capturingLighting: true),
                  !Task.isCancelled, profileDestination(for: device) == destination else { return }
            await readHuntsmanEffect(for: device, connection: destination.connection)
            return
        }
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
            case .huntsmanSignatureUSB: return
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
                        brightnessPercent: readings.editableBrightness, pollingHertz: readings.editableRate, effect: readings.editableEffect)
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
