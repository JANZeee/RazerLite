import Foundation

enum DeviceOperation: Sendable {
    case huntsmanEffect, viperButtons, effectApply
    case mouse, mouseDPI, battery, polling, charging, keyboardBattery, keyboardCharging, systemBattery, dpiPrepare, dpiApply, pollingPrepare, pollingApply, keyboardBrightness, brightnessPrepare, brightnessApply

    var fields: Set<String> {
        switch self {
        case .huntsmanEffect: ["effect"]
        case .viperButtons: ["sideButtons"]
        case .mouse: ["battery", "dpi", "stages"]
        case .mouseDPI: ["dpi", "stages"]
        case .polling: ["polling"]
        case .keyboardBrightness: ["brightness"]
        case .charging, .keyboardCharging: ["charging"]
        case .battery, .keyboardBattery, .systemBattery: ["battery"]
        case .effectApply, .dpiPrepare, .dpiApply, .pollingPrepare, .pollingApply, .brightnessPrepare, .brightnessApply: []
        }
    }

    var profileField: ProfileField? {
        switch self {
        case .mouse, .mouseDPI, .dpiPrepare, .dpiApply: .dpi
        case .keyboardBrightness, .brightnessPrepare, .brightnessApply: .brightness
        case .huntsmanEffect, .effectApply: .effect
        case .polling, .pollingPrepare, .pollingApply: .polling
        default: nil
        }
    }
}

enum ProfileField: Hashable { case dpi, brightness, effect, polling }

struct DeviceOperationTicket: Sendable {
    let id = UUID()
    let deviceID: String
    let generation: UUID
    let connection: UUID
    let operation: DeviceOperation
    let readScope = HIDReadScope()
}

/// Owns logical session validity separately from an operation's physical lifetime.
/// Invalidating a session never releases its reservation: synchronous IOKit work may still be running.
@MainActor
final class DeviceOperationCoordinator {
    private enum Route {
        case hid(HIDInterface)
        case snapshot(DeviceInfo)

        func matches(_ other: Route) -> Bool {
            switch (self, other) {
            case let (.hid(lhs), .hid(rhs)): lhs.matchesSession(rhs)
            case let (.snapshot(lhs), .snapshot(rhs)): lhs == rhs
            default: false
            }
        }
    }
    private struct Session {
        let generation = UUID()
        // A more recent user operation supersedes any queued batch action.
        var revision = UUID()
        let route: Route
        var device: DeviceInfo
        var connection = UUID()
        var profileFields: Set<ProfileField> = []
    }
    private struct Reservation {
        let ticket: DeviceOperationTicket
        var cancelled = false
    }
    private var sessions: [String: Session] = [:]
    private var reservations: [String: Reservation] = [:]
    var hasReservations: Bool { !reservations.isEmpty }
    func revision(for deviceID: String) -> UUID? { sessions[deviceID]?.revision }
    func generation(for deviceID: String) -> UUID? { sessions[deviceID]?.generation }
    func connection(for device: DeviceInfo) -> UUID? {
        guard let session = sessions[device.id], session.device == device else { return nil }
        return session.connection
    }
    func profileFields(for id: String) -> Set<ProfileField> { sessions[id]?.profileFields ?? [] }

    /// A new multi-field capture cannot inherit a value if it stops before that field.
    func invalidateProfileField(_ field: ProfileField, for ticket: DeviceOperationTicket) {
        guard isCurrent(ticket), sessions[ticket.deviceID]?.connection == ticket.connection else { return }
        sessions[ticket.deviceID]?.profileFields.remove(field)
    }

    /// Returns IDs whose session changed, so callers can discard cached values too.
    @discardableResult
    func reconcile(_ devices: [DeviceInfo]) -> Set<String> {
        var next: [String: Session] = [:]
        for device in devices {
            let route: Route
            if let interface = ViperV4Adapter.controlInterface(in: device)
                ?? BlackWidowLowProfileAdapter.controlInterface(in: device)
                ?? ReclusaLightingAdapter.controlInterface(in: device) {
                route = .hid(interface)
            } else if HuntsmanLightingAdapter.controlInterface(in: device) != nil || SystemBatteryService.canRead(device) {
                // Any sibling change invalidates a topology-bound query.
                route = .snapshot(device)
            } else { continue }
            if var old = sessions[device.id], old.route.matches(route) {
                // Even a temporary sibling change must revoke an old profile destination.
                if old.device != device {
                    if let ticket = reservations[device.id]?.ticket, ticket.operation == .viperButtons { ticket.readScope.cancel() }
                    old.device = device
                    old.connection = UUID()
                    old.profileFields.removeAll()
                }
                next[device.id] = old
            } else { next[device.id] = Session(route: route, device: device) }
        }
        let changed = Set(sessions.keys).union(next.keys).filter { sessions[$0]?.generation != next[$0]?.generation }
        for id in changed { reservations[id]?.ticket.readScope.cancel() }
        sessions = next
        return Set(changed)
    }

    func invalidateSessions() {
        for reservation in reservations.values { reservation.ticket.readScope.cancel() }
        sessions.removeAll()
    }

    func begin(_ operation: DeviceOperation, for deviceID: String) -> DeviceOperationTicket? {
        guard reservations[deviceID] == nil, let session = sessions[deviceID] else { return nil }
        let ticket = DeviceOperationTicket(deviceID: deviceID, generation: session.generation,
                                           connection: session.connection, operation: operation)
        sessions[deviceID]?.revision = ticket.id
        reservations[deviceID] = Reservation(ticket: ticket)
        return ticket
    }

    func isCurrent(_ ticket: DeviceOperationTicket) -> Bool {
        guard let reservation = reservations[ticket.deviceID] else { return false }
        // Preparation and application are scoped to the complete connection.
        if ticket.operation.fields.isEmpty || ticket.operation == .viperButtons, sessions[ticket.deviceID]?.connection != ticket.connection { return false }
        return reservation.ticket.id == ticket.id && !reservation.cancelled
            && sessions[ticket.deviceID]?.generation == ticket.generation
    }

    func cancel(_ ticket: DeviceOperationTicket) {
        guard reservations[ticket.deviceID]?.ticket.id == ticket.id else { return }
        ticket.readScope.cancel()
        reservations[ticket.deviceID]?.cancelled = true
    }

    func cancelActive(for deviceID: String) {
        guard let ticket = reservations[deviceID]?.ticket else { return }
        cancel(ticket)
    }

    /// Call only once the service has actually returned, including discarded responses.
    func finish(_ ticket: DeviceOperationTicket) {
        guard reservations[ticket.deviceID]?.ticket.id == ticket.id else { return }
        // A partial topology change can leave the same readable HID control endpoint.
        // Require a new sample before values from it may be captured in a profile.
        if let field = ticket.operation.profileField, isCurrent(ticket),
           sessions[ticket.deviceID]?.connection == ticket.connection {
            sessions[ticket.deviceID]?.profileFields.insert(field)
        }
        ticket.readScope.cancel()
        reservations.removeValue(forKey: ticket.deviceID)
    }

    func isBusy(_ deviceID: String) -> Bool { reservations[deviceID] != nil }
    func isDraining(_ deviceID: String) -> Bool {
        reservations[deviceID].map { !isCurrent($0.ticket) } ?? false
    }
    func activeOperation(for deviceID: String) -> DeviceOperation? {
        guard let reservation = reservations[deviceID], isCurrent(reservation.ticket) else { return nil }
        return reservation.ticket.operation
    }
}
