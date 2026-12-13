import Foundation

public enum CapabilityImplementation: String, Codable, Sendable {
    case implemented, notImplemented
    public var title: String { self == .implemented ? "已实现" : "未实现" }
}

/// Historical evidence is independent of a result in the current connection.
public enum CapabilityEvidenceLevel: String, Codable, Sendable {
    case notAssessed, sourceReviewed, softwareTested, simulationTested, hardwareValidated
    public var title: String {
        switch self {
        case .notAssessed: "尚无适配证据"
        case .sourceReviewed: "公开实现已审查"
        case .softwareTested: "软件测试通过"
        case .simulationTested: "模拟协议通过"
        case .hardwareValidated: "有指定环境真机记录"
        }
    }
}

public struct AdapterSource: Codable, Equatable, Sendable {
    public let url: URL
    public let revision: String?
    public let scope: String
}

public struct AdapterFeatureEvidence: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let implementation: CapabilityImplementation
    public let level: CapabilityEvidenceLevel
    public let scope: String
    /// Repository-relative evidence documents, never samples used as live readings.
    public let records: [String]
    public let samples: [String]
}

public struct AdapterInterfaceFingerprint: Codable, Equatable, Sendable {
    public let interfaceNumber: Int
    public let usagePage: Int
    public let usage: Int
    public let inputBytes: Int
    public let outputBytes: Int
    public let featureBytes: Int

    func matches(_ interface: HIDInterface) -> Bool {
        !interface.isVirtual && interface.usbDeviceID != nil
            && interface.usbInterfaceNumber == interfaceNumber
            && interface.primaryUsagePage == usagePage && interface.primaryUsage == usage
            && interface.maxInputReportSize == inputBytes && interface.maxOutputReportSize == outputBytes
            && interface.maxFeatureReportSize == featureBytes
    }

    public var title: String {
        "interface \(interfaceNumber) · Usage \(hexID(usagePage))/\(hexID(usage)) · I/O/F \(inputBytes)/\(outputBytes)/\(featureBytes)"
    }
}

/// Built-in reviewed descriptions only. No packet templates, scripts or imported executable adapters.
/// Finding a manifest does not open a device or authorize a write.
public struct DeviceAdapterManifest: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let deviceKind: RazerDeviceKind
    public let vendorIDs: [Int]
    public let productIDs: [Int]
    public let transports: [String]
    public let transportPrefix: String?
    public let fingerprint: AdapterInterfaceFingerprint?
    public let firmwareScope: String
    public let sources: [AdapterSource]
    public let features: [AdapterFeatureEvidence]

    var usesSystemBattery: Bool {
        id == DeviceReadBackend.macOSBluetoothBattery.rawValue || id == AdapterManifestCatalog.externalBluetooth.id
    }

    public func matchesIdentity(_ device: DeviceInfo) -> Bool {
        if usesSystemBattery {
            // One Bluetooth HID registry entry per target. No wildcard USB or private routes.
            guard device.interfaces.count == 1, let item = device.interfaces.first,
                  !item.isVirtual, item.isBluetooth else { return false }
            if id == AdapterManifestCatalog.externalBluetooth.id { return !item.isRazer && item.isExternalInput }
            return item.isRazer && vendorIDs.contains(item.vendorID ?? -1)
        }
        if id == AdapterManifestCatalog.huntsman.id {
            return ObservedModelCatalog.lookup(device)?.productID == 0x02D8
        }
        if id == "reclusa-mini65-usb-lighting" {
            return ReclusaLightingAdapter.controlInterface(in: device) != nil
        }
        guard device.isRazer, !device.isVirtual, !device.interfaces.isEmpty else { return false }
        return device.interfaces.allSatisfy { interface in
            vendorIDs.contains(interface.vendorID ?? -1) && (productIDs.isEmpty || productIDs.contains(interface.productID ?? -1))
                && (transports.contains(interface.transport ?? "")
                    || transportPrefix.map { interface.transport?.hasPrefix($0) == true } == true)
        }
    }

    func controlInterface(in device: DeviceInfo) -> HIDInterface? {
        if id == AdapterManifestCatalog.huntsman.id { return HuntsmanLightingAdapter.controlInterface(in: device) }
        guard matchesIdentity(device), let fingerprint else { return nil }
        let candidates = device.interfaces.filter { fingerprint.matches($0) }
        return candidates.count == 1 ? candidates[0] : nil
    }

    public func feature(_ id: String) -> AdapterFeatureEvidence? { features.first { $0.id == id } }
}

