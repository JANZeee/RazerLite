import SwiftUI
import RazerLiteCore

@MainActor
final class DeviceDetailState: ObservableObject {
    @Published var page = DevicePage.overview {
        didSet {
            if page != .controls { profileLoadRequest = nil }
            if page != .profiles && page != .controls { preview = nil }
        }
    }
    @Published var preview: DeviceProfilePreview?
    @Published var profileLoadRequest: DPIProfileLoadRequest?

}

struct DeviceDetailView: View {
    let device: DeviceInfo
    @ObservedObject var manager: DeviceManager
    @ObservedObject var profiles: ProfileService
    @ObservedObject var workspace: AppWorkspace
    @StateObject private var state = DeviceDetailState()
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        // Bind each click to the session that presented the controls.
        let target = manager.batteryTarget(for: device)
        ScrollView {
            // Resolve the navigation intent first. In particular, a profile preview
            // must never briefly mount the keyboard overview and trigger power reads.
            if workspace.navigationRequest?.deviceID != device.id {
                DevicePageContent(device: device, logs: manager.logs, state: state,
                              telemetry: manager.mouseReadouts[device.id],
                              isReading: manager.readingDeviceIDs.contains(device.id),
                              onRead: { request(target) { await manager.readMouseState(for: device.id) } },
                              systemBattery: manager.systemBatteryReadings[device.id],
                              polling: manager.pollingReadouts[device.id],
                              isReadingPolling: manager.readingPollingDeviceIDs.contains(device.id),
                              onReadPolling: { request(target) { await manager.readPollingRate(for: device.id) } },
                              charging: manager.chargingReadouts[device.id],
                              isReadingCharging: manager.readingChargingDeviceIDs.contains(device.id),
                              onReadCharging: { request(target) { await manager.readChargingState(for: device.id) } },
                              dpiManager: manager, profiles: profiles, onOpenProfileLibrary: { workspace.section = .profiles })
                .padding(28).frame(maxWidth: 1060).frame(maxWidth: .infinity)
            }
        }.background(RazerTheme(scheme: scheme).canvas)
        .onAppear { consumeNavigationRequest() }
        .onChange(of: workspace.navigationRequest?.id) { _ in consumeNavigationRequest() }
    }

    private func request(_ target: BatteryRefreshTarget?, _ action: @escaping @MainActor () async -> Void) {
        Task {
            guard let target, manager.devices.contains(device), manager.batteryTarget(for: device) == target,
                  !manager.isDeviceBusy(device.id) else { return }
            await action()
        }
    }

    private func consumeNavigationRequest() {
        // Read after publication: @Published's publisher emits before the
        // stored property changes, so consuming it inside onReceive can race.
        guard let request = workspace.navigationRequest, request.deviceID == device.id else { return }
        state.profileLoadRequest = nil
        state.preview = request.preview
        if let preview = request.preview, !preview.isCurrent(in: manager, profiles: profiles) {
            state.preview = nil
            manager.reportError("设备连接或预设已变化，请重新选择。")
        }
        state.page = request.page
        workspace.navigationRequest = nil
    }
}

struct DevicePageContent: View {
    let device: DeviceInfo
    let logs: [DiagnosticLog]
    @ObservedObject var state: DeviceDetailState
    var telemetry: MouseTelemetry? = nil
    var isReading = false
    var onRead: () -> Void = {}
    var systemBattery: SystemBatteryReading? = nil
    var polling: MousePollingReading? = nil
    var isReadingPolling = false
    var onReadPolling: () -> Void = {}
    var charging: MouseChargingReading? = nil
    var isReadingCharging = false
    var onReadCharging: () -> Void = {}
    var dpiManager: DeviceManager? = nil
    @ObservedObject var profiles: ProfileService
    var onOpenProfileLibrary: () -> Void = {}
    @Environment(\.colorScheme) private var scheme
    private var theme: RazerTheme { RazerTheme(scheme: scheme) }
    private var summary: DeviceReadSummary {
        if let dpiManager { return dpiManager.readSummary(for: device.id) }
        return DeviceReadSummary.assess(mouse: telemetry, systemBattery: systemBattery, polling: polling, charging: charging,
                                        isReading: isReading || isReadingPolling || isReadingCharging)
    }

