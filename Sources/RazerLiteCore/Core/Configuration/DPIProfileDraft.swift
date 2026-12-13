import Foundation

/// A transient request to replace editor text. Never persisted or used as a write permit.
public struct DPIProfileLoadRequest: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let profile: MouseDPIProfile

    public init(profile: MouseDPIProfile, id: UUID = UUID()) {
        self.id = id
        self.profile = profile
    }
}

/// Keeps ordinary view updates separate from the user's explicit "load" action.
public struct DPIProfileDraft: Sendable {
    private enum Source: Sendable { case device, profile, manual }
    private var source = Source.device
    public var input = ViperDPIInput() {
        didSet {
            if oldValue != input { source = .manual }
        }
    }
    public private(set) var baseline: MouseDPIState?
    public private(set) var loadedProfileID: UUID?
    private var handledLoadRequestID: UUID?

    public init() {}

    /// A missing reading can be transient while a read or write is in flight.
    /// Retain the text, but only offer changes against a matching live snapshot.
    public mutating func synchronizeDevice(_ latest: MouseDPIState?) {
        guard let latest else { return }
        switch source {
        case .device:
            loadCurrent(latest)
        case .profile:
            baseline = latest
        case .manual:
            if let baseline {
                guard baseline.activeStage == latest.activeStage else { return }
                if baseline.current != latest.current {
                    guard input.matches(latest.current) else { return }
                    // The edited values have reached this stage. Follow future switches again.
                    source = .device
                }
            }
            baseline = latest
        }
    }

    public mutating func loadCurrent(_ state: MouseDPIState) {
        baseline = state
        input = ViperDPIInput(x: state.current.x, y: state.current.y)
        source = .device
    }

    /// Explicitly keep a manual draft when the active stage or its values changed.
    public mutating func keepInput(for state: MouseDPIState) {
        baseline = state
    }

    public func change(for latest: MouseDPIState?) -> MouseDPIStageChange? {
        guard let latest, latest == baseline, !input.matches(latest.current),
              let target = input.target else { return nil }
        return .init(stage: latest.activeStage, x: target.x, y: target.y)
    }

    public func isVerified(_ result: MouseDPIWriteResult?, for latest: MouseDPIState?) -> Bool {
        guard let latest, latest == baseline, input.matches(latest.current) else { return false }
        return result?.outcome == .verified && result?.readback == latest
    }

    public mutating func synchronize(profile: MouseDPIProfile?, request: DPIProfileLoadRequest? = nil, isBusy: Bool) {
        if let request {
            guard request.id != handledLoadRequestID else { return }
            // Consume rejected requests too; finishing a device operation must
            // never replay an earlier attempt to replace its draft.
            handledLoadRequestID = request.id
            guard !isBusy, let profile, profile == request.profile else { return }
            load(profile)
            return
        }
        guard !isBusy, let profile, loadedProfileID != profile.id else { return }
        load(profile)
    }

    public mutating func reload(_ profile: MouseDPIProfile, isBusy: Bool) {
        guard !isBusy else { return }
        load(profile)
    }

    private mutating func load(_ profile: MouseDPIProfile) {
        guard profile.target == .viperV4ProDPI, let x = profile.x, let y = profile.y else { return }
        input = ViperDPIInput(x: x, y: y)
        source = .profile
        loadedProfileID = profile.id
    }
}
