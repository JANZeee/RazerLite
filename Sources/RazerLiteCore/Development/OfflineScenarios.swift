#if DEBUG
import Combine
import Foundation

/// Development fixtures only. Every dependency is explicitly replaced; no live fallback.
public enum OfflineScenario: String, CaseIterable, Identifiable, Sendable {
    case empty, mouse, keyboard, observedKeyboard, keyboardLighting, bluetooth, unknown, desktop, twinMice, unread, reading
    case partial, timeout, permissionDenied, receiverOnly, retryFailed, mixedBrands
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .empty: "无设备"
        case .mouse: "鼠标 · 完整读数"
        case .keyboard: "键盘 · 0% 电量"
        case .observedKeyboard: "Reclusa · 尚未读取"
        case .keyboardLighting: "Reclusa · 灯光亮度"
        case .desktop: "多设备 · 键盘与鼠标"
        case .mixedBrands: "跨品牌 · 键盘与蓝牙鼠标"
        case .bluetooth: "蓝牙 · 系统缓存"
        case .unknown: "未知型号 · 长名称"
        case .twinMice: "两台同型号鼠标"
        case .unread: "鼠标 · 尚未读取"
        case .reading: "鼠标 · 等待响应"
        case .partial: "鼠标 · 部分成功"
        case .timeout: "鼠标 · 超时"
        case .permissionDenied: "鼠标 · 权限失败"
        case .receiverOnly: "仅接收器 · 状态未知"
        case .retryFailed: "鼠标 · 刷新失败与历史值"
        }
    }
}

public enum OfflineDPIOutcome: String, CaseIterable, Identifiable, Sendable {
    case verified, notSent, mismatch, expired
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .verified: "模拟成功"
        case .notSent: "模拟未发送"
        case .mismatch: "模拟读回不一致"
        case .expired: "模拟计划过期"
        }
    }
}

@MainActor
private final class OfflineDiscovery: HIDDiscovering {
    var onChange: (([HIDInterface], String) -> Void)?
    var onError: ((String) -> Void)?
    var interfaces: [HIDInterface] = []
    func start() { refresh() }
    func refresh() { onChange?(interfaces, "模拟场景：属性刷新") }
    func stop() {}
}

/// Used by both the native developer app and regression tests. Synthetic values are
/// model-level fixtures, not captured reports or evidence of hardware compatibility.
@MainActor
public final class OfflineScenarioSession: ObservableObject {
    public let manager: DeviceManager
    public let profiles: ProfileService
    public let storageDirectory: URL
    @Published public private(set) var scenario: OfflineScenario = .empty
    @Published public private(set) var isDisconnected = false
    private let discovery: OfflineDiscovery
    let services: OfflineServices
    private var generation = 0
    private var connectionRevision: UInt64 = 0

    public init() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("RazerLite-Scenarios-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        storageDirectory = directory
        let discovery = OfflineDiscovery()
        let services = OfflineServices()
        self.discovery = discovery
        self.services = services
        manager = DeviceManager(discovery: discovery, mouseReader: OfflineMouseReader(services: services),
            dpiController: OfflineDPIController(services: services),
            systemBatteryReader: OfflineSystemReader(services: services),
            pollingReader: OfflinePollingReader(services: services),
            pollingController: OfflinePollingController(services: services),
            brightnessReader: OfflineBrightnessReader(services: services),
            brightnessController: OfflineBrightnessController(services: services),
            liveBrightnessService: OfflineLiveBrightnessController(services: services),
            chargingReader: OfflineChargingReader(services: services),
            keyboardPowerReader: OfflineKeyboardReader(services: services),
            effectReader: OfflineEffectService(services: services),
            sideButtonReader: OfflineSideButtonReader(services: services),
            batteryReader: OfflineBatteryReader(services: services), isSimulation: true)
        profiles = ProfileService(storageURL: directory.appendingPathComponent("profiles.json"))
    }

    isolated deinit {
        manager.stop()
        try? FileManager.default.removeItem(at: storageDirectory)
    }

