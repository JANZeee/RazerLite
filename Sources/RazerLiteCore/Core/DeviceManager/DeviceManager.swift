import Combine
import Foundation
import OSLog

public struct DiagnosticLog: Identifiable, Sendable {
    public let id = UUID()
    public let time = Date()
    public let message: String
    public let isError: Bool
}

@MainActor
public final class DeviceManager: ObservableObject {
    public let isSimulation: Bool
    public let batteryObservations = PassthroughSubject<BatteryObservation, Never>()
    @Published public private(set) var batteryReadouts: [String: BatteryReading] = [:]
    @Published public private(set) var readingBatteryIDs: Set<String> = []
    @Published public private(set) var batteryBatchProgress: BatteryBatchProgress?
    @Published public private(set) var lastBatteryBatch: BatteryBatchResult?
    public private(set) var discoveryRevision = UUID()
    private var batteryBatchScope: HIDReadScope?
    private let batteryReader: any BatteryReadingService
    @Published public private(set) var devices: [DeviceInfo] = []
    @Published public private(set) var logs: [DiagnosticLog] = []
    @Published public private(set) var lastError: String?
    @Published public private(set) var isMonitoring = false
    @Published public private(set) var lastUpdated: Date?
    @Published public private(set) var mouseReadouts: [String: MouseTelemetry] = [:]
    @Published public private(set) var pollingReadouts: [String: MousePollingReading] = [:]
    @Published public private(set) var readingPollingDeviceIDs: Set<String> = []
    @Published public private(set) var chargingReadouts: [String: MouseChargingReading] = [:]
    @Published public private(set) var readingChargingDeviceIDs: Set<String> = []
    @Published public private(set) var keyboardBatteryReadouts: [String: KeyboardPowerReading] = [:]
    @Published public private(set) var keyboardChargingReadouts: [String: KeyboardPowerReading] = [:]
    @Published public private(set) var readingKeyboardPowerIDs: Set<String> = []
    @Published public private(set) var systemBatteryReadings: [String: SystemBatteryReading] = [:]
    @Published public private(set) var readingSystemBatteryIDs: Set<String> = []
    @Published public private(set) var isSuspended = false
    @Published public private(set) var readingDeviceIDs: Set<String> = []
    @Published public private(set) var pendingDPIChanges: [String: MouseDPIPlan] = [:]
    @Published public private(set) var dpiBusyIDs: Set<String> = []
    @Published public private(set) var dpiErrors: [String: String] = [:]
    @Published public private(set) var dpiWriteResults: [String: MouseDPIWriteResult] = [:]
    @Published public private(set) var pendingPollingChanges: [String: PollingRatePlan] = [:]
    @Published public private(set) var pollingWriteBusyIDs: Set<String> = []
    @Published public private(set) var pollingWriteErrors: [String: String] = [:]
    @Published public private(set) var pollingWriteResults: [String: PollingRateWriteResult] = [:]
    @Published public private(set) var keyboardBrightnessReadouts: [String: KeyboardBrightnessReading] = [:]
    @Published public private(set) var readingKeyboardBrightnessIDs: Set<String> = []
    @Published public private(set) var pendingBrightnessChanges: [String: KeyboardBrightnessPlan] = [:]
    @Published public private(set) var brightnessWriteBusyIDs: Set<String> = []
    @Published public private(set) var brightnessWriteErrors: [String: String] = [:]
    @Published public private(set) var brightnessWriteResults: [String: KeyboardBrightnessWriteResult] = [:]
    @Published public private(set) var liveBrightnessTargets: [String: Int] = [:]
    private let liveBrightnessService: any KeyboardBrightnessLiveControlling
    private var liveBrightnessControllers: [String: (generation: UUID, controller: LiveBrightnessController)] = [:]
    @Published public private(set) var huntsmanEffectReadouts: [String: HuntsmanEffectReading] = [:]
    @Published public private(set) var viperSideButtonReadouts: [String: ViperSideButtonReading] = [:]
    @Published public private(set) var pendingEffectChanges: [String: HuntsmanEffectPlan] = [:]
    @Published public private(set) var effectWriteResults: [String: HuntsmanEffectWriteResult] = [:]
    private var activeEffectPlans: [String: HuntsmanEffectPlan] = [:]
    private let effectReader: (any HuntsmanEffectReadingService)?
    private let sideButtonReader: (any ViperSideButtonReadingService)?
    private let brightnessReader: any KeyboardBrightnessReadingService
    private let brightnessController: any KeyboardBrightnessControlling
    private let huntsmanController: any KeyboardBrightnessControlling
    private var activeBrightnessPlans: [String: KeyboardBrightnessPlan] = [:]
    private var brightnessReadingInterfaces: [String: HIDInterface] = [:]
    private var brightnessResultInterfaces: [String: HIDInterface] = [:]
    private let pollingController: any PollingRateControlling
    private var activePollingPlans: [String: PollingRatePlan] = [:]
    private var pollingResultInterfaces: [String: HIDInterface] = [:]
    public private(set) var discoveryReadyMilliseconds: Double?
    private let discovery: any HIDDiscovering
    private let mouseReader: any MouseStatusReading
    private let dpiController: any MouseDPIControlling
    private let systemBatteryReader: any SystemBatteryReadingService
    private let pollingReader: any MousePollingReadingService
    private let chargingReader: any MouseChargingReadingService
    private let keyboardPowerReader: any KeyboardPowerReadingService
    private let logger = Logger(subsystem: "local.RazerLite", category: "Discovery")
    private var interfaces: [HIDInterface] = []
    private let operations = DeviceOperationCoordinator()
    private struct AvailabilityWaiter {
        let deviceID: String
        let generation: UUID
        let continuation: CheckedContinuation<Bool, Never>
    }
    private var availabilityWaiters: [UUID: AvailabilityWaiter] = [:]
    @Published public private(set) var drainingOperationIDs: Set<String> = []
    private var cancelledReadFields: [String: Set<String>] = [:]
    @Published public private(set) var lastSuccessfulReadings: [String: [String: CapabilitySample]] = [:]
    private var mouseReadingInterfaces: [String: HIDInterface] = [:]
    private var pollingReadingInterfaces: [String: HIDInterface] = [:]
    private var chargingReadingInterfaces: [String: HIDInterface] = [:]
    private var keyboardReadingInterfaces: [String: HIDInterface] = [:]
    private var dpiResultInterfaces: [String: HIDInterface] = [:]
    private var dpiRequests: [String: (token: UUID, interface: HIDInterface)] = [:]
    private var batteryReadingDevices: [String: DeviceInfo] = [:]
    private var activeDPIPlans: [String: MouseDPIPlan] = [:]
    private var hasRequestedQueries = false
    private var hasRequestedSystemMetadata = false
    private var hasRequestedAutomaticBattery = false
    private var hasConfirmedDeviceWrite = false
    public var physicalDevices: [DeviceInfo] { devices.filter { !$0.isVirtual } }
    public var virtualDevices: [DeviceInfo] { devices.filter(\.isVirtual) }
    public var interfaceCount: Int { interfaces.count }

    public func profileDestination(for device: DeviceInfo) -> ProfileDestination? {
        guard isMonitoring, !isSuspended, devices.contains(device),
              let connection = operations.connection(for: device),
              let target = ProfileDeviceTarget(device: device), target.canPreview(on: device) else { return nil }
        return .init(device: device, connection: connection)
    }

    func profileFields(for id: String) -> Set<ProfileField> { operations.profileFields(for: id) }

    public init(discovery: any HIDDiscovering = HIDDiscovery(), mouseReader: any MouseStatusReading = MouseReadService(),
                dpiController: any MouseDPIControlling = MouseDPIService(),
                systemBatteryReader: any SystemBatteryReadingService = SystemBatteryService(),
                pollingReader: any MousePollingReadingService = PollingRateReadService(),
                pollingController: any PollingRateControlling = PollingRateControlService(),
                brightnessReader: any KeyboardBrightnessReadingService = KeyboardBrightnessReadService(),
                brightnessController: (any KeyboardBrightnessControlling)? = nil,
                liveBrightnessService: any KeyboardBrightnessLiveControlling = ReclusaLiveBrightnessService(),
                chargingReader: any MouseChargingReadingService = ChargingReadService(),
                keyboardPowerReader: any KeyboardPowerReadingService = KeyboardPowerReadService(),
                effectReader: (any HuntsmanEffectReadingService)? = nil,
                sideButtonReader: (any ViperSideButtonReadingService)? = nil,
                batteryReader: any BatteryReadingService = ViperBatteryReadService(), isSimulation: Bool = false) {
        if isSimulation {
            precondition(!(discovery is HIDDiscovery) && !(mouseReader is MouseReadService)
                && !(dpiController is MouseDPIService) && !(systemBatteryReader is SystemBatteryService)
                && !(pollingController is PollingRateControlService) && !(pollingReader is PollingRateReadService) && !(chargingReader is ChargingReadService)
                && !(effectReader is HuntsmanEffectReadService) && !(sideButtonReader is ViperSideButtonReadService)
                && !(brightnessReader is KeyboardBrightnessReadService) && !(brightnessReader is ReclusaBrightnessReadService)
                && brightnessController != nil && !(brightnessController is ReclusaBrightnessControlService)
                && !(brightnessController is HuntsmanBrightnessControlService)
                && !(liveBrightnessService is ReclusaLiveBrightnessService)
                && !(keyboardPowerReader is KeyboardPowerReadService) && !(batteryReader is ViperBatteryReadService), "模拟模式必须替换全部真实设备服务")
        }
        self.isSimulation = isSimulation
        self.batteryReader = batteryReader
        self.discovery = discovery
        self.mouseReader = mouseReader
        self.dpiController = dpiController
        self.systemBatteryReader = systemBatteryReader
        self.liveBrightnessService = liveBrightnessService
        self.effectReader = effectReader ?? (isSimulation ? nil : HuntsmanEffectReadService())
        self.sideButtonReader = sideButtonReader ?? (isSimulation ? nil : ViperSideButtonReadService())
        self.brightnessReader = brightnessReader
        // An injected controller owns both routes, so tests never silently fall back to native HID.
        self.brightnessController = brightnessController ?? ReclusaBrightnessControlService()
        self.huntsmanController = brightnessController ?? HuntsmanBrightnessControlService()
        self.pollingReader = pollingReader
        self.pollingController = pollingController
        self.chargingReader = chargingReader
        self.keyboardPowerReader = keyboardPowerReader
    }

    public func start() {
        guard !isMonitoring else { return }
        let start = ContinuousClock.now
        discovery.onChange = { [weak self] observed, reason in
            guard let self else { return }
            let interfaces = HIDInterface.markingBluetoothConflicts(observed)
            if self.interfaces != interfaces {
                self.discoveryRevision = UUID()
                self.lastBatteryBatch = nil
            }
            self.interfaces = interfaces
            self.devices = DeviceInfo.group(interfaces)
            self.invalidateDisconnectedReads()
            self.lastUpdated = Date()
            self.record(reason)
        }
        discovery.onError = { [weak self] in self?.record($0, isError: true) }
        isMonitoring = true
        discovery.start()
        let duration = start.duration(to: .now).components
        discoveryReadyMilliseconds = Double(duration.seconds) * 1000 + Double(duration.attoseconds) / 1e15
        record("发现服务就绪（\(String(format: "%.2f", discoveryReadyMilliseconds ?? 0)) ms）；枚举仅读取系统属性，设备状态按页面或操作按需读取，无常驻轮询。")
    }

    public func showOtherKeyboardsAndMice(_ enabled: Bool) {
        (discovery as? any ScopedHIDDiscovering)?.setScope(enabled ? .includingExternalInputs : .razer)
    }

