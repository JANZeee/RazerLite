import Foundation

public enum CapabilitySessionState: String, Codable, Sendable {
    case notRead, notRequested, reading, waiting, cancelled, working, awaitingConfirmation, succeeded, failed, unconfirmed, unavailable, suspended, localOnly
    public var title: String {
        switch self {
        case .notRead: "尚未读取"
        case .notRequested: "尚未应用"
        case .reading: "正在读取"
        case .waiting: "等待上次操作结束"
        case .cancelled: "读取已取消"
        case .working: "操作进行中"
        case .awaitingConfirmation: "等待确认"
        case .succeeded: "本次已取得结果"
        case .failed: "本次读取失败"
        case .unconfirmed: "写入结果未确认"
        case .unavailable: "当前不可用"
        case .suspended: "读取已暂停"
        case .localOnly: "本地可用"
        }
    }
}

/// A previous successful value from this connection only; never used as a current reading.
public struct CapabilitySample: Codable, Equatable, Sendable {
    public let value: String
    public let at: Date
    public let source: String
}

public struct CapabilitySession: Codable, Equatable, Sendable {
    public let state: CapabilitySessionState
    public let at: Date?
    public let source: String?
    public let failureKind: ReadFailureKind?
    public let detail: String
    public let value: String?
    public let previous: CapabilitySample?
    /// Only present on a failed field whose matching response contained a device status.
    public let deviceStatus: UInt8?

    var sample: CapabilitySample? {
        guard state == .succeeded, let value, let at, let source else { return nil }
        return .init(value: value, at: at, source: source)
    }

    init(_ state: CapabilitySessionState, at: Date? = nil, source: String? = nil,
         failureKind: ReadFailureKind? = nil, detail: String, value: String? = nil, previous: CapabilitySample? = nil, deviceStatus: UInt8? = nil) {
        self.state = state; self.at = at; self.source = source; self.failureKind = failureKind; self.detail = detail
        self.value = value; self.previous = previous; self.deviceStatus = deviceStatus
    }
}

/// Transient activity only, no write permit or device parameters are retained here.
public struct CapabilityActivity: Sendable {
    public var reading: Set<String>
    public var isSuspended: Bool
    public var pollingWriteBusy: Bool
    public var pollingAwaitingConfirmation: Bool
    public var brightnessWriteBusy: Bool
    public var brightnessAwaitingConfirmation: Bool
    public var dpiBusy: Bool
    public var dpiAwaitingConfirmation: Bool
    public var isDraining: Bool
    public var cancelled: Set<String>
    public var previousReadings: [String: CapabilitySample]
    public var effectWriteBusy: Bool
    public var effectAwaitingConfirmation: Bool
    public init(reading: Set<String> = [], isSuspended: Bool = false, dpiBusy: Bool = false, dpiAwaitingConfirmation: Bool = false,
                pollingWriteBusy: Bool = false, pollingAwaitingConfirmation: Bool = false,
                brightnessWriteBusy: Bool = false, brightnessAwaitingConfirmation: Bool = false,
                isDraining: Bool = false, cancelled: Set<String> = [], previousReadings: [String: CapabilitySample] = [:],
                effectWriteBusy: Bool = false, effectAwaitingConfirmation: Bool = false) {
        self.reading = reading; self.isSuspended = isSuspended
        self.pollingWriteBusy = pollingWriteBusy; self.pollingAwaitingConfirmation = pollingAwaitingConfirmation
        self.brightnessWriteBusy = brightnessWriteBusy; self.brightnessAwaitingConfirmation = brightnessAwaitingConfirmation
        self.dpiBusy = dpiBusy; self.dpiAwaitingConfirmation = dpiAwaitingConfirmation
        self.isDraining = isDraining; self.cancelled = cancelled; self.previousReadings = previousReadings
        self.effectWriteBusy = effectWriteBusy; self.effectAwaitingConfirmation = effectAwaitingConfirmation
    }
}

