import Foundation
import Testing
@testable import RazerLiteCore

/// Both fixtures deliberately share a USB parent ID and control node ID.
/// That alone must never make one model's results available on another.
struct ManualReadAssessmentTests {
    private let keyboard = HuntsmanBrightnessFixtures()
    private let mouse = ViperSideButtonFixtures()
    private let at = Date(timeIntervalSince1970: 1_700_000_000)

    private var effect: HuntsmanEffectReading {
        .init(deviceID: keyboard.device().id, interfaceID: 13, readAt: at, profileID: 1, regionID: 5,
              regionFormat: 3, supported: [0, 1, 2, 3, 4],
              effect: .solid(.init(red: 0, green: 170, blue: 255)), issue: nil)
    }

    private var buttons: ViperSideButtonReading {
        .init(mouse.device(), side4: .front, side5: .rear, issue: nil)
    }

    @Test func manualReadsOnlyEnableReviewOfTheMatchingSetting() throws {
        let unread = try #require(AdapterCatalog.assess(keyboard.device()).capability("effect"))
        #expect(unread.session.state == .notRead && unread.session.value == nil && unread.session.previous == nil)
        let huntsman = AdapterCatalog.assess(keyboard.device(), huntsmanEffect: effect, viperSideButtons: buttons, simulation: true)
        let viper = AdapterCatalog.assess(mouse.device(), huntsmanEffect: effect, viperSideButtons: buttons, simulation: true)
        let light = try #require(huntsman.capability("effect"))
        let mapping = try #require(viper.capability("sideButtons"))
        for capability in [light, mapping] {
            #expect(capability.implementation == .implemented && capability.routeAvailable)
            #expect(capability.session.state == .succeeded && capability.session.source?.contains("模拟") == true)
        }
        #expect(light.evidence.level == .hardwareValidated && mapping.evidence.level == .simulationTested)
        #expect(light.session.value == "常亮 · #00AAFF" && light.session.at == at)
        #expect(mapping.session.value == "4 前进 · 5 后退")
        #expect(huntsman.capability("sideButtons")?.session.state == .unavailable)
        let rgb = try #require(huntsman.capability("rgb"))
        #expect(rgb.implementation == .implemented && rgb.evidence.level == .simulationTested)
        #expect(rgb.routeAvailable && rgb.session.state == .notRequested)
        #expect(huntsman.capability("brightnessWrite")?.routeAvailable == false)
        #expect(viper.capability("effect")?.session.state == .unavailable)
        #expect(viper.capability("hardwareMapping")?.routeAvailable == false)
        let reclusa = AdapterCatalog.assess(ReclusaBrightnessFixtures().device(), huntsmanEffect: effect)
        #expect(reclusa.capability("effect")?.session.state == .unavailable)
        #expect(reclusa.capability("rgb")?.implementation == .notImplemented)
    }

    @Test func effectReviewRequiresAnIdleSessionAndARecognizedConfiguration() throws {
        let device = keyboard.device()
        #expect(AdapterCatalog.assess(device).capability("rgb")?.routeAvailable == false)
        let unknown = HuntsmanEffectReading(deviceID: device.id, interfaceID: 13, readAt: at,
            profileID: 1, regionID: 5, regionFormat: 3, supported: [1, 0xFE],
            effect: .init(id: 0xFE, flags: 0, rate: 0, colors: []), issue: nil)
        let limited = AdapterCatalog.assess(device, huntsmanEffect: unknown)
        #expect(limited.capability("effect")?.session.state == .succeeded)
        #expect(limited.capability("rgb")?.routeAvailable == false)
        let cases: [(CapabilityActivity, CapabilitySessionState)] = [
            (.init(effectWriteBusy: true), .working),
            (.init(effectAwaitingConfirmation: true), .awaitingConfirmation),
            (.init(brightnessAwaitingConfirmation: true), .notRequested),
            (.init(reading: ["effect"]), .notRequested),
            (.init(cancelled: ["effect"]), .notRequested),
            (.init(isDraining: true), .waiting),
            (.init(isSuspended: true), .suspended)
        ]
        for (activity, state) in cases {
            let value = AdapterCatalog.assess(device, huntsmanEffect: effect, activity: activity)
            let rgb = try #require(value.capability("rgb"))
            #expect(!rgb.routeAvailable && rgb.session.state == state)
        }
    }

