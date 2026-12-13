import SwiftUI
import RazerLiteCore

/// The dashboard is passive. Only the battery button or opening a settings page can start a read.
struct DeviceDashboardView: View {
    @ObservedObject var manager: DeviceManager
    @ObservedObject var workspace: AppWorkspace
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let devices = manager.physicalDevices
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack(spacing: 14) {
                    Text("全部设备").font(.system(size: 25, weight: .semibold)).tracking(-0.5)
                    Spacer()
                    if let last = manager.lastBatteryBatch, last.total > 1, manager.batteryBatchProgress == nil {
                        Text(last.summary).font(.callout).foregroundStyle(.secondary)
                            .help("上次批量读取结果，忙碌或连接已变化的设备会跳过。")
                    }
                    BatteryRefreshButton(manager: manager, inMenu: false)
                        .controlSize(.large).fixedSize()
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 285), spacing: 18)], spacing: 18) {
                    ForEach(devices) { device in
                        let summary = manager.cardSummary(for: device)
                        let target = manager.batteryTarget(for: device)
                        DeviceCard(device: device, suffix: DeviceDashboard.suffix(for: device, in: devices),
                            summary: summary, busy: target == nil || manager.isDeviceBusy(device.id),
                            open: { page in
                                guard manager.physicalDevices.contains(device) else { return }
                                workspace.select(device, page: page)
                            }, readBattery: {
                                guard let target else { return }
                                Task { await manager.readBattery(for: device, target: target) }
                            })
                    }
                }
            }.padding(28).frame(maxWidth: 1060).frame(maxWidth: .infinity)
        }.background(RazerTheme(scheme: scheme).canvas)
    }
}

private struct DeviceCard: View {
    let device: DeviceInfo
    let suffix: String
    let summary: DeviceCardSummary
    let busy: Bool
    let open: (DevicePage) -> Void
    let readBattery: () -> Void
    @Environment(\.colorScheme) private var scheme
    private var theme: RazerTheme { RazerTheme(scheme: scheme) }
    private var name: String { device.presentation.name + suffix }
    private var batteryTitle: String {
        guard let battery = summary.battery else { return "仅设备信息" }
        switch battery.state {
        case .reading: return "电量读取中…"
        case .failed: return (device.batteryTitle(session: battery, percent: nil) ?? "电量未取得") + " · 重试"
        case .cancelled: return "重试电量"
        case .succeeded: return "刷新电量"
        default: return "读取电量"
        }
    }

    var body: some View {
        SurfaceCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    SmallBadge(title: device.connectionLabel)
                        .lineLimit(1).help(device.isKnownUSBReceiver ? "已发现 USB 接收器，外设是否在线尚不能确定。" : device.transport)
                    Spacer()
                    if let battery = summary.battery {
                        Button(action: readBattery) {
                            HStack(spacing: 6) {
                                if let percent = summary.batteryPercent, let time = battery.at {
                                    let today = Calendar.current.isDateInToday(time)
                                    Text((SystemBatteryService.canRead(device) ? "缓存 · " : "") + time.formatted(
                                        date: today ? .omitted : .numeric, time: today ? .shortened : .omitted))
                                        .foregroundStyle(Color.secondary)
                                    HStack(spacing: 4) {
                                        Image(systemName: batterySymbol(percent))
                                        Text("\(percent)%").fontWeight(.semibold).monospacedDigit()
                                    }.foregroundStyle(theme.batteryColor(percent, normal: theme.accent))
                                } else {
                                    Text(batteryTitle)
                                }
                                Image(systemName: "arrow.clockwise")
                            }.font(.system(size: 11)).fixedSize(horizontal: true, vertical: false)
                        }
                        .buttonStyle(.plain).foregroundStyle(theme.accent)
                        .fixedSize().disabled(busy)
                        .accessibilityLabel("\(name) · \(batteryTitle)")
                        .accessibilityValue(battery.value ?? battery.state.title)
                        .help(battery.value == nil ? battery.detail : readingHint(battery))
                    } else {
                        Text(device.hasHuntsmanShortcuts ? (summary.primary == nil ? "键盘快捷键" : "调光 · 实验功能") : "仅设备信息")
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }.frame(height: 24)
                Button { open(.overview) } label: {
                    VStack(alignment: .leading, spacing: 16) {
                        Group {
                            if device.kind == .mouse || device.kind == .keyboard {
                                DeviceArtwork(keyboard: device.kind == .keyboard).scaleEffect(0.72)
                            } else {
                                Image(systemName: device.kind.symbol).font(.system(size: 58, weight: .ultraLight))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .frame(width: 220, height: 140).frame(maxWidth: .infinity)
                        .background(LinearGradient(colors: [theme.accent.opacity(0.018), theme.accent.opacity(0.065)],
                                                   startPoint: .top, endPoint: .bottom), in: RoundedRectangle(cornerRadius: 12))
                        .accessibilityHidden(true)
                        HStack(spacing: 8) {
                            Text(name).font(.system(size: 17, weight: .semibold)).tracking(-0.3)
                                .lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("打开 \(name) 总览").help(device.product + suffix)
                HStack(spacing: 6) {
                    if let primary = summary.primary, let value = primary.value {
                        if device.kind == .keyboard {
                            Label("亮度配置 \(value)", systemImage: "sun.max").help(readingHint(primary))
                        } else {
                            Text(value).help(readingHint(primary))
                        }
                    }
                    if let rate = summary.polling, let value = rate.value {
                        if summary.primary?.value != nil { Text("·") }
                        Text(value).help("回报率配置 · " + readingHint(rate))
                    }
                    if summary.primary?.value == nil && summary.polling?.value == nil {
                        if let hint = summary.battery?.batteryRetryHint(for: device) {
                            Label(hint, systemImage: "info.circle")
                        } else {
                            Text("\(device.kind.title) · \(device.interfaces.count) 个 HID 接口")
                        }
                    }
                }.font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.85)
                Divider()
                HStack {
                    Button("设备信息") { open(.information) }.buttonStyle(.borderless)
                        .accessibilityLabel("\(name) · 设备信息")
                    Spacer()
                    if device.hasHuntsmanShortcuts {
                        Button(summary.primary == nil ? "灯光快捷键" : "亮度与快捷键") { open(.overview) }
                    } else if let controls = summary.controls {
                        let title = controls == .performance ? "DPI 与回报率" : "亮度与回报率"
                        Button(title) { open(.controls) }
                            .buttonStyle(.borderedProminent)
                            .accessibilityLabel("\(name) · \(title)")
                    } else {
                        Button("查看总览") { open(.overview) }
                    }
                }.frame(height: 28)
            }.frame(maxWidth: .infinity)
        }
    }

    private func readingHint(_ session: CapabilitySession) -> String {
        [session.source, session.at?.formatted(date: .abbreviated, time: .standard), session.detail]
            .compactMap { $0 }.joined(separator: " · ")
    }
}

extension DeviceInfo {
    var hasHuntsmanShortcuts: Bool { ObservedModelCatalog.lookup(self)?.productID == 0x02D8 }
}

struct SynapseWebLink: View {
    var body: some View {
        Link(destination: URL(string: "https://synapse.razer.com/dashboard/")!) {
            Label("雷云网页版", systemImage: "arrow.up.right.square")
        }
        .help("在默认浏览器打开雷蛇官网。需支持 WebHID 的浏览器，连接设备由你在网页授权。")
    }
}