public struct DeviceCapability: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let implementation: CapabilityImplementation
    public let evidence: AdapterFeatureEvidence
    /// Availability is descriptive. Services still enforce their own adapter/confirmation gates.
    public let routeAvailable: Bool
    public let session: CapabilitySession
}

public struct AdapterAssessment: Codable, Equatable, Sendable {
    public let adapterID: String?
    public let adapterName: String
    public let connectionEvidence: String
    public let sourceURL: URL?
    public let interfaceMatched: Bool
    public let firmwareScope: String
    public let dataOrigin: String
    public let capabilities: [DeviceCapability]

    public func capability(_ id: String) -> DeviceCapability? { capabilities.first { $0.id == id } }
    /// Only suppress implicit follow-up requests. Single-field actions remain independent.
    public var hasReceiverTimeout: Bool {
        guard adapterID == AdapterManifestCatalog.viper.id || adapterID == AdapterManifestCatalog.reclusaLighting.id else { return false }
        return capabilities.contains {
            $0.session.state == .failed && ($0.session.failureKind == .timeout || $0.session.failureKind == .busy)
        }
    }

    public var readingSummary: String {
        let values = capabilities.filter {
            $0.implementation == .implemented && $0.id != "discovery" && $0.id != "localProfiles"
                && $0.id != "dpiWrite" && $0.id != "pollingWrite" && $0.id != "brightnessWrite" && $0.id != "rgb"
        }
        if values.contains(where: { $0.session.state == .suspended }) { return "读取已暂停" }
        if values.contains(where: { $0.session.state == .waiting }) { return "等待上次操作结束" }
        if values.contains(where: { $0.session.state == .reading }) { return "正在读取" }
        let hasValue = values.contains { $0.session.state == .succeeded }
        let hasFailure = values.contains { $0.session.state == .failed }
        if hasValue && hasFailure { return "部分状态已取得" }
        if hasFailure { return "本次读取失败" }
        if hasValue { return "状态已取得" }
        if values.contains(where: { $0.session.state == .cancelled }) { return "读取已取消" }
        return interfaceMatched ? "尚未读取" : "仅读取系统属性"
    }
}

/// A pure evidence/status projection shared by UI, menu, CLI and diagnostic export.
/// It never discovers devices, executes reports or promotes synthetic results to hardware evidence.
public enum AdapterCatalog {
    /// UI references include local observations and reviewed adapters absent from upstream.
    /// RazerModelCatalog remains unchanged and neither list grants device access.
    public static let modelEntries: [RazerModelReference] = {
        var entries = RazerModelCatalog.entries
        entries += ObservedModelCatalog.entries.filter { observed in !entries.contains { $0.productID == observed.productID } }
        for manifest in AdapterManifestCatalog.all where manifest.vendorIDs == [0x1532] && manifest.transports.contains("USB") {
            for pid in manifest.productIDs where !entries.contains(where: { $0.productID == pid }) {
                entries.append(.init(productID: pid, name: "Razer \(manifest.name)", kind: manifest.deviceKind, source: .adapterManifest))
            }
        }
        return entries.sorted { $0.productID < $1.productID }
    }()

    public static let featureTitles = [
        ("discovery", "设备信息与接口枚举"), ("firmware", "固件查询"),
        ("dpi", "DPI 读取"), ("dpiWrite", "DPI 档位设置"), ("stages", "DPI 档位读取"),
        ("polling", "回报率配置读取"), ("pollingWrite", "回报率设置"), ("brightness", "键盘亮度读取"), ("brightnessWrite", "键盘亮度设置"),
        ("effect", "灯效配置读取"), ("rgb", "RGB 颜色 / 灯效设置"),
        ("battery", "电池电量"), ("charging", "充电状态"),
        ("sideButtons", "侧键映射读取"), ("hardwareMapping", "硬件按键映射设置 / Fn"), ("systemMapping", "系统重映射 / 宏"),
        ("localProfiles", "本地档案"), ("onboardProfiles", "板载配置 / 自动恢复")
    ]