public enum AdapterManifestCatalog {
    private static func feature(_ id: String, _ level: CapabilityEvidenceLevel, _ scope: String,
                                _ records: [String], samples: [String] = [], implemented: Bool = true) -> AdapterFeatureEvidence {
        .init(id: id, implementation: implemented ? .implemented : .notImplemented,
              level: level, scope: scope, records: records, samples: samples)
    }

    public static let viper = DeviceAdapterManifest(
        id: DeviceReadBackend.viperV4USB.rawValue, name: "Viper V4 Pro · USB", deviceKind: .mouse, vendorIDs: [0x1532], productIDs: [0x00E6],
        transports: ["USB"], transportPrefix: nil, fingerprint: .init(interfaceNumber: 3, usagePage: 0x0C, usage: 1, inputBytes: 0, outputBytes: 0, featureBytes: 90),
        firmwareScope: "本机真实固件版本未查询；公开抓包标注 1.1.1.0，不能据此限制或保证本机固件兼容。",
        sources: [.init(url: URL(string: "https://github.com/OpenMouse-Project/mouse-protocol/blob/54c68c69bbd0bcd750cf10a4e439148e634c02db/src/drivers/razer/viper-v4-pro-hid.ts")!,
                        revision: "54c68c69bbd0bcd750cf10a4e439148e634c02db", scope: "00E6 查询、DPI 与充电协议依据；非其他连接方式的保证"),
                  .init(url: URL(string: "https://github.com/openrazer/openrazer/issues/2760#issuecomment-4933462400")!,
                        revision: "sha256:51a6f77c5268d004e449b7cf509e4e8b0f8981929489b7b64782ac4172e20a27",
                        scope: "00E6 无线接收器枚举抓包第 511 至 530 帧，侧键 4 和 5 查询与响应")],
        features: [
            feature("battery", .hardwareValidated, "本机 00E6 USB 电量及独立电量会话已有读回记录；自动刷新与长期稳定性未验收，其他设备及固件不继承结论。", ["docs/READ_ONLY_PROTOCOL.md", "docs/PHASE0102_BATTERY.md", "docs/PHASE0113_READ_VALIDATION.md"], samples: ["Tests/RazerLiteCoreTests/ViperReadProtocolTests.swift", "Tests/RazerLiteCoreTests/BatteryReadingTests.swift"]),
            feature("dpi", .hardwareValidated, "历史本机 X/Y DPI 读回。", ["docs/READ_ONLY_PROTOCOL.md"], samples: ["Tests/RazerLiteCoreTests/ViperReadProtocolTests.swift"]),
            feature("stages", .hardwareValidated, "历史本机全部 DPI 档位读回。", ["docs/READ_ONLY_PROTOCOL.md"], samples: ["Tests/RazerLiteCoreTests/ViperReadProtocolTests.swift"]),
            feature("dpiWrite", .hardwareValidated, "历史当前档位 X/Y 修改有一次明确授权写入与完整读回记录；多档修改和主动切档已通过模拟测试，待接收器真机验收。跨重启持久性未确认。", ["docs/DPI_WRITE.md", "docs/PHASE011_DPI_STAGES.md"], samples: ["Tests/RazerLiteCoreTests/MouseDPIServiceTests.swift"]),
            feature("pollingWrite", .simulationTested, "00E6 USB 专用命令与模拟协议通过；设置尚未真机验证，RF 重配可能短暂影响连接。", ["docs/PHASE0111_POLLING_CONTROL.md"], samples: ["Tests/RazerLiteCoreTests/PollingRateControlTests.swift"]),
            feature("polling", .hardwareValidated, "历史本机回报率配置读回，不是实际输入频率。", ["docs/PHASE06_PROTOCOL_REVIEW.md"], samples: ["Tests/RazerLiteCoreTests/PollingRateReadServiceTests.swift"]),
            feature("charging", .hardwareValidated, "本机 00E6 USB 查询曾返回未充电；充电中、状态切换和断连重连未验收，不证明电缆连接或持续在线。", ["docs/PHASE07_CHARGING_READ.md", "docs/PHASE0113_READ_VALIDATION.md"], samples: ["Tests/RazerLiteCoreTests/ChargingReadServiceTests.swift"]),
            feature("sideButtons", .simulationTested, "仅限 00E6 已核对版本和五接口布局。试读配置 1 主层的侧键 4 和 5，仅识别后退、前进。本机返回超时 0x04，尚未取得完整映射。",
                    ["docs/VIPER_SIDE_BUTTONS.md", "docs/PHASE021_CONFIGURATION.md"], samples: ["Tests/RazerLiteCoreTests/ViperSideButtonReadTests.swift"]),
            feature("localProfiles", .softwareTested, "本地保存当前档 X/Y 和回报率。可单独预览，每项写入前确认。", ["docs/PHASE019_PROFILES.md"])
        ])