    private var visibleMouseIssues: [MouseReadIssue] {
        (telemetry?.issues ?? []).filter { dpiManager?.batteryReadouts[device.id] == nil || $0.field != "battery" }
    }
    private var batterySummary: MenuBatterySummary? {
        if let dpiManager { return dpiManager.batterySummary(for: device) }
        return MenuBatterySummary.choose(mouse: telemetry, system: systemBattery, keyboard: nil)
    }
    private var pages: [DevicePage] {
        var result: [DevicePage] = [.overview]
        if MouseReadService.canRead(device) || ReclusaBrightnessReadService.canRead(device) { result.append(.controls) }
        if state.page == .profiles || ProfileDeviceTarget(device: device) != nil { result.append(.profiles) }
        result.append(.information)
        return result
    }
    private var selectedPage: DevicePage { pages.contains(state.page) ? state.page : .overview }
    private var editorProfile: DeviceProfile? {
        guard let preview = state.preview, let manager = dpiManager, preview.destination.device == device,
              preview.isCurrent(in: manager, profiles: profiles), state.profileLoadRequest?.profile == preview.profile,
              preview.profile.x != nil else { return nil }
        return preview.profile
    }
    private var displayName: String {
        device.presentation.name + DeviceDashboard.suffix(for: device, in: dpiManager?.devices ?? [])
    }
    private var showsKeyboardPower: Bool {
        selectedPage == .overview && dpiManager != nil && KeyboardPowerReadService.canRead(device)
    }

