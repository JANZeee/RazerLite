import Foundation
import Testing
@testable import RazerLiteCore

/// Stop before dispatching to the real read service, leaving the shared HID queue free.
private actor DeferredScopedMouseReader: MouseStatusReading {
    private let service: MouseReadService
    private var started: CheckedContinuation<Void, Never>?
    private var paused: CheckedContinuation<Void, Never>?
    private var firstScope: HIDReadScope?
    private(set) var calls = 0
    private(set) var firstResult: MouseTelemetry?

    init(service: MouseReadService) { self.service = service }

    func read(_ device: DeviceInfo) async -> MouseTelemetry {
        calls += 1
        let scope = HIDReadScope.current
        #expect(scope != nil)
        if calls == 1 {
            firstScope = scope
            await withCheckedContinuation {
                paused = $0
                started?.resume()
                started = nil
            }
            #expect(HIDReadScope.current === scope)
            // Inherit task locals but not the caller's cancelled bit. This specifically
            // checks revocation of the manager's ticket, even for a user cancellation.
            let reader = service
            let result = await Task { await reader.read(device) }.value
            firstResult = result
            return result
        }
        #expect(scope !== firstScope)
        return await service.read(device)
    }

    func waitForFirstRead() async {
        if paused == nil { await withCheckedContinuation { started = $0 } }
    }

    func releaseFirstRead() {
        paused?.resume()
        paused = nil
    }
}

@Suite(.timeLimit(.minutes(1)))
struct ReadScopeLifecycleTests {
    enum Event: CaseIterable, Sendable { case wake, reconnect, restart, cancel }

    @Test(arguments: Event.allCases)
    @MainActor func invalidatedReadCannotOpenEvenWhenTheSameInterfaceReturns(_ event: Event) async throws {
        let interface = MouseReadServiceTests().controlInterface()
        let discovery = BatchTestDiscovery([interface])
        let audit = ReclusaReadAudit()
        let fixtures = ViperReadProtocolTests()
        let replies = [fixtures.response(.battery, payload: [0, 153]),
                       fixtures.response(.dpiStages, payload: fixtures.dpiPayload())]
        let reader = DeferredScopedMouseReader(service: MouseReadService { selected in
            #expect(selected == interface)
            audit.open()
            return ReclusaReadTransport(replies: replies, audit: audit, failsSend: false)
        })
        let manager = DeviceManager(discovery: discovery, mouseReader: reader)
        manager.start()
        defer { manager.stop() }
        let device = try #require(manager.devices.first)
        let old = Task { await manager.readMouseState(for: device.id) }
        await reader.waitForFirstRead()
        switch event {
        case .wake:
            manager.suspend()
            manager.resume()
        case .reconnect:
            discovery.interfaces = []
            discovery.refresh()
            discovery.interfaces = [interface]
            discovery.refresh()
        case .restart:
            manager.stop()
            manager.start()
        case .cancel:
            old.cancel()
        }
        #expect(manager.devices == [device] && manager.isDeviceBusy(device.id))
        await manager.readMouseState(for: device.id)
        #expect(await reader.calls == 1)
        await reader.releaseFirstRead()
        await old.value

        let invalidated = audit.snapshot()
        #expect(invalidated.opens == 0 && invalidated.frames.isEmpty && invalidated.receives == 0)
        #expect(await reader.firstResult?.issues.first?.kind == .cancelled)
        #expect(manager.mouseReadouts.isEmpty && manager.batteryReadouts.isEmpty)
        #expect(manager.lastSuccessfulReadings.isEmpty && !manager.isDeviceBusy(device.id))
        #expect(manager.readSummary(for: device.id).state == (event == .cancel ? .cancelled : .discovered))

        await manager.readMouseState(for: device.id)
        let fresh = audit.snapshot()
        #expect(await reader.calls == 2)
        #expect(fresh.opens == 1 && fresh.receives == 2 && fresh.closes == 1)
        #expect(fresh.frames == [ViperV4ReadProtocol.request(.battery), ViperV4ReadProtocol.request(.dpiStages)])
        #expect(manager.mouseReadouts[device.id]?.isComplete == true)
        #expect(manager.batterySummary(for: device)?.percent == 60)
        #expect(manager.cardSummary(for: device).primary?.state == .succeeded)
    }
}
