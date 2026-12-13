import Foundation

/// One review, one setting, one existing device plan. No way to confirm an entire file or run a sequence.
public struct ProfileReview: Identifiable, Sendable {
    public enum Change: Sendable {
        case dpi(MouseDPIPlan)
        case brightness(KeyboardBrightnessPlan)
        case effect(HuntsmanEffectPlan)
        case polling(PollingRatePlan)
    }

    public let preview: DeviceProfilePreview
    public let change: Change

    public var id: UUID {
        switch change {
        case .dpi(let value): value.id
        case .brightness(let value): value.id
        case .effect(let value): value.id
        case .polling(let value): value.id
        }
    }

    /// The sheet can dismiss itself using the original plan's monotonic expiry.
    /// The controller also enforces expiry immediately before a submission.
    public var remainingValidity: Duration {
        switch change {
        case .dpi(let plan): max(.zero, ContinuousClock.now.duration(to: plan.issuedAt.advanced(by: .seconds(60))))
        case .brightness(let plan): plan.remainingValidity
        case .effect(let plan): plan.remainingValidity
        case .polling(let plan): max(.zero, ContinuousClock.now.duration(to: plan.issuedAt.advanced(by: .seconds(60))))
        }
    }

    private var deviceID: String { preview.destination.device.id }

    @MainActor public func isPending(in manager: DeviceManager) -> Bool {
        switch change {
        case .dpi: manager.pendingDPIChanges[deviceID]?.id == id
        case .brightness: manager.pendingBrightnessChanges[deviceID]?.id == id
        case .effect: manager.pendingEffectChanges[deviceID]?.id == id
        case .polling: manager.pendingPollingChanges[deviceID]?.id == id
        }
    }

    @MainActor public func cancel(in manager: DeviceManager) {
        guard isPending(in: manager) else { return }
        switch change {
        case .dpi: manager.cancelDPIChange(for: deviceID)
        case .brightness: manager.cancelBrightnessChange(for: deviceID, planID: id)
        case .effect: manager.cancelHuntsmanEffect(for: deviceID, planID: id)
        case .polling: manager.cancelPollingChange(for: deviceID)
        }
    }

    /// Check the exact target and all untouched DPI stages as well as the one-shot permit.
    @MainActor private func matches(in manager: DeviceManager) -> Bool {
        let profile = preview.profile
        let destination = preview.destination
        switch change {
        case .dpi(let plan):
            guard plan.isUsable, let x = profile.x, let y = profile.y,
                  let expected = try? ViperV4DPIProtocol.replacingStages(in: plan.before,
                    changes: [.init(stage: plan.before.activeStage, x: x, y: y)]) else { return false }
            return plan.after == expected
        case .brightness(let plan):
            guard plan.isUsable, plan.afterPercent == profile.brightnessPercent,
                  plan.before.rawBrightness != plan.afterRaw else { return false }
            if profile.target == .huntsmanSignatureUSB {
                guard let target = manager.huntsmanBrightnessTarget(for: destination.device) else { return false }
                return plan.huntsmanDevice == destination.device && target.connection == destination.connection &&
                    target.reading == plan.before && plan.before.percent != plan.afterPercent &&
                    plan.afterRaw == (try? HuntsmanBrightnessProtocol.raw(forPercent: plan.afterPercent))
            }
            return profile.target == .reclusaMini65USB && !plan.isHuntsman &&
                plan.afterRaw == (try? ReclusaBrightnessProtocol.raw(forPercent: plan.afterPercent))
        case .effect(let plan):
            return profile.target == .huntsmanSignatureUSB && plan.isUsable &&
                plan.device == destination.device && plan.connection == destination.connection &&
                plan.target == profile.effect && plan.before.matches(plan.device) &&
                manager.huntsmanEffectReadouts[deviceID] == plan.before && plan.before.allows(plan.target)
        case .polling(let plan):
            return plan.isUsable && plan.after == profile.pollingHertz && plan.before != plan.after &&
                plan.route == PollingRateRoute.resolve(preview.destination.device)?.route
        }
    }

    @MainActor fileprivate func validate(in manager: DeviceManager, profiles: ProfileService) throws {
        try Task.checkCancellation()
        guard preview.isCurrent(in: manager, profiles: profiles), isPending(in: manager), matches(in: manager) else {
            throw ProfileReviewError.invalidated
        }
        try profiles.checkStorage()
    }