    public func refresh() { if !isSuspended { discovery.refresh() } }
    public func stop() {
        guard isMonitoring else { return }
        discovery.stop()
        discovery.onChange = nil
        discovery.onError = nil
        isMonitoring = false
        isSuspended = false
        discoveryRevision = UUID()
        lastBatteryBatch = nil
        batteryBatchScope?.cancel()
        operations.invalidateSessions()
        cancelledReadFields.removeAll()
        lastSuccessfulReadings.removeAll()
        batteryReadouts.removeAll()
        readingDeviceIDs.removeAll()
        mouseReadouts.removeAll()
        mouseReadingInterfaces.removeAll()
        clearPollingReads()
        clearBrightnessReads()
        effectWriteResults.removeAll()
        huntsmanEffectReadouts.removeAll()
        viperSideButtonReadouts.removeAll()
        clearChargingReads()
        clearKeyboardReads()
        readingSystemBatteryIDs.removeAll()
        systemBatteryReadings.removeAll()
        batteryReadingDevices.removeAll()
        invalidateControlPlans()
        pollingWriteResults.removeAll()
        pollingResultInterfaces.removeAll()
        pollingWriteErrors.removeAll()
        brightnessWriteResults.removeAll()
        brightnessResultInterfaces.removeAll()
        brightnessWriteErrors.removeAll()
        dpiWriteResults.removeAll()
        dpiResultInterfaces.removeAll()
        dpiErrors.removeAll()
        if !operations.hasReservations {
            hasRequestedQueries = false
            hasRequestedSystemMetadata = false
            hasRequestedAutomaticBattery = false
            hasConfirmedDeviceWrite = false
        }
        syncOperationActivity()
    }

    /// No startup, refresh or hotplug path calls this method. Only an explicit user action does.
    public func readMouseState(for deviceID: String) async {
        _ = await readMouse(for: deviceID, dpiOnly: false)
    }

    /// Performance page reads do not require a working battery endpoint or refresh its timestamp.
    public func readMouseDPI(for deviceID: String) async {
        _ = await queryMouseDPI(for: deviceID)
    }

    func queryMouseDPI(for deviceID: String) async -> Bool {
        await readMouse(for: deviceID, dpiOnly: true)
    }

    private func readMouse(for deviceID: String, dpiOnly: Bool) async -> Bool {
        let query: (DeviceInfo) async -> MouseTelemetry
        if dpiOnly {
            guard let reader = mouseReader as? any MouseDPIReading else { return false }
            query = reader.readDPI
        } else {
            query = mouseReader.read
        }
        guard let device = devices.first(where: { $0.id == deviceID }),
              let interface = ViperV4Adapter.controlInterface(in: device),
              let ticket = beginRead(dpiOnly ? .mouseDPI : .mouse, for: deviceID) else { return false }
        defer { finishOperation(ticket) }
        if dpiOnly { retainMouseBattery(for: device, interface: interface) }
        else { batteryReadouts.removeValue(forKey: deviceID) }
        mouseReadouts.removeValue(forKey: deviceID)
        mouseReadingInterfaces.removeValue(forKey: deviceID)
        hasRequestedQueries = true
        record(dpiOnly ? "读取 \(device.product) 的 DPI 档位。" : "手动读取 \(device.product) 的电量与 DPI。")
        let result = await performRead(ticket) { await query(device) }
        guard !Task.isCancelled, operations.isCurrent(ticket) else { return false }
        guard let current = devices.first(where: { $0.id == deviceID }),
              let currentInterface = ViperV4Adapter.controlInterface(in: current),
              ViperV4Adapter.isSameInterface(currentInterface, expected: interface) else { return false }
        let matches = result.deviceID == deviceID && result.interfaceID == interface.id
        guard matches, !dpiOnly || (result.batteryPercent == nil && result.issues.allSatisfy { $0.field == "dpi" }
            && (result.dpi != nil) == result.issues.isEmpty) else {
            let issue = MouseReadIssue(field: dpiOnly ? "dpi" : "interface",
                message: "本次鼠标响应与设备或请求不符，已丢弃。", kind: .protocolMismatch)
            mouseReadouts[deviceID] = MouseTelemetry(deviceID: deviceID, interfaceID: interface.id,
                readAt: .now, batteryPercent: nil, dpi: nil, issues: [issue])
            mouseReadingInterfaces[deviceID] = currentInterface
            record(issue.message, isError: true, presentError: false)
            return false
        }
        mouseReadouts[deviceID] = result
        mouseReadingInterfaces[deviceID] = currentInterface
        if result.dpi != nil, !result.issues.contains(where: { $0.field == "dpi" || $0.field == "interface" }) {
            dpiErrors.removeValue(forKey: deviceID)
        }
        if !dpiOnly {
            publishBattery(device, ticket: ticket, percent: result.batteryPercent, at: result.readAt, source: .device,
                issue: result.issues.first { $0.field == "battery" || $0.field == "interface" })
        }
        rememberSuccessfulReadings(for: device, fields: ticket.operation.fields)
        if result.issues.isEmpty {
            record("\(device.product) 状态读取完成。")
        } else {
            for issue in result.issues {
                record("\(device.product) · \(issue.field)：\(issue.message)", isError: true, presentError: false)
            }
        }
        return result.dpi != nil && result.issues.isEmpty
    }

    public func readPollingRate(for deviceID: String) async {
        guard let device = devices.first(where: { $0.id == deviceID }),
              let interface = PollingRateReadService.controlInterface(in: device),
              let ticket = beginRead(.polling, for: deviceID) else { return }
        defer { finishOperation(ticket) }
        pollingReadouts.removeValue(forKey: deviceID)
        pollingReadingInterfaces.removeValue(forKey: deviceID)
        hasRequestedQueries = true
        record("手动读取 \(device.product) 的回报率配置；不修改频率。")
        let response = await performRead(ticket) { await self.pollingReader.read(device) }
        guard !Task.isCancelled, operations.isCurrent(ticket) else { return }
        guard let current = devices.first(where: { $0.id == deviceID }),
              let currentInterface = PollingRateReadService.controlInterface(in: current),
              ViperV4Adapter.isSameInterface(currentInterface, expected: interface) else { return }
        let result: MousePollingReading
        if response.deviceID != deviceID || response.interfaceID != interface.id {
            result = .init(deviceID: deviceID, interfaceID: interface.id, readAt: .now, configuredHertz: nil,
                issue: .init(field: "pollingRate", message: "回报率响应与设备不符，已丢弃。", kind: .protocolMismatch))
        } else if (response.configuredHertz == nil) != (response.issue != nil) {
            result = .init(deviceID: deviceID, interfaceID: interface.id, readAt: .now, configuredHertz: nil,
                issue: .init(field: "pollingRate", message: "未取得有效的回报率。", kind: .invalidData))
        } else { result = response }
        pollingReadouts[deviceID] = result
        pollingReadingInterfaces[deviceID] = currentInterface
        if result.issue == nil, result.configuredHertz != nil {
            pollingWriteErrors.removeValue(forKey: deviceID)
        }
        rememberSuccessfulReadings(for: device, fields: ticket.operation.fields)
        if let issue = result.issue {
            record("\(device.product) · 回报率：\(issue.message)", isError: true, presentError: false)
        } else {
            record("\(device.product) 回报率配置读取完成；该数值不是实测输入频率。")
        }
    }

    /// These manual queries depend on all five interfaces. A queued click may
    /// never migrate to a new attachment, even when macOS recycles a device ID.
    public func manualReadConnection(for device: DeviceInfo) -> UUID? {
        guard isMonitoring, !isSuspended, devices.contains(device) else { return nil }
        return operations.connection(for: device)
    }

    public func readHuntsmanEffect(for device: DeviceInfo, connection: UUID) async {
        guard let effectReader, HuntsmanEffectReadService.canRead(device),
              manualReadConnection(for: device) == connection,
              let ticket = beginRead(.huntsmanEffect, for: device.id) else { return }
        defer { finishOperation(ticket) }
        hasRequestedQueries = true
        effectWriteResults.removeValue(forKey: device.id)
        huntsmanEffectReadouts.removeValue(forKey: device.id)
        let result = await performRead(ticket) { await effectReader.read(device) }
        guard !Task.isCancelled, operations.isCurrent(ticket), manualReadConnection(for: device) == connection else { return }
        guard result.matches(device) else {
            record("灯效响应身份不符，已丢弃。", isError: true)
            return
        }
        huntsmanEffectReadouts[device.id] = result
        rememberSuccessfulReadings(for: device, fields: ticket.operation.fields)
        record(result.issue?.message ?? "配置 1 灯效读取完成。", isError: !result.hasValue, presentError: false)
    }

    /// Staging is local. The only route to SET is confirmation of this exact plan.
    public func prepareHuntsmanEffect(for device: DeviceInfo, connection: UUID,
                                      before: HuntsmanEffectReading, target: HuntsmanEffect) -> HuntsmanEffectPlan? {
        guard !Task.isCancelled, effectReader is any HuntsmanEffectControlling,
              manualReadConnection(for: device) == connection, !isDeviceBusy(device.id),
              huntsmanEffectReadouts[device.id] == before, before.matches(device), before.allows(target) else { return nil }
        let plan = HuntsmanEffectPlan(device: device, connection: connection, before: before, target: target, issuedAt: .now)
        pendingEffectChanges[device.id] = plan
        return plan
    }

    public func cancelHuntsmanEffect(for deviceID: String, planID: UUID) {
        guard pendingEffectChanges[deviceID]?.id == planID else { return }
        pendingEffectChanges.removeValue(forKey: deviceID)?.invalidate()
        resumeAvailabilityWaiters()
    }

    public func confirmHuntsmanEffect(for deviceID: String, planID: UUID) async {
        guard let plan = pendingEffectChanges[deviceID], plan.id == planID else { return }
        guard !Task.isCancelled, let controller = effectReader as? any HuntsmanEffectControlling,
              manualReadConnection(for: plan.device) == plan.connection, plan.isUsable,
              huntsmanEffectReadouts[deviceID] == plan.before, plan.before.allows(plan.target),
              let ticket = operations.begin(.effectApply, for: deviceID) else {
            cancelHuntsmanEffect(for: deviceID, planID: planID)
            if manualReadConnection(for: plan.device) == plan.connection {
                effectWriteResults[deviceID] = plan.failure(attempted: false, reason: "确认已失效。")
            }
            return
        }
        pendingEffectChanges.removeValue(forKey: deviceID)
        activeEffectPlans[deviceID] = plan
        defer {
            plan.invalidate()
            activeEffectPlans.removeValue(forKey: deviceID)
            finishOperation(ticket)
        }
        syncOperationActivity()
        effectWriteResults.removeValue(forKey: deviceID)
        huntsmanEffectReadouts.removeValue(forKey: deviceID)
        hasConfirmedDeviceWrite = true
        let result = await withTaskCancellationHandler {
            await HIDReadScope.$current.withValue(ticket.readScope) { await controller.apply(plan) }
        } onCancel: {
            plan.invalidate()
            ticket.readScope.cancel()
        }
        guard operations.isCurrent(ticket), manualReadConnection(for: plan.device) == plan.connection else { return }
        guard !Task.isCancelled, result.target == plan.target, result.matches(plan.device),
              result.outcome != .verified || result.readback?.confirms(plan.before, effect: plan.target) == true else {
            effectWriteResults[deviceID] = plan.failure(attempted: true, reason: "操作中止或响应不匹配。")
            return
        }
        effectWriteResults[deviceID] = result
        if result.outcome == .verified, let reading = result.readback {
            huntsmanEffectReadouts[deviceID] = reading
            rememberSuccessfulReadings(for: plan.device, fields: ["effect"])
        }
        record(result.message, isError: result.outcome != .verified, presentError: false)
    }

    public func readViperSideButtons(for device: DeviceInfo, connection: UUID) async {
        guard let sideButtonReader, ViperSideButtonReadService.canRead(device),
              manualReadConnection(for: device) == connection,
              let ticket = beginRead(.viperButtons, for: device.id) else { return }
        defer { finishOperation(ticket) }
        hasRequestedQueries = true
        viperSideButtonReadouts.removeValue(forKey: device.id)
        let result = await performRead(ticket) { await sideButtonReader.read(device) }
        guard !Task.isCancelled, operations.isCurrent(ticket), manualReadConnection(for: device) == connection else { return }
        guard result.matches(device) else {
            record("侧键响应身份不符，已丢弃。", isError: true)
            return
        }
        viperSideButtonReadouts[device.id] = result
        rememberSuccessfulReadings(for: device, fields: ticket.operation.fields)
        record(result.issue?.message ?? "配置 1 侧键读取完成。", isError: !result.hasValue, presentError: false)
    }