    /// Explicit rendering fixture. No live HID inventory or profiler process.
    public static func bluetoothCheckFixture() throws -> BluetoothInputCheck {
        var interfaces = Self.interfaces(for: .mixedBrands, revision: 1).filter(\.isBluetooth)
        interfaces[0].bluetoothIdentity = BluetoothIdentity("11:22:33:44:55:66")
        let snapshot = try BluetoothBatterySnapshot(Data(#"""
        {"SPBluetoothDataType":[{"device_connected":[
          {"Mouse":{"device_minorType":"Mouse","device_address":"112233445566","device_vendorID":"0x1234","device_productID":"0x00E6"}},
          {"Keyboard":{"device_minorType":"Keyboard","device_address":"112233445577","device_vendorID":"0x068E","device_productID":"0x0001"}}
        ]}]}
        """#.utf8))
        return .assess(interfaces: interfaces, visible: [], includeOthers: false, snapshot: snapshot)
    }

    public func load(_ next: OfflineScenario) async {
        generation += 1
        let token = generation
        manager.stop()
        manager.clearError()
        await services.configure(next == .retryFailed ? .mouse : next)
        guard token == generation else { return }
        scenario = next
        isDisconnected = false
        connectionRevision += 1
        discovery.interfaces = Self.interfaces(for: next, revision: connectionRevision)
        manager.start()
        if let mouse = manager.devices.first(where: { MouseReadService.canRead($0) }), profiles.profiles.isEmpty {
            do { _ = try profiles.save(name: "模拟 · 办公", for: mouse, x: 1600, y: 1600) }
            catch { manager.reportError("模拟档案创建失败：\(error.localizedDescription)") }
        }
        guard next != .unread && next != .empty && next != .unknown && next != .observedKeyboard else { return }
        // Publish through the same manager lifecycle as ordinary user reads.
        for device in manager.devices {
            guard token == generation else { return }
            if MouseReadService.canRead(device) {
                await manager.readMouseState(for: device.id)
                guard token == generation else { return }
                if next == .mouse || next == .desktop || next == .twinMice || next == .retryFailed {
                    await manager.readPollingRate(for: device.id)
                    guard token == generation else { return }
                    await manager.readChargingState(for: device.id)
                }
            } else if KeyboardPowerReadService.canRead(device) {
                await manager.readKeyboardPower(for: device.id, field: .battery)
                guard token == generation else { return }
                await manager.readKeyboardPower(for: device.id, field: .charging)
                if ReclusaBrightnessReadService.canRead(device) {
                    guard token == generation else { return }
                    await manager.readKeyboardBrightness(for: device.id)
                    guard token == generation else { return }
                    await manager.readPollingRate(for: device.id)
                }
            } else if SystemBatteryService.canRead(device) {
                await manager.readSystemBattery(for: device.id)
            }
        }
        if next == .retryFailed, token == generation, let device = manager.devices.first {
            await services.configure(.timeout)
            await manager.readChargingState(for: device.id)
        }
    }

    public func finishReads() async { await services.releaseReads() }
    public var operationLog: [String] { get async { await services.operations } }
    public func simulateBatteryTimeouts() async -> BatteryBatchResult? {
        guard scenario == .desktop else { return nil }
        let token = generation
        await services.configure(.receiverOnly)
        guard token == generation else { return nil }
        let result = await manager.refreshBatteries(manager.batteryBatchPlan)
        if token == generation { await services.configure(.desktop) }
        return result
    }
    public func setDPIOutcome(_ value: OfflineDPIOutcome) async { await services.setDPIOutcome(value) }

    public func disconnect() {
        generation += 1
        isDisconnected = true
        discovery.interfaces = []
        discovery.refresh()
    }

    /// A new session identity; reconnect never reapplies settings or cached readings.
    public func reconnect() {
        generation += 1
        connectionRevision += 1
        isDisconnected = false
        discovery.interfaces = Self.interfaces(for: scenario, revision: connectionRevision)
        discovery.refresh()
    }

    private static func interfaces(for scenario: OfflineScenario, revision: UInt64) -> [HIDInterface] {
        let base: UInt64 = 9_000_000 + revision * 100
        func interface(_ offset: UInt64, pid: Int, name: String, number: Int, page: Int, usage: Int,
                       input: Int, feature: Int, bluetooth: Bool = false, otherVendor: Int? = nil,
                       output: Int = 0, version: Int? = nil, layout: HIDReportLayout? = nil) -> HIDInterface {
            HIDInterface(id: base + offset, vendorID: otherVendor ?? (bluetooth ? 0x068E : 0x1532), productID: pid,
                product: name, manufacturer: otherVendor == nil ? "模拟 Razer" : "模拟厂商", transport: bluetooth ? "Bluetooth Low Energy" : "USB",
                locationID: nil, versionNumber: version, usbDeviceID: bluetooth ? nil : base + offset / 10,
                usbInterfaceNumber: bluetooth ? nil : number, usbDeviceRelease: version,
                primaryUsagePage: page, primaryUsage: usage, usages: [HIDUsage(page: page, usage: usage)],
                maxInputReportSize: input, maxOutputReportSize: output, maxFeatureReportSize: feature,
                registryClass: "OfflineFixture", observedDrivers: [], isVirtual: false, reportLayout: layout)
        }
        let batteryLayout = HIDReportLayout(reports: [.init(kind: .feature, reportID: 0, bitCount: 720)])
        func mouse(_ offset: UInt64) -> HIDInterface {
            interface(offset, pid: 0x00E6, name: "Razer Viper V4 Pro", number: 3, page: 12, usage: 1, input: 0, feature: 90,
                      version: 0x0101, layout: batteryLayout)
        }
        switch scenario {
        case .empty: return []
        case .mouse:
            // All five synthetic nodes share one receiver. No side-button read on load.
            func sibling(_ number: Int, _ page: Int, _ usage: Int, _ input: Int, _ output: Int, _ feature: Int) -> HIDInterface {
                interface(10 + UInt64(number), pid: 0x00E6, name: "Razer Viper V4 Pro",
                          number: number, page: page, usage: usage, input: input, feature: feature,
                          output: output, version: 0x0101)
            }
            return [sibling(0, 1, 2, 8, 0, 0), sibling(1, 1, 6, 16, 2, 1), sibling(2, 1, 6, 8, 1, 0),
                    mouse(13), sibling(4, 0xFF13, 1, 62, 62, 62)]
        case .desktop: return interfaces(for: .keyboardLighting, revision: revision) + [mouse(30)]
        case .mixedBrands:
            // Hypothetical matching descriptor for offline UI coverage only.
            let layout = HIDReportLayout.parse([
                0x05, 0x0C, 0x09, 0x01, 0xA1, 0x01, 0x06, 0x00, 0xFF, 0x09, 0x02,
                0x15, 0x00, 0x25, 0x01, 0x75, 0x08, 0x95, 0x5A, 0xB1, 0x02, 0xC0
            ])
            func huntsman(_ number: Int, page: Int, usage: Int, input: Int, output: Int = 0) -> HIDInterface {
                interface(10 + UInt64(number), pid: 0x02D8, name: "Razer Huntsman Signature Edition",
                          number: number, page: page, usage: usage, input: input, feature: number == 3 ? 90 : (number == 1 ? 1 : 0),
                          output: output, version: 0x0101, layout: number == 3 ? layout : nil)
            }
            return [
                huntsman(0, page: 1, usage: 6, input: 8, output: 1),
                huntsman(1, page: 1, usage: 6, input: 48, output: 2),
                huntsman(2, page: 1, usage: 2, input: 8),
                huntsman(3, page: 0x0C, usage: 1, input: 0),
                huntsman(5, page: 0xFF00, usage: 0, input: 64, output: 64),
                interface(20, pid: 0x00E6, name: "无线鼠标", number: 0, page: 1, usage: 2, input: 8, feature: 0, bluetooth: true, otherVendor: 0x1234)
            ]
        case .keyboard:
            return [interface(10, pid: 0x02D2, name: "Razer BlackWidow V4 Low-profile TKL HyperSpeed",
                              number: 2, page: 1, usage: 2, input: 8, feature: 90)]
        case .observedKeyboard, .keyboardLighting:
            return [
                interface(10, pid: 0x02F5, name: "Razer Reclusa Mini 65%", number: 0, page: 1, usage: 2, input: 8, feature: 0, version: 0x0404),
                interface(11, pid: 0x02F5, name: "Razer Reclusa Mini 65%", number: 1, page: 1, usage: 6, input: 48, feature: 1, version: 0x0404),
                interface(12, pid: 0x02F5, name: "Razer Reclusa Mini 65%", number: 2, page: 1, usage: 6, input: 8, feature: 0, version: 0x0404),
                interface(13, pid: 0x02F5, name: "Razer Reclusa Mini 65%", number: 3, page: 12, usage: 1, input: 0, feature: 90, version: 0x0404, layout: batteryLayout)
            ]
        case .bluetooth:
            return [interface(10, pid: 0x00D5, name: "BSK MOBILE", number: 0, page: 1, usage: 2, input: 8, feature: 0, bluetooth: true)]
        case .unknown:
            return [interface(10, pid: 0xFFFF,
                name: "Razer Unknown Peripheral — A deliberately long device name for layout and accessibility checks",
                number: 0, page: 0xFF00, usage: 1, input: 8, feature: 0)]
        case .twinMice: return [mouse(10), mouse(20)]
        default: return [mouse(10)]
        }
    }
}

struct OfflineReadContext: Sendable {
    let scenario: OfflineScenario
    let dpi: MouseDPIState
    let polling: Int
    var issue: MouseReadIssue? {
        switch scenario {
        case .receiverOnly:
            MouseReadIssue(field: "battery", message: "模拟：接收器返回查询超时（0x04）。", kind: .timeout, deviceStatus: 4)
        case .timeout:
            MouseReadIssue(field: "battery", message: "模拟：未取得响应；不能据此判断外设是否在线。", kind: .timeout)
        case .permissionDenied:
            MouseReadIssue(field: "battery", message: "模拟：系统拒绝访问查询接口。", kind: .permissionDenied)
        case .partial:
            MouseReadIssue(field: "dpi", message: "模拟：电量已取得，DPI 响应校验失败。", kind: .protocolMismatch)
        default: nil
        }
    }
}

/// All fake I/O terminates here. No transport, process, registry or network APIs.
private struct OfflineEffectService: HuntsmanEffectControlling {
    let services: OfflineServices
    func read(_ device: DeviceInfo) async -> HuntsmanEffectReading { await services.readEffect(device) }
    func apply(_ plan: HuntsmanEffectPlan) async -> HuntsmanEffectWriteResult { await services.applyEffect(plan) }
}

actor OfflineServices {
    private var scenario: OfflineScenario = .empty
    private var outcome: OfflineDPIOutcome = .verified
    private var effectByDevice: [String: HuntsmanEffect] = [:]
    private var brightnessByDevice: [String: UInt8] = [:]
    private var pollingByDevice: [String: Int] = [:]
    private var dpiByDevice: [String: MouseDPIState] = [:]
    private var pending: [CheckedContinuation<Void, Never>] = []
    private var readWaiters: [CheckedContinuation<Void, Never>] = []
    private(set) var operations: [String] = []
    private static var baseline: MouseDPIState {
        MouseDPIState(activeStage: 3, stages: [MouseDPIStage(x: 400, y: 400), MouseDPIStage(x: 800, y: 800),
            MouseDPIStage(x: 2800, y: 3000), MouseDPIStage(x: 6400, y: 6400), MouseDPIStage(x: 12800, y: 12800)])
    }
    func configure(_ value: OfflineScenario) {
        releaseReads()
        scenario = value
        dpiByDevice.removeAll()
        pollingByDevice.removeAll()
        brightnessByDevice.removeAll()
        effectByDevice.removeAll()
    }
    func releaseReads() {
        let waiting = pending
        pending.removeAll()
        waiting.forEach { $0.resume() }
    }
    func setDPIOutcome(_ value: OfflineDPIOutcome) { outcome = value }
    func waitForPendingRead() async {
        if !pending.isEmpty { return }
        await withCheckedContinuation { readWaiters.append($0) }
    }
    func read(_ device: DeviceInfo, operation: String) async -> OfflineReadContext {
        let context = OfflineReadContext(scenario: scenario, dpi: dpiByDevice[device.id] ?? Self.baseline, polling: pollingByDevice[device.id] ?? 1000)
        operations.append("\(operation):\(device.id)")
        if scenario == .reading {
            await withCheckedContinuation {
                pending.append($0)
                let waiters = readWaiters
                readWaiters.removeAll()
                waiters.forEach { $0.resume() }
            }
        }
        return context
    }
    func readEffect(_ device: DeviceInfo) -> HuntsmanEffectReading {
        operations.append("effect:\(device.id)")
        let effect = effectByDevice[device.id] ?? .solid(.init(red: 255, green: 193, blue: 130))
        return .init(deviceID: device.id, interfaceID: HuntsmanLightingAdapter.controlInterface(in: device)?.id,
                     readAt: .now, profileID: 1, regionID: 5, regionFormat: 3, supported: [0, 1, 2, 3, 4, 5, 7, 6, 12, 15],
                     effect: effect, issue: nil)
    }

    func applyEffect(_ plan: HuntsmanEffectPlan) -> HuntsmanEffectWriteResult {
        guard plan.before.matches(plan.device), let interface = plan.before.interfaceID,
              plan.before.allows(plan.target), plan.before.effect == readEffect(plan.device).effect,
              plan.isUsable, plan.permit.consume() else { return plan.failure(attempted: false, reason: "模拟确认失效。") }
        operations.append("applyEffect:\(plan.device.id)")
        effectByDevice[plan.device.id] = plan.target
        return .init(deviceID: plan.device.id, interfaceID: interface, completedAt: .now, outcome: .verified,
                     message: "模拟配置已读回，未连接真实设备。", readback: readEffect(plan.device), target: plan.target)
    }

    func readBrightness(_ device: DeviceInfo) async -> KeyboardBrightnessReading {
        let context = await read(device, operation: "brightness")
        if context.scenario == .receiverOnly, let issue = context.issue {
            return .init(deviceID: device.id, interfaceID: KeyboardBrightnessReadRoute.resolve(device)?.interface.id,
                         profileID: 1, regionID: nil, rawBrightness: nil, percent: nil,
                         issue: .init(field: "brightness", message: issue.message, kind: issue.kind, deviceStatus: issue.deviceStatus),
                         readAt: .now)
        }
        let raw = brightnessByDevice[device.id] ?? 153
        return .init(deviceID: device.id, interfaceID: KeyboardBrightnessReadRoute.resolve(device)?.interface.id,
            profileID: 1, regionID: 5, rawBrightness: raw, percent: ReclusaBrightnessProtocol.percent(raw), issue: nil, readAt: .now)
    }
    func setLiveBrightness(_ device: DeviceInfo, percent: Int, permit: LiveBrightnessPermit) async -> KeyboardBrightnessWriteResult {
        guard let interface = ReclusaLightingAdapter.controlInterface(in: device) else {
            return .init(deviceID: device.id, interfaceID: 0, completedAt: .now,
                outcome: .notSent, attemptedWrite: false, readback: nil, message: "模拟设备不支持亮度设置。")
        }
        let before = await readBrightness(device)
        guard let raw = try? ReclusaBrightnessProtocol.raw(forPercent: percent), permit.isUsable,
              outcome != .notSent, outcome != .expired, permit.consume() else {
            return .init(deviceID: device.id, interfaceID: interface.id, completedAt: .now,
                outcome: .notSent, attemptedWrite: false, readback: nil, message: "模拟：未提交亮度设置。没有设备通信。")
        }
        let changed = before.rawBrightness != raw
        if changed { operations.append("apply-brightness:\(device.id)") }
        if outcome == .mismatch {
            return .init(deviceID: device.id, interfaceID: interface.id, completedAt: .now,
                outcome: .uncertain, attemptedWrite: changed, readback: before, message: "模拟：亮度读回不一致，不自动重试。没有设备通信。")
        }
        brightnessByDevice[device.id] = raw
        let reading = await readBrightness(device)
        return .init(deviceID: device.id, interfaceID: interface.id, completedAt: .now,
            outcome: .verified, attemptedWrite: changed, readback: reading, message: "模拟：亮度读回一致。没有设备通信。")
    }
    func prepareBrightness(_ device: DeviceInfo, percent: Int) async throws -> KeyboardBrightnessPlan {
        let huntsman = HuntsmanLightingAdapter.controlInterface(in: device)
        guard let interface = huntsman ?? ReclusaLightingAdapter.controlInterface(in: device) else {
            throw DeviceQueryError.unavailableInterface
        }
        let raw = try huntsman == nil ? ReclusaBrightnessProtocol.raw(forPercent: percent)
            : HuntsmanBrightnessProtocol.raw(forPercent: percent)
        let before = await readBrightness(device)
        guard before.rawBrightness != raw, huntsman == nil || before.percent != percent else { throw DeviceQueryError.malformed("模拟：目标亮度未变化。") }
        return .init(deviceID: device.id, deviceName: "模拟 · \(device.product)", before: before,
            afterPercent: percent, afterRaw: raw, interface: interface,
            issuedAt: outcome == .expired ? .now.advanced(by: .seconds(-61)) : .now,
            huntsmanDevice: huntsman == nil ? nil : device)
    }
    func applyBrightness(_ plan: KeyboardBrightnessPlan) -> KeyboardBrightnessWriteResult {
        let huntsmanTarget = plan.isHuntsman ? plan.afterRaw : nil
        operations.append("apply-brightness:\(plan.deviceID)")
        guard plan.isUsable, outcome != .notSent,
              (brightnessByDevice[plan.deviceID] ?? 153) == plan.before.rawBrightness, plan.permit.consume() else {
            plan.invalidate()
            return .init(deviceID: plan.deviceID, interfaceID: plan.interface.id, completedAt: .now,
                outcome: .notSent, attemptedWrite: false, readback: nil, message: "模拟：未提交亮度设置。没有设备通信。", huntsmanTargetRaw: huntsmanTarget)
        }
        if outcome == .mismatch {
            return .init(deviceID: plan.deviceID, interfaceID: plan.interface.id, completedAt: .now,
                outcome: .uncertain, attemptedWrite: true, readback: plan.before, message: "模拟：亮度读回不一致，不自动重试。没有设备通信。", huntsmanTargetRaw: huntsmanTarget)
        }
        brightnessByDevice[plan.deviceID] = plan.afterRaw
        let reading = KeyboardBrightnessReading(deviceID: plan.deviceID, interfaceID: plan.interface.id,
            profileID: 1, regionID: 5, rawBrightness: plan.afterRaw,
            percent: ReclusaBrightnessProtocol.percent(plan.afterRaw), issue: nil, readAt: .now)
        return .init(deviceID: plan.deviceID, interfaceID: plan.interface.id, completedAt: .now,
            outcome: .verified, attemptedWrite: true, readback: reading, message: "模拟：profile 1 亮度读回一致。没有设备通信。", huntsmanTargetRaw: huntsmanTarget)
    }
    func preparePolling(_ device: DeviceInfo, hertz: Int) async throws -> PollingRatePlan {
        guard PollingRateControlService.supportedRates(for: device).contains(hertz) else { throw DeviceQueryError.malformed("模拟：不支持的回报率") }
        guard let (route, interface) = PollingRateRoute.resolve(device) else { throw DeviceQueryError.unavailableInterface }
        let value = await read(device, operation: "prepare-polling")
        guard value.issue == nil else { throw DeviceQueryError.malformed("模拟：无法取得回报率基线。") }
        guard value.polling != hertz else { throw DeviceQueryError.malformed("模拟：目标回报率未变化。") }
        return PollingRatePlan(deviceID: device.id, deviceName: "模拟 · \(device.product)", before: value.polling,
            after: hertz, interface: interface, issuedAt: outcome == .expired ? .now.advanced(by: .seconds(-61)) : .now,
            route: route)
    }
    func applyPolling(_ plan: PollingRatePlan) async -> PollingRateWriteResult {
        operations.append("apply-polling:\(plan.deviceID)")
        guard plan.isUsable, outcome != .notSent, (pollingByDevice[plan.deviceID] ?? 1000) == plan.before,
              plan.permit.consume() else {
            plan.invalidate()
            return .init(deviceID: plan.deviceID, interfaceID: plan.interface.id, completedAt: Date(), outcome: .notSent,
                attemptedWrite: false, readback: nil, message: "模拟：计划失效或配置已变化，未发送设置。没有设备通信。")
        }
        if outcome == .mismatch {
            return .init(deviceID: plan.deviceID, interfaceID: plan.interface.id, completedAt: Date(), outcome: .uncertain,
                attemptedWrite: true, readback: plan.before, message: "模拟：回报率读回不一致，不自动重试。没有设备通信。")
        }
        pollingByDevice[plan.deviceID] = plan.after
        return .init(deviceID: plan.deviceID, interfaceID: plan.interface.id, completedAt: Date(), outcome: .verified,
            attemptedWrite: true, readback: plan.after, message: "模拟：已读回 \(plan.after) Hz 配置。没有设备通信。")
    }
    func prepare(_ device: DeviceInfo, x: Int, y: Int) throws -> MouseDPIPlan {
        operations.append("prepare:\(device.id)")
        guard let interface = ViperV4Adapter.controlInterface(in: device) else { throw DeviceQueryError.unavailableInterface }
        let before = dpiByDevice[device.id] ?? Self.baseline
        let after = try ViperV4DPIProtocol.replacingCurrent(in: before, x: x, y: y)
        guard before != after else { throw DeviceQueryError.malformed("模拟：目标未变化。") }
        return MouseDPIPlan(deviceID: device.id, deviceName: "模拟 · \(device.product)", before: before, after: after,
            interface: interface, issuedAt: outcome == .expired ? .now.advanced(by: .seconds(-61)) : .now)
    }
    func prepareStages(_ device: DeviceInfo, baseline: MouseDPIState, changes: [MouseDPIStageChange]) throws -> MouseDPIPlan {
        operations.append("prepare-stages:\(device.id)")
        guard let interface = ViperV4Adapter.controlInterface(in: device) else { throw DeviceQueryError.unavailableInterface }
        let before = dpiByDevice[device.id] ?? Self.baseline
        guard baseline == before else { throw DeviceQueryError.malformed("模拟：设备档位已变化，请重新载入。") }
        let after = try ViperV4DPIProtocol.replacingStages(in: before, changes: changes)
        return MouseDPIPlan(deviceID: device.id, deviceName: "模拟 · \(device.product)", before: before, after: after,
            interface: interface, issuedAt: outcome == .expired ? .now.advanced(by: .seconds(-61)) : .now)
    }
    func prepareStageSwitch(_ device: DeviceInfo, baseline: MouseDPIState, stage: Int) throws -> MouseDPIPlan {
        operations.append("prepare-switch:\(device.id)")
        guard let interface = ViperV4Adapter.controlInterface(in: device) else { throw DeviceQueryError.unavailableInterface }
        let before = dpiByDevice[device.id] ?? Self.baseline
        guard before == baseline else { throw DeviceQueryError.malformed("模拟：设备档位已变化，请重新读取。") }
        let after = try ViperV4DPIProtocol.selectingStage(stage, in: before)
        return MouseDPIPlan(deviceID: device.id, deviceName: "模拟 · \(device.product)", before: before, after: after,
            interface: interface, issuedAt: outcome == .expired ? .now.advanced(by: .seconds(-61)) : .now)
    }

    func apply(_ plan: MouseDPIPlan) -> MouseDPIWriteResult {
        operations.append("apply:\(plan.deviceID)")
        guard plan.isUsable, outcome != .notSent, plan.permit.consume() else {
            plan.invalidate()
            return MouseDPIWriteResult(deviceID: plan.deviceID, interfaceID: plan.interface.id, completedAt: Date(),
                outcome: .notSent, attemptedWrite: false, readback: nil, message: "模拟：计划失效或请求未发送。没有设备通信。")
        }
        if outcome == .mismatch {
            return MouseDPIWriteResult(deviceID: plan.deviceID, interfaceID: plan.interface.id, completedAt: Date(),
                outcome: .uncertain, attemptedWrite: true, readback: plan.before, message: "模拟：读回不一致，不自动重试。没有设备通信。")
        }
        dpiByDevice[plan.deviceID] = plan.after
        return MouseDPIWriteResult(deviceID: plan.deviceID, interfaceID: plan.interface.id, completedAt: Date(),
            outcome: .verified, attemptedWrite: true, readback: plan.after, message: "模拟：目标与假读回一致。没有设备通信。")
    }
}

private struct OfflineLiveBrightnessController: KeyboardBrightnessLiveControlling {
    let services: OfflineServices
    func set(_ device: DeviceInfo, percent: Int, permit: LiveBrightnessPermit) async -> KeyboardBrightnessWriteResult {
        await services.setLiveBrightness(device, percent: percent, permit: permit)
    }
}
private struct OfflineBrightnessReader: KeyboardBrightnessReadingService {
    let services: OfflineServices
    func read(_ device: DeviceInfo) async -> KeyboardBrightnessReading { await services.readBrightness(device) }
}
private struct OfflineBrightnessController: KeyboardBrightnessControlling {
    let services: OfflineServices
    func prepare(_ device: DeviceInfo, percent: Int) async throws -> KeyboardBrightnessPlan {
        try await services.prepareBrightness(device, percent: percent)
    }
    func apply(_ plan: KeyboardBrightnessPlan) async -> KeyboardBrightnessWriteResult { await services.applyBrightness(plan) }
}
private struct OfflineBatteryReader: BatteryReadingService {
    let services: OfflineServices
    func read(_ device: DeviceInfo) async -> BatteryReading {
        let value = await services.read(device, operation: "battery-only")
        return .init(deviceID: device.id, interfaceIDs: device.interfaces.map(\.id).sorted(), backend: .viperV4USB,
            percent: value.issue == nil ? 15 : nil, acquiredAt: .now, source: .device, issue: value.issue)
    }
}
private struct OfflineSideButtonReader: ViperSideButtonReadingService {
    let services: OfflineServices
    func read(_ device: DeviceInfo) async -> ViperSideButtonReading {
        _ = await services.read(device, operation: "side-buttons")
        return .fixture(device)
    }
}
private struct OfflineMouseReader: MouseDPIReading {
    let services: OfflineServices
    func read(_ device: DeviceInfo) async -> MouseTelemetry {
        let value = await services.read(device, operation: "mouse")
        return MouseTelemetry(deviceID: device.id, interfaceID: MouseReadService.interfaceID(for: device), readAt: Date(),
            batteryPercent: value.issue == nil ? (device.interfaces[0].id % 100 == 20 ? 38 : 76) : value.scenario == .partial ? 76 : nil,
            dpi: value.issue == nil ? value.dpi : nil, issues: value.issue.map { [$0] } ?? [])
    }
    func readDPI(_ device: DeviceInfo) async -> MouseTelemetry {
        let value = await services.read(device, operation: "dpi-only")
        let issue = value.issue.map {
            MouseReadIssue(field: "dpi", message: value.scenario == .partial ? "模拟：DPI 响应校验失败。" : $0.message,
                           kind: $0.kind, deviceStatus: $0.deviceStatus)
        }
        return MouseTelemetry(deviceID: device.id, interfaceID: MouseReadService.interfaceID(for: device), readAt: .now,
                              batteryPercent: nil, dpi: issue == nil ? value.dpi : nil, issues: issue.map { [$0] } ?? [])
    }
}
private struct OfflinePollingReader: MousePollingReadingService {
    let services: OfflineServices
    func read(_ device: DeviceInfo) async -> MousePollingReading {
        let value = await services.read(device, operation: "polling")
        return MousePollingReading(deviceID: device.id, interfaceID: PollingRateReadService.controlInterface(in: device)?.id,
            readAt: Date(), configuredHertz: value.issue == nil ? value.polling : nil, issue: value.issue)
    }
}
private struct OfflineChargingReader: MouseChargingReadingService {
    let services: OfflineServices
    func read(_ device: DeviceInfo) async -> MouseChargingReading {
        let value = await services.read(device, operation: "charging")
        return MouseChargingReading(deviceID: device.id, interfaceID: MouseReadService.interfaceID(for: device),
            readAt: Date(), state: value.issue == nil ? .notCharging : nil, issue: value.issue)
    }
}
private struct OfflineKeyboardReader: KeyboardPowerReadingService {
    let services: OfflineServices
    func read(_ device: DeviceInfo, field: KeyboardPowerField) async -> KeyboardPowerReading {
        let context = await services.read(device, operation: "keyboard-\(field.rawValue)")
        if field == .battery, context.scenario == .receiverOnly {
            return KeyboardPowerReading(deviceID: device.id, interfaceID: KeyboardPowerReadService.controlInterface(in: device)?.id,
                field: field, readAt: Date(), batteryPercent: nil, chargingState: nil, issue: context.issue)
        }
        return KeyboardPowerReading(deviceID: device.id, interfaceID: KeyboardPowerReadService.controlInterface(in: device)?.id,
            field: field, readAt: Date(), batteryPercent: field == .battery ? (ReclusaBrightnessReadService.canRead(device) ? 78 : 0) : nil,
            chargingState: field == .charging ? .charging : nil, issue: nil)
    }
}
private struct OfflineSystemReader: SystemBatteryReadingService {
    let services: OfflineServices
    func read(_ device: DeviceInfo) async -> SystemBatteryReading {
        _ = await services.read(device, operation: "system-battery")
        return SystemBatteryReading(deviceID: device.id, interfaceIDs: device.interfaces.map(\.id).sorted(), acquiredAt: Date(),
            percent: device.isRazer ? 0 : 64, source: .macOSBluetoothSnapshot, issue: nil)
    }
}
private struct OfflinePollingController: PollingRateControlling {
    let services: OfflineServices
    func prepare(_ device: DeviceInfo, hertz: Int) async throws -> PollingRatePlan {
        try await services.preparePolling(device, hertz: hertz)
    }
    func apply(_ plan: PollingRatePlan) async -> PollingRateWriteResult { await services.applyPolling(plan) }
}
private struct OfflineDPIController: MouseDPIControlling {
    let services: OfflineServices
    func prepare(_ device: DeviceInfo, x: Int, y: Int) async throws -> MouseDPIPlan {
        try await services.prepare(device, x: x, y: y)
    }
    func prepareStageSwitch(_ device: DeviceInfo, baseline: MouseDPIState, stage: Int) async throws -> MouseDPIPlan {
        try await services.prepareStageSwitch(device, baseline: baseline, stage: stage)
    }
    func prepareStages(_ device: DeviceInfo, baseline: MouseDPIState, changes: [MouseDPIStageChange]) async throws -> MouseDPIPlan {
        try await services.prepareStages(device, baseline: baseline, changes: changes)
    }
    func apply(_ plan: MouseDPIPlan) async -> MouseDPIWriteResult { await services.apply(plan) }
}
#endif
