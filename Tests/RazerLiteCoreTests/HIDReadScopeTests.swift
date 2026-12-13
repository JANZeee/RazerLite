import Foundation
import Testing
@testable import RazerLiteCore

/// Synchronous hooks make cancellation deterministic without blocking the shared I/O queue.
private final class ReadScopeBus: HIDFeatureTransport, @unchecked Sendable {
    enum Step { case open, send, receive }
    struct Trace {
        var opens = 0
        var frames: [[UInt8]] = []
        var receives = 0
        var closes = 0
    }

    private let lock = NSLock()
    private var trace = Trace()
    private let replies: [[UInt8]]
    private let onStep: @Sendable (Step) -> Void

    init(_ replies: [[UInt8]] = [], onStep: @escaping @Sendable (Step) -> Void = { _ in }) {
        self.replies = replies
        self.onStep = onStep
    }

    func snapshot() -> Trace { lock.withLock { trace } }

    func open(_ interface: HIDInterface) -> any HIDFeatureTransport {
        lock.withLock { trace.opens += 1 }
        onStep(.open)
        return self
    }

    func send(_ bytes: [UInt8], reportID: Int) throws {
        #expect(reportID == 0 && bytes.count == 90)
        lock.withLock { trace.frames.append(bytes) }
        onStep(.send)
    }

    func receive(reportID: Int, length: Int) throws -> [UInt8] {
        #expect(reportID == 0 && length == 90)
        let index = lock.withLock { trace.receives += 1; return trace.receives - 1 }
        guard replies.indices.contains(index) else { throw DeviceQueryError.deviceChanged }
        onStep(.receive)
        return replies[index]
    }

    func close() { lock.withLock { trace.closes += 1 } }
}

struct HIDReadScopeTests {
    private var device: DeviceInfo { DeviceInfo.group([MouseReadServiceTests().controlInterface()])[0] }
    private let fixtures = ViperReadProtocolTests()

    @Test func revokedScopePreventsEveryMouseReadFromOpening() async {
        let scope = HIDReadScope()
        let bus = ReadScopeBus()
        scope.cancel()
        await HIDReadScope.$current.withValue(scope) {
            let mouse = MouseReadService(transportFactory: bus.open)
            let combined = await mouse.read(device)
            let dpi = await mouse.readDPI(device)
            let battery = await ViperBatteryReadService(transportFactory: bus.open).read(device)
            let rate = await PollingRateReadService(transportFactory: bus.open).read(device)
            let charging = await ChargingReadService(transportFactory: bus.open).read(device)
            #expect(combined.issues.first?.kind == .cancelled && dpi.issues.first?.kind == .cancelled)
            #expect(battery.issue?.kind == .cancelled)
            #expect(rate.issue?.kind == .cancelled && charging.issue?.kind == .cancelled)
        }
        #expect(bus.snapshot().opens == 0 && bus.snapshot().frames.isEmpty)
    }

    @Test func cancellationDuringOpenClosesWithoutSending() async {
        let scope = HIDReadScope()
        let bus = ReadScopeBus { if $0 == .open { scope.cancel() } }
        let value = await HIDReadScope.$current.withValue(scope) {
            await PollingRateReadService(transportFactory: bus.open).read(device)
        }
        #expect(value.issue?.kind == .cancelled && value.configuredHertz == nil)
        let trace = bus.snapshot()
        #expect(trace.opens == 1 && trace.closes == 1 && trace.frames.isEmpty)
    }

    @Test func cancellationAfterSendingSkipsPendingReceive() async {
        let scope = HIDReadScope()
        let bus = ReadScopeBus { if $0 == .send { scope.cancel() } }
        let value = await HIDReadScope.$current.withValue(scope) {
            await ChargingReadService(transportFactory: bus.open).read(device)
        }
        #expect(value.issue?.kind == .cancelled && value.state == nil)
        let trace = bus.snapshot()
        #expect(trace.frames == [ViperV4ReadProtocol.request(.charging)])
        #expect(trace.receives == 0 && trace.closes == 1)
    }