    var body: some View {
        let target = dpiManager?.batteryTarget(for: device)
        let assessment = dpiManager?.adapterAssessment(for: device)
            ?? AdapterCatalog.assess(device, telemetry: telemetry, systemBattery: systemBattery, polling: polling,
                                     charging: charging, activity: .init(reading: isReading ? ["battery", "dpi", "stages"] : []))
        let battery = assessment.capability("battery")
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 8) {
                Text("设备").foregroundStyle(.secondary)
                Image(systemName: "chevron.right").font(.system(size: 8, weight: .semibold)).foregroundStyle(.tertiary)
                Text(displayName).fontWeight(.medium)
                    .lineLimit(1).truncationMode(.middle).layoutPriority(-1).help(device.product)
                Spacer()
                SmallBadge(title: device.isVirtual ? "虚拟设备" : summary.state.title,
                           color: summary.state == .unconfirmed || summary.state == .partial ? .orange
                            : summary.state == .deviceResponse || summary.state == .systemMetadata ? theme.accent : .secondary,
                           dot: true)
                    .help(summary.state.detail).accessibilityHint(summary.state.detail)
                    .fixedSize(horizontal: true, vertical: false)
                if let dpiManager, !showsKeyboardPower, battery?.routeAvailable == true {
                    let system = SystemBatteryService.canRead(device)
                    let pending = battery?.session.state == .reading
                    let trial = target?.backend == .blackWidowLowProfileUSB
                    let title = system ? "读取系统电量" : trial ? "试读电量" : "读取电量"
                    Button {
                        Task {
                            guard let target, dpiManager.devices.contains(device),
                                  dpiManager.batteryTarget(for: device) == target else { return }
                            await dpiManager.readBattery(for: device, target: target)
                        }
                    } label: {
                        if let percent = batterySummary?.percent, selectedPage != .overview {
                            Label("\(percent)%", systemImage: batterySymbol(percent)).monospacedDigit()
                                .accessibilityLabel("\(title)，当前 \(percent)%")
                        } else {
                            Label(pending && !isReading ? "正在读取…" : title, systemImage: "battery.100")
                        }
                    }
                    .disabled(target == nil || dpiManager.isDeviceBusy(device.id))
                    .help(system ? "读取 macOS 缓存的电量，设备采样时间未知" : "单独读取电量，保留其他读数")
                }
                if MouseReadService.canRead(device) {
                    let dpiOnly = selectedPage == .controls
                    Button {
                        if dpiOnly, let dpiManager, let target {
                            Task {
                                guard dpiManager.devices.contains(device), dpiManager.batteryTarget(for: device) == target else { return }
                                await dpiManager.readMouseDPI(for: device.id)
                            }
                        } else { onRead() }
                    } label: {
                        Label(isReading ? "正在读取…" : dpiOnly ? "刷新 DPI" : "电量与 DPI", systemImage: "arrow.down.circle")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(isReading ? Color.secondary : scheme == .dark ? Color(white: 0.08) : .white)
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .background(isReading ? theme.elevated : theme.accent, in: RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                    .disabled(target == nil || isReading || isReadingPolling || isReadingCharging
                              || dpiManager?.isDeviceBusy(device.id) == true)
                    .help(dpiOnly ? "只读取 DPI 档位" : "手动读取电量与 DPI，不修改设备设置")
                }
            }.font(.system(size: 12))
            HStack(spacing: 5) {
                ForEach(pages, id: \.self) { page in
                    Button {
                        state.profileLoadRequest = nil
                        state.page = page
                    } label: {
                        Text(page.title(for: device)).font(.system(size: 12, weight: selectedPage == page ? .semibold : .regular))
                            .foregroundStyle(selectedPage == page ? Color.primary : Color.secondary)
                            .padding(.horizontal, 18).padding(.vertical, 9)
                            .background(selectedPage == page ? theme.surface : .clear, in: RoundedRectangle(cornerRadius: 8))
                            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(selectedPage == page ? theme.line : .clear) }
                    }.buttonStyle(.plain).accessibilityAddTraits(selectedPage == page ? .isSelected : [])
                }
                Spacer(minLength: 0)
            }.padding(4).background(theme.line.opacity(0.5), in: RoundedRectangle(cornerRadius: 11))
            if let time = summary.lastResultAt, !showsKeyboardPower {
                Text("更新于 \(time.formatted(date: .omitted, time: .standard))")
                    .font(.system(size: 10)).foregroundStyle(.secondary)
                    .help("最近一次查询完成或失败的时间；各项读数保留自己的取得时间")
            }
            if summary.state == .waiting {
                Label(summary.state.detail, systemImage: "hourglass")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            if dpiManager != nil { PreviousReadingsView(assessment: assessment) }
            if !showsKeyboardPower, let session = battery?.session, session.state == .failed,
               dpiManager?.batteryReadouts[device.id] != nil || !MouseReadService.canRead(device) {
                Label("电量 · \(session.detail)", systemImage: "exclamationmark.circle")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if isReading || !visibleMouseIssues.isEmpty { readStatus }
            switch selectedPage {
            case .overview: overview(batterySession: battery?.session)
            case .controls:
                if ReclusaBrightnessReadService.canRead(device), let dpiManager {
                    VStack(alignment: .leading, spacing: 18) {
                        KeyboardLightingPanel(device: device, manager: dpiManager)
                        KeyboardPollingPanel(device: device, manager: dpiManager)
                    }
                    .task(id: target) {
                        guard let target, await dpiManager.waitUntilAvailable(for: device.id),
                              dpiManager.devices.contains(device), dpiManager.batteryTarget(for: device) == target,
                              ReclusaBrightnessReadService.canRead(device) else { return }
                        if dpiManager.keyboardBrightnessReadouts[device.id] == nil {
                            await dpiManager.readKeyboardBrightness(for: device.id)
                        }
                        if !Task.isCancelled, dpiManager.devices.contains(device),
                           dpiManager.batteryTarget(for: device) == target, dpiManager.pollingReadouts[device.id] == nil {
                            await dpiManager.readPollingRate(for: device.id)
                        }
                    }
                }
                else if device.presentation.isKeyboard {
                    Text("此型号的灯光设置尚未适配。").font(.callout).foregroundStyle(.secondary)
                }
                else {
                    PerformancePanel(device: device, telemetry: telemetry, polling: polling, manager: dpiManager,
                                     isReadingPolling: isReadingPolling,
                                     pollingDisabled: isReading || isReadingCharging || (dpiManager?.isSuspended == true || dpiManager?.drainingOperationIDs.contains(device.id) == true || dpiManager?.readingBatteryIDs.contains(device.id) == true)
                                        || dpiManager?.isDeviceBusy(device.id) == true,
                                     onReadPolling: onReadPolling)
                    if state.profileLoadRequest != nil && editorProfile == nil {
                        Text("原预设或连接已变化，请重新载入。").foregroundStyle(.secondary)
                        Button("返回档案") { state.page = .profiles }
                    } else if let dpiManager, MouseReadService.canRead(device) {
                        DPIEditorView(device: device, manager: dpiManager, selectedProfile: editorProfile,
                                      profileLoadRequest: state.profileLoadRequest)
                        .id(dpiManager.profileDestination(for: device))
                        .task(id: target) {
                            guard let target, await dpiManager.waitUntilAvailable(for: device.id),
                                  dpiManager.devices.contains(device), dpiManager.batteryTarget(for: device) == target else { return }
                            if dpiManager.adapterAssessment(for: device).capability("dpi")?.session.state == .notRead {
                                await dpiManager.readMouseDPI(for: device.id)
                            }
                            if !Task.isCancelled, await dpiManager.waitUntilAvailable(for: device.id),
                               dpiManager.devices.contains(device), dpiManager.batteryTarget(for: device) == target,
                               dpiManager.pollingReadouts[device.id] == nil {
                                await dpiManager.readPollingRate(for: device.id)
                            }
                        }
                    }
                }
            case .buttons: ButtonMappingPanel()
            case .profiles:
                if let manager = dpiManager, let destination = manager.profileDestination(for: device) {
                    ProfileLibraryView(destination: destination, manager: manager, profiles: profiles, preview: $state.preview,
                                       onOpenLibrary: onOpenProfileLibrary) { selected in
                        state.profileLoadRequest = DPIProfileLoadRequest(profile: selected)
                        state.page = .controls
                    }.id(destination)
                } else {
                    Text("当前连接的版本或接口未匹配，仍可离线管理预设。").foregroundStyle(.secondary)
                    Button("管理本地档案", action: onOpenProfileLibrary)
                }
            case .information: DeviceInformationView(device: device, logs: logs, assessment: assessment)
            }
        }
    }

    private func overview(batterySession: CapabilitySession?) -> some View {
        VStack(alignment: .leading, spacing: 19) {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 13) {
                    Text(device.isVirtual ? "系统设备" : device.kind.title)
                        .font(.system(size: 10, weight: .semibold)).tracking(2).foregroundStyle(theme.accent)
                    Text(displayName).font(.system(size: 28, weight: .semibold))
                        .tracking(-0.8).lineLimit(2).minimumScaleFactor(0.8)
                    if device.isVirtual || !device.presentation.subtitle.contains(device.transport) {
                        Text(device.presentation.subtitle).font(.system(size: 13)).foregroundStyle(.secondary)
                    }
                    if !device.isVirtual {
                        SmallBadge(title: device.transport).padding(.top, 4)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                VStack(spacing: 0) {
                    if device.isVirtual {
                        Image(systemName: "cpu").font(.system(size: 66, weight: .ultraLight))
                            .foregroundStyle(.secondary).frame(width: 230, height: 174)
                    } else if device.kind == .mouse || device.kind == .keyboard {
                        DeviceArtwork(keyboard: device.presentation.isKeyboard)
                            .scaleEffect(0.72).frame(width: 214, height: 138)
                    } else {
                        Image(systemName: device.kind.symbol).font(.system(size: 66, weight: .ultraLight))
                            .foregroundStyle(.secondary).frame(width: 230, height: 174)
                    }
                    Text("设备示意").font(.system(size: 8)).foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 26).padding(.vertical, 20)
            .frame(maxWidth: .infinity, minHeight: 172)
            .background {
                RoundedRectangle(cornerRadius: 18).fill(theme.surface)
                RoundedRectangle(cornerRadius: 18)
                    .fill(LinearGradient(colors: [theme.accent.opacity(0.025), theme.accent.opacity(0.065)], startPoint: .leading, endPoint: .trailing))
            }
            .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(theme.line) }
            if !showsKeyboardPower && !DeviceReadRegistry.backends(for: device).isEmpty {
                let battery = batterySummary
                let status = batterySession?.failureKind?.title ?? batterySession?.state.title ?? "尚未读取"
                HStack(spacing: 0) {
                    metric("电池电量", value: battery.map { "\($0.percent)%" } ?? "—",
                           detail: battery?.source ?? status,
                           icon: battery.map { batterySymbol($0.percent) } ?? "battery.0", acquiredAt: battery?.acquiredAt,
                           valueColor: battery.map { theme.batteryColor($0.percent, normal: .primary) } ?? .primary)
                    if MouseReadService.canRead(device) {
                        Divider().frame(height: 50)
                        metric("灵敏度", value: telemetry?.dpi.map {
                            $0.current.x == $0.current.y ? "\($0.current.x) DPI" : "\($0.current.x) / \($0.current.y) DPI"
                        } ?? "—", detail: telemetry?.dpi.map { "第 \($0.activeStage) 档" } ?? "未取得",
                            icon: "scope", acquiredAt: telemetry?.dpi == nil ? nil : telemetry?.readAt)
                    }
                }
                .padding(.vertical, 18).background(theme.surface, in: RoundedRectangle(cornerRadius: 14))
                .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(theme.line) }
            }
            if ChargingReadService.canRead(device) {
                ChargingStatusPanel(reading: charging, isReading: isReadingCharging,
                                    disabled: isReading || isReadingPolling || (dpiManager?.isSuspended == true || dpiManager?.drainingOperationIDs.contains(device.id) == true || dpiManager?.readingBatteryIDs.contains(device.id) == true)
                                        || dpiManager?.isDeviceBusy(device.id) == true,
                                    onRead: onReadCharging)
            }
            if let manager = dpiManager, KeyboardPowerReadService.canRead(device) {
                KeyboardPowerPanel(device: device, manager: manager)
            }
            if MouseReadService.canRead(device) {
                HStack(alignment: .top, spacing: 15) {
                    FeatureTile(title: "性能", icon: "speedometer", headline: "DPI 与回报率",
                                detail: "查看与调整鼠标灵敏度",
                                badge: telemetry?.dpi != nil ? "已读取" : "未读取") { state.page = .controls }
                    if ProfileDeviceTarget(device: device) != nil {
                        FeatureTile(title: "档案", icon: "rectangle.stack", headline: "鼠标预设",
                                    detail: "保存 DPI 与回报率",
                                    badge: "本地") { state.page = .profiles }
                    }
                }
            } else if ReclusaBrightnessReadService.canRead(device) {
                let brightness = dpiManager?.keyboardBrightnessReadouts[device.id]
                HStack(alignment: .top, spacing: 15) {
                    FeatureTile(title: "键盘设置", icon: "sun.max", headline: "亮度与回报率",
                                detail: "拖动亮度条即可调整", badge: brightness?.hasValue == true ? brightness?.percent.map { "亮度 \($0)%" } ?? "已读取" : "未读取") {
                        state.page = .controls
                    }
                    if ProfileDeviceTarget(device: device) != nil {
                        FeatureTile(title: "档案", icon: "rectangle.stack", headline: "键盘预设",
                                    detail: "保存亮度与回报率", badge: "本地") { state.page = .profiles }
                    }
                }
            } else if device.hasHuntsmanShortcuts {
                if let dpiManager {
                    HuntsmanBrightnessPanel(device: device, manager: dpiManager) { state.page = .information }
                }
                HuntsmanLightingShortcuts()
            } else if DeviceReadRegistry.backends(for: device).isEmpty && !device.isVirtual {
                SurfaceCard {
                    HStack {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("仅设备信息").font(.system(size: 14, weight: .medium))
                            Text("此连接尚未适配设备控制。")
                                .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                        Button("查看接口") { state.page = .information }
                    }
                }
            }

        }
    }