    @Test func onlyCurrentReadbackCanVerifyEffectAndSurviveDiagnosticExport() throws {
        let device = keyboard.device()
        let target = try #require(effect.effect)
        let verified = HuntsmanEffectWriteResult(deviceID: device.id, interfaceID: 13, completedAt: at,
            outcome: .verified, message: "fixture", readback: effect, target: target)
        let snapshot = DiagnosticSnapshot(interfaces: device.interfaces, huntsmanEffectReadouts: [device.id: effect],
            effectWriteResults: [device.id: verified])
        #expect(snapshot.mode.hasPrefix("manual-device-operations"))
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let copy = try decoder.decode(DiagnosticSnapshot.self, from: snapshot.jsonData())
        #expect(copy.effectWriteResults?[device.id] == verified)
        let rgb = try #require(copy.adapterAssessments?[device.id]?.capability("rgb"))
        #expect(rgb.session.state == .succeeded && rgb.evidence.level == .simulationTested)
        let missingRead = DiagnosticSnapshot(interfaces: device.interfaces, effectWriteResults: [device.id: verified])
        #expect(missingRead.effectWriteResults == nil)
        let wrongTarget = HuntsmanEffectWriteResult(deviceID: device.id, interfaceID: 13, completedAt: at,
            outcome: .verified, message: "fixture", readback: effect, target: .spectrum)
        let mismatch = AdapterCatalog.assess(device, huntsmanEffect: effect, effectWrite: wrongTarget)
        #expect(mismatch.capability("rgb")?.session.state == .notRequested)
        let uncertain = HuntsmanEffectWriteResult(deviceID: device.id, interfaceID: 13, completedAt: at,
            outcome: .uncertain, message: "fixture timeout", readback: nil, target: target)
        let failed = AdapterCatalog.assess(device, effectWrite: uncertain, simulation: true)
        #expect(failed.capability("rgb")?.session.state == .unconfirmed)
        #expect(failed.capability("rgb")?.routeAvailable == false && failed.readingSummary == "尚未读取")
        let notSent = HuntsmanEffectWriteResult(deviceID: device.id, interfaceID: 13, completedAt: at,
            outcome: .notSent, message: "expired", readback: nil, target: target)
        let expired = AdapterCatalog.assess(device, huntsmanEffect: effect, effectWrite: notSent)
        #expect(expired.capability("rgb")?.session.state == .notRequested)
        #expect(expired.capability("rgb")?.routeAvailable == false)
        let replaced = try keyboard.modified(["id": 99])
        let stale = DiagnosticSnapshot(interfaces: replaced.interfaces, huntsmanEffectReadouts: [device.id: effect],
            effectWriteResults: [device.id: verified])
        #expect(stale.effectWriteResults == nil)
        #expect(stale.adapterAssessments?[device.id]?.capability("rgb")?.routeAvailable == false)
    }

    @Test func incompleteReceiverCannotInheritSideButtonsFromOtherWorkingRoutes() throws {
        let other = try mouse.changed(4, ["maxFeatureReportSize": 61])
        let previous = CapabilitySample(value: "stale", at: at, source: "fixture")
        let result = AdapterCatalog.assess(other, viperSideButtons: buttons,
            activity: .init(reading: ["sideButtons"], previousReadings: ["sideButtons": previous]))
        #expect(result.interfaceMatched && result.capability("dpi")?.routeAvailable == true)
        let mapping = try #require(result.capability("sideButtons"))
        #expect(!mapping.routeAvailable && mapping.session.state == .unavailable)
        #expect(mapping.session.value == nil && mapping.session.previous == nil)
    }

