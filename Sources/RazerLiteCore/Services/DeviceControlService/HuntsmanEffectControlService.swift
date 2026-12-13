import Foundation

extension HuntsmanEffectReading {
    public var canReview: Bool {
        guard hasValue, let effect, effect.reviewed, supported?.contains(effect.id) == true else { return false }
        return true
    }

    public func allows(_ target: HuntsmanEffect) -> Bool {
        canReview && target.reviewed && target != effect && supported?.contains(target.id) == true
    }

    func confirms(_ baseline: Self, effect expected: HuntsmanEffect) -> Bool {
        canReview && deviceID == baseline.deviceID && interfaceID == baseline.interfaceID
            && supported == baseline.supported && effect == expected
    }
}

public struct HuntsmanEffectPlan: Identifiable, Sendable {
    public let id = UUID()
    public let device: DeviceInfo
    public let connection: UUID
    public let before: HuntsmanEffectReading
    public let target: HuntsmanEffect
    let issuedAt: ContinuousClock.Instant
    let permit = DeviceWritePermit()

    public var remainingValidity: Duration { max(.zero, ContinuousClock.now.duration(to: issuedAt.advanced(by: .seconds(60)))) }
    public var isUsable: Bool { permit.isUsable && remainingValidity > .zero }
    func invalidate() { permit.invalidate() }

    func failure(attempted: Bool, reason: String) -> HuntsmanEffectWriteResult {
        let status = attempted ? "已尝试设置，结果未确认。" : "未发送灯效设置。"
        return .init(deviceID: device.id, interfaceID: before.interfaceID ?? 0, completedAt: .now,
                     outcome: attempted ? .uncertain : .notSent, message: status + reason + " 请重新读取灯效。",
                     readback: nil, target: target)
    }
}

public struct HuntsmanEffectWriteResult: Codable, Equatable, Sendable {
    public let deviceID: String
    public let interfaceID: UInt64
    public let completedAt: Date
    public let outcome: KeyboardBrightnessWriteOutcome
    public let message: String
    public let readback: HuntsmanEffectReading?
    public let target: HuntsmanEffect

    public func matches(_ device: DeviceInfo) -> Bool {
        guard device.id == deviceID, interfaceID == HuntsmanLightingAdapter.controlInterface(in: device)?.id,
              target.reviewed else { return false }
        if outcome != .verified { return readback == nil }
        guard let readback else { return false }
        return readback.matches(device) && readback.canReview && readback.effect == target
    }
}

// Internal conformance keeps the probe and public read interface strictly read-only.
protocol HuntsmanEffectControlling: HuntsmanEffectReadingService {
    func apply(_ plan: HuntsmanEffectPlan) async -> HuntsmanEffectWriteResult
}

extension HuntsmanEffectReadService: HuntsmanEffectControlling {
    func apply(_ plan: HuntsmanEffectPlan) async -> HuntsmanEffectWriteResult {
        await HIDReadScope.perform { scope in
            let device = plan.device
            var attempted = false
            defer { plan.invalidate() }
            do {
                try scope.checkCancellation()
                guard plan.isUsable, plan.before.matches(device), plan.before.allows(plan.target),
                      let baseline = plan.before.effect,
                      let interface = HuntsmanLightingAdapter.controlInterface(in: device),
                      matchesUSBGroup(device) else { throw DeviceQueryError.deviceChanged }
                let request = try HuntsmanEffectProtocol.setRequest(plan.target)
                let transport = try scope.open(interface, using: factory)
                defer { transport.close() }
                let channel = ChromaBrightnessReader(transport: transport, wait: wait)
                let client = HuntsmanEffectClient(client: channel,
                    device: device, interface: interface, matchesUSBGroup: matchesUSBGroup)
                let current = client.read()
                guard current.confirms(plan.before, effect: baseline), current.allows(plan.target) else {
                    throw DeviceQueryError.malformed(current.issue?.message ?? "设备的灯效或支持清单已变化。")
                }
                guard matchesUSBGroup(device), plan.isUsable else { throw DeviceQueryError.deviceChanged }
                try scope.checkCancellation()
                guard plan.permit.consume() else { throw CancellationError() }
                attempted = true
                _ = try channel.query(request) {
                    try HuntsmanEffectProtocol.setReply($0, expected: plan.target)
                }
                let verified = client.read(start: 4)
                guard verified.confirms(plan.before, effect: plan.target), matchesUSBGroup(device) else {
                    throw DeviceQueryError.malformed(verified.issue?.message ?? "配置 1 读回与目标不符。")
                }
                return .init(deviceID: device.id, interfaceID: interface.id, completedAt: .now, outcome: .verified,
                             message: "已读回配置 1 的灯效，请观察实际灯光。", readback: verified, target: plan.target)
            } catch {
                return plan.failure(attempted: attempted, reason: error.localizedDescription)
            }
        }
    }
}
