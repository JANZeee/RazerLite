#if DEBUG
import Foundation
import Testing
@testable import RazerLiteCore

@MainActor
struct SettingsRefreshTests {
    private func setup(_ scenario: OfflineScenario) async throws -> (OfflineScenarioSession, ProfileDestination) {
        let session = try OfflineScenarioSession()
        await session.load(scenario)
        let device = try #require(session.manager.devices.first)
        let destination = try #require(session.manager.profileDestination(for: device))
        return (session, destination)
    }

    private func first(_ destination: ProfileDestination) -> String {
        let name = destination.device.kind == .mouse ? "dpi-only" : "brightness"
        return "\(name):\(destination.device.id)"
    }

    @Test func openingSettingsFillsGapsOnceAndExplicitRefreshReadsBothAgain() async throws {
        for scenario in [OfflineScenario.unread, .observedKeyboard] {
            let (session, destination) = try await setup(scenario)
            let manager = session.manager, id = destination.device.id
            defer { manager.stop() }
            let expected = [first(destination), "polling:\(id)"]
            await manager.loadMissingSettings(at: destination)
            await manager.loadMissingSettings(at: destination)
            #expect(await session.services.operations == expected)
            #expect(manager.profileReadings(at: destination)?.pollingHertz == 1000)
            await manager.refreshProfileReadings(at: destination)
            #expect(await session.services.operations == expected + expected)
            #expect(manager.batteryReadouts.isEmpty && manager.keyboardBatteryReadouts.isEmpty)
        }
    }

    @Test func failedFirstReadStopsBothPathsAndEnteringAgainDoesNotRetry() async throws {
        for scenario in [OfflineScenario.unread, .observedKeyboard] {
            let (session, destination) = try await setup(scenario)
            let manager = session.manager, device = destination.device
            defer { manager.stop() }
            await session.services.configure(.receiverOnly)
            await manager.loadMissingSettings(at: destination)
            await manager.loadMissingSettings(at: destination)
            #expect(await session.services.operations == [first(destination)])
            #expect(manager.cardSummary(for: device).primary?.failureKind == .timeout)
            await manager.refreshProfileReadings(at: destination)
            let attempts = [first(destination), first(destination)]
            #expect(await session.services.operations == attempts)
            #expect(manager.pollingReadouts.isEmpty && manager.profileReadings(at: destination)?.canSave == false)

            // An explicit single-field action remains available without reissuing the failed query.
            await session.services.configure(scenario)
            await manager.readPollingRate(for: device.id)
            await manager.loadMissingSettings(at: destination)
            #expect(await session.services.operations == attempts + ["polling:\(device.id)"])
            #expect(manager.profileReadings(at: destination)?.pollingHertz == 1000)
            #expect(manager.cardSummary(for: device).primary?.failureKind == .timeout)
        }
    }

    @Test func successOnOneFieldDoesNotRetryAFailedSecondFieldOnPageEntry() async throws {
        for scenario in [OfflineScenario.unread, .observedKeyboard] {
            let (session, destination) = try await setup(scenario)
            let manager = session.manager, device = destination.device
            defer { manager.stop() }
            if device.kind == .mouse { await manager.readMouseDPI(for: device.id) }
            else { await manager.readKeyboardBrightness(for: device.id) }
            await session.services.configure(.receiverOnly)
            await manager.loadMissingSettings(at: destination)
            await session.services.configure(scenario)
            await manager.loadMissingSettings(at: destination)
            let expected = [first(destination), "polling:\(device.id)"]
            #expect(await session.services.operations == expected)
            #expect(manager.cardSummary(for: device).primary?.state == .succeeded)
            #expect(manager.cardSummary(for: device).polling?.failureKind == .timeout)
            await manager.refreshProfileReadings(at: destination)
            #expect(await session.services.operations == expected + expected)
            #expect(manager.profileReadings(at: destination)?.pollingHertz == 1000)
        }
    }