    public static func assess(_ device: DeviceInfo, battery: BatteryReading? = nil, telemetry: MouseTelemetry? = nil,
                              systemBattery: SystemBatteryReading? = nil, polling: MousePollingReading? = nil,
                              charging: MouseChargingReading? = nil, keyboardBattery: KeyboardPowerReading? = nil,
                              keyboardCharging: KeyboardPowerReading? = nil, keyboardBrightness: KeyboardBrightnessReading? = nil,
                              huntsmanEffect: HuntsmanEffectReading? = nil, viperSideButtons: ViperSideButtonReading? = nil,
                              activity: CapabilityActivity = .init(),
                              dpiWrite: MouseDPIWriteResult? = nil, pollingWrite: PollingRateWriteResult? = nil,
                              brightnessWrite: KeyboardBrightnessWriteResult? = nil, effectWrite: HuntsmanEffectWriteResult? = nil,
                              simulation: Bool = false) -> AdapterAssessment {
        let manifest = AdapterManifestCatalog.manifest(for: device)
        let backends = DeviceReadRegistry.backends(for: device)
        let readRoute = KeyboardBrightnessReadRoute.resolve(device)
        let matched = manifest.map { adapter in
            if adapter.usesSystemBattery { return backends.contains(.macOSBluetoothBattery) }
            if adapter.id == AdapterManifestCatalog.reclusaLighting.id || adapter.id == AdapterManifestCatalog.huntsman.id {
                return readRoute != nil
            }
            return backends.map(\.rawValue).contains(adapter.id)
        } ?? false
        let keyboardBrightness: KeyboardBrightnessReading? = keyboardBrightness.flatMap {
            guard let readRoute, $0.deviceID == device.id, $0.interfaceID == readRoute.interface.id,
                  $0.issue != nil || readRoute.accepts(region: $0.regionID) else { return nil }
            return $0
        }
        let brightnessWrite: KeyboardBrightnessWriteResult? = brightnessWrite.flatMap {
            guard let readRoute, $0.deviceID == device.id, $0.interfaceID == readRoute.interface.id else { return nil }
            if case .huntsman = readRoute {
                guard let target = $0.huntsmanTargetRaw else { return nil }
                if $0.outcome == .verified {
                    guard $0.attemptedWrite, let reading = $0.readback, reading.hasValue,
                          reading == keyboardBrightness, reading.rawBrightness == target else { return nil }
                }
            } else if $0.huntsmanTargetRaw != nil { return nil }
            return $0
        }
        let battery = battery.flatMap { $0.matches(device) ? $0 : nil }
        let mouseInterface = MouseReadService.interfaceID(for: device)
        let mouse = telemetry.flatMap { $0.deviceID == device.id && $0.interfaceID != nil && $0.interfaceID == mouseInterface ? $0 : nil }
        let pollingInterface = PollingRateReadService.controlInterface(in: device)?.id
        let polling = polling.flatMap { $0.deviceID == device.id && $0.interfaceID != nil && $0.interfaceID == pollingInterface ? $0 : nil }
        let charging = charging.flatMap { $0.deviceID == device.id && $0.interfaceID != nil && $0.interfaceID == mouseInterface ? $0 : nil }
        let keyboardBattery = keyboardBattery.flatMap { $0.matches(device, field: .battery) ? $0 : nil }
        let keyboardCharging = keyboardCharging.flatMap { $0.matches(device, field: .charging) ? $0 : nil }
        let huntsmanEffect = huntsmanEffect.flatMap { $0.matches(device) ? $0 : nil }
        let effectWrite = effectWrite.flatMap { $0.isCurrent(for: device, reading: huntsmanEffect) ? $0 : nil }
        let viperSideButtons = viperSideButtons.flatMap { $0.matches(device) ? $0 : nil }
        let system = systemBattery.flatMap { $0.matches(device) ? $0 : nil }
        let rateWrite = pollingWrite.flatMap { $0.deviceID == device.id && $0.interfaceID == pollingInterface ? $0 : nil }
        let write = dpiWrite.flatMap { $0.deviceID == device.id && $0.interfaceID == mouseInterface ? $0 : nil }
        let lightingIdle = !activity.isSuspended && !activity.isDraining && activity.reading.isEmpty
            && !activity.brightnessWriteBusy && !activity.brightnessAwaitingConfirmation
            && !activity.effectWriteBusy && !activity.effectAwaitingConfirmation
        let canReviewBrightness = lightingIdle && !activity.cancelled.contains("brightness") && keyboardBrightness?.hasValue == true
        let canReviewEffect = lightingIdle && !activity.cancelled.contains("effect")
            && huntsmanEffect?.canReview == true && (effectWrite == nil || effectWrite?.outcome == .verified)
        let huntsmanMatched = matched && manifest?.id == AdapterManifestCatalog.huntsman.id && HuntsmanEffectReadService.canRead(device)
        let capabilities = featureTitles.map { id, title -> DeviceCapability in
            var evidence = manifest?.feature(id) ?? AdapterFeatureEvidence(id: id, implementation: .notImplemented,
                level: .notAssessed, scope: "此版本未实现；不能据此判断硬件本身不支持。", records: [], samples: [])
            if id == "discovery" {
                evidence = .init(id: id, implementation: .implemented, level: .softwareTested,
                    scope: "读取系统已发布属性并监听匹配/移除通知；不证明无线外设在线。", records: ["docs/VALIDATION.md"], samples: [])
            }
            if id == "battery", manifest?.id == DeviceReadBackend.macOSBluetoothBattery.rawValue,
               device.vendorID == 0x068E, device.productID == 0x00D5 {
                evidence = .init(id: id, implementation: .implemented, level: .hardwareValidated,
                    scope: "BSK MOBILE 此 VID/PID 曾取得系统缓存电量；不是直接设备测量，也不代表其他蓝牙型号。",
                    records: ["docs/SYSTEM_BATTERY.md"], samples: evidence.samples)
            }
            let implemented = evidence.implementation == .implemented
            // These features require a stricter interface layout than generic model recognition.
            let featureMatched: Bool
            switch id {
            case "effect", "rgb": featureMatched = huntsmanMatched
            case "sideButtons": featureMatched = implemented && matched && ViperSideButtonReadService.canRead(device)
            default: featureMatched = matched
            }
            let huntsmanWrite = id == "brightnessWrite" && manifest?.id == AdapterManifestCatalog.huntsman.id
            let available = implemented && (!huntsmanWrite || canReviewBrightness) && (id != "rgb" || canReviewEffect)
                && (id == "localProfiles" ? ProfileDeviceTarget(device: device)?.canPreview(on: device) == true
                                          : id == "discovery" || featureMatched)
            var session: CapabilitySession
            var deviceStatus: UInt8?
            if id == "discovery" {
                session = .init(.succeeded, source: "macOS HID 属性", detail: "系统已发布 \(device.interfaces.count) 个 HID 接口；未执行私有查询。")
            } else if !implemented {
                session = .init(.unavailable, detail: evidence.scope)
            } else if id == "localProfiles" {
                session = .init(.localOnly, source: "本地 JSON", detail: available
                    ? "选择只显示预览。应用时需要逐项确认。"
                    : "可离线管理。当前 USB 版本或接口布局未匹配，无法载入预设。")
            } else if activity.isSuspended {
                session = .init(.suspended, detail: "睡眠后清理读数；唤醒后需要重新手动读取。")
            } else if !featureMatched {
                session = .init(.unavailable, detail: "未找到唯一符合已审查指纹的接口；不会尝试其他接口或命令。")
            } else if activity.isDraining {
                session = .init(.waiting, detail: "上次操作已失效，底层请求尚未返回；结束后可手动重试。")
            } else if id == "dpiWrite" {
                if activity.dpiBusy { session = .init(.working, detail: "DPI 检查或应用进行中；以最终读回为准。") }
                else if activity.dpiAwaitingConfirmation { session = .init(.awaitingConfirmation, detail: "检查已完成，尚需用户确认；此状态不授予写入许可。") }
                else if let write {
                    session = .init(write.outcome == .verified ? .succeeded : write.outcome == .uncertain ? .unconfirmed : .notRequested,
                        at: write.completedAt, source: simulation ? "模拟控制服务" : "设备控制结果", detail: write.message)
                } else { session = .init(.notRequested, detail: "检查、明确确认、一次性许可和完整读回；不会自动写入。") }
            } else if id == "pollingWrite" {
                if activity.pollingWriteBusy { session = .init(.working, detail: "回报率检查或应用进行中；以最终读回为准。") }
                else if activity.pollingAwaitingConfirmation { session = .init(.awaitingConfirmation, detail: "等待用户确认，尚未写入。") }
                else if let rateWrite {
                    session = .init(rateWrite.outcome == .verified ? .succeeded : rateWrite.outcome == .uncertain ? .unconfirmed : .notRequested,
                        at: rateWrite.completedAt, source: simulation ? "模拟控制服务" : "设备控制结果", detail: rateWrite.message)
                } else { session = .init(.notRequested, detail: "明确确认后一次提交并读回配置；不代表实测频率。") }
            } else if id == "brightnessWrite" {
                if activity.brightnessWriteBusy { session = .init(.working, detail: "亮度检查或应用进行中；以最终读回为准。") }
                else if activity.brightnessAwaitingConfirmation { session = .init(.awaitingConfirmation, detail: "等待明确确认，尚未写入。") }
                else if let brightnessWrite {
                    session = .init(brightnessWrite.outcome == .verified ? .succeeded : brightnessWrite.outcome == .uncertain ? .unconfirmed : .notRequested,
                        at: brightnessWrite.completedAt, source: simulation ? "模拟控制服务" : "设备控制结果", detail: brightnessWrite.message)
                } else if huntsmanWrite {
                    session = .init(.notRequested, detail: canReviewBrightness
                        ? "拖动仅预览，确认后设置一次。设置仅经模拟验证。"
                        : "请先手动读取配置 1 的背光亮度。")
                } else { session = .init(.notRequested, detail: "检查后明确确认；单次设置并读回 profile 1 配置。") }
            } else if id == "rgb" {
                if activity.effectWriteBusy {
                    session = .init(.working, detail: "正在检查或应用配置 1 的灯效，等待结果。")
                } else if activity.effectAwaitingConfirmation {
                    session = .init(.awaitingConfirmation, detail: "等待确认灯效变更，尚未写入。")
                } else if let effectWrite {
                    session = .init(effectWrite.outcome == .verified ? .succeeded : effectWrite.outcome == .uncertain ? .unconfirmed : .notRequested,
                        at: effectWrite.completedAt, source: simulation ? "模拟控制服务" : "设备控制结果", detail: effectWrite.message)
                } else if activity.cancelled.contains("effect") || huntsmanEffect?.hasValue != true {
                    session = .init(.notRequested, detail: "请先手动读取配置 1 的背光灯效。")
                } else if huntsmanEffect?.canReview != true {
                    session = .init(.unavailable, detail: "当前灯效或灯区格式超出已核对的设置范围，仅供查看。")
                } else {
                    session = .init(.notRequested, detail: lightingIdle
                        ? "可预览支持的灯效，需逐次确认。设置仅经过模拟验证。"
                        : "请等待当前操作结束。")
                }
            } else if activity.reading.contains(id) {
                session = .init(.reading, detail: "等待本次查询完成。")
            } else if activity.cancelled.contains(id) {
                session = .init(.cancelled, failureKind: .cancelled, detail: "本次结果已丢弃；可手动重新读取。")
            } else {
                let source = simulation ? "模拟服务 · 非硬件证据" : "设备 Feature Report"
                switch id {
                case "battery" where battery != nil:
                    let value = battery!
                    deviceStatus = value.issue?.deviceStatus
                    session = result(valid: value.isValid, at: value.acquiredAt,
                        source: simulation ? "模拟服务 · 非硬件证据" : value.sourceTitle,
                        issue: value.issue?.message, kind: value.issue?.kind,
                        success: value.source == .systemCache ? "时间为应用取得缓存的时间，设备采样时间未知。" : "仅代表读取时的状态，不表示持续在线。")
                case "battery" where system != nil:
                    let value = system!
                    let valid = value.percent.map { (0...100).contains($0) } == true && value.source != nil
                    session = result(valid: valid, at: value.acquiredAt, source: simulation ? source : value.source?.title,
                        issue: value.issue, kind: value.failureKind,
                        success: "系统缓存电量；这里记录应用取得时间，设备采样时间未知。")
                case "battery" where keyboardBattery != nil:
                    let value = keyboardBattery!
                    deviceStatus = value.issue?.deviceStatus
                    session = result(valid: value.hasValue, at: value.readAt, source: source, issue: value.issue?.message, kind: value.issue?.kind)
                case "charging" where keyboardCharging != nil:
                    let value = keyboardCharging!
                    deviceStatus = value.issue?.deviceStatus
                    session = result(valid: value.hasValue, at: value.readAt, source: source, issue: value.issue?.message, kind: value.issue?.kind)
                case "battery", "dpi", "stages":
                    if let mouse {
                        let field = id == "battery" ? "battery" : "dpi"
                        let issue = mouse.issues.first { $0.field == field || $0.field == "interface" }
                        deviceStatus = issue?.deviceStatus
                        let valid = id == "battery" ? mouse.batteryPercent.map { (0...100).contains($0) } == true : mouse.dpi != nil
                        if id == "battery", mouse.batteryPercent == nil, issue == nil {
                            session = unread()
                        } else if !valid, issue == nil, !mouse.issues.isEmpty {
                            session = .init(.notRead, at: mouse.readAt, detail: "前一字段查询失败，本字段未取得结果；不填入默认值。")
                        } else {
                            session = result(valid: valid, at: mouse.readAt, source: source, issue: issue?.message, kind: issue?.kind)
                        }
                    } else { session = unread() }
                case "brightness":
                    if let keyboardBrightness {
                        deviceStatus = keyboardBrightness.issue?.deviceStatus
                        session = result(valid: keyboardBrightness.hasValue, at: keyboardBrightness.readAt, source: source,
                            issue: keyboardBrightness.issue?.message, kind: keyboardBrightness.issue?.kind,
                            success: "profile 1 亮度配置已取得，不是当前可见灯光测量。")
                    } else { session = unread() }
                case "effect":
                    if let huntsmanEffect {
                        deviceStatus = huntsmanEffect.issue?.deviceStatus
                        session = result(valid: huntsmanEffect.hasValue, at: huntsmanEffect.readAt, source: source,
                            issue: huntsmanEffect.issue?.message, kind: huntsmanEffect.issue?.kind,
                            success: "已读取配置 1 的背光灯效，当前生效的配置和可见效果尚未核实。")
                    } else { session = unread() }
                case "sideButtons":
                    if let viperSideButtons {
                        deviceStatus = viperSideButtons.issue?.deviceStatus
                        session = result(valid: viperSideButtons.hasValue, at: viperSideButtons.readAt, source: source,
                            issue: viperSideButtons.issue?.message, kind: viperSideButtons.issue?.kind,
                            success: "已读取配置 1 主层的侧键 4 和 5，未测试实际按键行为。")
                    } else { session = unread() }
                case "polling":
                    if let polling {
                        deviceStatus = polling.issue?.deviceStatus
                        session = result(valid: polling.configuredHertz != nil, at: polling.readAt, source: source,
                            issue: polling.issue?.message, kind: polling.issue?.kind, success: "配置值已取得，不是实际输入频率测量。")
                    } else { session = unread() }
                case "charging":
                    if let charging {
                        deviceStatus = charging.issue?.deviceStatus
                        session = result(valid: charging.state != nil, at: charging.readAt, source: source, issue: charging.issue?.message, kind: charging.issue?.kind)
                    } else { session = unread() }
                default: session = unread()
                }
            }
            let value: String?
            switch id {
            case "battery": value = (battery?.percent ?? system?.percent ?? keyboardBattery?.batteryPercent ?? mouse?.batteryPercent).map { "\($0)%" }
            case "charging": value = (keyboardCharging?.chargingState ?? charging?.state)?.title
            case "brightness": value = keyboardBrightness?.percent.map { "\($0)%" }
            case "effect": value = huntsmanEffect?.effect?.description
            case "sideButtons": value = viperSideButtons?.summary
            case "polling": value = polling?.configuredHertz.map { "\($0) Hz" }
            case "dpi": value = mouse?.dpi.map { "X \($0.current.x) / Y \($0.current.y) DPI" }
            case "stages": value = mouse?.dpi.map { "\($0.stages.count) 档 · 当前第 \($0.activeStage) 档" }
            default: value = nil
            }
            let previous = implemented && featureMatched && !activity.isSuspended && session.state != .succeeded
                ? activity.previousReadings[id] : nil
            session = .init(session.state, at: session.at, source: session.source, failureKind: session.failureKind,
                            detail: session.detail, value: session.state == .succeeded ? value : nil, previous: previous,
                            deviceStatus: session.state == .failed ? deviceStatus : nil)
            return .init(id: id, title: title, implementation: evidence.implementation, evidence: evidence,
                         routeAvailable: available, session: session)
        }
        let connection: String
        if device.isVirtual { connection = "驱动发布的虚拟 HID；Transport 不代表物理连接，仅供诊断。" }
        else if manifest?.id == AdapterManifestCatalog.huntsman.id {
            connection = matched ? "可分别读取配置 1 的灯效和亮度。调整前需读取对应配置并逐次确认，设置待真机验证。"
                : "有线接口、版本属性或报文布局未通过核验。仅显示设备信息和实体快捷键。"
        } else if let manifest, manifest.fingerprint != nil {
            connection = matched ? "控制接口符合已审查指纹；USB 接收器存在不保证无线外设在线。"
                : "型号与 USB 连接已识别，但控制接口不匹配或存在歧义；私有查询未启用。"
        } else if manifest?.usesSystemBattery == true, device.interfaces.first?.hasCompleteIDs == false {
            connection = "VID/PID 不完整。仅可读取当前 HID 接口发布的系统电量。"
        } else if manifest != nil { connection = "使用系统蓝牙电量后端；按精确身份关联，不套用 USB 私有协议。" }
        else { connection = "仅显示系统属性与型号参考；此连接没有可执行私有查询适配器。" }
        return .init(adapterID: manifest?.id, adapterName: manifest?.name ?? (device.isVirtual ? "虚拟 HID · 仅诊断" : "通用 HID · 仅系统属性"),
            connectionEvidence: connection, sourceURL: manifest?.sources.first?.url ?? device.modelReference?.source.url,
            interfaceMatched: matched, firmwareScope: manifest?.firmwareScope ?? "真实固件未查询；版本属性不等同于固件版本。",
            dataOrigin: simulation ? "simulation-only; not hardware evidence" : "current-session; historical evidence is scoped separately",
            capabilities: capabilities)
    }

    private static func unread() -> CapabilitySession {
        .init(.notRead, detail: "手动查询后显示结果；启动、刷新与热插拔不会触发查询。")
    }

    private static func result(valid: Bool, at: Date, source: String?, issue: String?, kind: ReadFailureKind?,
                               success: String = "仅代表读取时的状态，不表示持续在线。") -> CapabilitySession {
        if let issue { return .init(.failed, at: at, failureKind: kind, detail: issue) }
        if let kind { return .init(.failed, at: at, failureKind: kind, detail: kind.title) }
        if valid { return .init(.succeeded, at: at, source: source, detail: success) }
        return .init(.failed, at: at, failureKind: .invalidData, detail: "本次没有有效值；未采用默认数据。")
    }
}

extension HuntsmanEffectWriteResult {
    /// A verified write must have a matching, current readback for this exact target.
    func isCurrent(for device: DeviceInfo, reading: HuntsmanEffectReading?) -> Bool {
        matches(device) && (outcome != .verified || readback == reading)
    }
}
