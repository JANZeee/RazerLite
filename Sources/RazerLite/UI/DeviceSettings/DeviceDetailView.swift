import SwiftUI
import RazerLiteCore

@MainActor
final class DeviceDetailState: ObservableObject {
    @Published var page = DevicePage.overview {
        didSet {
            if page != .overview { stopLightingRead() }
            if page != .controls { profileLoadRequest = nil }
            if page != .profiles && page != .controls { preview = nil }
        }
    }
    @Published var preview: DeviceProfilePreview?
    @Published var profileLoadRequest: DPIProfileLoadRequest?
    private var lightingRead: Task<Void, Never>?

    func readLighting(at destination: ProfileDestination, manager: DeviceManager) {
        guard page == .overview, lightingRead == nil else { return }
        lightingRead = Task { [weak self] in
            await manager.readInitialLighting(at: destination)
            if !Task.isCancelled { self?.lightingRead = nil }
        }
    }

    func stopLightingRead() {
        lightingRead?.cancel()
        lightingRead = nil
    }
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
                .padding(.horizontal, 24).padding(.vertical, 20).frame(maxWidth: 1060).frame(maxWidth: .infinity)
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

    private var batterySummary: MenuBatterySummary? {
        if let dpiManager { return dpiManager.batterySummary(for: device) }
        return MenuBatterySummary.choose(mouse: telemetry, system: systemBattery, keyboard: nil)
    }
    private var pages: [DevicePage] {
        var result: [DevicePage] = [.overview]
        if MouseReadService.canRead(device) || ReclusaBrightnessReadService.canRead(device) { result.append(.controls) }
        if ViperSideButtonReadService.canRead(device) { result.append(.buttons) }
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
        let destination = dpiManager?.profileDestination(for: device)
        let assessment = dpiManager?.adapterAssessment(for: device)
            ?? AdapterCatalog.assess(device, telemetry: telemetry, systemBattery: systemBattery, polling: polling,
                                     charging: charging, activity: .init(reading: isReading ? ["battery", "dpi", "stages"] : []))
        let battery = assessment.capability("battery")
        let dpi = assessment.capability("dpi")?.session
        let receiverDetected = device.isKnownUSBReceiver && summary.state == .discovered
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Text(displayName).font(.system(size: 22, weight: .semibold)).tracking(-0.45)
                    .lineLimit(1).truncationMode(.middle).layoutPriority(-1).help(device.product)
                Spacer()
                SmallBadge(title: device.isVirtual ? "虚拟设备" : receiverDetected ? "已发现接收器" : summary.state.title,
                           color: summary.state == .unconfirmed || summary.state == .partial ? .orange
                            : summary.state == .deviceResponse || summary.state == .systemMetadata ? theme.accent : .secondary,
                           dot: true)
                    .help(summary.lastResultAt.map { summary.state.detail + " · " + $0.formatted() } ?? summary.state.detail)
                    .accessibilityHint(summary.state.detail)
                    .fixedSize(horizontal: true, vertical: false)
                if let dpiManager, !showsKeyboardPower, battery?.routeAvailable == true {
                    let system = SystemBatteryService.canRead(device)
                    let pending = battery?.session.state == .reading
                    let trial = target?.backend == .blackWidowLowProfileUSB
                    let title = system ? "读取系统电量" : trial ? "试读电量"
                        : battery?.session.needsManualRetry == true ? "重试电量" : "读取电量"
                    Button {
                        Task {
                            guard let target, dpiManager.devices.contains(device),
                                  dpiManager.batteryTarget(for: device) == target else { return }
                            await dpiManager.readBattery(for: device, target: target)
                        }
                    } label: {
                        if let percent = batterySummary?.percent, selectedPage != .overview {
                            Label((system ? "缓存 " : "") + "\(percent)%", systemImage: batterySymbol(percent)).monospacedDigit()
                                .accessibilityLabel("\(title)，当前 \(percent)%")
                        } else {
                            Label(pending && !isReading ? "读取中…" : batterySummary != nil ? "刷新电量" : title, systemImage: "battery.100")
                        }
                    }
                    .disabled(target == nil || dpiManager.isDeviceBusy(device.id))
                    .help(system ? "读取 macOS 缓存的电量，设备采样时间未知" : "单独读取电量，保留其他读数")
                }
                if device.hasHuntsmanShortcuts, selectedPage == .overview, let dpiManager, let destination,
                   dpiManager.canReadInitialLighting(at: destination) {
                    Button {
                        state.readLighting(at: destination, manager: dpiManager)
                    } label: { Label("读取灯光", systemImage: "sun.max") }
                    .disabled(dpiManager.isDeviceBusy(device.id))
                    .help("先读取亮度，成功后读取灯效。不会调整键盘。")
                }
                if MouseReadService.canRead(device), selectedPage == .overview || selectedPage == .controls {
                    let dpiOnly = selectedPage == .controls || assessment.preferSingleMouseRead || batterySummary != nil
                    let action = dpi?.needsManualRetry == true ? "重试 DPI"
                        : !dpiOnly ? "电量与 DPI" : dpi?.state == .succeeded ? "刷新 DPI" : "读取 DPI"
                    Button {
                        if dpiOnly {
                            guard let dpiManager, let target else { return }
                            Task {
                                guard dpiManager.devices.contains(device), dpiManager.batteryTarget(for: device) == target,
                                      !dpiManager.isDeviceBusy(device.id) else { return }
                                await dpiManager.readMouseDPI(for: device.id)
                            }
                        } else { onRead() }
                    } label: {
                        Label(isReading ? "正在读取…" : action, systemImage: "arrow.down.circle")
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
                            .padding(.horizontal, 16).padding(.vertical, 8)
                            .background(selectedPage == page ? theme.surface : .clear, in: RoundedRectangle(cornerRadius: 8))
                            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(selectedPage == page ? theme.line : .clear) }
                    }.buttonStyle(.plain).accessibilityAddTraits(selectedPage == page ? .isSelected : [])
                }
                Spacer(minLength: 0)
                if selectedPage == .overview, device.hasHuntsmanShortcuts,
                   dpiManager?.huntsmanConnection(for: device) != nil {
                    SmallBadge(title: "灯光设置待实测")
                        .help("配置 1 · 亮度和灯效写入尚未在真机验证。")
                        .padding(.trailing, 5)
                }
            }.padding(4).background(theme.line.opacity(0.5), in: RoundedRectangle(cornerRadius: 11))
            if summary.state == .waiting {
                Label(summary.state.detail, systemImage: "hourglass")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            if dpiManager != nil && (selectedPage == .overview || selectedPage == .information) {
                PreviousReadingsView(assessment: assessment)
            }
            if selectedPage == .overview, !showsKeyboardPower, let session = battery?.session, session.state == .failed {
                queryError("电量", session: session)
            }
            if selectedPage == .overview || selectedPage == .controls, let dpi, dpi.state == .failed,
               telemetry?.issues.contains(where: { $0.field == "interface" }) != true {
                queryError("DPI", session: dpi)
            }
            switch selectedPage {
            case .overview: overview(batterySession: battery?.session, destination: destination)
            case .controls:
                if ReclusaBrightnessReadService.canRead(device), let dpiManager {
                    VStack(alignment: .leading, spacing: 18) {
                        KeyboardLightingPanel(device: device, manager: dpiManager)
                        KeyboardPollingPanel(device: device, manager: dpiManager)
                        if let guide = ReclusaShortcutGuide(for: device) { ReclusaShortcutsCard(guide: guide) }
                    }
                    .task(id: destination) {
                        if let destination { await dpiManager.loadMissingSettings(at: destination) }
                    }
                }
                else if device.presentation.isKeyboard {
                    Text("此型号的灯光设置尚未适配。").font(.callout).foregroundStyle(.secondary)
                }
                else {
                    if state.profileLoadRequest != nil && editorProfile == nil {
                        Text("原预设或连接已变化，请重新载入。").foregroundStyle(.secondary)
                        Button("返回档案") { state.page = .profiles }
                    } else if let dpiManager, MouseReadService.canRead(device) {
                        PerformancePanel(device: device, telemetry: telemetry, polling: polling, manager: dpiManager,
                                     isReadingPolling: isReadingPolling,
                                     pollingDisabled: isReading || isReadingCharging || dpiManager.isSuspended
                                        || dpiManager.isDeviceBusy(device.id),
                                     onReadPolling: onReadPolling)
                        DPIEditorView(device: device, manager: dpiManager, selectedProfile: editorProfile,
                                      profileLoadRequest: state.profileLoadRequest)
                        .id(destination)
                        .task(id: destination) {
                            if let destination { await dpiManager.loadMissingSettings(at: destination) }
                        }
                    }
                }
            case .buttons:
                if let dpiManager, ViperSideButtonReadService.canRead(device) {
                    ViperSideButtonsCard(device: device, manager: dpiManager)
                } else { ButtonMappingPanel() }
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

    @ViewBuilder private func overview(batterySession: CapabilitySession?, destination: ProfileDestination?) -> some View {
        if device.hasHuntsmanShortcuts, let manager = dpiManager {
            VStack(spacing: 12) {
                Color.clear.frame(height: 146).accessibilityHidden(true)
                HuntsmanBrightnessPanel(device: device, manager: manager) { state.page = .information }
                if let connection = manager.huntsmanConnection(for: device) {
                    HuntsmanEffectPanel(device: device, manager: manager, profiles: profiles, connection: connection)
                        .id(connection)
                }
                HuntsmanLightingShortcuts()
            }
            .backgroundPreferenceValue(LightingPreviewKey.self) { value in
                KeyboardPreview(preview: value).frame(maxHeight: .infinity, alignment: .top)
            }
            .onDisappear { state.stopLightingRead() }
        } else {
            if !showsKeyboardPower { deviceSummary(batterySession: batterySession) }
            if let manager = dpiManager, MouseReadService.canRead(device) {
                quickStages(manager).modifier(DPIReviewPresenter(device: device, manager: manager))
                    .id(destination)
            }
            if let manager = dpiManager, KeyboardPowerReadService.canRead(device) {
                DeviceArtwork(keyboard: true, brightness: Double(manager.liveBrightnessTargets[device.id]
                    ?? manager.keyboardBrightnessReadouts[device.id]?.percent ?? 75) / 100, straight: true)
                    .frame(maxWidth: .infinity)
                    .background(theme.surface, in: RoundedRectangle(cornerRadius: 15))
                    .help(device.connectionLabel + " · 键盘示意")
                KeyboardPowerPanel(device: device, manager: manager)
                if ReclusaBrightnessReadService.canRead(device) {
                    // A live readback temporarily removes the old sample. Keep the
                    // slider mounted until the user leaves this connection.
                    KeyboardLightingPanel(device: device, manager: manager).id(destination)
                    Button { state.page = .controls } label: {
                        HStack {
                            Label("回报率与快捷键", systemImage: "waveform.path")
                            Spacer()
                            if let hz = manager.pollingReadouts[device.id]?.configuredHertz {
                                Text(String(hz) + " Hz").foregroundStyle(.secondary)
                            }
                            Image(systemName: "chevron.right").foregroundStyle(.secondary)
                        }.padding(16).background(theme.surface, in: RoundedRectangle(cornerRadius: 14))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
        }
    }

    private func deviceSummary(batterySession: CapabilitySession?) -> some View {
        let hasMouse = MouseReadService.canRead(device)
        let system = SystemBatteryService.canRead(device)
        return HStack(spacing: 18) {
            Group {
                if device.kind == .mouse || device.kind == .keyboard {
                    DeviceArtwork(keyboard: device.kind == .keyboard).scaleEffect(0.78)
                } else {
                    Image(systemName: device.kind.symbol).font(.system(size: 52, weight: .light)).foregroundStyle(.secondary)
                }
            }
            .frame(width: 220, height: 148).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label(device.isVirtual ? device.presentation.subtitle : device.connectionLabel,
                          systemImage: device.presentation.icon).font(.headline)
                    Spacer()
                    if !device.isVirtual, !device.presentation.subtitle.contains(device.transport),
                       !device.presentation.subtitle.isEmpty {
                        Text(device.presentation.subtitle).font(.caption).foregroundStyle(.secondary)
                    }
                }
                if hasMouse || system {
                    Divider()
                    HStack {
                        Label(system ? "系统电量" : "电量", systemImage: "battery.75").foregroundStyle(.secondary)
                        Spacer()
                        if let sample = batterySummary {
                            Text(sample.acquiredAt.formatted(date: .omitted, time: .shortened))
                                .font(.caption).foregroundStyle(.secondary)
                                .help(sample.source + " · " + sample.acquiredAt.formatted())
                            Text("\(sample.percent)%").monospacedDigit().fontWeight(.semibold)
                                .foregroundStyle(theme.batteryColor(sample.percent, normal: .primary))
                        } else {
                            Text(batterySession?.failureKind?.title ?? batterySession?.state.title ?? "—")
                                .foregroundStyle(.secondary)
                        }
                    }
                    if system, let sample = batterySummary {
                        Text(sample.source).font(.caption).foregroundStyle(.secondary)
                    }
                }
                if ChargingReadService.canRead(device) {
                    ChargingStatusPanel(reading: charging, isReading: isReadingCharging,
                                        disabled: isReading || isReadingPolling || dpiManager?.isSuspended == true
                                            || dpiManager?.isDeviceBusy(device.id) == true,
                                        onRead: onReadCharging)
                }
                if hasMouse {
                    Button { state.page = .controls } label: {
                        HStack {
                            Label("回报率", systemImage: "waveform.path").foregroundStyle(.secondary)
                            Spacer()
                            if let hz = polling?.configuredHertz, polling?.issue == nil {
                                Text(String(hz) + " Hz").monospacedDigit().fontWeight(.medium)
                            }
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).help("查看回报率配置")
                } else if DeviceReadRegistry.backends(for: device).isEmpty {
                    Text("仅设备信息").foregroundStyle(.secondary)
                }
            }.font(.callout).frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 24).padding(.vertical, 12)
        .background(LinearGradient(colors: [theme.accent.opacity(0.055), .clear],
                                   startPoint: .leading, endPoint: .trailing))
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 16))
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(theme.line) }
    }

    private func quickStages(_ manager: DeviceManager) -> some View {
        SurfaceCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("DPI 档位", systemImage: "scope").font(.headline)
                    if let sample = telemetry, sample.dpi != nil {
                        Text(sample.readAt.formatted(date: .omitted, time: .shortened))
                            .font(.caption).foregroundStyle(.secondary).help(sample.readAt.formatted())
                    }
                    Spacer()
                    Button("编辑…") { state.page = .controls }.controlSize(.small)
                }
                if let dpi = telemetry?.dpi {
                    DPIStageStrip(device: device, dpi: dpi, manager: manager)
                } else if manager.dpiBusyIDs.contains(device.id) {
                    Text("正在核对档位…").foregroundStyle(.secondary)
                } else if let error = manager.dpiErrors[device.id] {
                    Text(error).foregroundStyle(.orange)
                } else if let result = manager.dpiWriteResults[device.id], result.outcome != .verified {
                    Label(result.message, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                } else if !isReading {
                    Text("暂无读数").font(.callout).foregroundStyle(.secondary)
                }
                if telemetry?.dpi != nil, let error = manager.dpiErrors[device.id] {
                    Text(error).font(.caption).foregroundStyle(.orange)
                } else if let result = manager.dpiWriteResults[device.id], result.outcome == .verified,
                          let sample = telemetry, sample.readAt == result.completedAt, sample.dpi == result.readback {
                    Label(manager.isSimulation ? "模拟读回一致" : "已读回全部档位", systemImage: "checkmark.circle")
                        .font(.caption).foregroundStyle(theme.accent)
                }
            }
        }
    }

    private func queryError(_ field: String, session: CapabilitySession) -> some View {
        Label("\(field) · \(session.readHint(for: device))", systemImage: "exclamationmark.circle")
            .font(.caption).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .help(session.detail)
    }
}