    @Test func earlierSuccessNeverAuthorizesTheSecondReadAfterNewFirstFieldFailure() async throws {
        for scenario in [OfflineScenario.unread, .observedKeyboard] {
            let (session, destination) = try await setup(scenario)
            let manager = session.manager, id = destination.device.id
            defer { manager.stop() }
            await manager.loadMissingSettings(at: destination)
            let rate = try #require(manager.pollingReadouts[id])
            await session.services.configure(.receiverOnly)
            await manager.refreshProfileReadings(at: destination)
            await manager.loadMissingSettings(at: destination)
            #expect(await session.services.operations == [first(destination), "polling:\(id)", first(destination)])
            let card = manager.cardSummary(for: destination.device)
            #expect(card.primary?.state == .failed && card.primary?.previous != nil)
            #expect(manager.pollingReadouts[id]?.readAt == rate.readAt)
            #expect(manager.pollingReadouts[id]?.configuredHertz == rate.configuredHertz)
        }
    }

    @Test func cancellingSettingsReadDoesNotRestartItOnReentry() async throws {
        for scenario in [OfflineScenario.unread, .observedKeyboard] {
            let (session, destination) = try await setup(scenario)
            let manager = session.manager
            defer { manager.stop() }
            await session.services.configure(.reading)
            let request = Task { await manager.loadMissingSettings(at: destination) }
            await session.services.waitForPendingRead()
            request.cancel()
            await session.services.configure(scenario)
            await request.value
            await manager.loadMissingSettings(at: destination)
            #expect(await session.services.operations == [first(destination)])
            #expect(manager.cardSummary(for: destination.device).primary?.state == .cancelled)
            #expect(manager.pollingReadouts.isEmpty)
            await manager.refreshProfileReadings(at: destination)
            #expect(await session.services.operations == [first(destination), first(destination), "polling:\(destination.device.id)"])
        }
    }

    @Test func changedConnectionStopsPendingSequenceAndRejectsStalePageAndProfileActions() async throws {
        for wake in [false, true] {
            let (session, original) = try await setup(wake ? .observedKeyboard : .unread)
            let manager = session.manager
            defer { manager.stop() }
            await session.services.configure(.reading)
            let request = Task { await manager.refreshProfileReadings(at: original) }
            await session.services.waitForPendingRead()
            if wake { manager.suspend(); manager.resume() }
            else { session.disconnect(); session.reconnect() }
            await session.services.configure(wake ? .observedKeyboard : .unread)
            await request.value
            let now = try #require(manager.devices.first)
            let current = try #require(manager.profileDestination(for: now))
            #expect(current != original && manager.profileReadings(at: original) == nil)
            await manager.refreshProfileReadings(at: original)
            await manager.loadMissingSettings(at: original)
            #expect(await session.services.operations == [first(original)])
            #expect(manager.profileReadings(at: current)?.canSave == false)
            await manager.loadMissingSettings(at: current)
            #expect(await session.services.operations == [first(original), first(current), "polling:\(now.id)"])
        }
    }

    @Test func failedReclusaBatteryBlocksChainedChargingButNotManualCharging() async throws {
        for menuRead in [false, true] {
            let (session, destination) = try await setup(.observedKeyboard)
            let manager = session.manager, id = destination.device.id
            defer { manager.stop() }
            await session.services.configure(.receiverOnly)
            if menuRead { await manager.readBattery(for: id) }
            let battery = "keyboard-battery:\(id)"
            await manager.refreshKeyboardPower(for: id, onlyMissing: true)
            await manager.refreshKeyboardPower(for: id, onlyMissing: true)
            #expect(await session.services.operations == [battery])
            #expect(manager.cardSummary(for: destination.device).battery?.failureKind == .timeout)
            await manager.refreshKeyboardPower(for: id, onlyMissing: false)
            #expect(await session.services.operations == [battery, battery])
            #expect(manager.keyboardChargingReadouts.isEmpty)
            await session.services.configure(.observedKeyboard)
            await manager.readKeyboardPower(for: id, field: .charging)
            #expect(manager.keyboardChargingReadouts[id]?.chargingState == .charging)
            #expect(await session.services.operations == [battery, battery, "keyboard-charging:\(id)"])
        }
    }
}
#endif