    public func readKeyboardBrightness(for deviceID: String) async {
        _ = await queryKeyboardBrightness(for: deviceID)
    }

    func queryKeyboardBrightness(for deviceID: String, capturingLighting: Bool = false) async -> Bool {
        guard let device = devices.first(where: { $0.id == deviceID }),
              let route = KeyboardBrightnessReadRoute.resolve(device),
              let ticket = beginRead(.keyboardBrightness, for: deviceID) else { return false }
        defer { finishOperation(ticket) }
        let interface = route.interface
        if case .huntsman = route {
            if capturingLighting { operations.invalidateProfileField(.effect, for: ticket) }
            brightnessWriteResults.removeValue(forKey: deviceID)
            brightnessResultInterfaces.removeValue(forKey: deviceID)
            brightnessWriteErrors.removeValue(forKey: deviceID)
        }
        keyboardBrightnessReadouts.removeValue(forKey: deviceID)
        brightnessReadingInterfaces.removeValue(forKey: deviceID)
        hasRequestedQueries = true
        let result = await performRead(ticket) { await self.brightnessReader.read(device) }
        guard !Task.isCancelled, operations.isCurrent(ticket),
              let current = devices.first(where: { $0.id == deviceID }),
              let currentInterface = KeyboardBrightnessReadRoute.resolve(current)?.interface,
              currentInterface.matchesSession(interface) else { return false }
        let reading: KeyboardBrightnessReading
        if result.deviceID != deviceID || result.interfaceID != interface.id
            || (result.hasValue && !route.accepts(region: result.regionID)) {
            reading = .init(deviceID: deviceID, interfaceID: interface.id, profileID: 1,
                regionID: nil, rawBrightness: nil, percent: nil,
                issue: .init(field: "brightness", message: "亮度响应身份不匹配，已丢弃；请重新读取。", kind: .protocolMismatch), readAt: .now)
        } else if !result.hasValue {
            reading = .init(deviceID: deviceID, interfaceID: interface.id, profileID: 1,
                regionID: result.regionID, rawBrightness: nil, percent: nil,
                issue: result.issue ?? .init(field: "brightness", message: "本次没有取得有效亮度值。", kind: .invalidData), readAt: result.readAt)
        } else { reading = result }
        keyboardBrightnessReadouts[deviceID] = reading
        brightnessReadingInterfaces[deviceID] = currentInterface
        if reading.hasValue { brightnessWriteErrors.removeValue(forKey: deviceID) }
        rememberSuccessfulReadings(for: device, fields: ["brightness"])
        record(reading.issue.map { "亮度读取失败：\($0.message)" } ?? "\(device.product) 亮度配置已读取。",
               isError: reading.issue != nil, presentError: false)
        return reading.hasValue
    }

    public func readChargingState(for deviceID: String) async {
        guard let device = devices.first(where: { $0.id == deviceID }),
              let interface = ViperV4Adapter.controlInterface(in: device),
              let ticket = beginRead(.charging, for: deviceID) else { return }
        defer { finishOperation(ticket) }
        chargingReadouts.removeValue(forKey: deviceID)
        chargingReadingInterfaces.removeValue(forKey: deviceID)
        hasRequestedQueries = true
        record("手动读取 \(device.product) 的充电状态；不修改设备设置。")
        let response = await performRead(ticket) { await self.chargingReader.read(device) }
        guard !Task.isCancelled, operations.isCurrent(ticket) else { return }
        guard let current = devices.first(where: { $0.id == deviceID }),
              let currentInterface = ViperV4Adapter.controlInterface(in: current),
              ViperV4Adapter.isSameInterface(currentInterface, expected: interface) else { return }
        let result: MouseChargingReading
        if response.deviceID != deviceID || response.interfaceID != interface.id {
            result = .init(deviceID: deviceID, interfaceID: interface.id, readAt: .now, state: nil,
                issue: .init(field: "charging", message: "充电状态响应与设备不符，已丢弃。", kind: .protocolMismatch))
        } else if (response.state == nil) != (response.issue != nil) {
            result = .init(deviceID: deviceID, interfaceID: interface.id, readAt: .now, state: nil,
                issue: .init(field: "charging", message: "未取得有效的充电状态。", kind: .invalidData))
        } else { result = response }
        chargingReadouts[deviceID] = result
        chargingReadingInterfaces[deviceID] = currentInterface
        rememberSuccessfulReadings(for: device, fields: ticket.operation.fields)
        if let issue = result.issue {
            record("\(device.product) · 充电状态：\(issue.message)", isError: true, presentError: false)
        } else {
            record("\(device.product) 充电状态读取完成。")
        }
    }

    /// Opening the overview fills gaps only. A failed attempt remains visible until an explicit refresh.
    public func refreshKeyboardPower(for deviceID: String, onlyMissing: Bool) async {
        guard let device = devices.first(where: { $0.id == deviceID }),
              let connection = operations.connection(for: device), KeyboardPowerReadService.canRead(device),
              await waitUntilAvailable(for: deviceID), !Task.isCancelled,
              operations.connection(for: device) == connection, !isDeviceBusy(deviceID) else { return }
        let initial = adapterAssessment(for: device)
        if onlyMissing && initial.hasReceiverTimeout { return }
        if !onlyMissing || initial.capability("battery")?.session.state == .notRead {
            await readKeyboardPower(for: deviceID, field: .battery)
        }
        guard !Task.isCancelled, operations.connection(for: device) == connection, !isDeviceBusy(deviceID) else { return }
        let assessment = adapterAssessment(for: device)
        guard assessment.capability("battery")?.session.state == .succeeded,
              !onlyMissing || assessment.capability("charging")?.session.state == .notRead else { return }
        await readKeyboardPower(for: deviceID, field: .charging)
    }

    public func readKeyboardPower(for deviceID: String, field: KeyboardPowerField) async {
        guard let device = devices.first(where: { $0.id == deviceID }),
              let interface = KeyboardPowerReadService.controlInterface(in: device),
              let ticket = beginRead(field == .battery ? .keyboardBattery : .keyboardCharging, for: deviceID) else { return }
        defer { finishOperation(ticket) }
        if field == .battery { batteryReadouts.removeValue(forKey: deviceID) }
        if field == .battery { keyboardBatteryReadouts.removeValue(forKey: deviceID) }
        else { keyboardChargingReadouts.removeValue(forKey: deviceID) }
        hasRequestedQueries = true
        record("手动试读 \(device.product) 的\(field.title)；不切换设备模式、不修改设置。")
        let result = await performRead(ticket) { await self.keyboardPowerReader.read(device, field: field) }
        guard !Task.isCancelled, operations.isCurrent(ticket) else { return }
        guard let current = devices.first(where: { $0.id == deviceID }),
              let currentInterface = KeyboardPowerReadService.controlInterface(in: current),
              currentInterface.matchesSession(interface), result.matches(current, field: field) else { return }
        keyboardReadingInterfaces[deviceID] = currentInterface
        if field == .battery {
            keyboardBatteryReadouts[deviceID] = result
            publishBattery(device, ticket: ticket, percent: result.batteryPercent, at: result.readAt, source: .device, issue: result.issue)
        }
        else { keyboardChargingReadouts[deviceID] = result }
        rememberSuccessfulReadings(for: device, fields: ticket.operation.fields)
        if let issue = result.issue {
            record("\(device.product) · \(field.title)：\(issue.message)", isError: true, presentError: false)
        } else {
            record("\(device.product) \(field.title)试读完成。")
        }
    }

    public func readSummary(for deviceID: String) -> DeviceReadSummary {
        DeviceReadSummary.assess(battery: batteryReadouts[deviceID], mouse: mouseReadouts[deviceID], systemBattery: systemBatteryReadings[deviceID],
                                 polling: pollingReadouts[deviceID], charging: chargingReadouts[deviceID],
                                 keyboardBattery: keyboardBatteryReadouts[deviceID], keyboardCharging: keyboardChargingReadouts[deviceID], keyboardBrightness: keyboardBrightnessReadouts[deviceID],
                                 huntsmanEffect: huntsmanEffectReadouts[deviceID], viperSideButtons: viperSideButtonReadouts[deviceID],
                                 isReading: operations.activeOperation(for: deviceID) == .huntsmanEffect
                                    || operations.activeOperation(for: deviceID) == .viperButtons || readingBatteryIDs.contains(deviceID) || readingDeviceIDs.contains(deviceID) || readingPollingDeviceIDs.contains(deviceID)
                                    || readingSystemBatteryIDs.contains(deviceID) || readingChargingDeviceIDs.contains(deviceID)
                                    || readingKeyboardPowerIDs.contains(deviceID) || readingKeyboardBrightnessIDs.contains(deviceID),
                                 isSuspended: isSuspended, isDraining: drainingOperationIDs.contains(deviceID),
                                 hasCancelledRead: cancelledReadFields[deviceID]?.isEmpty == false)
    }

    public func capabilityActivity(for deviceID: String) -> CapabilityActivity {
        let reading = operations.activeOperation(for: deviceID)?.fields ?? []
        return .init(reading: reading, isSuspended: isSuspended, dpiBusy: dpiBusyIDs.contains(deviceID),
                     dpiAwaitingConfirmation: pendingDPIChanges[deviceID] != nil,
                     pollingWriteBusy: pollingWriteBusyIDs.contains(deviceID), pollingAwaitingConfirmation: pendingPollingChanges[deviceID] != nil,
                     brightnessWriteBusy: brightnessWriteBusyIDs.contains(deviceID), brightnessAwaitingConfirmation: pendingBrightnessChanges[deviceID] != nil,
                     isDraining: drainingOperationIDs.contains(deviceID), cancelled: cancelledReadFields[deviceID] ?? [],
                     previousReadings: lastSuccessfulReadings[deviceID] ?? [:],
                     effectWriteBusy: operations.activeOperation(for: deviceID) == .effectApply,
                     effectAwaitingConfirmation: pendingEffectChanges[deviceID] != nil)
    }

    public func adapterAssessment(for device: DeviceInfo) -> AdapterAssessment {
        guard devices.contains(device) else { return AdapterCatalog.assess(device, simulation: isSimulation) }
        return AdapterCatalog.assess(device, battery: batteryReadouts[device.id], telemetry: mouseReadouts[device.id], systemBattery: systemBatteryReadings[device.id],
            polling: pollingReadouts[device.id], charging: chargingReadouts[device.id],
            keyboardBattery: keyboardBatteryReadouts[device.id], keyboardCharging: keyboardChargingReadouts[device.id], keyboardBrightness: keyboardBrightnessReadouts[device.id],
            huntsmanEffect: huntsmanEffectReadouts[device.id], viperSideButtons: viperSideButtonReadouts[device.id],
            activity: capabilityActivity(for: device.id), dpiWrite: dpiWriteResults[device.id], pollingWrite: pollingWriteResults[device.id], brightnessWrite: brightnessWriteResults[device.id], effectWrite: effectWriteResults[device.id], simulation: isSimulation)
    }

    /// Explicit, ephemeral comparison. Never used by discovery or the battery scheduler.
    public func checkBluetoothInputs(includeOthers: Bool) async throws -> BluetoothInputCheck {
        guard isMonitoring, !isSuspended, !isSimulation, discovery is HIDDiscovery else {
            throw BluetoothCheckError.unavailable
        }
        let revision = discoveryRevision
        let report = try await BluetoothInputService.check(visible: interfaces, includeOthers: includeOthers)
        try Task.checkCancellation()
        guard isMonitoring, !isSuspended, revision == discoveryRevision else { throw BluetoothCheckError.changed }
        return report
    }

    public func connectionCheck() -> ConnectionCheckReport {
        .assess(devices: devices, assessments: Dictionary(uniqueKeysWithValues: devices.map { ($0.id, adapterAssessment(for: $0)) }),
                isMonitoring: isMonitoring, isSuspended: isSuspended)
    }

