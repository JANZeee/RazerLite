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
                Text(device.isKnownUSBReceiver ? "USB 接收器已发现" : "连接 · \(device.connectionLabel)")
                batteryItems(for: device)
                Divider()
                if MouseReadService.canRead(device) || ReclusaBrightnessReadService.canRead(device) {
                    Button(device.presentation.isKeyboard ? "亮度与回报率…" : "DPI 与回报率…") {
                        guard manager.physicalDevices.contains(device) else { return }
                        workspace.select(device, page: .controls)
                        openDeviceWindow()
                    }
                }
                if ViperSideButtonReadService.canRead(device) {
                    Button("按键…") {
                        guard manager.physicalDevices.contains(device) else { return }
                        workspace.select(device, page: .buttons)
                        openDeviceWindow()
                    }
                }
                Button(device.hasHuntsmanShortcuts ? "灯光…" : "总览…") {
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
        let summary = manager.cardSummary(for: device)
        if let title = device.batteryTitle(session: summary.battery, percent: summary.batteryPercent) {
            return name + " · " + title
        }
        return device.isKnownUSBReceiver ? name + " · 接收器" : name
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
                Text(device.batteryTitle(session: capability.session, percent: nil)
                    ?? "电量 · \(capability.session.state.title)")
                if capability.session.state == .failed {
                    Text(capability.session.detail)
                }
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
        let supported = manager.physicalDevices.filter { manager.profileDestination(for: $0) != nil }
        Divider()
        Menu("本地档案") {
            if !profiles.canModify {
                Text("本地档案不可用，请打开档案查看原因")
            } else {
                ForEach(supported) { device in
                    let options = profiles.profiles(for: device)
                    let destination = manager.profileDestination(for: device)
                    let title = device.presentation.name + DeviceDashboard.suffix(for: device, in: manager.physicalDevices)
                    if options.isEmpty {
                        Text("\(title) · 暂无预设")
                    } else {
                        Menu(title) {
                            Text("选择后预览，应用时逐项确认")
                            ForEach(options) { profile in
                                Button {
                                    guard let destination else { return }
                                    select(profile, at: destination)
                                } label: {
                                    Text("\(profile.name) · \(profile.settingsTitle)")
                                }.disabled(destination == nil || manager.isDeviceBusy(device.id))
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

    private func select(_ profile: DeviceProfile, at destination: ProfileDestination) {
        do {
            try workspace.loadProfile(profile, at: destination, manager: manager, profiles: profiles)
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