    public static let keyboard = DeviceAdapterManifest(
        id: DeviceReadBackend.blackWidowLowProfileUSB.rawValue, name: "BlackWidow Low-profile TKL · USB 试验适配", deviceKind: .keyboard,
        vendorIDs: [0x1532], productIDs: [0x02D2], transports: ["USB"], transportPrefix: nil,
        fingerprint: .init(interfaceNumber: 2, usagePage: 1, usage: 2, inputBytes: 8, outputBytes: 0, featureBytes: 90),
        firmwareScope: "本机固件未查询；固定补丁与模拟测试不等于 macOS 真机兼容。",
        sources: [.init(url: URL(string: "https://github.com/openrazer/openrazer/blob/54f9f686ba8c2162a1232c85f98486f4810a258e/driver/razerkbd_driver.c")!,
                        revision: "54f9f686ba8c2162a1232c85f98486f4810a258e", scope: "PR #2912 的 02D2 interface 2 / 9F；不移植模式设置")],
        features: [
            feature("battery", .simulationTested, "独立电量试读，待 macOS 真机验收。", ["docs/PHASE08_KEYBOARD_POWER.md"], samples: ["Tests/RazerLiteCoreTests/KeyboardPowerTests.swift"]),
            feature("charging", .simulationTested, "独立充电试读，待 macOS 真机验收。", ["docs/PHASE08_KEYBOARD_POWER.md"], samples: ["Tests/RazerLiteCoreTests/KeyboardPowerTests.swift"]),
            feature("rgb", .sourceReviewed, "公开驱动有型号线索；本应用未实现此键盘的灯光控制。", ["docs/PHASE08_KEYBOARD_POWER.md"], implemented: false),
            feature("polling", .sourceReviewed, "公开驱动有型号线索；本应用未实现此键盘的回报率查询。", ["docs/PHASE08_KEYBOARD_POWER.md"], implemented: false)
        ])

