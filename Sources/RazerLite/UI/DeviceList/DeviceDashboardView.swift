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
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 14) {
                    Text("全部设备").font(.system(size: 25, weight: .semibold)).tracking(-0.5)
                    Spacer()
                    if let last = manager.lastBatteryBatch, last.total > 1, last.skipped > 0 || last.failed > 0,
                       manager.batteryBatchProgress == nil {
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
                            canPreview: manager.profileDestination(for: device) != nil,
                            batteryTrial: target?.backend == .blackWidowLowProfileUSB,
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
    let canPreview: Bool
    let batteryTrial: Bool
    let open: (DevicePage) -> Void
    let readBattery: () -> Void
    @Environment(\.colorScheme) private var scheme
    private var theme: RazerTheme { RazerTheme(scheme: scheme) }
    private var name: String { device.presentation.name + suffix }
    private var hasReadings: Bool {
        summary.primary?.value != nil || summary.polling?.value != nil || summary.battery?.batteryRetryHint(for: device) != nil
    }

    var body: some View {
        SurfaceCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    SmallBadge(title: device.connectionLabel)
                        .lineLimit(1).help(device.isKnownUSBReceiver ? "已发现 USB 接收器，外设是否在线尚不能确定。" : device.transport)
                    Spacer(minLength: 0)
                    if let battery = summary.battery {
                        batteryButton(battery)
                    } else if !device.hasHuntsmanShortcuts && summary.controls == nil {
                        Text("仅设备信息").font(.caption).foregroundStyle(.secondary)
                    }
                }.frame(height: 24)

                Button { open(.overview) } label: {
                    VStack(alignment: .leading, spacing: 10) {
                        artwork
                        HStack(spacing: 6) {
                            Text(name).font(.system(size: 17, weight: .semibold)).tracking(-0.3)
                                .lineLimit(1).truncationMode(.middle).minimumScaleFactor(0.87)
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                        }.frame(height: 22)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("打开 \(name) 总览").help(device.product + suffix)
                if hasReadings { readings }
                shortcuts
            }.frame(maxWidth: .infinity)
        }
    }

    private var artwork: some View {
        Group {
            if device.kind == .mouse || device.kind == .keyboard {
                DeviceArtwork(keyboard: device.kind == .keyboard).scaleEffect(0.66)
            } else {
                Image(systemName: device.kind.symbol).font(.system(size: 58, weight: .ultraLight))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 210, height: hasReadings ? 124 : 150).frame(maxWidth: .infinity)
        .background(LinearGradient(colors: [theme.accent.opacity(0.015), theme.accent.opacity(0.06)],
                                   startPoint: .top, endPoint: .bottom), in: RoundedRectangle(cornerRadius: 12))
        .accessibilityHidden(true)
    }

    private func batteryButton(_ battery: CapabilitySession) -> some View {
        let system = SystemBatteryService.canRead(device)
        let title: String = switch battery.state {
        case .reading, .waiting: "读取中…"
        case .failed: (device.batteryTitle(session: battery, percent: nil) ?? "电量未取得") + " · 重试"
        case .cancelled: "重试电量"
        case .succeeded: "刷新电量"
        default: system ? "系统电量" : batteryTrial ? "试读电量" : "读取电量"
        }
        return Button(action: readBattery) {
            HStack(spacing: 5) {
                if let percent = summary.batteryPercent, let time = battery.at {
                    let today = Calendar.current.isDateInToday(time)
                    Text((system ? "缓存 · " : "") + time.formatted(
                        date: today ? .omitted : .numeric, time: today ? .shortened : .omitted))
                        .foregroundStyle(Color.secondary)
                    HStack(spacing: 4) {
                        Image(systemName: batterySymbol(percent))
                        Text("\(percent)%").fontWeight(.semibold).monospacedDigit().fixedSize()
                    }.foregroundStyle(theme.batteryColor(percent, normal: theme.accent)).fixedSize()
                } else {
                    Text(title)
                }
                Image(systemName: "arrow.clockwise")
            }.font(.system(size: 11)).lineLimit(1).minimumScaleFactor(0.85)
                .frame(minHeight: 24).contentShape(Rectangle())
        }
        .buttonStyle(.plain).foregroundStyle(theme.accent).disabled(busy).fixedSize()
        .accessibilityLabel("\(name) · \(title)")
        .accessibilityValue(device.batteryTitle(session: battery, percent: summary.batteryPercent) ?? battery.state.title)
        .help(readingHint(battery))
    }

    private var readings: some View {
        HStack(spacing: 6) {
            if let primary = summary.primary, let value = primary.value {
                if device.kind == .keyboard {
                    Label("亮度 \(value)", systemImage: "sun.max").help(readingHint(primary))
                } else {
                    Text(value).help(readingHint(primary))
                }
            }
            if let rate = summary.polling, let value = rate.value {
                if summary.primary?.value != nil { Text("·") }
                Text(value).help("回报率配置 · " + readingHint(rate))
            }
            if summary.primary?.value == nil && summary.polling?.value == nil,
               let hint = summary.battery?.batteryRetryHint(for: device) {
                Label(hint, systemImage: "info.circle")
            }
        }.font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.85)
            .frame(height: 16)
    }

    private var shortcuts: some View {
        HStack(spacing: 6) {
            if device.hasHuntsmanShortcuts {
                if summary.primary != nil {
                    shortcut(.overview, "灯光", "sun.max", "亮度与灯效 · 设置待实测", primary: true)
                } else {
                    shortcut(.overview, "灯光快捷键", "keyboard", "查看键盘快捷键")
                }
            } else if let controls = summary.controls {
                if controls == .performance {
                    shortcut(.controls, "性能", "speedometer", "DPI 与回报率", primary: true)
                } else {
                    shortcut(.controls, "灯光", "sun.max", "亮度与回报率", primary: true)
                }
            } else if summary.battery != nil {
                shortcut(.overview, "电量", "battery.75", "查看电池状态")
            }
            if ViperSideButtonReadService.canRead(device) {
                shortcut(.buttons, "按键", "computermouse", "查看侧键映射 · 只读")
            }
            if canPreview {
                shortcut(.profiles, "档案", "rectangle.stack", "预览本地预设")
            }
            if summary.controls == nil && summary.battery == nil && !device.hasHuntsmanShortcuts {
                shortcut(.information, "设备信息", "info.circle", "查看设备信息")
            } else {
                Button { open(.information) } label: {
                    Image(systemName: "info.circle").font(.system(size: 14))
                        .foregroundStyle(.secondary).frame(width: 28, height: 30).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("\(name) · 设备信息").help("设备信息")
            }
        }
    }

    private func shortcut(_ page: DevicePage, _ title: String, _ icon: String,
                          _ hint: String, primary: Bool = false) -> some View {
        Button { open(page) } label: {
            HStack(spacing: 5) {
                Image(systemName: icon)
                Text(title)
            }
            .font(.system(size: 12, weight: .medium)).lineLimit(1)
            .foregroundStyle(primary ? theme.accent : Color.primary)
            .frame(maxWidth: .infinity, minHeight: 30)
            .background(primary ? theme.selected : theme.elevated, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(name) · \(title)").accessibilityHint(hint).help(hint)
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
