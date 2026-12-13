import Foundation
import Testing
@testable import RazerLiteCore

/// Let the test change the connection between a request and its reply. Like an
/// already submitted synchronous transfer, the fake still returns after cancellation.
@MainActor private final class ManualConfigurationReader: HuntsmanEffectReadingService, ViperSideButtonReadingService {
    private(set) var calls: [String] = []
    var beforeReply: (@MainActor () async -> Void)?
    var failure: MouseReadIssue?
    var replyDevice: DeviceInfo?

    private func receive(_ field: String) async {
        calls.append(field)
        let action = beforeReply
        beforeReply = nil
        await action?()
    }

    func read(_ device: DeviceInfo) async -> HuntsmanEffectReading {
        await receive("effect")
        let source = replyDevice ?? device
        return .init(deviceID: source.id, interfaceID: HuntsmanLightingAdapter.controlInterface(in: source)?.id,
            readAt: .now, profileID: 1, regionID: 5, regionFormat: 3, supported: [1, 2, 4],
            effect: failure == nil ? .init(id: 1, flags: 0, rate: 0, colors: [.init(red: 0, green: 170, blue: 255)]) : nil,
            issue: failure)
    }

    func read(_ device: DeviceInfo) async -> ViperSideButtonReading {
        await receive("sideButtons")
        return .init(replyDevice ?? device, side4: .rear, side5: failure == nil ? .front : nil, issue: failure)
    }
}

@MainActor struct ManualConfigurationReadTests {
    private enum Query: String, CaseIterable {
        case effect, sideButtons

        var device: DeviceInfo {
            switch self {
            case .effect: HuntsmanBrightnessFixtures().device()
            case .sideButtons: ViperSideButtonFixtures().device()
            }
        }
        var value: String { self == .effect ? "常亮 · #00AAFF" : "4 后退 · 5 前进" }

        @MainActor func read(_ manager: DeviceManager, connection: UUID) async {
            switch self {
            case .effect: await manager.readHuntsmanEffect(for: device, connection: connection)
            case .sideButtons: await manager.readViperSideButtons(for: device, connection: connection)
            }
        }
    }

    private func snapshot(_ manager: DeviceManager) throws -> DiagnosticSnapshot {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(DiagnosticSnapshot.self, from: manager.snapshotData())
    }

    @Test func discoveryAndRefreshStayIdleUntilExplicitReadThenExportOnlyThatField() async throws {
        for query in Query.allCases {
            let device = query.device
            let discovery = BatchTestDiscovery(device.interfaces)
            let reader = ManualConfigurationReader()
            let manager = DeviceManager(discovery: discovery, effectReader: reader, sideButtonReader: reader)
            #expect(manager.manualReadConnection(for: device) == nil)
            manager.start()
            defer { manager.stop() }
            let connection = try #require(manager.manualReadConnection(for: device))
            manager.refresh()
            #expect(manager.manualReadConnection(for: device) == connection)
            await query.read(manager, connection: UUID())
            switch query {
            case .effect: await manager.readViperSideButtons(for: device, connection: connection)
            case .sideButtons: await manager.readHuntsmanEffect(for: device, connection: connection)
            }
            let initial = try snapshot(manager)
            #expect(reader.calls.isEmpty && initial.mode.hasPrefix("discovery-only"))
            #expect(initial.huntsmanEffectReadouts == nil && initial.viperSideButtonReadouts == nil)
            #expect(initial.readSummaries[device.id]?.state == .discovered)
            #expect(manager.adapterAssessment(for: device).capability(query.rawValue)?.session.state == .notRead)

            reader.beforeReply = {
                #expect(manager.readSummary(for: device.id).state == .reading)
                #expect(manager.capabilityActivity(for: device.id).reading == [query.rawValue])
                await query.read(manager, connection: connection)
            }
            await query.read(manager, connection: connection)
            manager.refresh()
            #expect(reader.calls == [query.rawValue])
            let current = try snapshot(manager)
            #expect(current.mode.hasPrefix("manual-status-queries"))
            #expect(current.readSummaries[device.id]?.state == .deviceResponse)
            #expect(current.readSummaries[device.id]?.lastResultAt != nil)
            let session = try #require(current.adapterAssessments?[device.id]?.capability(query.rawValue)?.session)
            #expect(session.state == .succeeded && session.value == query.value)
            #expect(manager.capabilityActivity(for: device.id).previousReadings[query.rawValue]?.value == query.value)
            switch query {
            case .effect:
                let result = try #require(current.huntsmanEffectReadouts?[device.id])
                #expect(result.matches(device) && result.supported == [1, 2, 4] && result.effect?.description == query.value)
                #expect(current.viperSideButtonReadouts == nil)
            case .sideButtons:
                let result = try #require(current.viperSideButtonReadouts?[device.id])
                #expect(result.matches(device) && result.summary == query.value)
                #expect(current.huntsmanEffectReadouts == nil)
            }
        }
    }