    @Test func cancellationWhileReceivingBatteryStopsBusyLoopAndPreventsDPI() async {
        for status in [UInt8(1), 2] {
            let scope = HIDReadScope()
            let response = fixtures.response(.battery, payload: [0, 153], status: status)
            let bus = ReadScopeBus([response]) { if $0 == .receive { scope.cancel() } }
            let value = await HIDReadScope.$current.withValue(scope) {
                await MouseReadService(transportFactory: bus.open).read(device)
            }
            #expect(value.issues.first?.kind == .cancelled && value.batteryPercent == nil && value.dpi == nil)
            let trace = bus.snapshot()
            #expect(trace.frames == [ViperV4ReadProtocol.request(.battery)])
            #expect(trace.receives == 1 && trace.closes == 1)
        }
    }

    @Test func standaloneTaskCancellationDoesNotPoisonLaterReads() async {
        let bus = ReadScopeBus([fixtures.response(.battery, payload: [0, 153])])
        let reader = ViperBatteryReadService(transportFactory: bus.open)
        let mouse = device
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await reader.read(mouse)
        }
        #expect(await cancelled.value.issue?.kind == .cancelled)
        #expect(bus.snapshot().opens == 0)
        let next = await reader.read(mouse)
        #expect(next.isValid && next.percent == 60)
        #expect(bus.snapshot().opens == 1 && bus.snapshot().closes == 1)
    }

    @Test func revokedScopeStopsKeyboardPowerAndLightingBeforeOpening() async {
        let scope = HIDReadScope()
        let bus = ReadScopeBus()
        let reclusa = ReclusaBrightnessFixtures().device()
        let huntsman = HuntsmanBrightnessFixtures().device()
        let power = KeyboardPowerReadService(transportFactory: bus.open, wait: {})
        let brightness = KeyboardBrightnessReadService(factory: bus.open, wait: {})
        let legacy = ReclusaBrightnessReadService(factory: bus.open, wait: {})
        scope.cancel()
        await HIDReadScope.$current.withValue(scope) {
            for keyboard in [KeyboardPowerFixtures().device(), reclusa] {
                for field in KeyboardPowerField.allCases {
                    let reading = await power.read(keyboard, field: field)
                    #expect(!reading.hasValue && reading.issue?.kind == .cancelled)
                }
            }
            for keyboard in [reclusa, huntsman] {
                let reading = await brightness.read(keyboard)
                #expect(!reading.hasValue && reading.issue?.kind == .cancelled)
            }
            #expect(await legacy.read(reclusa).issue?.kind == .cancelled)
        }
        #expect(bus.snapshot().opens == 0 && bus.snapshot().frames.isEmpty)
    }

    @Test func revokedKeyboardPowerReadDoesNotRetryBusyResponse() async {
        let fixture = KeyboardPowerFixtures()
        let keyboards: [(DeviceInfo, UInt8)] = [(fixture.device(), 0x9F), (ReclusaBrightnessFixtures().device(), 0x80)]
        for (keyboard, transaction) in keyboards {
            let scope = HIDReadScope()
            let busy = fixture.response(.charging, value: 0, status: 1, transaction: transaction)
            let bus = ReadScopeBus([busy]) { if $0 == .receive { scope.cancel() } }
            let reading = await HIDReadScope.$current.withValue(scope) {
                await KeyboardPowerReadService(transportFactory: bus.open, wait: {}).read(keyboard, field: .charging)
            }
            #expect(!reading.hasValue && reading.issue?.kind == .cancelled && reading.chargingState == nil)
            let trace = bus.snapshot()
            #expect(trace.frames.count == 1 && trace.receives == 1 && trace.closes == 1)
        }
    }

    @Test func revocationBetweenRegionAndBrightnessStopsSecondRequest() async {
        let fixture = ReclusaBrightnessFixtures()
        let scope = HIDReadScope()
        let region = fixture.response(0x80, payload: [5, 30, 1, 15, 5], transaction: 0)
        let bus = ReadScopeBus([region])
        let service = KeyboardBrightnessReadService(factory: bus.open, wait: {}, matchesUSBGroup: { _ in
            if bus.snapshot().receives == 1 { scope.cancel() }
            return true
        })
        let reading = await HIDReadScope.$current.withValue(scope) {
            await service.read(HuntsmanBrightnessFixtures().device())
        }
        #expect(!reading.hasValue && reading.regionID == 5 && reading.rawBrightness == nil)
        #expect(reading.issue?.field == "brightness" && reading.issue?.kind == .cancelled)
        let trace = bus.snapshot()
        #expect(trace.frames == [ChromaBrightnessQuery.regionsRequest(transaction: 0)])
        #expect(trace.receives == 1 && trace.opens == 1 && trace.closes == 1)
    }
}
