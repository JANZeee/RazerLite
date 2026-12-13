import Foundation

/// Opaque, session-bound selection. Only a current successful read can produce one.
public struct HuntsmanBrightnessTarget: Equatable, Sendable {
    public let device: DeviceInfo
    public let connection: UUID
    public let reading: KeyboardBrightnessReading
}

/// Internal to the explicit confirmation path. Not part of the Reclusa live slider,
/// profile importer, startup code, discovery or the command-line probe.
struct HuntsmanBrightnessControlService: KeyboardBrightnessControlling {
    private let factory: @Sendable (HIDInterface) throws -> any HIDFeatureTransport
    private let wait: @Sendable () -> Void
    private let matchesUSBGroup: @Sendable (DeviceInfo) -> Bool

    init() {
        factory = { try NativeHIDFeatureTransport(interface: $0) }
        wait = { Thread.sleep(forTimeInterval: 0.035) }
        matchesUSBGroup = HIDPropertyReader.matchesCurrentUSBGroup
    }

    init(factory: @escaping @Sendable (HIDInterface) throws -> any HIDFeatureTransport,
         wait: @escaping @Sendable () -> Void,
         matchesUSBGroup: @escaping @Sendable (DeviceInfo) -> Bool) {
        self.factory = factory
        self.wait = wait
        self.matchesUSBGroup = matchesUSBGroup
    }

    func prepare(_ device: DeviceInfo, percent: Int) async throws -> KeyboardBrightnessPlan {
        let desired = try HuntsmanBrightnessProtocol.raw(forPercent: percent)
        guard let interface = HuntsmanLightingAdapter.controlInterface(in: device) else {
            throw DeviceQueryError.unavailableInterface
        }
        try Task.checkCancellation()
        return try await withCheckedThrowingContinuation { continuation in
            HIDOperationExecutor.queue.async {
                do {
                    guard matchesUSBGroup(device) else { throw DeviceQueryError.deviceChanged }
                    let transport = try factory(interface)
                    defer { transport.close() }
                    let before = try read(ChromaBrightnessReader(transport: transport, wait: wait),
                                          device: device, interface: interface, start: 0)
                    guard before.percent != percent, before.rawBrightness != desired else {
                        throw DeviceQueryError.malformed("设备已是该亮度，无需修改。")
                    }
                    continuation.resume(returning: KeyboardBrightnessPlan(
                        deviceID: device.id, deviceName: device.product, before: before, afterPercent: percent,
                        afterRaw: desired, interface: interface, issuedAt: .now, huntsmanDevice: device))
                } catch { continuation.resume(throwing: error) }
            }
        }
    }

    private func read(_ client: ChromaBrightnessReader, device: DeviceInfo, interface: HIDInterface,
                      start: UInt8) throws -> KeyboardBrightnessReading {
        guard matchesUSBGroup(device) else { throw DeviceQueryError.deviceChanged }
        let region = try client.region(transaction: start)
        guard region == HuntsmanBrightnessProtocol.backlight else {
            throw DeviceQueryError.malformed("未检测到唯一的 05 背光区。")
        }
        guard matchesUSBGroup(device) else { throw DeviceQueryError.deviceChanged }
        let raw = try client.brightness(regionID: region, transaction: start + 1)
        return .init(deviceID: device.id, interfaceID: interface.id, profileID: HuntsmanBrightnessProtocol.profile,
                     regionID: region, rawBrightness: raw, percent: ChromaBrightnessQuery.percent(raw),
                     issue: nil, readAt: .now)
    }

    func apply(_ plan: KeyboardBrightnessPlan) async -> KeyboardBrightnessWriteResult {
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                HIDOperationExecutor.queue.async { continuation.resume(returning: run(plan)) }
            }
        } onCancel: { plan.invalidate() }
    }

    private func run(_ plan: KeyboardBrightnessPlan) -> KeyboardBrightnessWriteResult {
        var attempted = false
        do {
            guard let device = plan.huntsmanDevice, plan.isUsable, plan.deviceID == device.id,
                  let interface = HuntsmanLightingAdapter.controlInterface(in: device), interface == plan.interface,
                  plan.before.hasValue, plan.before.deviceID == device.id, plan.before.interfaceID == interface.id,
                  plan.before.regionID == HuntsmanBrightnessProtocol.backlight,
                  plan.before.percent != plan.afterPercent,
                  try HuntsmanBrightnessProtocol.raw(forPercent: plan.afterPercent) == plan.afterRaw,
                  matchesUSBGroup(device) else { throw DeviceQueryError.deviceChanged }

            let transport = try factory(interface)
            defer { transport.close() }
            let client = ChromaBrightnessReader(transport: transport, wait: wait)
            let current = try read(client, device: device, interface: interface, start: 0)
            guard current.rawBrightness == plan.before.rawBrightness else {
                throw DeviceQueryError.malformed("检查后亮度发生变化，请重新读取。")
            }
            guard matchesUSBGroup(device), plan.isUsable, plan.permit.consume() else {
                throw DeviceQueryError.malformed("连接已变化或确认已失效。")
            }
            attempted = true
            _ = try client.query(HuntsmanBrightnessProtocol.setRequest(raw: plan.afterRaw)) {
                try HuntsmanBrightnessProtocol.setReply($0, expectedRaw: plan.afterRaw)
            }
            let verified = try read(client, device: device, interface: interface, start: 3)
            guard verified.rawBrightness == plan.afterRaw, verified.percent == plan.afterPercent,
                  matchesUSBGroup(device) else { throw DeviceQueryError.malformed("读回与目标或当前连接不符。") }
            return .init(deviceID: device.id, interfaceID: interface.id, completedAt: .now, outcome: .verified,
                         attemptedWrite: true, readback: verified,
                         message: "已读回配置 1 的亮度 \(plan.afterPercent)%，请观察实际灯光。", huntsmanTargetRaw: plan.afterRaw)
        } catch {
            plan.invalidate()
            let message = attempted
                ? "已尝试设置，结果未确认。\(error.localizedDescription) 请手动读取亮度。"
                : "未发送亮度设置。\(error.localizedDescription)"
            return .init(deviceID: plan.deviceID, interfaceID: plan.interface.id, completedAt: .now,
                         outcome: attempted ? .uncertain : .notSent, attemptedWrite: attempted,
                         readback: nil, message: message, huntsmanTargetRaw: plan.afterRaw)
        }
    }
}