    @Test func failedRetryShowsOnlyHistoricalValueUntilDisconnect() async throws {
        for query in Query.allCases {
            let device = query.device
            let discovery = BatchTestDiscovery(device.interfaces)
            let reader = ManualConfigurationReader()
            let manager = DeviceManager(discovery: discovery, effectReader: reader, sideButtonReader: reader)
            manager.start()
            defer { manager.stop() }
            let connection = try #require(manager.manualReadConnection(for: device))
            await query.read(manager, connection: connection)
            reader.failure = .init(field: query.rawValue, message: "模拟超时", kind: .timeout)
            await query.read(manager, connection: connection)
            let session = try #require(manager.adapterAssessment(for: device).capability(query.rawValue)?.session)
            #expect(session.state == .failed && session.failureKind == .timeout && session.value == nil)
            #expect(session.previous?.value == query.value)
            #expect(manager.readSummary(for: device.id).state == .unconfirmed)
            discovery.interfaces = []
            discovery.refresh()
            #expect(manager.manualReadConnection(for: device) == nil)
            #expect(manager.huntsmanEffectReadouts.isEmpty && manager.viperSideButtonReadouts.isEmpty)
            discovery.interfaces = device.interfaces
            discovery.refresh()
            let next = try #require(manager.manualReadConnection(for: device))
            #expect(next != connection)
            await query.read(manager, connection: connection)
            #expect(reader.calls.count == 2)
            #expect(manager.readSummary(for: device.id).state == .discovered)
            #expect(manager.adapterAssessment(for: device).capability(query.rawValue)?.session.previous == nil)
        }
    }

    @Test func lateRepliesCannotCrossReconnectSleepOrRestart() async throws {
        enum Event: CaseIterable { case reconnect, sleep, restart }
        for query in Query.allCases {
            for event in Event.allCases {
                let device = query.device
                let discovery = BatchTestDiscovery(device.interfaces)
                let reader = ManualConfigurationReader()
                let manager = DeviceManager(discovery: discovery, effectReader: reader, sideButtonReader: reader)
                manager.start()
                defer { manager.stop() }
                let old = try #require(manager.manualReadConnection(for: device))
                reader.beforeReply = {
                    switch event {
                    case .reconnect:
                        discovery.interfaces = []
                        discovery.refresh()
                        discovery.interfaces = device.interfaces
                        discovery.refresh()
                    case .sleep:
                        manager.suspend()
                        #expect(manager.manualReadConnection(for: device) == nil)
                        #expect(manager.readSummary(for: device.id).state == .suspended)
                        manager.resume()
                    case .restart:
                        manager.stop()
                        manager.start()
                    }
                    #expect(manager.readSummary(for: device.id).state == .waiting)
                    #expect(throws: CancellationError.self) { try HIDReadScope.current?.checkCancellation() }
                    if let next = manager.manualReadConnection(for: device) { await query.read(manager, connection: next) }
                }
                await query.read(manager, connection: old)
                let next = try #require(manager.manualReadConnection(for: device))
                #expect(next != old)
                await query.read(manager, connection: old)
                #expect(reader.calls == [query.rawValue] && manager.drainingOperationIDs.isEmpty)
                let clean = try snapshot(manager)
                #expect(clean.huntsmanEffectReadouts == nil && clean.viperSideButtonReadouts == nil)
                #expect(clean.readSummaries[device.id]?.state == .discovered)
                await query.read(manager, connection: next)
                #expect(manager.readSummary(for: device.id).state == .deviceResponse)
                manager.suspend()
                manager.resume()
                #expect(manager.huntsmanEffectReadouts.isEmpty && manager.viperSideButtonReadouts.isEmpty)
                #expect(manager.capabilityActivity(for: device.id).previousReadings.isEmpty && reader.calls.count == 2)
            }
        }
    }

    @Test func replacingOnlyViperSiblingRevokesCacheHistoryAndInflightResponse() async throws {
        let fixture = ViperSideButtonFixtures()
        let device = fixture.device()
        let changed = try fixture.changed(0, ["id": 999])
        #expect(changed.id == device.id && ViperSideButtonReadService.canRead(changed))
        #expect(ViperSideButtonReadService.controlInterface(in: changed) == ViperSideButtonReadService.controlInterface(in: device))
        let discovery = BatchTestDiscovery(device.interfaces)
        let reader = ManualConfigurationReader()
        let manager = DeviceManager(discovery: discovery, effectReader: reader, sideButtonReader: reader)
        manager.start()
        defer { manager.stop() }
        let initial = try #require(manager.manualReadConnection(for: device))
        await manager.readViperSideButtons(for: device, connection: initial)
        let cached = try #require(manager.viperSideButtonReadouts[device.id])
        discovery.interfaces = changed.interfaces
        discovery.refresh()
        let replaced = try #require(manager.manualReadConnection(for: changed))
        #expect(replaced != initial && manager.manualReadConnection(for: device) == nil)
        #expect(manager.viperSideButtonReadouts.isEmpty && manager.capabilityActivity(for: device.id).previousReadings.isEmpty)
        let stale = DiagnosticSnapshot(interfaces: changed.interfaces, viperSideButtonReadouts: [device.id: cached])
        #expect(stale.viperSideButtonReadouts == nil && stale.readSummaries[device.id]?.state == .discovered)
        reader.beforeReply = {
            // The changed sibling reappears with the same ID before the pending GET completes.
            discovery.interfaces = device.interfaces
            discovery.refresh()
            discovery.interfaces = changed.interfaces
            discovery.refresh()
            #expect(manager.readSummary(for: device.id).state == .waiting)
            #expect(throws: CancellationError.self) { try HIDReadScope.current?.checkCancellation() }
        }
        await manager.readViperSideButtons(for: changed, connection: replaced)
        await manager.readViperSideButtons(for: changed, connection: replaced)
        #expect(reader.calls.count == 2 && manager.viperSideButtonReadouts.isEmpty)
        #expect(manager.readSummary(for: device.id).state == .discovered)
        let fresh = try #require(manager.manualReadConnection(for: changed))
        reader.replyDevice = device
        await manager.readViperSideButtons(for: changed, connection: fresh)
        #expect(reader.calls.count == 3 && manager.viperSideButtonReadouts.isEmpty)
    }
}