    /// Explicit OS metadata refresh. It never invokes a vendor protocol or scans Bluetooth.
    public func readSystemBattery(for deviceID: String) async {
        guard let device = devices.first(where: { $0.id == deviceID }), SystemBatteryService.canRead(device),
              let ticket = beginRead(.systemBattery, for: deviceID) else { return }
        defer { finishOperation(ticket) }
        batteryReadouts.removeValue(forKey: deviceID)
        systemBatteryReadings.removeValue(forKey: deviceID)
        batteryReadingDevices.removeValue(forKey: deviceID)
        hasRequestedSystemMetadata = true
        record("按需读取 \(device.id) 的 macOS 电量信息。")
        let result = await performRead(ticket) { await self.systemBatteryReader.read(device) }
        guard !Task.isCancelled, operations.isCurrent(ticket) else { return }
        guard let current = devices.first(where: { $0.id == deviceID }), current == device, result.matches(current) else { return }
        systemBatteryReadings[deviceID] = result
        batteryReadingDevices[deviceID] = current
        publishBattery(device, ticket: ticket, percent: result.percent, at: result.acquiredAt, source: .systemCache,
            issue: result.issue.map { .init(field: "battery", message: $0, kind: result.failureKind) }
                ?? result.failureKind.map { .init(field: "battery", message: $0.title, kind: $0) })
        rememberSuccessfulReadings(for: device, fields: ticket.operation.fields)
        if let issue = result.issue {
            record("\(device.id) · \(issue)", isError: true, presentError: false)
        } else {
            record("\(device.id) 系统电量读取完成；来源：\(result.source?.title ?? "未知")。")
        }
    }

    public func suspend() {
        guard isMonitoring else { return }
        isSuspended = true
        discoveryRevision = UUID()
        lastBatteryBatch = nil
        batteryBatchScope?.cancel()
        operations.invalidateSessions()
        cancelledReadFields.removeAll()
        lastSuccessfulReadings.removeAll()
        batteryReadouts.removeAll()
        readingDeviceIDs.removeAll()
        mouseReadouts.removeAll()
        mouseReadingInterfaces.removeAll()
        clearPollingReads()
        clearBrightnessReads()
        effectWriteResults.removeAll()
        huntsmanEffectReadouts.removeAll()
        viperSideButtonReadouts.removeAll()
        clearChargingReads()
        clearKeyboardReads()
        readingSystemBatteryIDs.removeAll()
        systemBatteryReadings.removeAll()
        batteryReadingDevices.removeAll()
        invalidateControlPlans()
        pollingWriteResults.removeAll()
        pollingResultInterfaces.removeAll()
        pollingWriteErrors.removeAll()
        brightnessWriteResults.removeAll()
        brightnessResultInterfaces.removeAll()
        brightnessWriteErrors.removeAll()
        dpiWriteResults.removeAll()
        dpiResultInterfaces.removeAll()
        dpiErrors.removeAll()
        syncOperationActivity()
        record("系统即将睡眠：清除读取状态并使待确认变更失效。")
    }

    public func resume() {
        guard isMonitoring, isSuspended else { return }
        isSuspended = false
        discovery.refresh()
        record("系统已唤醒：重新枚举设备；打开的设备页面按需刷新，其余状态等待操作。")
    }

    public func prepareDPIChange(for deviceID: String, x: Int, y: Int) async {
        _ = await makeDPIPlan(for: deviceID, x: x, y: y)
    }

    func makeDPIPlan(for deviceID: String, x: Int, y: Int) async -> MouseDPIPlan? {
        await prepareDPIChange(for: deviceID) { [dpiController] device in
            try await dpiController.prepare(device, x: x, y: y)
        }
    }

    public func prepareDPIStages(for deviceID: String, baseline: MouseDPIState, changes: [MouseDPIStageChange]) async {
        await prepareDPIChange(for: deviceID) { [dpiController] device in
            try await dpiController.prepareStages(device, baseline: baseline, changes: changes)
        }
    }

    /// A queued stage click must still refer to the same attachment and the table shown on screen.
    public func prepareDPIStageSwitch(for device: DeviceInfo, connection: UUID, baseline: MouseDPIState, stage: Int) async {
        guard !Task.isCancelled, manualReadConnection(for: device) == connection,
              !isDeviceBusy(device.id), MouseReadService.canRead(device),
              stage > 0, stage <= baseline.stages.count, stage != baseline.activeStage,
              let sample = mouseReadouts[device.id], sample.dpi == baseline,
              sample.interfaceID == ViperV4Adapter.controlInterface(in: device)?.id,
              !sample.issues.contains(where: { $0.field == "dpi" || $0.field == "interface" }) else { return }
        await prepareDPIStageSwitch(for: device.id, baseline: baseline, stage: stage)
    }

    func prepareDPIStageSwitch(for deviceID: String, baseline: MouseDPIState, stage: Int) async {
        await prepareDPIChange(for: deviceID) { [dpiController] device in
            try await dpiController.prepareStageSwitch(device, baseline: baseline, stage: stage)
        }
    }

    /// A DPI preview replaces the combined mouse sample without taking another battery reading.
    /// Retain its original time and error, and never publish a second observation for the same sample.
    private func retainMouseBattery(for device: DeviceInfo, interface: HIDInterface) {
        guard batteryReadouts[device.id] == nil,
              cancelledReadFields[device.id]?.contains("battery") != true,
              let previous = mouseReadouts[device.id], previous.interfaceID == interface.id,
              let expected = mouseReadingInterfaces[device.id],
              ViperV4Adapter.isSameInterface(interface, expected: expected) else { return }
        let issue = previous.issues.first { $0.field == "battery" || $0.field == "interface" }
        guard previous.batteryPercent != nil || issue != nil else { return }
        batteryReadouts[device.id] = .init(deviceID: device.id, interfaceIDs: device.interfaces.map(\.id).sorted(),
            backend: .viperV4USB, percent: previous.batteryPercent, acquiredAt: previous.readAt, source: .device, issue: issue)
    }

    @discardableResult
    private func prepareDPIChange(for deviceID: String, prepare: (DeviceInfo) async throws -> MouseDPIPlan) async -> MouseDPIPlan? {
        guard isMonitoring, !isSuspended, !Task.isCancelled, !operations.isBusy(deviceID),
              dpiRequests[deviceID] == nil, pendingDPIChanges[deviceID] == nil, pendingPollingChanges[deviceID] == nil, pendingBrightnessChanges[deviceID] == nil, pendingEffectChanges[deviceID] == nil,
              let device = devices.first(where: { $0.id == deviceID }),
              let interface = ViperV4Adapter.controlInterface(in: device),
              let ticket = operations.begin(.dpiPrepare, for: deviceID) else { return nil }
        let token = UUID()
        defer {
            if dpiRequests[deviceID]?.token == token {
                dpiRequests.removeValue(forKey: deviceID)
                dpiBusyIDs.remove(deviceID)
            }
            finishOperation(ticket)
        }
        dpiRequests[deviceID] = (token, interface)
        dpiBusyIDs.insert(deviceID)
        dpiErrors.removeValue(forKey: deviceID)
        dpiWriteResults.removeValue(forKey: deviceID)
        dpiResultInterfaces.removeValue(forKey: deviceID)
        hasRequestedQueries = true
        retainMouseBattery(for: device, interface: interface)
        mouseReadouts.removeValue(forKey: deviceID)
        mouseReadingInterfaces.removeValue(forKey: deviceID)
        do {
            let plan = try await withTaskCancellationHandler {
                try await prepare(device)
            } onCancel: {
                Task { @MainActor [weak self] in
                    guard let self, self.operations.isCurrent(ticket) else { return }
                    self.cancelDPIChange(for: deviceID)
                }
            }
            guard isMonitoring, !Task.isCancelled, operations.isCurrent(ticket), dpiRequests[deviceID]?.token == token else {
                plan.invalidate()
                return nil
            }
            guard plan.deviceID == deviceID, ViperV4Adapter.isSameInterface(plan.interface, expected: interface) else {
                plan.invalidate()
                throw MouseQueryError.deviceChanged
            }
            pendingDPIChanges[deviceID] = plan
            mouseReadouts[deviceID] = MouseTelemetry(deviceID: deviceID, interfaceID: interface.id, readAt: plan.createdAt,
                                                    batteryPercent: nil, dpi: plan.before, issues: [])
            mouseReadingInterfaces[deviceID] = plan.interface
            rememberSuccessfulReadings(for: device, fields: ["dpi", "stages"])
            record("\(device.product) DPI 变更已准备；等候用户确认，尚未写入。")
            return plan
        } catch {
            guard !Task.isCancelled, operations.isCurrent(ticket), dpiRequests[deviceID]?.token == token else { return nil }
            dpiErrors[deviceID] = error.localizedDescription
            record("DPI 准备失败：\(error.localizedDescription)", isError: true, presentError: false)
            return nil
        }
    }

    public func expireDPIChange(for deviceID: String, planID: UUID) {
        guard let plan = pendingDPIChanges[deviceID], plan.id == planID, plan.remainingValidity == .zero else { return }
        cancelDPIChange(for: deviceID, planID: planID)
        dpiErrors[deviceID] = "确认已过期，请重新选择。"
    }

    public func cancelDPIChange(for deviceID: String, planID: UUID? = nil) {
        if let planID, pendingDPIChanges[deviceID]?.id != planID { return }
        pendingDPIChanges.removeValue(forKey: deviceID)?.invalidate()
        if operations.activeOperation(for: deviceID) == .dpiPrepare {
            operations.cancelActive(for: deviceID)
            dpiRequests.removeValue(forKey: deviceID)
            dpiBusyIDs.remove(deviceID)
            syncOperationActivity()
        }
        resumeAvailabilityWaiters()
    }

    /// Called only by the confirmation sheet's explicit write button, with the displayed plan ID.
    public func confirmDPIChange(for deviceID: String, planID: UUID) async {
        guard isMonitoring, !isSuspended, !Task.isCancelled, dpiRequests[deviceID] == nil, !operations.isBusy(deviceID),
              let plan = pendingDPIChanges[deviceID], plan.id == planID,
              let ticket = operations.begin(.dpiApply, for: deviceID) else { return }
        pendingDPIChanges.removeValue(forKey: deviceID)
        let token = UUID()
        defer {
            if dpiRequests[deviceID]?.token == token {
                dpiRequests.removeValue(forKey: deviceID)
                dpiBusyIDs.remove(deviceID)
            }
            if activeDPIPlans[deviceID]?.id == plan.id { activeDPIPlans.removeValue(forKey: deviceID) }
            finishOperation(ticket)
        }
        dpiRequests[deviceID] = (token, plan.interface)
        activeDPIPlans[deviceID] = plan
        dpiBusyIDs.insert(deviceID)
        mouseReadouts.removeValue(forKey: deviceID)
        mouseReadingInterfaces.removeValue(forKey: deviceID)
        pollingReadouts.removeValue(forKey: deviceID)
        pollingReadingInterfaces.removeValue(forKey: deviceID)
        chargingReadouts.removeValue(forKey: deviceID)
        chargingReadingInterfaces.removeValue(forKey: deviceID)
        hasConfirmedDeviceWrite = true
        let change = plan.switchesStage
            ? "DPI 从第 \(plan.before.activeStage) 档切换至第 \(plan.after.activeStage) 档"
            : "第 \(plan.changedStages.map(String.init).joined(separator: "、")) 档 DPI 数值变更"
        record("用户确认 \(plan.deviceName) \(change)，提交完整表并读回。")
        let result = await withTaskCancellationHandler {
            await dpiController.apply(plan)
        } onCancel: { plan.invalidate() }
        guard isMonitoring, !Task.isCancelled, operations.isCurrent(ticket), dpiRequests[deviceID]?.token == token else { return }
        guard result.deviceID == deviceID, result.interfaceID == plan.interface.id,
              result.outcome != .verified || result.readback == plan.after else {
            dpiErrors[deviceID] = "DPI 响应与目标不一致，请重新读取设备。"
            return
        }
        dpiWriteResults[deviceID] = result
        dpiResultInterfaces[deviceID] = plan.interface
        if result.outcome == .verified, let dpi = result.readback {
            mouseReadouts[deviceID] = MouseTelemetry(deviceID: deviceID, interfaceID: plan.interface.id, readAt: result.completedAt,
                                                    batteryPercent: nil, dpi: dpi, issues: [])
            mouseReadingInterfaces[deviceID] = plan.interface
            if let device = devices.first(where: { $0.id == deviceID }) {
                rememberSuccessfulReadings(for: device, fields: ["dpi", "stages"])
            }
        }
        record(result.message, isError: result.outcome != .verified, presentError: false)
    }