    @Test func partialButtonFailureAndRejectedEffectDoNotManufactureResults() throws {
        let device = mouse.device()
        let incomplete = ViperSideButtonReading(device, side4: .rear, side5: nil,
            issue: .init(field: "side5", message: "timeout", kind: .timeout, deviceStatus: 4))
        let result = AdapterCatalog.assess(device, viperSideButtons: incomplete)
        let session = try #require(result.capability("sideButtons")?.session)
        #expect(result.hasReceiverTimeout && session.state == .failed)
        #expect(session.deviceStatus == 4 && session.failureKind == .timeout && session.value == nil)
        #expect(DeviceReadSummary.assess(viperSideButtons: incomplete).state == .unconfirmed)
        let telemetry = MouseTelemetry(deviceID: device.id, interfaceID: 13, readAt: at,
            batteryPercent: 60, dpi: nil, issues: [])
        let partial = DeviceReadSummary.assess(mouse: telemetry, viperSideButtons: incomplete)
        #expect(partial.state == .partial && partial.lastResultAt == incomplete.readAt)

        let rejected = HuntsmanEffectReading(deviceID: keyboard.device().id, interfaceID: 13, readAt: at,
            profileID: 1, regionID: 5, regionFormat: 3, supported: [1, 2], effect: nil,
            issue: .init(field: "effect", message: "unsupported", kind: .unsupported, deviceStatus: 5))
        let failure = AdapterCatalog.assess(keyboard.device(), huntsmanEffect: rejected).capability("effect")?.session
        #expect(failure?.state == .failed && failure?.deviceStatus == 5 && failure?.value == nil)
        #expect(DeviceReadSummary.assess(huntsmanEffect: rejected).state == .unconfirmed)
    }

    @Test func diagnosticResultsAreOptionalManualAndBoundToThisConnection() throws {
        let first = keyboard.device(), second = mouse.device()
        let lighting = DiagnosticSnapshot(interfaces: first.interfaces, huntsmanEffectReadouts: [first.id: effect])
        let mapping = DiagnosticSnapshot(interfaces: second.interfaces, viperSideButtonReadouts: [second.id: buttons])
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        for snapshot in [lighting, mapping] {
            let copy = try decoder.decode(DiagnosticSnapshot.self, from: snapshot.jsonData())
            #expect(copy.mode == "manual-status-queries; no setting commands" && copy.schemaVersion == 11)
            let id = try #require(copy.devices.first?.id)
            #expect(copy.readSummaries[id]?.state == .deviceResponse)
            if snapshot.huntsmanEffectReadouts != nil {
                #expect(copy.huntsmanEffectReadouts?[id] == effect && copy.viperSideButtonReadouts == nil)
                #expect(copy.adapterAssessments?[id]?.capability("effect")?.session.value == effect.effect?.description)
            } else {
                #expect(copy.viperSideButtonReadouts?[id]?.summary == buttons.summary && copy.huntsmanEffectReadouts == nil)
                #expect(copy.adapterAssessments?[id]?.capability("sideButtons")?.session.value == buttons.summary)
            }
        }
        let replacedKeyboard = try keyboard.modified(["id": 99])
        let replacedMouse = try mouse.changed(0, ["id": 99])
        for device in [replacedKeyboard, replacedMouse] {
            let stale = DiagnosticSnapshot(interfaces: device.interfaces, huntsmanEffectReadouts: [device.id: effect],
                                           viperSideButtonReadouts: [device.id: buttons])
            #expect(stale.huntsmanEffectReadouts == nil && stale.viperSideButtonReadouts == nil)
            #expect(stale.readSummaries[device.id]?.state == .discovered)
            let field = device.productID == 0x02D8 ? "effect" : "sideButtons"
            #expect(stale.adapterAssessments?[device.id]?.capability(field)?.session.state == .notRead)
        }
        let empty = DiagnosticSnapshot(interfaces: first.interfaces)
        let legacy = try decoder.decode(DiagnosticSnapshot.self, from: empty.jsonData())
        #expect(legacy.huntsmanEffectReadouts == nil && legacy.viperSideButtonReadouts == nil)
        #expect(legacy.effectWriteResults == nil)
    }
}