    public static let reclusaLighting = DeviceAdapterManifest(
        id: "reclusa-mini65-usb-lighting", name: "Reclusa Mini 65% · USB 接收器", deviceKind: .keyboard,
        vendorIDs: [0x1532], productIDs: [0x02F5], transports: ["USB"], transportPrefix: nil,
        fingerprint: .init(interfaceNumber: 3, usagePage: 0x0C, usage: 1, inputBytes: 0, outputBytes: 0, featureBytes: 90),
        firmwareScope: "本机固件未查询；02F5 的亮度读回及用户观察已验证。电源与回报率分别记录验证状态；其他连接、固件及跨重启持久性不继承。",
        sources: [
            .init(url: URL(string: "https://apps.razer.com/synapse/products/756/mw/main.4ac4b05541bb1859fa0e.js")!,
                  revision: "sha256:5e7adbd276b0da6a4a4f06c6dbc7d7b07400b3fd7fd17eb8eea54a7948b4923d", scope: "756/757/758 精确身份与 interface 3"),
            .init(url: URL(string: "https://apps.razer.com/synapse/products/756/mw/rzDevice25.40fe6f559bba152076d4.js")!,
                  revision: "sha256:9788a6b975de1b2eb771d167318b74f0d45359a6b0039ff7582af011e9632de3", scope: "灯区、亮度查询与设置的字段和响应"),
            .init(url: URL(string: "https://apps.razer.com/synapse/products/756/mw/rzDevice25DualLinkKeyboard.3b347518a00a88ca9641.js")!,
                  revision: "sha256:c0df14003004b0cd128aef0932667851c61e0f6bda7bdb4da77fddeadb33b1e8", scope: "02F5 接收器 DualLink 事务号"),
            .init(url: URL(string: "https://apps.razer.com/synapse/products/756/mw/6737.90f8e2e80827f3801f8e.js")!,
                  revision: "sha256:a8486d90275407cfc1c9e7b21b2017cc74a5720a5c7b6aa330c51bb3cd8d46db", scope: "连接工厂和 profile 1 亮度目标；不执行模式切换或板载同步")
        ], features: [
            feature("localProfiles", .softwareTested, "本地保存亮度和回报率。可单独预览，每项写入前确认。", ["docs/PHASE019_PROFILES.md"]),
            feature("brightness", .hardwareValidated, "本机 02F5 在 2026-11-10T14:01:59Z 返回 region 5 / profile 1 / raw 255；只代表读取时的配置。", ["docs/KEYBOARD_LIGHTING.md"], samples: ["Tests/RazerLiteCoreTests/ReclusaBrightnessTests.swift"]),
            feature("brightnessWrite", .hardwareValidated, "本机 100%→50% 读回 raw127；用户确认实际灯光变化。实时滑块另经模拟测试，0%及断电保存待验收。", ["docs/KEYBOARD_LIGHTING.md", "docs/PHASE013_KEYBOARD_BASICS.md"], samples: ["Tests/RazerLiteCoreTests/LiveBrightnessTests.swift", "Tests/RazerLiteCoreTests/ManagerLiveBrightnessTests.swift"]),
            feature("battery", .hardwareValidated, "2026-11-10T14:53:52Z 本机02F5查询返回15%；只证明当时设备读数，不证明电量精度或其他固件。", ["docs/PHASE013_KEYBOARD_BASICS.md"], samples: ["Tests/RazerLiteCoreTests/ReclusaPowerTests.swift"]),
            feature("charging", .hardwareValidated, "2026-11-10T14:53:52Z 本机02F5返回未充电；充电中与状态切换尚待验收，其他码保留未知。", ["docs/PHASE013_KEYBOARD_BASICS.md"], samples: ["Tests/RazerLiteCoreTests/ReclusaPowerTests.swift"]),
            feature("polling", .hardwareValidated, "2026-11-10T14:53:52Z 本机02F5的profile1回报率配置返回1000Hz；不是实际输入频率测量，其他档位待验收。", ["docs/PHASE013_KEYBOARD_BASICS.md"], samples: ["Tests/RazerLiteCoreTests/ReclusaPollingTests.swift"]),
            feature("pollingWrite", .simulationTested, "明确确认后只修改profile1，单次00:40并读回；仅开放125/250/500/1000Hz，高档共享条件未适配。", ["docs/PHASE013_KEYBOARD_BASICS.md"], samples: ["Tests/RazerLiteCoreTests/ReclusaPollingTests.swift"])
        ])