    /// Also called before system sleep. An already submitted USB request cannot be recalled.
    public func invalidateDPIPlans() {
        for plan in pendingDPIChanges.values { plan.invalidate() }
        for plan in activeDPIPlans.values { plan.invalidate() }
        pendingDPIChanges.removeAll()
        activeDPIPlans.removeAll()
        for id in dpiRequests.keys { operations.cancelActive(for: id) }
        dpiRequests.removeAll()
        dpiBusyIDs.removeAll()
        syncOperationActivity()
    }

    /// Revokes every pending or not-yet-submitted setting when the window closes or a session ends.
    public func invalidateControlPlans() {
        for id in liveBrightnessControllers.keys { cancelLiveBrightness(for: id) }
        invalidateDPIPlans()
        for plan in pendingPollingChanges.values { plan.invalidate() }
        for plan in activePollingPlans.values { plan.invalidate() }
        pendingPollingChanges.removeAll()
        activePollingPlans.removeAll()
        for id in pollingWriteBusyIDs { operations.cancelActive(for: id) }
        for plan in pendingEffectChanges.values { plan.invalidate() }
        for (id, plan) in activeEffectPlans {
            plan.invalidate()
            operations.cancelActive(for: id)
        }
        pendingEffectChanges.removeAll()
        activeEffectPlans.removeAll()
        for plan in pendingBrightnessChanges.values { plan.invalidate() }
        for plan in activeBrightnessPlans.values { plan.invalidate() }
        pendingBrightnessChanges.removeAll()
        activeBrightnessPlans.removeAll()
        for id in brightnessWriteBusyIDs { operations.cancelActive(for: id) }
        syncOperationActivity()
    }

    public func preparePollingChange(for device: DeviceInfo, connection: UUID, current: Int, hertz: Int) async {
        guard !Task.isCancelled, manualReadConnection(for: device) == connection,
              let sample = pollingReadouts[device.id], sample.configuredHertz == current, sample.issue == nil,
              sample.interfaceID == PollingRateReadService.controlInterface(in: device)?.id, current != hertz,
              PollingRateControlService.supportedRates(for: device).contains(hertz) else { return }
        guard let plan = await makePollingPlan(for: device.id, hertz: hertz) else { return }
        if plan.before != current || manualReadConnection(for: device) != connection {
            cancelPollingChange(for: device.id, planID: plan.id)
            if manualReadConnection(for: device) == connection {
                pollingWriteErrors[device.id] = "回报率已变化，请核对后重新选择。"
            }
        }
    }

    public func preparePollingChange(for deviceID: String, hertz: Int) async {
        _ = await makePollingPlan(for: deviceID, hertz: hertz)
    }

    func makePollingPlan(for deviceID: String, hertz: Int) async -> PollingRatePlan? {
        guard isMonitoring, !isSuspended, !Task.isCancelled, !isDeviceBusy(deviceID),
              let device = devices.first(where: { $0.id == deviceID }),
              let interface = PollingRateReadService.controlInterface(in: device),
              let ticket = operations.begin(.pollingPrepare, for: deviceID) else { return nil }
        defer { finishOperation(ticket) }
        syncOperationActivity()
        pollingWriteErrors.removeValue(forKey: deviceID)
        pollingWriteResults.removeValue(forKey: deviceID)
        pollingResultInterfaces.removeValue(forKey: deviceID)
        pollingReadouts.removeValue(forKey: deviceID)
        pollingReadingInterfaces.removeValue(forKey: deviceID)
        hasRequestedQueries = true
        do {
            let plan = try await pollingController.prepare(device, hertz: hertz)
            guard !Task.isCancelled, operations.isCurrent(ticket), isMonitoring else { plan.invalidate(); return nil }
            guard plan.deviceID == deviceID, plan.interface.matchesSession(interface), plan.after == hertz else {
                plan.invalidate(); throw MouseQueryError.deviceChanged
            }
            pendingPollingChanges[deviceID] = plan
            pollingReadouts[deviceID] = .init(deviceID: deviceID, interfaceID: interface.id, readAt: plan.createdAt,
                configuredHertz: plan.before, issue: nil)
            pollingReadingInterfaces[deviceID] = interface
            rememberSuccessfulReadings(for: device, fields: ["polling"])
            record("\(device.product) 回报率变更已检查，等待明确确认；尚未写入。")
            return plan
        } catch {
            guard !Task.isCancelled, operations.isCurrent(ticket) else { return nil }
            pollingWriteErrors[deviceID] = error.localizedDescription
            record("回报率检查失败：\(error.localizedDescription)", isError: true, presentError: false)
            return nil
        }
    }

    public func expirePollingChange(for deviceID: String, planID: UUID) {
        guard let plan = pendingPollingChanges[deviceID], plan.id == planID, plan.remainingValidity == .zero else { return }
        cancelPollingChange(for: deviceID, planID: planID)
        pollingWriteErrors[deviceID] = "确认已过期，请重新选择。"
    }

    public func cancelPollingChange(for deviceID: String, planID: UUID? = nil) {
        if let planID, pendingPollingChanges[deviceID]?.id != planID { return }
        pendingPollingChanges.removeValue(forKey: deviceID)?.invalidate()
        if operations.activeOperation(for: deviceID) == .pollingPrepare {
            operations.cancelActive(for: deviceID)
            syncOperationActivity()
        }
        resumeAvailabilityWaiters()
    }

    public func confirmPollingChange(for deviceID: String, planID: UUID) async {
        guard isMonitoring, !isSuspended, !Task.isCancelled, !operations.isBusy(deviceID),
              let plan = pendingPollingChanges[deviceID], plan.id == planID,
              let ticket = operations.begin(.pollingApply, for: deviceID) else { return }
        pendingPollingChanges.removeValue(forKey: deviceID)
        activePollingPlans[deviceID] = plan
        defer {
            if activePollingPlans[deviceID]?.id == plan.id { activePollingPlans.removeValue(forKey: deviceID) }
            finishOperation(ticket)
        }
        syncOperationActivity()
        // RF reconfiguration makes earlier status samples historical until explicitly queried again.
        pollingReadouts.removeValue(forKey: deviceID)
        pollingReadingInterfaces.removeValue(forKey: deviceID)
        batteryReadouts.removeValue(forKey: deviceID)
        mouseReadouts.removeValue(forKey: deviceID)
        mouseReadingInterfaces.removeValue(forKey: deviceID)
        chargingReadouts.removeValue(forKey: deviceID)
        chargingReadingInterfaces.removeValue(forKey: deviceID)
        keyboardBatteryReadouts.removeValue(forKey: deviceID)
        keyboardChargingReadouts.removeValue(forKey: deviceID)
        keyboardReadingInterfaces.removeValue(forKey: deviceID)
        hasConfirmedDeviceWrite = true
        record("用户确认 \(plan.deviceName) 回报率 \(plan.before) → \(plan.after) Hz；单次提交并读回。")
        let result = await withTaskCancellationHandler {
            await pollingController.apply(plan)
        } onCancel: { plan.invalidate() }
        guard !Task.isCancelled, operations.isCurrent(ticket), isMonitoring else { return }
        guard result.deviceID == deviceID, result.interfaceID == plan.interface.id else {
            pollingWriteErrors[deviceID] = "控制结果身份不匹配；操作结果不确定，请重新读取。"
            return
        }
        guard result.outcome != .verified || (result.attemptedWrite && result.readback == plan.after) else {
            let message = "回报率读回与目标不一致，请重新读取。"
            pollingWriteErrors[deviceID] = message
            record(message, isError: true, presentError: false)
            return
        }
        pollingWriteResults[deviceID] = result
        pollingResultInterfaces[deviceID] = plan.interface
        if result.outcome == .verified, let hertz = result.readback {
            pollingReadouts[deviceID] = .init(deviceID: deviceID, interfaceID: plan.interface.id,
                readAt: result.completedAt, configuredHertz: hertz, issue: nil)
            pollingReadingInterfaces[deviceID] = plan.interface
            if let device = devices.first(where: { $0.id == deviceID }) { rememberSuccessfulReadings(for: device, fields: ["polling"]) }
        }
        record(result.message, isError: result.outcome != .verified, presentError: false)
    }

    public func canAdjustLiveBrightness(for deviceID: String) -> Bool {
        guard let target = devices.first(where: { $0.id == deviceID }),
              ReclusaLightingAdapter.controlInterface(in: target) != nil,
              isMonitoring, !isSuspended, !drainingOperationIDs.contains(deviceID),
              pendingDPIChanges[deviceID] == nil, pendingPollingChanges[deviceID] == nil,
              pendingBrightnessChanges[deviceID] == nil else { return false }
        if operations.isBusy(deviceID) {
            return operations.activeOperation(for: deviceID) == .brightnessApply
                && liveBrightnessControllers[deviceID]?.controller.target != nil
        }
        return true
    }

    /// Only explicit slider/button edits enter this path. Discovery and reads never submit a value.
    public func setKeyboardBrightness(for deviceID: String, percent: Int) {
        guard (0...100).contains(percent), canAdjustLiveBrightness(for: deviceID),
              let device = devices.first(where: { $0.id == deviceID }),
              let interface = ReclusaLightingAdapter.controlInterface(in: device),
              let generation = operations.generation(for: deviceID) else { return }
        if liveBrightnessControllers[deviceID]?.generation != generation {
            guard liveBrightnessControllers[deviceID]?.controller.hasWork != true else { return }
            let controller = LiveBrightnessController(onStateChange: { [weak self] in
                guard let self else { return }
                self.liveBrightnessTargets[deviceID] = self.liveBrightnessControllers[deviceID]?.controller.target
                self.resumeAvailabilityWaiters()
            }, apply: { [weak self] percent, permit in
                guard let self else { return false }
                return await self.applyLiveBrightness(deviceID: deviceID, interface: interface,
                    generation: generation, percent: percent, permit: permit)
            })
            liveBrightnessControllers[deviceID] = (generation, controller)
        }
        brightnessWriteErrors.removeValue(forKey: deviceID)
        _ = liveBrightnessControllers[deviceID]?.controller.submit(percent: percent)
    }

    public func cancelLiveBrightness(for deviceID: String) {
        liveBrightnessControllers[deviceID]?.controller.cancel()
        if operations.activeOperation(for: deviceID) == .brightnessApply,
           activeBrightnessPlans[deviceID] == nil {
            operations.cancelActive(for: deviceID)
            syncOperationActivity()
        }
    }

    private func applyLiveBrightness(deviceID: String, interface: HIDInterface, generation: UUID,
                                     percent: Int, permit: LiveBrightnessPermit) async -> Bool {
        guard isMonitoring, !isSuspended, !Task.isCancelled, permit.isUsable,
              operations.generation(for: deviceID) == generation,
              let device = devices.first(where: { $0.id == deviceID }),
              ReclusaLightingAdapter.controlInterface(in: device)?.matchesSession(interface) == true,
              let ticket = operations.begin(.brightnessApply, for: deviceID) else { return false }
        defer { finishOperation(ticket) }
        syncOperationActivity()
        keyboardBrightnessReadouts.removeValue(forKey: deviceID)
        brightnessReadingInterfaces.removeValue(forKey: deviceID)
        brightnessWriteResults.removeValue(forKey: deviceID)
        brightnessResultInterfaces.removeValue(forKey: deviceID)
        hasRequestedQueries = true
        hasConfirmedDeviceWrite = true
        let result = await withTaskCancellationHandler {
            await liveBrightnessService.set(device, percent: percent, permit: permit)
        } onCancel: { permit.invalidate() }
        guard !Task.isCancelled, isMonitoring, operations.isCurrent(ticket) else { return false }
        guard result.deviceID == deviceID, result.interfaceID == interface.id else {
            brightnessWriteErrors[deviceID] = "亮度响应与当前设备不匹配，请重新读取。"
            return false
        }
        if result.outcome == .verified {
            guard let reading = result.readback, reading.hasValue, reading.deviceID == deviceID,
                  reading.interfaceID == interface.id, reading.profileID == 1,
                  reading.rawBrightness == (try? ReclusaBrightnessProtocol.raw(forPercent: percent)) else {
                brightnessWriteErrors[deviceID] = "亮度读回与目标不一致，请重新读取。"
                return false
            }
            keyboardBrightnessReadouts[deviceID] = reading
            brightnessReadingInterfaces[deviceID] = interface
            rememberSuccessfulReadings(for: device, fields: ["brightness"])
        }
        brightnessWriteResults[deviceID] = result
        brightnessResultInterfaces[deviceID] = interface
        record(result.message, isError: result.outcome != .verified, presentError: false)
        return result.outcome == .verified
    }

