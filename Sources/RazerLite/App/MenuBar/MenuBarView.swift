import SwiftUI
import RazerLiteCore

struct MenuBarView: View {
    @ObservedObject var manager: DeviceManager
    @ObservedObject var profiles: ProfileService
    @ObservedObject var workspace: AppWorkspace
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Text(manager.isSimulation ? "RazerLite · 模拟数据" : "RazerLite")
        Divider()
        ForEach(manager.physicalDevices) { device in
            Menu(deviceTitle(device)) {
                Text("连接：\(device.transport)")
                batteryItems(for: device)
                Divider()
                if MouseReadService.canRead(device) || ReclusaBrightnessReadService.canRead(device) {
                    Button(device.presentation.isKeyboard ? "亮度与回报率…" : "DPI 与回报率…") {
                        guard manager.physicalDevices.contains(device) else { return }
                        workspace.select(device, page: .controls)
                        openDeviceWindow()
                    }
                }
                Button("打开设备详情") {
                    guard manager.physicalDevices.contains(device) else { return }
                    workspace.select(device)
                    openDeviceWindow()
                }
            }
        }
        if manager.physicalDevices.isEmpty {
            Text("未发现匹配的外设")
            Button("检查连接…") {
                workspace.section = .devices
                workspace.requestsConnectionCheck = true
                openWindow(id: "devices")
                NSApp.activate(ignoringOtherApps: true)
            }
        }
        BatteryRefreshButton(manager: manager, inMenu: true)
        if let result = manager.lastBatteryBatch, result.total > 1, result.skipped > 0 || result.failed > 0 {
            Text(result.summary)
        }
        localProfilesMenu
        Divider()
        Button("打开设备窗口") {
            workspace.section = .devices
            openWindow(id: "devices")
            NSApp.activate(ignoringOtherApps: true)
        }.keyboardShortcut("o")
        if #available(macOS 14, *) {
            SettingsLink { Text("设置…") }.keyboardShortcut(",")
        } else {
            Button("设置…") {
                NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
                NSApp.activate(ignoringOtherApps: true)
            }.keyboardShortcut(",")
        }
        Divider()
        Button("退出 RazerLite") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }

    private func deviceTitle(_ device: DeviceInfo) -> String {
        let name = device.presentation.name + DeviceDashboard.suffix(for: device, in: manager.physicalDevices)
        if let reading = batterySummary(device) {
            let prefix = SystemBatteryService.canRead(device) ? "缓存 " : ""
            return name + " · " + prefix + "\(reading.percent)%"
        }
        let session = manager.adapterAssessment(for: device).capability("battery")?.session
        switch session?.state {
        case .reading: return name + " · 读取中…"
        case .failed: return name + " · " + (session?.failureKind?.title ?? "电量未取得")
        default: return name
        }
    }

    private func batterySummary(_ device: DeviceInfo) -> MenuBatterySummary? { manager.batterySummary(for: device) }

    @ViewBuilder
    private func batteryItems(for device: DeviceInfo) -> some View {
        let capability = manager.adapterAssessment(for: device).capability("battery")
        if let capability, capability.implementation == .implemented {
            if let battery = batterySummary(device) {
                Text("电量：\(battery.percent)% · \(battery.source)")
                Text("取得于 \(battery.acquiredAt.formatted(date: .abbreviated, time: .shortened))")
            } else {
                Text("电量：\(capability.session.state.title)\(capability.session.state == .failed ? capability.session.failureKind.map { " · \($0.title)" } ?? "" : "")")
                if let hint = capability.session.batteryRetryHint(for: device) { Text(hint) }
                if let previous = capability.session.previous {
                    Text("上次电量：\(previous.value) · 历史值")
                    Text("\(previous.at.formatted(date: .abbreviated, time: .shortened)) · \(previous.source)")
                }
            }
            if capability.routeAvailable {
                let target = manager.batteryTarget(for: device)
                Button(batteryActionTitle(for: device, session: capability.session)) {
                    guard let target else { return }
                    Task { await manager.readBattery(for: device, target: target) }
                }.disabled(manager.isDeviceBusy(device.id) || target == nil)
            }
        } else {
            Text("电量读取尚未适配")
        }
    }

    private func batteryActionTitle(for device: DeviceInfo, session: CapabilitySession) -> String {
        if session.state == .reading { return "正在读取电量…" }
        let retry = session.state == .failed || session.state == .cancelled
        if SystemBatteryService.canRead(device) { return retry ? "重试读取系统电量" : "读取系统电量" }
        if manager.batteryTarget(for: device)?.backend == .blackWidowLowProfileUSB { return retry ? "重试电量试读" : "试读电量" }
        return retry ? "重试读取电量" : session.state == .succeeded ? "刷新电量" : "读取电量"
    }

    @ViewBuilder
    private var localProfilesMenu: some View {
        let supported = manager.physicalDevices.filter { ProfileDeviceTarget(device: $0) != nil }
        Divider()
        Menu("本地 DPI 档案") {
            if !profiles.canModify {
                Text("本地档案不可用，请打开档案查看原因")
            } else {
                ForEach(supported) { device in
                    let options = profiles.profiles(for: device)
                    if options.isEmpty {
                        Text("\(device.presentation.name)：暂无本地预设")
                    } else {
                        Menu(device.presentation.name + DeviceDashboard.suffix(for: device, in: manager.physicalDevices)) {
                            ForEach(options) { profile in
                                Button {
                                    select(profile, for: device)
                                } label: {
                                    if profiles.selectedProfile(for: device)?.id == profile.id {
                                        Label(profileTitle(profile), systemImage: "checkmark")
                                    } else {
                                        Text(profileTitle(profile))
                                    }
                                }.disabled(manager.isSuspended || manager.isDeviceBusy(device.id))
                            }
                        }
                    }
                }
            }
            if !supported.isEmpty { Divider() }
            Button("管理本地档案…") {
                workspace.section = .profiles
                openDeviceWindow()
            }
        }
    }

    private func profileTitle(_ profile: MouseDPIProfile) -> String {
        let value = profile.x == profile.y ? "\(profile.x)" : "\(profile.x) / \(profile.y)"
        return "\(profile.name) · \(value) DPI"
    }

    private func select(_ profile: MouseDPIProfile, for device: DeviceInfo) {
        do {
            guard let current = manager.physicalDevices.first(where: { $0.id == device.id }),
                  profile.target.matches(current) else { throw ProfileLibraryError.profileDoesNotMatchDevice }
            guard !manager.isSuspended, !manager.isDeviceBusy(current.id) else {
                manager.reportError("设备正在处理其他操作，请稍后载入预设。")
                openDeviceWindow()
                return
            }
            try profiles.select(profile, for: current)
            workspace.loadProfile(profile, for: current)
            openDeviceWindow()
        } catch {
            workspace.section = .profiles
            manager.reportError("预设未载入：\(error.localizedDescription)")
            openDeviceWindow()
        }
    }

    private func openDeviceWindow() {
        openWindow(id: "devices")
        NSApp.activate(ignoringOtherApps: true)
    }
}
