import Foundation

extension DeviceInfo {
    /// Only the two reviewed USB identities are labelled as receivers. Neither
    /// enumeration nor a valid response proves the radio link is currently active.
    public var isKnownUSBReceiver: Bool {
        guard !isVirtual, transport == "USB", vendorID == 0x1532 else { return false }
        switch productID {
        case 0x00E6: return ReviewedUSBRoute.matches(self, route: .viperV4)
        case 0x02F5: return ReviewedUSBRoute.matches(self, route: .reclusaReceiver)
        default: return false
        }
    }

    public var connectionLabel: String {
        if isVirtual { return "虚拟 HID" }
        if isKnownUSBReceiver { return "USB 接收器" }
        return HIDInterface.bluetoothTransports.contains(transport) ? "蓝牙" : transport
    }

    /// Only an active, successful field may supply a percentage. In particular,
    /// disconnect and timeout errors from one request do not describe the device.
    public func batteryTitle(session: CapabilitySession?, percent: Int?) -> String? {
        guard !isVirtual, let session else { return nil }
        switch session.state {
        case .succeeded:
            guard let percent, (0...100).contains(percent) else { return "电量未取得" }
            let cache = HIDInterface.bluetoothTransports.contains(transport)
            return (cache ? "缓存 " : "") + "\(percent)%"
        case .reading: return "电量读取中…"
        case .waiting: return "电量读取等待中"
        case .cancelled: return "电量读取已取消"
        case .failed:
            switch session.failureKind {
            case .timeout: return "电量读取超时"
            case .notPublished: return "系统未提供电量"
            case .permissionDenied: return "电量读取受限"
            default: return "电量未取得"
            }
        default: return nil
        }
    }
}

extension CapabilitySession {
    public var needsManualRetry: Bool { state == .failed || state == .cancelled }

    public func readHint(for device: DeviceInfo) -> String {
        guard state == .failed, failureKind == .timeout, device.isKnownUSBReceiver else { return detail }
        let wake = device.kind == .mouse ? "移动鼠标" : "唤醒键盘"
        if deviceStatus == 0x04 { return "接收器返回超时（0x04）。请先" + wake + "，再单独重试。" }
        return "通信超时，未取得有效读数。请检查连接后重试。"
    }
}

extension AdapterAssessment {
    /// Offer a one-field action instead of repeating an unrelated failed battery GET.
    public var preferSingleMouseRead: Bool {
        guard adapterID == AdapterManifestCatalog.viper.id else { return false }
        return capability("battery")?.session.needsManualRetry == true
            || capability("dpi")?.session.needsManualRetry == true
    }
}