    public func prepareBrightnessChange(for deviceID: String, percent: Int) async {
        _ = await makeBrightnessPlan(for: deviceID, percent: percent)
    }

    public func huntsmanConnection(for device: DeviceInfo) -> UUID? {
        guard isMonitoring, !isSuspended, devices.contains(device),
              HuntsmanLightingAdapter.controlInterface(in: device) != nil else { return nil }
        return operations.connection(for: device)
    }

    public func huntsmanBrightnessTarget(for device: DeviceInfo) -> HuntsmanBrightnessTarget? {
        guard let connection = huntsmanConnection(for: device),
              let interface = HuntsmanLightingAdapter.controlInterface(in: device),
              brightnessReadingInterfaces[device.id] == interface,
              let reading = keyboardBrightnessReadouts[device.id], reading.hasValue,
              reading.deviceID == device.id, reading.interfaceID == interface.id,
              reading.regionID == HuntsmanBrightnessProtocol.backlight else { return nil }
        return .init(device: device, connection: connection, reading: reading)
    }

    @discardableResult
    public func prepareHuntsmanBrightnessChange(_ target: HuntsmanBrightnessTarget, percent: Int) async -> KeyboardBrightnessPlan? {
        guard target == huntsmanBrightnessTarget(for: target.device), target.reading.percent != percent,
              let raw = try? HuntsmanBrightnessProtocol.raw(forPercent: percent),
              target.reading.rawBrightness != raw else { return nil }
        return await prepareBrightness(for: target.device.id, percent: percent, huntsman: target)
    }

    // Reclusa only. Huntsman profiles require a current HuntsmanBrightnessTarget.
    func makeBrightnessPlan(for deviceID: String, percent: Int) async -> KeyboardBrightnessPlan? {
        await prepareBrightness(for: deviceID, percent: percent, huntsman: nil)
    }

    private func prepareBrightness(for deviceID: String, percent: Int,
                                   huntsman: HuntsmanBrightnessTarget?) async -> KeyboardBrightnessPlan? {
        guard isMonitoring, !isSuspended, !Task.isCancelled, !isDeviceBusy(deviceID),
              let device = devices.first(where: { $0.id == deviceID }) else { return nil }
        let route = huntsman == nil ? ReclusaLightingAdapter.controlInterface(in: device)
            : HuntsmanLightingAdapter.controlInterface(in: device)
        guard let interface = route,
              let ticket = operations.begin(.brightnessPrepare, for: deviceID) else { return nil }
        defer { finishOperation(ticket) }
        syncOperationActivity()
        brightnessWriteErrors.removeValue(forKey: deviceID)
        brightnessWriteResults.removeValue(forKey: deviceID)
        brightnessResultInterfaces.removeValue(forKey: deviceID)
        if huntsman == nil {
            keyboardBrightnessReadouts.removeValue(forKey: deviceID)
            brightnessReadingInterfaces.removeValue(forKey: deviceID)
        }
        hasRequestedQueries = true
        do {
            let controller = huntsman == nil ? brightnessController : huntsmanController
            let plan = try await controller.prepare(device, percent: percent)
            guard !Task.isCancelled, operations.isCurrent(ticket), isMonitoring else { plan.invalidate(); return nil }
            guard plan.deviceID == deviceID, plan.interface.matchesSession(interface),
                  plan.before.hasValue, plan.before.deviceID == deviceID, plan.before.interfaceID == interface.id,
                  plan.huntsmanDevice == huntsman?.device, plan.afterPercent == percent else {
                plan.invalidate(); throw DeviceQueryError.deviceChanged
            }
            if let huntsman {
                guard huntsman == huntsmanBrightnessTarget(for: device), plan.isUsable, plan.interface == interface,
                      plan.before.regionID == HuntsmanBrightnessProtocol.backlight,
                      plan.afterRaw == (try? HuntsmanBrightnessProtocol.raw(forPercent: percent)) else {
                    plan.invalidate(); throw DeviceQueryError.deviceChanged
                }
                guard huntsman.reading.rawBrightness == plan.before.rawBrightness else {
                    plan.invalidate()
                    throw DeviceQueryError.malformed("亮度已变化，请重新读取。")
                }
            }
            pendingBrightnessChanges[deviceID] = plan
            keyboardBrightnessReadouts[deviceID] = plan.before
            brightnessReadingInterfaces[deviceID] = interface
            rememberSuccessfulReadings(for: device, fields: ["brightness"])
            record("\(device.product) 亮度变更已检查，等待明确确认；尚未写入。")
            return plan
        } catch {
            guard !Task.isCancelled, operations.isCurrent(ticket) else { return nil }
            keyboardBrightnessReadouts.removeValue(forKey: deviceID)
            brightnessReadingInterfaces.removeValue(forKey: deviceID)
            brightnessWriteErrors[deviceID] = error.localizedDescription
            record("亮度检查失败：\(error.localizedDescription)", isError: true, presentError: false)
            return nil
        }
    }

    public func cancelBrightnessChange(for deviceID: String, planID: UUID) {
        guard pendingBrightnessChanges[deviceID]?.id == planID else { return }
        cancelBrightnessChange(for: deviceID)
    }

    public func cancelBrightnessChange(for deviceID: String) {
        pendingBrightnessChanges.removeValue(forKey: deviceID)?.invalidate()
        if operations.activeOperation(for: deviceID) == .brightnessPrepare {
            operations.cancelActive(for: deviceID)
            syncOperationActivity()
        }
        resumeAvailabilityWaiters()
    }

    public func confirmBrightnessChange(for deviceID: String, planID: UUID) async {
        guard isMonitoring, !isSuspended, !Task.isCancelled, !operations.isBusy(deviceID),
              let plan = pendingBrightnessChanges[deviceID], plan.id == planID else { return }
        if let device = plan.huntsmanDevice {
            guard plan.isUsable, huntsmanBrightnessTarget(for: device)?.reading == plan.before else {
                cancelBrightnessChange(for: deviceID, planID: planID)
                brightnessWriteErrors[deviceID] = "确认已失效，请重新检查亮度。"
                return
            }
        }
        guard let ticket = operations.begin(.brightnessApply, for: deviceID) else { return }
        pendingBrightnessChanges.removeValue(forKey: deviceID)
        activeBrightnessPlans[deviceID] = plan
        defer {
            if activeBrightnessPlans[deviceID]?.id == plan.id { activeBrightnessPlans.removeValue(forKey: deviceID) }
            finishOperation(ticket)
        }
        syncOperationActivity()
        keyboardBrightnessReadouts.removeValue(forKey: deviceID)
        brightnessReadingInterfaces.removeValue(forKey: deviceID)
        hasConfirmedDeviceWrite = true
        record("用户确认 \(plan.deviceName) 亮度配置 → \(plan.afterPercent)%；单次提交并读回。")
        let result = await withTaskCancellationHandler {
            await (plan.isHuntsman ? huntsmanController : brightnessController).apply(plan)
        } onCancel: { plan.invalidate() }
        guard !Task.isCancelled, operations.isCurrent(ticket), isMonitoring else { return }
        guard result.deviceID == deviceID, result.interfaceID == plan.interface.id else {
            brightnessWriteErrors[deviceID] = "控制结果身份不匹配；结果不确定，请重新读取。"
            return
        }
        if result.outcome == .verified {
            guard result.attemptedWrite, !plan.isHuntsman || result.huntsmanTargetRaw == plan.afterRaw,
                  let reading = result.readback, reading.hasValue,
                  reading.deviceID == deviceID, reading.interfaceID == plan.interface.id,
                  reading.profileID == plan.before.profileID, reading.regionID == plan.before.regionID,
                  reading.rawBrightness == plan.afterRaw else {
                brightnessWriteErrors[deviceID] = "亮度读回与确认目标不一致；结果不确定，请重新读取。"
                return
            }
            keyboardBrightnessReadouts[deviceID] = reading
            brightnessReadingInterfaces[deviceID] = plan.interface
            if let device = devices.first(where: { $0.id == deviceID }) { rememberSuccessfulReadings(for: device, fields: ["brightness"]) }
        }
        brightnessWriteResults[deviceID] = result
        brightnessResultInterfaces[deviceID] = plan.interface
        record(result.message, isError: result.outcome != .verified, presentError: false)
    }

    public func clearError() { lastError = nil }
    public func snapshotData() throws -> Data {
        try DiagnosticSnapshot(interfaces: interfaces, batteryReadouts: batteryReadouts, mouseReadouts: mouseReadouts, dpiWriteResults: dpiWriteResults, pollingWriteResults: pollingWriteResults,
                               systemBatteryReadings: systemBatteryReadings,
                               pollingReadouts: pollingReadouts,
                               chargingReadouts: chargingReadouts,
                               keyboardBatteryReadouts: keyboardBatteryReadouts, keyboardChargingReadouts: keyboardChargingReadouts,
                               keyboardBrightnessReadouts: keyboardBrightnessReadouts,
                               huntsmanEffectReadouts: huntsmanEffectReadouts, viperSideButtonReadouts: viperSideButtonReadouts,
                               brightnessWriteResults: brightnessWriteResults, effectWriteResults: effectWriteResults,
                               readSummaries: Dictionary(uniqueKeysWithValues: devices.map { ($0.id, readSummary(for: $0.id)) }),
                               activities: Dictionary(uniqueKeysWithValues: devices.map { ($0.id, capabilityActivity(for: $0.id)) }),
                               isMonitoring: isMonitoring, isSuspended: isSuspended,
                               queriesRequested: hasRequestedQueries, systemMetadataRequested: hasRequestedSystemMetadata,
                               automaticBatteryRequested: hasRequestedAutomaticBattery,
                               settingRequested: hasConfirmedDeviceWrite,
                               simulation: isSimulation).jsonData()
    }
    public func reportError(_ message: String) { record(message, isError: true) }

