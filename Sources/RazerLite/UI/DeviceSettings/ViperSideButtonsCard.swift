import SwiftUI
import RazerLiteCore

struct ViperSideButtonsCard: View {
    let device: DeviceInfo
    @ObservedObject var manager: DeviceManager
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let connection = manager.manualReadConnection(for: device)
        let pending = manager.capabilityActivity(for: device.id).reading.contains("sideButtons")
        let latest = manager.viperSideButtonReadouts[device.id]
        let reading = !pending && latest?.matches(device) == true ? latest : nil
        let theme = RazerTheme(scheme: scheme)
        SurfaceCard {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 10) {
                    Image(systemName: "computermouse").font(.system(size: 22)).foregroundStyle(theme.accent)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("侧键映射").font(.system(size: 14, weight: .medium))
                        Text("配置 1 · 主层").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    SmallBadge(title: "实验性只读")
                    Spacer()
                    Button(pending ? "正在读取…" : reading == nil ? "读取侧键" : "重新读取") {
                        guard let connection else { return }
                        Task {
                            guard manager.manualReadConnection(for: device) == connection,
                                  !manager.isDeviceBusy(device.id) else { return }
                            await manager.readViperSideButtons(for: device, connection: connection)
                        }
                    }
                    .disabled(connection == nil || pending || manager.isDeviceBusy(device.id))
                    .help("只查询配置 1 的两个侧键，不监听按键或修改设置")
                }
                HStack(spacing: 18) {
                    side("侧键 4", action: reading?.side4Title, placeholder: reading == nil ? "—" : "未取得")
                    Divider().frame(height: 36)
                    side("侧键 5", action: reading?.side5Title,
                         placeholder: reading == nil ? "—" : reading?.issue?.field == "side4" ? "已跳过" : "未取得")
                }
                if let issue = reading?.issue {
                    Label("\(issue.field == "side5" ? "侧键 5" : "侧键 4") · \(issue.message)",
                          systemImage: "exclamationmark.circle")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else if let reading, reading.hasValue {
                    Text("读取于 \(reading.readAt.formatted(date: .abbreviated, time: .standard))")
                        .font(.system(size: 10)).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func side(_ label: String, action: String?, placeholder: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(.system(size: 11)).foregroundStyle(.secondary)
            Text(action ?? placeholder)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(action == nil ? Color.secondary : Color.primary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