    /// Called only by the explicit confirmation button with its sheet's review.
    @MainActor public func confirm(in manager: DeviceManager, profiles: ProfileService) async throws {
        do { try validate(in: manager, profiles: profiles) }
        catch { cancel(in: manager); throw error }
        switch change {
        case .dpi: await manager.confirmDPIChange(for: deviceID, planID: id)
        case .brightness: await manager.confirmBrightnessChange(for: deviceID, planID: id)
        case .effect: await manager.confirmHuntsmanEffect(for: deviceID, planID: id)
        case .polling: await manager.confirmPollingChange(for: deviceID, planID: id)
        }
    }
}

enum ProfileReviewError: LocalizedError, Equatable {
    case invalidated, busy, unchanged, unavailable(String?)
    var errorDescription: String? {
        switch self {
        case .invalidated: "连接、预设或确认已失效，请重新预览。"
        case .busy: "设备正在处理另一项操作，请稍后再试。"
        case .unchanged: "当前读数与目标相同，无需写入。"
        case let .unavailable(reason): reason ?? "未能检查变更，请重新读取当前设置。"
        }
    }
}

extension DeviceProfilePreview {
    /// Reuse each model's own review gate. This step never submits a setting.
    @MainActor public func prepare(_ setting: ProfileSetting, in manager: DeviceManager,
                                   profiles: ProfileService) async throws -> ProfileReview {
        try Task.checkCancellation()
        let id = destination.device.id
        guard isCurrent(in: manager, profiles: profiles), profile.settings.contains(setting),
              let readings = manager.profileReadings(at: destination) else { throw ProfileReviewError.invalidated }
        guard !manager.isDeviceBusy(id) else { throw ProfileReviewError.busy }
        guard readings.current(for: setting) != setting else { throw ProfileReviewError.unchanged }
        try profiles.checkStorage()
        let change: ProfileReview.Change
        switch setting {
        case let .dpi(x, y):
            guard let plan = await manager.makeDPIPlan(for: id, x: x, y: y) else {
                throw ProfileReviewError.unavailable(manager.dpiErrors[id])
            }
            change = .dpi(plan)
        case .brightness(let percent) where profile.target == .huntsmanSignatureUSB:
            guard let target = manager.huntsmanBrightnessTarget(for: destination.device),
                  target.connection == destination.connection, readings.brightnessPercent == target.reading.percent else {
                throw ProfileReviewError.unavailable("请先手动读取配置 1 的亮度。")
            }
            guard let plan = await manager.prepareHuntsmanBrightnessChange(target, percent: percent) else {
                throw ProfileReviewError.unavailable(manager.brightnessWriteErrors[id])
            }
            change = .brightness(plan)
        case .brightness(let percent):
            guard let plan = await manager.makeBrightnessPlan(for: id, percent: percent) else {
                throw ProfileReviewError.unavailable(manager.brightnessWriteErrors[id])
            }
            change = .brightness(plan)
        case .effect(let target):
            guard profile.target == .huntsmanSignatureUSB, let before = readings.effectReading else {
                throw ProfileReviewError.unavailable("请先手动读取配置 1 的灯效。")
            }
            guard before.canReview else {
                throw ProfileReviewError.unavailable("当前灯效参数超出已核对的范围，仅可查看。")
            }
            guard before.allows(target) else {
                throw ProfileReviewError.unavailable("这台键盘未报告预设中的灯效，无法应用。")
            }
            guard let plan = manager.prepareHuntsmanEffect(for: destination.device, connection: destination.connection,
                                                           before: before, target: target) else {
                throw ProfileReviewError.invalidated
            }
            change = .effect(plan)
        case .polling(let hertz):
            guard let plan = await manager.makePollingPlan(for: id, hertz: hertz) else {
                throw ProfileReviewError.unavailable(manager.pollingWriteErrors[id])
            }
            change = .polling(plan)
        }
        let review = ProfileReview(preview: self, change: change)
        do {
            try review.validate(in: manager, profiles: profiles)
            // Never silently transfer a target to a stage switched during review.
            if case .dpi(let plan) = change, let last = readings.dpi, last != plan.before {
                throw ProfileReviewError.unavailable("设备 DPI 档位已变化。已更新读数，请核对后再试。")
            }
            return review
        } catch {
            review.cancel(in: manager)
            throw error
        }
    }
}