    private func invalidateDisconnectedReads() {
        // The same control interface can survive a changed sibling or USB layout.
        // Revoke any plan before an asynchronous preflight can consume its permit.
        for device in devices where operations.connection(for: device) == nil {
            let id = device.id
            viperSideButtonReadouts.removeValue(forKey: id)
            lastSuccessfulReadings[id]?.removeValue(forKey: "sideButtons")
            cancelledReadFields[id]?.remove("sideButtons")
            activeDPIPlans[id]?.invalidate()
            activePollingPlans[id]?.invalidate()
            activeBrightnessPlans[id]?.invalidate()
            if pendingDPIChanges[id] != nil { cancelDPIChange(for: id) }
            if pendingPollingChanges[id] != nil { cancelPollingChange(for: id) }
            if pendingBrightnessChanges[id] != nil { cancelBrightnessChange(for: id) }
            if liveBrightnessControllers[id] != nil { cancelLiveBrightness(for: id) }
        }
        let changed = operations.reconcile(isSuspended ? [] : devices)
        for id in changed {
            cancelLiveBrightness(for: id)
            pendingEffectChanges.removeValue(forKey: id)?.invalidate()
            activeEffectPlans.removeValue(forKey: id)?.invalidate()
            effectWriteResults.removeValue(forKey: id)
            huntsmanEffectReadouts.removeValue(forKey: id)
            viperSideButtonReadouts.removeValue(forKey: id)
        }
        liveBrightnessControllers = liveBrightnessControllers.filter { !changed.contains($0.key) || $0.value.controller.hasWork }
        for id in changed { lastSuccessfulReadings.removeValue(forKey: id); cancelledReadFields.removeValue(forKey: id); batteryReadouts.removeValue(forKey: id) }
        syncOperationActivity()
        let connected = Dictionary(uniqueKeysWithValues: devices.map { ($0.id, $0) })
        // A non-control interface can appear without changing the control session.
        // Never revive a standalone reading if that interface disappears again.
        batteryReadouts = batteryReadouts.filter { id, reading in
            guard let device = connected[id] else { return false }
            return reading.matches(device)
        }
        let lighting = Dictionary(uniqueKeysWithValues: devices.compactMap { device in
            KeyboardBrightnessReadRoute.resolve(device).map { (device.id, $0.interface) }
        })
        keyboardBrightnessReadouts = keyboardBrightnessReadouts.filter { id, reading in
            guard !changed.contains(id), let device = connected[id],
                  let current = KeyboardBrightnessReadRoute.resolve(device)?.interface,
                  let expected = brightnessReadingInterfaces[id] else { return false }
            return reading.interfaceID == current.id && current.matchesSession(expected)
        }
        brightnessReadingInterfaces = brightnessReadingInterfaces.filter { keyboardBrightnessReadouts[$0.key] != nil }
        for (id, plan) in pendingBrightnessChanges where lighting[id]?.matchesSession(plan.interface) != true {
            cancelBrightnessChange(for: id)
        }
        for (id, plan) in activeBrightnessPlans where lighting[id]?.matchesSession(plan.interface) != true {
            activeBrightnessPlans.removeValue(forKey: id)?.invalidate()
        }
        brightnessWriteErrors = brightnessWriteErrors.filter { !changed.contains($0.key) && lighting[$0.key] != nil }
        brightnessWriteResults = brightnessWriteResults.filter { id, result in
            guard !changed.contains(id), let current = lighting[id], let expected = brightnessResultInterfaces[id] else { return false }
            return result.interfaceID == current.id && current.matchesSession(expected)
        }
        brightnessResultInterfaces = brightnessResultInterfaces.filter { brightnessWriteResults[$0.key] != nil }
        let keyboard = Dictionary(uniqueKeysWithValues: devices.compactMap { device in
            KeyboardPowerReadService.controlInterface(in: device).map { (device.id, $0) }
        })
        keyboardBatteryReadouts = keyboardBatteryReadouts.filter { id, result in
            guard let current = keyboard[id], let expected = keyboardReadingInterfaces[id] else { return false }
            return result.interfaceID == current.id && current.matchesSession(expected)
        }
        keyboardChargingReadouts = keyboardChargingReadouts.filter { id, result in
            guard let current = keyboard[id], let expected = keyboardReadingInterfaces[id] else { return false }
            return result.interfaceID == current.id && current.matchesSession(expected)
        }
        keyboardReadingInterfaces = keyboardReadingInterfaces.filter { keyboardBatteryReadouts[$0.key] != nil || keyboardChargingReadouts[$0.key] != nil }
        systemBatteryReadings = systemBatteryReadings.filter { id, value in
            connected[id].map { value.matches($0) && batteryReadingDevices[id] == $0 } ?? false
        }
        batteryReadingDevices = batteryReadingDevices.filter { systemBatteryReadings[$0.key] != nil }
        let current = Dictionary(uniqueKeysWithValues: devices.compactMap { device in
            ViperV4Adapter.controlInterface(in: device).map { (device.id, $0) }
        })
        mouseReadouts = mouseReadouts.filter { id, value in
            guard let current = current[id], let expected = mouseReadingInterfaces[id] else { return false }
            return value.interfaceID == current.id && ViperV4Adapter.isSameInterface(current, expected: expected)
        }
        mouseReadingInterfaces = mouseReadingInterfaces.filter { mouseReadouts[$0.key] != nil }
        let pollingRoutes = Dictionary(uniqueKeysWithValues: devices.compactMap { device in
            PollingRateReadService.controlInterface(in: device).map { (device.id, $0) }
        })
        pollingReadouts = pollingReadouts.filter { id, value in
            guard let current = pollingRoutes[id], let expected = pollingReadingInterfaces[id] else { return false }
            return value.interfaceID == current.id && ViperV4Adapter.isSameInterface(current, expected: expected)
        }
        pollingReadingInterfaces = pollingReadingInterfaces.filter { pollingReadouts[$0.key] != nil }
        chargingReadouts = chargingReadouts.filter { id, value in
            guard let current = current[id], let expected = chargingReadingInterfaces[id] else { return false }
            return value.interfaceID == current.id && ViperV4Adapter.isSameInterface(current, expected: expected)
        }
        chargingReadingInterfaces = chargingReadingInterfaces.filter { chargingReadouts[$0.key] != nil }
        for (id, plan) in pendingDPIChanges where current[id].map({ ViperV4Adapter.isSameInterface($0, expected: plan.interface) }) != true {
            cancelDPIChange(for: id)
        }
        for (id, request) in dpiRequests where current[id].map({ ViperV4Adapter.isSameInterface($0, expected: request.interface) }) != true {
            activeDPIPlans.removeValue(forKey: id)?.invalidate()
            dpiRequests.removeValue(forKey: id)
        }
        for (id, plan) in pendingPollingChanges where pollingRoutes[id]?.matchesSession(plan.interface) != true {
            cancelPollingChange(for: id)
        }
        for (id, plan) in activePollingPlans where pollingRoutes[id]?.matchesSession(plan.interface) != true {
            activePollingPlans.removeValue(forKey: id)?.invalidate()
        }
        pollingWriteErrors = pollingWriteErrors.filter { pollingRoutes[$0.key] != nil }
        pollingWriteResults = pollingWriteResults.filter { id, result in
            guard let current = pollingRoutes[id], let expected = pollingResultInterfaces[id] else { return false }
            return result.interfaceID == current.id && current.matchesSession(expected)
        }
        pollingResultInterfaces = pollingResultInterfaces.filter { pollingWriteResults[$0.key] != nil }
        dpiBusyIDs = Set(dpiRequests.keys)
        dpiErrors = dpiErrors.filter { current[$0.key] != nil }
        dpiWriteResults = dpiWriteResults.filter { id, result in
            guard let current = current[id], let expected = dpiResultInterfaces[id] else { return false }
            return current.id == result.interfaceID && ViperV4Adapter.isSameInterface(current, expected: expected)
        }
        dpiResultInterfaces = dpiResultInterfaces.filter { dpiWriteResults[$0.key] != nil }
    }

    /// Passive capture. No transport, system snapshot or timer is started by rendering this plan.
    public var batteryBatchPlan: BatteryBatchPlan {
        let entries: [BatteryBatchPlan.Entry] = physicalDevices.compactMap { device in
            guard let target = batteryTarget(for: device),
                  BatteryBatchRoute.allows(device, backend: target.backend) else { return nil }
            return .init(device: device, target: target, revision: isDeviceBusy(device.id) ? nil : operations.revision(for: device.id))
        }
        // Do the short USB queries first. The OS fallback is loaded lazily, at most once.
        return BatteryBatchPlan(entries: entries.filter { $0.target.backend != .macOSBluetoothBattery }
            + entries.filter { $0.target.backend == .macOSBluetoothBattery })
    }

    /// Launch only on an explicit click. The batch never waits for a pending edit or
    /// re-enumerates to find new candidates, and does not hold any device open between reads.
    @discardableResult public func refreshBatteries(_ plan: BatteryBatchPlan) async -> BatteryBatchResult? {
        guard isMonitoring, !isSuspended, !Task.isCancelled, batteryBatchProgress == nil,
              plan.readyCount > 0 else { return nil }
        var result = BatteryBatchResult()
        lastBatteryBatch = nil
        batteryBatchProgress = .init(completed: 0, total: plan.count)
        let scope = HIDReadScope()
        batteryBatchScope = scope
        defer { batteryBatchProgress = nil; batteryBatchScope = nil }
        var bluetooth: (any SystemBatteryReadingService)?
        let startRevision = discoveryRevision
        var completed: [String: BatteryReading] = [:]
        for entry in plan.entries {
            guard !Task.isCancelled, isMonitoring, !isSuspended else { return nil }
            let device = entry.device
            if let revision = entry.revision, operations.revision(for: device.id) == revision,
               devices.contains(device), batteryTarget(for: device) == entry.target, !isDeviceBusy(device.id) {
                if entry.target.backend == .macOSBluetoothBattery, bluetooth == nil {
                    bluetooth = (systemBatteryReader as? any BatteryBatchReaderProviding)?.makeBatchReader(scope: scope) ?? systemBatteryReader
                }
                if let reading = await readBattery(for: device, target: entry.target, origin: .manual,
                                                   systemReader: bluetooth ?? systemBatteryReader) {
                    completed[device.id] = reading
                    if reading.isValid { result.updated += 1 } else { result.failed += 1 }
                } else { result.skipped += 1 }
            } else { result.skipped += 1 }
            batteryBatchProgress = .init(completed: result.total, total: plan.count)
        }
        guard !Task.isCancelled, isMonitoring, !isSuspended else { return nil }
        // A newer individual read can replace an early result while another device is still pending.
        if startRevision == discoveryRevision, completed.allSatisfy({ batteryReadouts[$0.key] == $0.value }),
           plan.entries.allSatisfy({
            devices.contains($0.device) && batteryTarget(for: $0.device) == $0.target
        }) {
            lastBatteryBatch = result
        }
        record("批量刷新电量 · " + result.summary)
        return result
    }

    public var batteryTargets: [BatteryRefreshTarget] {
        devices.compactMap { batteryTarget(for: $0) }
    }

    /// Capture the session when presenting a battery action, before a menu or task can outlive it.
    public func batteryTarget(for device: DeviceInfo) -> BatteryRefreshTarget? {
        guard isMonitoring, !isSuspended, operations.connection(for: device) != nil, let session = operations.generation(for: device.id),
              let backend = DeviceReadRegistry.backends(for: device).first else { return nil }
        return .init(deviceID: device.id, sessionID: session, backend: backend)
    }

    public func isDeviceBusy(_ id: String) -> Bool {
        liveBrightnessControllers[id]?.controller.hasWork == true || operations.isBusy(id) || pendingDPIChanges[id] != nil || pendingPollingChanges[id] != nil || pendingBrightnessChanges[id] != nil || pendingEffectChanges[id] != nil
    }

    /// Waits for the current session's existing work without polling or issuing a query.
    /// Callers still use the ordinary read methods, which recheck availability before I/O.
    public func waitUntilAvailable(for deviceID: String) async -> Bool {
        let id = UUID()
        let available = await withTaskCancellationHandler {
            guard !Task.isCancelled, isMonitoring, !isSuspended,
                  let generation = operations.generation(for: deviceID) else { return false }
            guard isDeviceBusy(deviceID) else { return true }
            return await withCheckedContinuation { continuation in
                // Cancellation may precede registration; its queued MainActor handler
                // cannot be relied on to find the continuation in that case.
                guard !Task.isCancelled else { continuation.resume(returning: false); return }
                availabilityWaiters[id] = .init(deviceID: deviceID, generation: generation,
                                                continuation: continuation)
                resumeAvailabilityWaiters()
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.availabilityWaiters.removeValue(forKey: id)?.continuation.resume(returning: false)
            }
        }
        return available && !Task.isCancelled
    }

    private func resumeAvailabilityWaiters() {
        for (id, waiter) in availabilityWaiters {
            let valid = isMonitoring && !isSuspended
                && operations.generation(for: waiter.deviceID) == waiter.generation
            guard !valid || !isDeviceBusy(waiter.deviceID) else { continue }
            // Remove before resuming so cancellation and later notifications are idempotent.
            availabilityWaiters.removeValue(forKey: id)?.continuation.resume(returning: valid)
        }
    }

    public func batterySummary(for device: DeviceInfo) -> MenuBatterySummary? {
        batterySummary(for: device, assessment: adapterAssessment(for: device))
    }