    public static let huntsman = DeviceAdapterManifest(
        id: "huntsman-signature-usb-brightness", name: "Huntsman Signature Edition · USB 有线",
        deviceKind: .keyboard, vendorIDs: [0x1532], productIDs: [0x02D8], transports: ["USB"], transportPrefix: nil,
        fingerprint: .init(interfaceNumber: 3, usagePage: 0x0C, usage: 1, inputBytes: 0, outputBytes: 0, featureBytes: 90),
        firmwareScope: "仅限已核对的五接口 USB 布局，两项版本属性均为 0x0101。实际固件版本未查询，其他固件兼容性未知。",
        sources: [
            .init(url: URL(string: "https://apps.razer.com/synapse/products/728/mw/main.039a833a917e40d6e5e4.js")!,
                  revision: "1daa63ba4aec0c02323fbb79789b43b92c275de7bfa607209c1588c094723be2", scope: "产品 728 的 USB 标识、接口和机型配置"),
            .init(url: URL(string: "https://apps.razer.com/synapse/products/728/mw/6737.5dcc84de849ac7bac4d0.js")!,
                  revision: "7aa38e06aae21e936d1f9436f52ad7cfb18acaa2d77ec2bba9bc5e8dd57538dc", scope: "键盘类选择、默认配置、灯区与调光调用"),
            .init(url: URL(string: "https://apps.razer.com/synapse/products/728/mw/3689.ed3344654365a007a41d.js")!,
                  revision: "90acd66bdccfb6697b2bddb60d0a6fc3eda84541e52405b36f514c587c012d51", scope: "基础事务序号初始化"),
            .init(url: URL(string: "https://apps.razer.com/synapse/products/728/mw/3159.7946068e5d7e9ef3c334.js")!,
                  revision: "b7b0748fc646fc1d2f4f3989f1d67fc5b7c41b1bee95830eccba02c685ba8bc8", scope: "背光区、颜色格式及灯效编号"),
            .init(url: URL(string: "https://apps.razer.com/synapse/products/728/mw/rzDevice25.f691a9c9ef363ddda896.js")!,
                  revision: "f8f2372833de8e8960dbb52367a9fd4fa55f793bad55b5fbe92a7a19289319d7", scope: "有线事务号、灯区、亮度与灯效读写格式")
        ],
        features: [
            feature("brightness", .hardwareValidated, "2026-12-13T11:59:51Z 本机 02D8 返回配置 1、灯区 05、原始值 114（45%）。仅记录当时的配置，实际灯光与灯效未核实。",
                    ["docs/PHASE0191_HUNTSMAN.md", "docs/PHASE017_HUNTSMAN.md"], samples: ["Tests/RazerLiteCoreTests/HuntsmanBrightnessTests.swift"]),
            feature("brightnessWrite", .simulationTested, "手动读取唯一 05 背光区后，预览 1% 至 100%，逐次确认配置 1。真实设置响应、可见效果及持久性待验。",
                    ["docs/PHASE020_HUNTSMAN.md"], samples: ["Tests/RazerLiteCoreTests/HuntsmanBrightnessControlTests.swift"]),
            feature("effect", .hardwareValidated, "本机 02D8 有线、USB 版本属性 0x0101 曾读回 05 背光区的 10 个灯效编号，配置 1 为常亮 #FFC182。仅验证配置读取，未核实可见效果或设置。",
                    ["docs/HUNTSMAN_EFFECT_PROTOCOL.md", "docs/PHASE021_CONFIGURATION.md"], samples: ["Tests/RazerLiteCoreTests/HuntsmanEffectReadTests.swift"]),
            feature("localProfiles", .softwareTested, "本地保存配置 1 的亮度和已核对的背光灯效。预览不查询设备，两项分别确认。真实设备设置仍待验证。",
                    ["docs/PHASE022_LIGHTING_PROFILES.md"], samples: ["Tests/RazerLiteCoreTests/HuntsmanProfileCaptureTests.swift"]),
            feature("rgb", .simulationTested, "仅限 02D8 配置 1 的 05 背光区。可选单色常亮、单色呼吸、光谱循环、横向波浪，依设备读回的能力限定。需逐次确认，写入、可见效果及持久性尚未真机验证。",
                    ["docs/HUNTSMAN_EFFECT_PROTOCOL.md", "docs/PHASE021_CONFIGURATION.md"], samples: ["Tests/RazerLiteCoreTests/HuntsmanEffectControlTests.swift"])
        ])

    public static let bluetooth = DeviceAdapterManifest(
        id: DeviceReadBackend.macOSBluetoothBattery.rawValue, name: "Razer 蓝牙 HID · 系统电量", deviceKind: .unknown,
        vendorIDs: [0x1532, 0x068E], productIDs: [], transports: HIDInterface.bluetoothTransports, transportPrefix: nil, fingerprint: nil,
        firmwareScope: "仅使用 macOS 发布的属性，不查询设备固件或私有蓝牙协议。",
        sources: [.init(url: URL(string: "https://developer.apple.com/documentation/iokit/iohidmanager")!, revision: nil,
                        scope: "系统 HID 属性；电量缺失时按精确身份取得 macOS 蓝牙快照")],
        features: [feature("battery", .softwareTested, "系统属性与身份关联经过测试；是否发布电量由具体设备和 macOS 决定。", ["docs/SYSTEM_BATTERY.md"], samples: ["Tests/RazerLiteCoreTests/SystemBatteryTests.swift"])])

    public static let externalBluetooth = DeviceAdapterManifest(
        id: "external-input-macos-battery", name: "通用蓝牙键鼠 · 系统电量", deviceKind: .unknown,
        vendorIDs: [], productIDs: [], transports: HIDInterface.bluetoothTransports, transportPrefix: nil,
        fingerprint: nil, firmwareScope: "限单个外接蓝牙键鼠 HID 接口，仅查看系统电量。",
        sources: bluetooth.sources, features: [
            feature("battery", .softwareTested, "仅显示可核对的 macOS 电量。VID/PID 不完整时限同一 HID 节点的属性，未验证具体品牌或固件。",
                    ["docs/SYSTEM_BATTERY.md"], samples: ["Tests/RazerLiteCoreTests/ExternalInputTests.swift"])
        ])

    public static let all: [DeviceAdapterManifest] = [viper, keyboard, reclusaLighting, huntsman, bluetooth, externalBluetooth]

    public static func manifest(for device: DeviceInfo) -> DeviceAdapterManifest? {
        all.first { $0.matchesIdentity(device) }
    }
}