    private var readStatus: some View {
        HStack(alignment: .top, spacing: 11) {
            Image(systemName: isReading ? "arrow.triangle.2.circlepath" : telemetry?.issues.isEmpty == true ? "checkmark.circle" : "exclamationmark.circle")
                .font(.system(size: 16)).foregroundStyle(theme.accent)
            VStack(alignment: .leading, spacing: 6) {
                if isReading {
                    Text(dpiManager?.capabilityActivity(for: device.id).reading.contains("battery") == false ? "正在读取 DPI" : "正在读取电量与 DPI").font(.system(size: 12, weight: .medium))
                    Text("查询在后台执行，请等待设备响应。").font(.system(size: 10)).foregroundStyle(.secondary)
                } else if let telemetry {
                    HStack {
                        Text(dpiManager?.batteryReadouts[device.id] != nil ? "上次 DPI 查询" : telemetry.isComplete ? "读取完成" : telemetry.dpi != nil && telemetry.issues.isEmpty ? "DPI 读取完成" : telemetry.batteryPercent != nil || telemetry.dpi != nil ? "部分读取完成" : "读取未完成")
                            .font(.system(size: 12, weight: .medium))
                        Spacer()
                        Text(telemetry.readAt.formatted(date: .omitted, time: .standard))
                            .font(.system(size: 10, design: .monospaced)).foregroundStyle(.tertiary)
                    }
                    ForEach(Array(visibleMouseIssues.enumerated()), id: \.offset) { _, issue in
                        if let kind = issue.kind { SmallBadge(title: kind.title, color: .orange) }
                        Text(issue.message).font(.system(size: 10)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .padding(15).frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.accent.opacity(0.055), in: RoundedRectangle(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(theme.accent.opacity(0.16)) }
    }

    private func metric(_ title: String, value: String, detail: String, icon: String, acquiredAt: Date? = nil,
                        valueColor: Color = .primary) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Label(title, systemImage: icon).font(.system(size: 10)).foregroundStyle(.secondary)
            Text(value).font(.system(size: 21, weight: .medium, design: .rounded))
                .monospacedDigit().foregroundStyle(valueColor)
            Text(detail).font(.system(size: 10)).foregroundStyle(.secondary)
            if let acquiredAt {
                Text("取得于 \(acquiredAt.formatted(date: .abbreviated, time: .shortened))")
                    .font(.system(size: 10)).foregroundStyle(.secondary)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 22)
    }
}

private struct FeatureTile: View {
    let title: String
    let icon: String
    let headline: String
    let detail: String
    let badge: String
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button(action: action) {
            SurfaceCard {
                VStack(alignment: .leading, spacing: 15) {
                    HStack {
                        Image(systemName: icon).font(.system(size: 19, weight: .light))
                            .foregroundStyle(RazerTheme(scheme: scheme).accent)
                        Text(title).font(.system(size: 12, weight: .medium))
                        Spacer()
                        SmallBadge(title: badge)
                    }
                    Text(headline).font(.system(size: 16, weight: .medium)).lineLimit(1).minimumScaleFactor(0.85)
                    HStack {
                        Text(detail).font(.system(size: 10)).foregroundStyle(.secondary)
                        Spacer(minLength: 4)
                        Image(systemName: "arrow.up.right").font(.system(size: 10)).foregroundStyle(.tertiary)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.contentShape(RoundedRectangle(cornerRadius: 16))
        }.buttonStyle(.plain)
    }
}