    public func cardSummary(for device: DeviceInfo) -> DeviceCardSummary {
        let assessment = adapterAssessment(for: device)
        return DeviceCardSummary(assessment: assessment, batteryReading: batterySummary(for: device, assessment: assessment))
    }

    private func batterySummary(for device: DeviceInfo, assessment: AdapterAssessment) -> MenuBatterySummary? {
        guard assessment.capability("battery")?.session.state == .succeeded else { return nil }
        if let reading = batteryReadouts[device.id] {
            guard reading.isValid, let percent = reading.percent else { return nil }
            return .init(percent: percent, source: isSimulation ? "模拟服务 · 非硬件证据" : reading.sourceTitle, acquiredAt: reading.acquiredAt)
        }
        guard let summary = MenuBatterySummary.choose(mouse: mouseReadouts[device.id], system: systemBatteryReadings[device.id],
                                                       keyboard: keyboardBatteryReadouts[device.id]) else { return nil }
        return isSimulation ? .init(percent: summary.percent, source: "模拟服务 · 非硬件证据", acquiredAt: summary.acquiredAt) : summary
    }

    /// An explicit action, or the opt-in scheduler after its separate hardware acceptance gate.
    @discardableResult public func readBattery(for deviceID: String, origin: BatteryReadingOrigin = .manual) async -> BatteryReading? {
        guard let device = devices.first(where: { $0.id == deviceID }),
              let target = batteryTarget(for: device) else { return nil }
        return await readBattery(for: device, target: target, origin: origin)
    }

    /// A reconnect can reuse a device ID. An additional interface can also change
    /// the displayed device without invalidating the controller's generation.
    @discardableResult public func readBattery(for device: DeviceInfo, target: BatteryRefreshTarget,
                                               origin: BatteryReadingOrigin = .manual) async -> BatteryReading? {
        await readBattery(for: device, target: target, origin: origin, systemReader: systemBatteryReader)
    }

    private func readBattery(for device: DeviceInfo, target: BatteryRefreshTarget, origin: BatteryReadingOrigin,
                             systemReader: any SystemBatteryReadingService) async -> BatteryReading? {
        let deviceID = device.id
        guard devices.contains(device), batteryTarget(for: device) == target,
              origin == .manual || BatteryRefreshEligibility.allows(target.backend, simulation: isSimulation),
              let ticket = beginRead(.battery, for: deviceID) else { return nil }
        defer { finishOperation(ticket) }
        batteryReadouts.removeValue(forKey: deviceID)
        // This request supersedes every current battery source. Successful
        // samples remain in history; unrelated DPI/charging data stays intact.
        if let previous = mouseReadouts[deviceID] {
            let remaining = previous.issues.filter { $0.field != "battery" && $0.field != "interface" }
            if previous.dpi == nil, remaining.isEmpty {
                // A failed open or first battery GET prevented the combined reader from asking for DPI.
                mouseReadouts.removeValue(forKey: deviceID)
                mouseReadingInterfaces.removeValue(forKey: deviceID)
            } else {
                mouseReadouts[deviceID] = .init(deviceID: previous.deviceID, interfaceID: previous.interfaceID,
                    readAt: previous.readAt, batteryPercent: nil, dpi: previous.dpi, issues: remaining)
            }
        }
        keyboardBatteryReadouts.removeValue(forKey: deviceID)
        if keyboardChargingReadouts[deviceID] == nil { keyboardReadingInterfaces.removeValue(forKey: deviceID) }
        systemBatteryReadings.removeValue(forKey: deviceID)
        batteryReadingDevices.removeValue(forKey: deviceID)
        if origin == .automatic { hasRequestedAutomaticBattery = true }
        if target.backend == .macOSBluetoothBattery { hasRequestedSystemMetadata = true } else { hasRequestedQueries = true }
        record("\(origin == .manual ? "手动" : "定时")读取 \(device.id) 的电量；不查询 DPI 或修改设置。")
        let result: BatteryReading = await performRead(ticket) {
            switch target.backend {
            case .viperV4USB: return await self.batteryReader.read(device)
            case .blackWidowLowProfileUSB, .reclusaMini65USB:
                let value = await self.keyboardPowerReader.read(device, field: .battery)
                return .init(deviceID: value.deviceID, interfaceIDs: device.interfaces.map(\.id).sorted(), backend: target.backend,
                    percent: value.matches(device, field: .battery) ? value.batteryPercent : nil, acquiredAt: value.readAt, source: .device,
                    issue: !value.matches(device, field: .battery) ? .init(field: "battery", message: "电量响应身份不匹配", kind: .protocolMismatch)
                        : value.issue ?? (value.hasValue ? nil : .init(field: "battery", message: "没有有效电量", kind: .invalidData)))
            case .macOSBluetoothBattery:
                let value = await systemReader.read(device)
                return .init(deviceID: value.deviceID, interfaceIDs: value.interfaceIDs, backend: target.backend,
                    percent: value.source != nil ? value.percent : nil, acquiredAt: value.acquiredAt, source: .systemCache,
                    issue: value.issue.map { .init(field: "battery", message: $0, kind: value.failureKind) }
                        ?? value.failureKind.map { .init(field: "battery", message: $0.title, kind: $0) },
                    systemSource: value.source)
            }
        }
        guard !Task.isCancelled, operations.isCurrent(ticket), let current = devices.first(where: { $0.id == deviceID }) else { return nil }
        let reading: BatteryReading
        if current == device, result.matches(current), result.backend == target.backend {
            reading = result
        } else {
            // The control session can survive a change to another HID interface.
            // Record the rejected attempt so an older combined battery reading
            // cannot become current again. Do not trust the result's value or time.
            reading = .init(deviceID: current.id, interfaceIDs: current.interfaces.map(\.id).sorted(), backend: target.backend,
                percent: nil, acquiredAt: Date(), source: target.backend == .macOSBluetoothBattery ? .systemCache : .device,
                issue: .init(field: "battery", message: "本次电量响应与当前设备或接口不匹配，已丢弃；请重新读取。", kind: .protocolMismatch))
        }
        batteryReadouts[deviceID] = reading
        rememberSuccessfulReadings(for: current, fields: ["battery"])
        batteryObservations.send(.init(target: target, deviceName: device.product, reading: reading, origin: origin, simulation: isSimulation))
        if let issue = reading.issue { record("\(device.id) · 电量：\(issue.message)", isError: true, presentError: false) }
        return reading
    }

    private func publishBattery(_ device: DeviceInfo, ticket: DeviceOperationTicket, percent: Int?, at: Date,
                                source: BatteryValueSource, issue: MouseReadIssue?) {
        guard let backend = DeviceReadRegistry.backends(for: device).first else { return }
        let reading = BatteryReading(deviceID: device.id, interfaceIDs: device.interfaces.map(\.id).sorted(), backend: backend,
                                     percent: percent, acquiredAt: at, source: source, issue: issue)
        batteryObservations.send(.init(target: .init(deviceID: device.id, sessionID: ticket.generation, backend: backend),
            deviceName: device.product, reading: reading, origin: .manual, simulation: isSimulation))
    }

    private func beginRead(_ operation: DeviceOperation, for deviceID: String) -> DeviceOperationTicket? {
        guard isMonitoring, !isSuspended, !Task.isCancelled, !dpiBusyIDs.contains(deviceID),
              liveBrightnessControllers[deviceID]?.controller.hasWork != true,
              pendingDPIChanges[deviceID] == nil, pendingPollingChanges[deviceID] == nil, pendingBrightnessChanges[deviceID] == nil, pendingEffectChanges[deviceID] == nil,
              let ticket = operations.begin(operation, for: deviceID) else { return nil }
        if operation.fields.contains("battery"), lastBatteryBatch != nil { lastBatteryBatch = nil }
        cancelledReadFields[deviceID]?.subtract(operation.fields)
        syncOperationActivity()
        return ticket
    }

    private func performRead<Value: Sendable>(_ ticket: DeviceOperationTicket,
                                              operation: () async -> Value) async -> Value {
        await withTaskCancellationHandler {
            await HIDReadScope.$current.withValue(ticket.readScope) { await operation() }
        } onCancel: {
            ticket.readScope.cancel()
            Task { @MainActor [weak self] in
                guard let self, self.operations.isCurrent(ticket) else { return }
                self.operations.cancel(ticket)
                self.cancelledReadFields[ticket.deviceID, default: []].formUnion(ticket.operation.fields)
                self.syncOperationActivity()
            }
        }
    }

    private func finishOperation(_ ticket: DeviceOperationTicket) {
        // Also cover cancellation observed before its MainActor handler was scheduled.
        if Task.isCancelled, operations.isCurrent(ticket), !ticket.operation.fields.isEmpty {
            cancelledReadFields[ticket.deviceID, default: []].formUnion(ticket.operation.fields)
        }
        operations.finish(ticket)
        syncOperationActivity()
    }

    private func syncOperationActivity() {
        func ids(_ operation: DeviceOperation) -> Set<String> {
            Set(devices.filter { operations.activeOperation(for: $0.id) == operation }.map(\.id))
        }
        readingBatteryIDs = ids(.battery)
        readingDeviceIDs = ids(.mouse).union(ids(.mouseDPI))
        readingKeyboardBrightnessIDs = ids(.keyboardBrightness)
        brightnessWriteBusyIDs = ids(.brightnessPrepare).union(ids(.brightnessApply))
        readingPollingDeviceIDs = ids(.polling)
        pollingWriteBusyIDs = ids(.pollingPrepare).union(ids(.pollingApply))
        readingChargingDeviceIDs = ids(.charging)
        readingKeyboardPowerIDs = ids(.keyboardBattery).union(ids(.keyboardCharging))
        readingSystemBatteryIDs = ids(.systemBattery)
        drainingOperationIDs = Set(devices.filter { operations.isDraining($0.id) }.map(\.id))
        resumeAvailabilityWaiters()
    }

    private func rememberSuccessfulReadings(for device: DeviceInfo, fields: Set<String>) {
        let assessment = AdapterCatalog.assess(device, battery: batteryReadouts[device.id], telemetry: mouseReadouts[device.id],
            systemBattery: systemBatteryReadings[device.id], polling: pollingReadouts[device.id], charging: chargingReadouts[device.id],
            keyboardBattery: keyboardBatteryReadouts[device.id], keyboardCharging: keyboardChargingReadouts[device.id], keyboardBrightness: keyboardBrightnessReadouts[device.id],
            huntsmanEffect: huntsmanEffectReadouts[device.id], viperSideButtons: viperSideButtonReadouts[device.id], simulation: isSimulation)
        for capability in assessment.capabilities where fields.contains(capability.id) && capability.session.state == .succeeded {
            if let sample = capability.session.sample {
                // A successful preflight or readback supersedes a previous cancelled query too.
                cancelledReadFields[device.id]?.remove(capability.id)
                lastSuccessfulReadings[device.id, default: [:]][capability.id] = sample
            }
        }
    }

    private func clearPollingReads() {
        readingPollingDeviceIDs.removeAll()
        pollingReadouts.removeAll()
        pollingReadingInterfaces.removeAll()
    }

    private func clearBrightnessReads() {
        readingKeyboardBrightnessIDs.removeAll()
        keyboardBrightnessReadouts.removeAll()
        brightnessReadingInterfaces.removeAll()
    }

    private func clearChargingReads() {
        readingChargingDeviceIDs.removeAll()
        chargingReadouts.removeAll()
        chargingReadingInterfaces.removeAll()
    }

    private func clearKeyboardReads() {
        readingKeyboardPowerIDs.removeAll()
        keyboardBatteryReadouts.removeAll()
        keyboardChargingReadouts.removeAll()
        keyboardReadingInterfaces.removeAll()
    }

    private func record(_ message: String, isError: Bool = false, presentError: Bool = true) {
        logs.append(DiagnosticLog(message: message, isError: isError))
        if logs.count > 200 { logs.removeFirst(logs.count - 200) }
        if isError {
            if presentError { lastError = message }
            logger.error("\(message, privacy: .private)")
        } else { logger.info("\(message, privacy: .private)") }
    }
}
