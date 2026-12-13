import Foundation
import RazerLiteCore

@main
struct RazerLiteProbe {
    @MainActor
    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        if args == ["--help"] {
            print("""
                razerlite-probe [--include-inputs | --all] [--watch SECONDS] [READ_OPTION] [--device-id ID]
                默认仅枚举雷蛇 HID 属性。--include-inputs 加入其他品牌外接键鼠，--all 显示所有 HID。
                READ_OPTION 一次只选一个：
                --read-batteries 按当前发现范围一次刷新已核验的 Viper、Reclusa 与可用的系统蓝牙电量，不与 --all、--device-id 或其他读取组合。
                --read-battery 独立读取 Viper V4 Pro 电量，不查询 DPI、充电或修改设置。
                --read-dpi 仅查询唯一匹配的 Viper V4 Pro USB 接收器 1532:00E6 的 DPI 档位，不查询电量或修改设置。多台时用 --device-id 指定。
                --read-mouse 显式发送 Viper V4 Pro 电量与 DPI 查询，无设置命令。
                --read-polling-rate 仅读取已适配 Viper / Reclusa USB 回报率配置，不设置频率，也不是实测输入频率。
                --read-charging 独立读取 Viper V4 Pro 充电标志，不修改设置。
                --check-bluetooth 一次对照各品牌蓝牙键鼠 HID 和 macOS 已连接清单，输出不含名称和地址的结果。仅可与 --include-inputs 组合。
                --read-system-battery 按需读取一台匹配的蓝牙设备的 macOS 电量，不发送 Feature Report。
                --read-keyboard-battery 读取 1532:02D2 / 02F5 键盘电量；具体型号验证边界见适配清单。
                --read-keyboard-charging 独立试读同一键盘的充电标志，不切换模式或设置设备。
                --read-keyboard-brightness 试读 Reclusa Mini 65% 1532:02F5 USB 的灯区与配置槽 1 亮度；不改变灯光或配置槽。
                --read-huntsman-effect 仅读取 Huntsman Signature Edition 1532:02D8 USB 灯效清单和配置 1 的背光效果。
                --read-viper-buttons 仅读取 Viper V4 Pro 1532:00E6 USB 接收器配置 1 的主层侧键。
                --read-huntsman-brightness 仅手动试读 Huntsman Signature Edition 1532:02D8 USB 的灯区与配置槽 1 亮度，需接口和报文布局匹配。
                --watch 向 stderr 输出插拔事件，结束时 stdout 输出 JSON；不能与读取选项组合。
                """)
            return
        }
        var duration = 0.0
        var all = false
        var includeInputs = false
        var readMouse = false
        var readDPI = false
        var readBattery = false
        var readBatteries = false
        var readSystemBattery = false
        var checkBluetooth = false
        var readPolling = false
        var readCharging = false
        var readKeyboardBattery = false
        var readKeyboardCharging = false
        var readKeyboardBrightness = false
        var readHuntsmanBrightness = false
        var readEffect = false
        var readButtons = false
        var selectedID: String?
        var seen = Set<String>()
        var index = 0
        while index < args.count {
            guard seen.insert(args[index]).inserted else { fail("参数 \(args[index]) 不能重复。") }
            switch args[index] {
            case "--help": fail("--help 需要单独使用。")
            case "--all": all = true
            case "--include-inputs": includeInputs = true
            case "--read-mouse": readMouse = true
            case "--read-dpi": readDPI = true
            case "--read-battery": readBattery = true
            case "--read-batteries": readBatteries = true
            case "--read-system-battery": readSystemBattery = true
            case "--check-bluetooth": checkBluetooth = true
            case "--read-polling-rate": readPolling = true
            case "--read-charging": readCharging = true
            case "--read-keyboard-battery": readKeyboardBattery = true
            case "--read-keyboard-charging": readKeyboardCharging = true
            case "--read-keyboard-brightness": readKeyboardBrightness = true
            case "--read-huntsman-effect": readEffect = true
            case "--read-viper-buttons": readButtons = true
            case "--read-huntsman-brightness": readHuntsmanBrightness = true
            case "--device-id":
                index += 1
                guard index < args.count, !args[index].hasPrefix("-"),
                      !args[index].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    fail("--device-id 需要枚举结果中的设备 ID。")
                }
                selectedID = args[index]
            case "--watch":
                index += 1
                guard index < args.count, let seconds = Double(args[index]), seconds.isFinite,
                      seconds > 0, seconds <= 3600 else { fail("--watch 需要 0 到 3600 之间的秒数（不含 0）。") }
                duration = seconds
            default: fail("未知参数：\(args[index])。使用 --help 查看用法。")
            }
            index += 1
        }
        let readCount = [readMouse, readDPI, readBattery, readBatteries, readSystemBattery, readPolling, readCharging,
                         readKeyboardBattery, readKeyboardCharging, readKeyboardBrightness, readHuntsmanBrightness, readEffect, readButtons]
            .filter { $0 }.count
        if checkBluetooth {
            guard readCount == 0, !all, selectedID == nil, duration == 0 else {
                fail("--check-bluetooth 仅可与 --include-inputs 组合。")
            }
            bluetoothReport(includeInputs: includeInputs)
            return
        }
        if readCount > 1 { fail("请一次选择一个读取后端。") }
        if readCount > 0 && duration > 0 { fail("读取选项与 --watch 不能组合；读取为单次显式操作。") }
        if selectedID != nil && readCount == 0 { fail("--device-id 仅用于读取选项。") }
        if readEffect || readButtons {
            guard !all, !includeInputs else { fail("指定型号读取不能与 --all 或 --include-inputs 组合。") }
            readConfiguration(effect: readEffect, selectedID: selectedID)
            return
        }
        if readSystemBattery {
            guard !all || !includeInputs else { fail("--include-inputs 与 --all 不能组合。") }
            readBluetoothBattery(scope: all ? .all : includeInputs ? .includingExternalInputs : .razer,
                                 selectedID: selectedID)
            return
        }
        if readBatteries {
            guard selectedID == nil, !all else { fail("--read-batteries 不能与 --device-id 或 --all 组合。") }
            readBatteryBatch(includeInputs: includeInputs)
            return
        }
        let started = ContinuousClock.now
        var records: [HIDInterface] = []
        if all && includeInputs { fail("--include-inputs 与 --all 不能组合。") }
        let discovery = HIDDiscovery(scope: all ? .all : includeInputs ? .includingExternalInputs : .razer)
        discovery.onChange = { interfaces, reason in
            records = interfaces
            if duration > 0 { stderr("\(Date().ISO8601Format()) \(reason)") }
        }
        discovery.onError = { stderr($0) }
        discovery.start()
        defer { discovery.stop() }
        stderr("discoveryReady=\(started.duration(to: .now)); interfaces=\(records.count)")
        if duration > 0 { watch(for: duration) }
        var readouts: [String: MouseTelemetry] = [:]
        var batteryReadouts: [String: BatteryReading] = [:]
        var pollingReadouts: [String: MousePollingReading] = [:]
        var chargingReadouts: [String: MouseChargingReading] = [:]
        var keyboardBatteries: [String: KeyboardPowerReading] = [:]
        var keyboardCharging: [String: KeyboardPowerReading] = [:]
        var keyboardBrightness: [String: KeyboardBrightnessReading] = [:]
        var queryFailed = false
        if readKeyboardBrightness || readHuntsmanBrightness {
            let huntsman = readHuntsmanBrightness
            let model = huntsman ? "Huntsman Signature Edition 1532:02D8" : "Reclusa Mini 65% 1532:02F5"
            let candidates = DeviceInfo.group(records).filter { device in
                guard selectedID == nil || device.id == selectedID else { return false }
                if huntsman {
                    return ObservedModelCatalog.lookup(device)?.productID == 0x02D8
                        && KeyboardBrightnessReadService.canRead(device)
                }
                return ReclusaBrightnessReadService.canRead(device)
            }
            guard candidates.count == 1, let device = candidates.first else {
                fail("未找到唯一可试读亮度的 \(model) USB；多台设备请用 --device-id 指定。")
            }
            stderr("手动试读 \(model) 灯区与配置槽 1 的亮度；不切换配置槽、模式或修改灯光。")
            var reading: KeyboardBrightnessReading?
            Task { @MainActor in
                if huntsman {
                    reading = await KeyboardBrightnessReadService().read(device)
                } else {
                    reading = await ReclusaBrightnessReadService().read(device)
                }
                CFRunLoopStop(CFRunLoopGetMain())
            }
            CFRunLoopRun()
            guard let reading else { fail("键盘亮度未返回结果。") }
            discovery.refresh()
            guard let current = DeviceInfo.group(records).first(where: { $0.id == device.id }), current == device else {
                fail("读取期间设备已变化，未导出旧状态。")
            }
            keyboardBrightness[device.id] = reading
            queryFailed = !reading.hasValue
            if let issue = reading.issue { stderr("\(issue.kind?.title ?? "读取失败")：\(issue.message)") }
        }
        let keyboardField: KeyboardPowerField? = readKeyboardBattery ? .battery : readKeyboardCharging ? .charging : nil
        if let field = keyboardField {
            let candidates = DeviceInfo.group(records).filter {
                KeyboardPowerReadService.canRead($0) && (selectedID == nil || $0.id == selectedID)
            }
            guard candidates.count == 1, let device = candidates.first else {
                fail("未找到唯一可读的键盘 1532:02D2 / 02F5；多台设备请用 --device-id 指定。")
            }
            stderr("按需读取键盘\(field.title)；不切换设备模式或修改设置。")
            var reading: KeyboardPowerReading?
            Task { @MainActor in
                reading = await KeyboardPowerReadService().read(device, field: field)
                CFRunLoopStop(CFRunLoopGetMain())
            }
            CFRunLoopRun()
            guard let reading else { fail("键盘电源状态未返回结果。") }
            discovery.refresh()
            guard let current = DeviceInfo.group(records).first(where: { $0.id == device.id }), current == device else {
                fail("读取期间设备已变化，未导出旧状态。")
            }
            if field == .battery { keyboardBatteries[device.id] = reading }
            else { keyboardCharging[device.id] = reading }
            queryFailed = !reading.hasValue
            if let issue = reading.issue { stderr("\(issue.kind?.title ?? "读取失败")：\(issue.message)") }
        }
        if readBattery {
            let candidates = DeviceInfo.group(records).filter {
                DeviceReadRegistry.backends(for: $0).contains(.viperV4USB) && (selectedID == nil || $0.id == selectedID)
            }
            guard candidates.count == 1, let device = candidates.first else {
                fail("未找到唯一可独立读取电量的 Viper V4 Pro；多台设备请用 --device-id 指定。")
            }
            var reading: BatteryReading?
            Task { @MainActor in
                reading = await ViperBatteryReadService().read(device)
                CFRunLoopStop(CFRunLoopGetMain())
            }
            CFRunLoopRun()
            guard let reading else { fail("电量读取未返回结果。") }
            discovery.refresh()
            guard let current = DeviceInfo.group(records).first(where: { $0.id == device.id }), current == device else {
                fail("读取期间设备已变化，未导出旧状态。")
            }
            batteryReadouts[device.id] = reading
            queryFailed = !reading.isValid
            if let issue = reading.issue { stderr("\(issue.kind?.title ?? "读取失败")：\(issue.message)") }
        }
        if readMouse || readDPI {
            let candidates = DeviceInfo.group(records).filter {
                MouseReadService.canRead($0) && (selectedID == nil || $0.id == selectedID)
                    && (!readDPI || $0.isKnownUSBReceiver)
            }
            guard candidates.count == 1, let device = candidates.first,
                  let controlID = MouseReadService.interfaceID(for: device) else {
                if readDPI {
                    fail("未找到唯一可独立读取 DPI 的 Viper V4 Pro USB 接收器 1532:00E6；多台设备请用 --device-id 指定枚举 ID。")
                }
                fail("未找到唯一可查询的 Viper V4 Pro；多台设备请用 --device-id 指定枚举 ID。")
            }
            stderr(readDPI ? "仅查询 \(device.product) 的 DPI 档位，不读取电量。" : "手动查询：\(device.product)，仅电量与 DPI。")
            let reading = readOnce(device, dpiOnly: readDPI)
            discovery.refresh()
            guard reading.deviceID == device.id, reading.interfaceID == controlID,
                  let current = DeviceInfo.group(records).first(where: { $0.id == device.id }), current == device else {
                fail("读取期间设备已变化，未导出旧状态。")
            }
            if readDPI {
                guard reading.batteryPercent == nil, reading.issues.allSatisfy({ $0.field == "dpi" }),
                      (reading.dpi != nil) == reading.issues.isEmpty else {
                    fail("独立 DPI 查询结果异常，已丢弃。")
                }
                queryFailed = reading.dpi == nil
                for issue in reading.issues { stderr("DPI 读取失败：\(issue.message)") }
            } else {
                queryFailed = !reading.isComplete
                for issue in reading.issues { stderr("\(issue.field): \(issue.message)") }
            }
            readouts[device.id] = reading
        }
        if readPolling {
            let candidates = DeviceInfo.group(records).filter {
                PollingRateReadService.canRead($0) && (selectedID == nil || $0.id == selectedID)
            }
            guard candidates.count == 1, let device = candidates.first else {
                fail("未找到唯一可读取回报率的 Viper / Reclusa USB 设备；多台设备请用 --device-id 指定。")
            }
            var reading: MousePollingReading?
            Task { @MainActor in
                reading = await PollingRateReadService().read(device)
                CFRunLoopStop(CFRunLoopGetMain())
            }
            CFRunLoopRun()
            guard let reading else { fail("回报率读取未返回结果。") }
            discovery.refresh()
            guard let current = DeviceInfo.group(records).first(where: { $0.id == device.id }), current == device else {
                fail("读取期间设备已变化，未导出旧状态。")
            }
            pollingReadouts[device.id] = reading
            queryFailed = reading.configuredHertz == nil
            if let issue = reading.issue { stderr("\(issue.kind?.title ?? "读取失败")：\(issue.message)") }
        }
        if readCharging {
            let candidates = DeviceInfo.group(records).filter {
                ChargingReadService.canRead($0) && (selectedID == nil || $0.id == selectedID)
            }
            guard candidates.count == 1, let device = candidates.first else {
                fail("未找到唯一可读取充电状态的 Viper V4 Pro；多台设备请用 --device-id 指定。")
            }
            var reading: MouseChargingReading?
            Task { @MainActor in
                reading = await ChargingReadService().read(device)
                CFRunLoopStop(CFRunLoopGetMain())
            }
            CFRunLoopRun()
            guard let reading else { fail("充电状态读取未返回结果。") }
            discovery.refresh()
            guard let current = DeviceInfo.group(records).first(where: { $0.id == device.id }), current == device else {
                fail("读取期间设备已变化，未导出旧状态。")
            }
            chargingReadouts[device.id] = reading
            queryFailed = reading.state == nil
            if let issue = reading.issue { stderr("\(issue.kind?.title ?? "读取失败")：\(issue.message)") }
        }
        do {
            FileHandle.standardOutput.write(try DiagnosticSnapshot(interfaces: records, batteryReadouts: batteryReadouts, mouseReadouts: readouts,
                                                                  pollingReadouts: pollingReadouts,
                                                                  chargingReadouts: chargingReadouts,
                                                                  keyboardBatteryReadouts: keyboardBatteries,
                                                                  keyboardChargingReadouts: keyboardCharging,
                                                                  keyboardBrightnessReadouts: keyboardBrightness).jsonData())
            FileHandle.standardOutput.write(Data("\n".utf8))
        } catch { fail("诊断编码失败：\(error.localizedDescription)") }
        if queryFailed { discovery.stop(); exit(1) }
    }

    @MainActor
    private static func bluetoothReport(includeInputs: Bool) {
        let manager = DeviceManager(discovery: HIDDiscovery(scope: includeInputs ? .includingExternalInputs : .razer))
        manager.start()
        defer { manager.stop() }
        var result: BluetoothInputCheck?
        Task { @MainActor in
            do { result = try await manager.checkBluetoothInputs(includeOthers: includeInputs) }
            catch { fail(error.localizedDescription) }
            CFRunLoopStop(CFRunLoopGetMain())
        }
        CFRunLoopRun()
        guard let result else { fail("蓝牙检查未返回结果。") }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        do {
            FileHandle.standardOutput.write(try encoder.encode(result))
            FileHandle.standardOutput.write(Data("\n".utf8))
        } catch { fail("检查结果编码失败。") }
        if let issue = result.snapshotIssue { fail(issue) }
    }

    @MainActor
    private static func readConfiguration(effect: Bool, selectedID: String?) {
        let manager = DeviceManager(discovery: HIDDiscovery(scope: .razer))
        manager.start()
        defer { manager.stop() }
        let candidates = manager.devices.filter {
            (selectedID == nil || $0.id == selectedID)
                && (effect ? HuntsmanEffectReadService.canRead($0) : ViperSideButtonReadService.canRead($0))
        }
        guard candidates.count == 1, let device = candidates.first,
              let connection = manager.manualReadConnection(for: device) else {
            let model = effect ? "1532:02D8" : "1532:00E6"
            fail("未找到唯一匹配的 \(model) 设备，多台设备请用 --device-id 指定。")
        }
        Task { @MainActor in
            if effect { await manager.readHuntsmanEffect(for: device, connection: connection) }
            else { await manager.readViperSideButtons(for: device, connection: connection) }
            CFRunLoopStop(CFRunLoopGetMain())
        }
        CFRunLoopRun()
        manager.refresh()
        let lighting = manager.huntsmanEffectReadouts[device.id]
        let buttons = manager.viperSideButtonReadouts[device.id]
        guard manager.manualReadConnection(for: device) == connection,
              (effect ? lighting?.matches(device) : buttons?.matches(device)) == true else {
            fail("读取取消或设备已变化，未导出旧状态。")
        }
        do {
            FileHandle.standardOutput.write(try manager.snapshotData())
            FileHandle.standardOutput.write(Data("\n".utf8))
        } catch { fail("诊断编码失败。") }
        if let issue = lighting?.issue ?? buttons?.issue { fail(issue.message) }
        if !(lighting?.hasValue ?? buttons?.hasValue ?? false) { fail("未取得有效配置。") }
    }

    @MainActor
    private static func readBluetoothBattery(scope: HIDDiscoveryScope, selectedID: String?) {
        let manager = DeviceManager(discovery: HIDDiscovery(scope: scope))
        manager.start()
        defer { manager.stop() }
        let candidates = manager.devices.filter {
            SystemBatteryService.canRead($0) && (selectedID == nil || $0.id == selectedID)
        }
        guard candidates.count == 1, let device = candidates.first, let target = manager.batteryTarget(for: device) else {
            fail("未找到唯一可读取系统电量的蓝牙设备；多台设备请用 --device-id 指定。")
        }
        Task { @MainActor in
            if manager.batteryTarget(for: device) == target { await manager.readSystemBattery(for: device.id) }
            CFRunLoopStop(CFRunLoopGetMain())
        }
        CFRunLoopRun()
        // Same-ID disconnect and reconnect also replace the session generation.
        manager.refresh()
        guard manager.batteryTarget(for: device) == target, let reading = manager.systemBatteryReadings[device.id] else {
            fail("读取期间设备已变化，未导出旧状态。")
        }
        do {
            FileHandle.standardOutput.write(try manager.snapshotData())
            FileHandle.standardOutput.write(Data("\n".utf8))
        } catch { fail("诊断编码失败。") }
        if let issue = reading.issue { fail(issue) }
        if reading.percent == nil { fail("未取得有效电量。") }
    }

    @MainActor
    private static func readBatteryBatch(includeInputs: Bool) {
        let manager = DeviceManager(discovery: HIDDiscovery(scope: includeInputs ? .includingExternalInputs : .razer))
        manager.start()
        defer { manager.stop() }
        let plan = manager.batteryBatchPlan
        guard plan.readyCount > 0 else { fail("当前没有可批量刷新电量的设备。") }
        stderr("手动刷新电量 · " + plan.names.joined(separator: "、"))
        var result: BatteryBatchResult?
        Task { @MainActor in
            result = await manager.refreshBatteries(plan)
            CFRunLoopStop(CFRunLoopGetMain())
        }
        CFRunLoopRun()
        guard let result else { fail("批量读取已取消。") }
        manager.refresh()
        stderr(result.summary)
        do {
            FileHandle.standardOutput.write(try manager.snapshotData())
            FileHandle.standardOutput.write(Data("\n".utf8))
        } catch { fail("诊断编码失败，" + error.localizedDescription) }
        guard result.updated == plan.count, manager.batteryReadouts.count == plan.count else {
            manager.stop()
            fail("部分设备未返回有效电量或连接已变化，详见诊断。")
        }
    }

    @MainActor
    private static func watch(for seconds: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    @MainActor
    private static func readOnce(_ device: DeviceInfo, dpiOnly: Bool) -> MouseTelemetry {
        var result: MouseTelemetry?
        Task { @MainActor in
            let reader = MouseReadService()
            if dpiOnly {
                result = await reader.readDPI(device)
            } else {
                result = await reader.read(device)
            }
            CFRunLoopStop(CFRunLoopGetMain())
        }
        // Preserve the CLI's main CF run loop while its serial I/O worker handles the query.
        CFRunLoopRun()
        guard let result else { fail(dpiOnly ? "DPI 读取失败，未返回结果。" : "查询未返回结果。") }
        return result
    }

    static func stderr(_ message: String) { FileHandle.standardError.write(Data((message + "\n").utf8)) }
    static func fail(_ message: String) -> Never { stderr(message); exit(1) }
}
