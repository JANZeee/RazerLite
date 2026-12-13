#if DEBUG
import SwiftUI
import RazerLiteCore

/// Explicit developer rendering path using the same isolated services as the scenario app.
struct CapabilityValidationView: View {
    let session: OfflineScenarioSession
    var body: some View {
        Text("正在验证离线能力界面…").padding(40).task {
            let arguments = CommandLine.arguments
            guard let index = arguments.firstIndex(of: "--validate-capabilities-dir"), arguments.indices.contains(index + 1) else {
                NSApp.terminate(nil); return
            }
            let directory = URL(fileURLWithPath: arguments[index + 1], isDirectory: true)
            do {
                guard session.manager.isSimulation else { throw CocoaError(.coderInvalidValue) }
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                for scenario in [OfflineScenario.unread, .keyboard, .bluetooth, .partial, .retryFailed, .timeout, .receiverOnly, .empty, .mixedBrands] {
                    await session.load(scenario)
                    try session.manager.snapshotData().write(to: directory.appendingPathComponent("\(scenario.rawValue).json"))
                    for (name, scheme) in [("light", ColorScheme.light), ("dark", .dark)] {
                        if scenario == .mixedBrands {
                            let check = try OfflineScenarioSession.bluetoothCheckFixture()
                            let panel = VStack(alignment: .leading, spacing: 16) {
                                Label("模拟数据 · 查找蓝牙键鼠", systemImage: "testtube.2").foregroundStyle(.orange)
                                BluetoothInputResult(report: check, enableExternalInputs: {})
                            }.padding(24).frame(width: 600).background(RazerTheme(scheme: scheme).canvas)
                                .environment(\.colorScheme, scheme)
                            try renderNative(panel, scheme: scheme, at: directory.appendingPathComponent("bluetooth-check-\(name).png"))
                            for device in session.manager.devices {
                                try renderOverview(device, scheme: scheme, at: directory.appendingPathComponent("mixed-\(device.kind.rawValue)-\(name).png"))
                            }
                            continue
                        }
                        if let device = session.manager.devices.first, MouseReadService.canRead(device) {
                            try renderOverview(device, scheme: scheme,
                                at: directory.appendingPathComponent("viper-\(scenario.rawValue)-\(name).png"))
                        }
                        if let device = session.manager.devices.first, scenario != .timeout {
                            if scenario == .keyboard {
                                guard device.productID == 0x02D2 else { throw CocoaError(.coderInvalidValue) }
                                try renderOverview(device, scheme: scheme, at: directory.appendingPathComponent("blackwidow-overview-\(name).png"))
                            }
                            let assessment = session.manager.adapterAssessment(for: device)
                            let view = VStack(alignment: .leading, spacing: 18) {
                                Label("模拟数据 · \(device.product)", systemImage: "testtube.2").font(.headline).foregroundStyle(.orange)
                                PreviousReadingsView(assessment: assessment)
                                SurfaceCard { DeviceCapabilitiesView(assessment: assessment) }
                            }.padding(24).frame(width: 700).background(RazerTheme(scheme: scheme).canvas).environment(\.colorScheme, scheme)
                            try render(view, at: directory.appendingPathComponent("\(scenario.rawValue)-\(name).png"))
                        }
                    }
                    if scenario == .mixedBrands {
                        // Exercise the manual read with the isolated scenario's synthetic service only.
                        guard let keyboard = session.manager.devices.first(where: \.hasHuntsmanShortcuts),
                              session.manager.keyboardBrightnessReadouts[keyboard.id] == nil,
                              KeyboardBrightnessReadService.canRead(keyboard) else { throw CocoaError(.coderInvalidValue) }
                        await session.manager.readKeyboardBrightness(for: keyboard.id)
                        guard session.manager.keyboardBrightnessReadouts[keyboard.id]?.hasValue == true else {
                            throw CocoaError(.coderInvalidValue)
                        }
                        guard let connection = session.manager.huntsmanConnection(for: keyboard),
                              session.manager.huntsmanEffectReadouts.isEmpty else { throw CocoaError(.coderInvalidValue) }
                        await session.manager.readHuntsmanEffect(for: keyboard, connection: connection)
                        guard let before = session.manager.huntsmanEffectReadouts[keyboard.id],
                              before.canReview else { throw CocoaError(.coderInvalidValue) }
                        for (name, scheme) in [("light", ColorScheme.light), ("dark", .dark)] {
                            try renderOverview(keyboard, scheme: scheme, at: directory.appendingPathComponent("mixed-keyboard-read-\(name).png"))
                        }
                        try await validateHuntsmanReview(keyboard, in: directory)
                        let change = HuntsmanEffect.breathing(.init(red: 22, green: 210, blue: 152))
                        guard let plan = session.manager.prepareHuntsmanEffect(for: keyboard, connection: connection,
                            before: before, target: change) else { throw CocoaError(.coderInvalidValue) }
                        for (name, scheme) in [("light", ColorScheme.light), ("dark", .dark)] {
                            let sheet = EffectConfirmationView(plan: plan, suffix: "", simulation: true,
                                onCancel: {}, onConfirm: {}).background(Color(nsColor: .windowBackgroundColor))
                                .environment(\.colorScheme, scheme)
                            try renderNative(sheet, scheme: scheme, at: directory.appendingPathComponent("effect-confirm-\(name).png"))
                        }
                        await session.manager.confirmHuntsmanEffect(for: keyboard.id, planID: plan.id)
                        guard session.manager.pendingEffectChanges.isEmpty,
                              session.manager.effectWriteResults[keyboard.id]?.outcome == .verified,
                              session.manager.huntsmanEffectReadouts[keyboard.id]?.effect == change else { throw CocoaError(.coderInvalidValue) }
                        try renderOverview(keyboard, scheme: .dark, at: directory.appendingPathComponent("effect-applied-dark.png"))
                    }
                }
                try await validateExtraCards(in: directory)
                try await validateBatteryDashboard(in: directory)
                try await validateProfiles(in: directory)
                try await validateLightingProfiles(in: directory)
                try await validateQuickControls(in: directory)
                try Data("Capabilities, Viper receiver states and side buttons, Reclusa shortcuts, Huntsman brightness and effect review and readback, battery dashboard, offline lighting presets, profile library, backup/recovery, previews and confirmation rendered with synthetic services only. Connection-check JSON is included. Native scrolling, disclosure, toolbar, menu and export interactions require separate verification.\n".utf8)
                    .write(to: directory.appendingPathComponent("success.txt"))
            } catch {
                try? Data(error.localizedDescription.utf8).write(to: directory.appendingPathComponent("error.txt"))
            }
            session.manager.stop()
            NSApp.terminate(nil)
        }
    }

    @MainActor private func validateExtraCards(in directory: URL) async throws {
        let manager = session.manager
        guard manager.isSimulation else { throw CocoaError(.coderInvalidValue) }
        func snapshots(_ card: some View, _ device: DeviceInfo, _ slug: String) throws {
            for (name, scheme) in [("light", ColorScheme.light), ("dark", .dark)] {
                let view = VStack(alignment: .leading, spacing: 14) {
                    Label("离线模拟 · \(device.product) · 无设备通信", systemImage: "testtube.2")
                        .font(.caption).foregroundStyle(.orange)
                    card
                }.padding(24).frame(width: 700).background(RazerTheme(scheme: scheme).canvas)
                    .tint(RazerTheme(scheme: scheme).accent).environment(\.colorScheme, scheme)
                try renderNative(view, scheme: scheme, at: directory.appendingPathComponent("\(slug)-\(name).png"))
            }
        }

        await session.load(.mouse)
        guard let mouse = manager.devices.first(where: ViperSideButtonReadService.canRead),
              let connection = manager.manualReadConnection(for: mouse) else { throw CocoaError(.coderInvalidValue) }
        let before = await session.operationLog
        let operation = "side-buttons:\(mouse.id)"
        try snapshots(ViperSideButtonsCard(device: mouse, manager: manager), mouse, "viper-buttons-unread")
        guard !before.contains(operation), await session.operationLog == before,
              manager.viperSideButtonReadouts[mouse.id] == nil,
              !manager.isDeviceBusy(mouse.id) else { throw CocoaError(.coderInvalidValue) }
        await manager.readViperSideButtons(for: mouse, connection: connection)
        guard let reading = manager.viperSideButtonReadouts[mouse.id], reading.matches(mouse), reading.hasValue,
              reading.side4Title == "后退", reading.side5Title == "前进" else { throw CocoaError(.coderInvalidValue) }
        try snapshots(ViperSideButtonsCard(device: mouse, manager: manager), mouse, "viper-buttons-read")
        let after = await session.operationLog
        guard after == before + [operation] else { throw CocoaError(.coderInvalidValue) }

        await session.load(.observedKeyboard)
        guard let keyboard = manager.devices.first, let guide = ReclusaShortcutGuide(for: keyboard),
              guide.effects.count == 10, manager.viperSideButtonReadouts.isEmpty else { throw CocoaError(.coderInvalidValue) }
        let expanded = SurfaceCard {
            VStack(alignment: .leading, spacing: 14) {
                Label("键盘快捷键", systemImage: "keyboard").font(.system(size: 13, weight: .medium))
                ReclusaShortcutsContent(guide: guide)
            }
        }
        try snapshots(expanded, keyboard, "reclusa-shortcuts")
        guard await session.operationLog == after else { throw CocoaError(.coderInvalidValue) }
    }

    @MainActor private func validateHuntsmanReview(_ device: DeviceInfo, in directory: URL) async throws {
        let manager = session.manager
        guard manager.isSimulation, let target = manager.huntsmanBrightnessTarget(for: device),
              let plan = await manager.prepareHuntsmanBrightnessChange(target, percent: 35),
              plan.isHuntsman else { throw CocoaError(.coderInvalidValue) }
        let sheet = BrightnessConfirmationView(plan: plan, suffix: "", isSimulation: true,
            onCancel: {}, onConfirm: {}).background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, .dark)
        try renderNative(sheet, scheme: .dark, at: directory.appendingPathComponent("mixed-keyboard-confirm-dark.png"))
        await manager.confirmBrightnessChange(for: device.id, planID: plan.id)
        guard manager.pendingBrightnessChanges[device.id] == nil,
              manager.brightnessWriteResults[device.id]?.outcome == .verified,
              manager.huntsmanBrightnessTarget(for: device)?.reading.percent == 35 else {
            throw CocoaError(.coderInvalidValue)
        }
        try renderOverview(device, scheme: .dark, at: directory.appendingPathComponent("mixed-keyboard-adjusted-dark.png"))
    }

    @MainActor private func validateProfiles(in directory: URL) async throws {
        await session.load(.desktop)
        let manager = session.manager, profiles = session.profiles
        let suite = "RazerLite.profile-validation.\(UUID())"
        guard let defaults = UserDefaults(suiteName: suite),
              let keyboard = manager.physicalDevices.first(where: { $0.kind == .keyboard }),
              let mouse = manager.physicalDevices.first(where: { $0.kind == .mouse }),
              let keyboardTarget = manager.profileDestination(for: keyboard),
              let mouseTarget = manager.profileDestination(for: mouse) else { throw CocoaError(.coderInvalidValue) }
        defer { defaults.removePersistentDomain(forName: suite) }
        let workspace = AppWorkspace(preferences: AppPreferences(defaults: defaults))
        let before = await session.operationLog
        let night = try profiles.create(name: "夜间", target: .reclusaMini65USB, brightnessPercent: 25, pollingHertz: 500)
        let game = try profiles.create(name: "游戏", target: .viperV4ProDPI, x: 1600, y: 1600, pollingHertz: 1000)
        try workspace.loadProfile(night, at: keyboardTarget, manager: manager, profiles: profiles)
        guard workspace.navigationRequest?.page == .profiles, let nightPreview = workspace.navigationRequest?.preview,
              nightPreview.destination == keyboardTarget else { throw CocoaError(.coderInvalidValue) }
        let gamePreview = try profiles.preview(game, at: mouseTarget, manager: manager)
        let incoming = try profiles.exportData(for: [night,
            DeviceProfile(id: game.id, name: "设计", target: .viperV4ProDPI, x: 1200, y: 900),
            DeviceProfile(name: "阅读", target: .reclusaMini65USB, brightnessPercent: 40)])
        let previous = try profiles.previewRecovery()
        guard previous.current == .valid, previous.replaced.map(\.id) == [game.id],
              previous.profiles.contains(where: { $0.id == night.id }) else { throw CocoaError(.coderInvalidValue) }
        let checked = try profiles.inspectImport(incoming)
        guard checked.items.map(\.action) == [.skip, .copy, .add] else { throw CocoaError(.coderInvalidValue) }
        for (name, scheme) in [("light", ColorScheme.light), ("dark", .dark)] {
            func shot(_ content: some View, _ slug: String) throws {
                let view = VStack(alignment: .leading, spacing: 0) {
                    Label("模拟数据", systemImage: "testtube.2").font(.caption).foregroundStyle(.orange)
                        .padding(.leading, 28).padding(.top, 14)
                    content
                }.background(RazerTheme(scheme: scheme).canvas).tint(RazerTheme(scheme: scheme).accent)
                    .environment(\.colorScheme, scheme)
                try renderNative(view, scheme: scheme, at: directory.appendingPathComponent("profile-\(slug)-\(name).png"))
            }
            try shot(LocalProfileLibraryView(profiles: profiles, manager: manager, workspace: workspace)
                .frame(width: 700, height: 520), "library")
            try shot(ProfileRecoverySheet(preview: previous) { }, "recovery")
            try shot(LocalProfileEditor(profile: night) { _ in }, "editor")
            try shot(LocalProfileImportSheet(profiles: profiles, preview: checked) { _ in }, "import")
            for item in [nightPreview, gamePreview] {
                let device = item.destination.device
                let state = DeviceDetailState()
                state.page = .profiles
                state.preview = item
                try shot(DevicePageContent(device: device, logs: [], state: state, telemetry: manager.mouseReadouts[device.id],
                        dpiManager: manager, profiles: profiles).padding(28).frame(width: 700),
                         device.kind == .keyboard ? "keyboard" : "mouse")
            }
        }
        guard await session.operationLog == before else { throw CocoaError(.coderInvalidValue) }
        try validateDamagedLibrary(directory, workspace: workspace)
        guard await session.operationLog == before else { throw CocoaError(.coderInvalidValue) }
        let review = try await nightPreview.prepare(.brightness(25), in: manager, profiles: profiles)
        defer { review.cancel(in: manager) }
        guard case .brightness(let plan) = review.change else { throw CocoaError(.coderInvalidValue) }
        let confirmation = BrightnessConfirmationView(plan: plan, suffix: "", isSimulation: true,
            onCancel: {}, onConfirm: {}).background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, .dark)
        try renderNative(confirmation, scheme: .dark, at: directory.appendingPathComponent("profile-confirm-dark.png"))
        review.cancel(in: manager)
        // Reproduce a menu click on a fresh session, where accidentally mounting
        // the default overview would immediately trigger a power query.
        session.disconnect()
        session.reconnect()
        guard let fresh = manager.physicalDevices.first(where: { $0.kind == .keyboard }),
              let destination = manager.profileDestination(for: fresh), destination != keyboardTarget,
              manager.batterySummary(for: fresh) == nil else { throw CocoaError(.coderInvalidValue) }
        let idle = await session.operationLog
        try workspace.loadProfile(night, at: destination, manager: manager, profiles: profiles)
        try await validateMenuNavigation(fresh, workspace: workspace)
        guard await session.operationLog == idle else { throw CocoaError(.coderInvalidValue) }
    }

    /// Trigger the same local preview intent used by MenuBarView and mount the real detail view.
    @MainActor private func validateMenuNavigation(_ fresh: DeviceInfo, workspace: AppWorkspace) async throws {
        let manager = session.manager, profiles = session.profiles
        let idle = await session.operationLog
        let route = DeviceDetailView(device: fresh, manager: manager, profiles: profiles, workspace: workspace)
        let host = NSHostingView(rootView: route.frame(width: 730, height: 600))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        defer { window.contentView = nil }
        host.layoutSubtreeIfNeeded()
        for _ in 0..<50 where workspace.navigationRequest != nil {
            try await Task.sleep(for: .milliseconds(20))
        }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(200))
        guard workspace.navigationRequest == nil, await session.operationLog == idle,
              manager.batterySummary(for: fresh) == nil else { throw CocoaError(.coderInvalidValue) }
    }

    @MainActor private func validateLightingProfiles(in directory: URL) async throws {
        await session.load(.mixedBrands)
        let manager = session.manager, profiles = session.profiles
        let suite = "RazerLite.lighting-profile-validation.\(UUID())"
        guard manager.isSimulation, let defaults = UserDefaults(suiteName: suite),
              let keyboard = manager.physicalDevices.first(where: { $0.productID == 0x02D8 }),
              let destination = manager.profileDestination(for: keyboard) else { throw CocoaError(.coderInvalidValue) }
        defer { defaults.removePersistentDomain(forName: suite) }
        let workspace = AppWorkspace(preferences: AppPreferences(defaults: defaults))
        let idle = await session.operationLog
        let effect = HuntsmanEffect.breathing(.init(red: 15, green: 195, blue: 133))
        let night = try profiles.create(name: "夜读", target: .huntsmanSignatureUSB, brightnessPercent: 28, effect: effect)
        let wave = try profiles.create(name: "波浪", target: .huntsmanSignatureUSB, effect: .wave(left: false))
        let portable = try profiles.exportData(for: [night, wave])
        try portable.write(to: directory.appendingPathComponent("lighting-presets.json"))
        let checked = try profiles.inspectImport(portable)
        let recovery = try profiles.previewRecovery()
        guard checked.items.map(\.action) == [.skip, .skip], recovery.profiles.contains(where: { $0.id == night.id })
        else { throw CocoaError(.coderInvalidValue) }
        try workspace.loadProfile(night, at: destination, manager: manager, profiles: profiles)
        guard let preview = workspace.navigationRequest?.preview, preview.destination == destination,
              workspace.navigationRequest?.page == .profiles else { throw CocoaError(.coderInvalidValue) }
        try await validateMenuNavigation(keyboard, workspace: workspace)

        func shot(_ content: some View, _ slug: String, _ scheme: ColorScheme) throws {
            let view = VStack(alignment: .leading, spacing: 0) {
                Label("离线模拟 · 本地预设", systemImage: "testtube.2").font(.caption).foregroundStyle(.orange)
                    .padding(.leading, 28).padding(.top, 16)
                content
            }.background(RazerTheme(scheme: scheme).canvas).tint(RazerTheme(scheme: scheme).accent)
                .environment(\.colorScheme, scheme)
            let appearance = scheme == .dark ? "dark" : "light"
            try renderNative(view, scheme: scheme, at: directory.appendingPathComponent("lighting-\(slug)-\(appearance).png"))
        }

        func page(_ slug: String, _ scheme: ColorScheme) throws {
            let state = DeviceDetailState()
            state.page = .profiles
            state.preview = preview
            try shot(DevicePageContent(device: keyboard, logs: [], state: state, telemetry: nil,
                     dpiManager: manager, profiles: profiles).padding(28).frame(width: 700), slug, scheme)
        }

        for scheme in [ColorScheme.light, .dark] {
            try shot(LocalProfileEditor(profile: nil, initialTarget: .huntsmanSignatureUSB, initialEffect: effect) { _ in }, "draft", scheme)
            try shot(LocalProfileEditor(profile: night) { _ in }, "editor", scheme)
            try shot(LocalProfileEditor(profile: wave) { _ in }, "wave", scheme)
            try shot(LocalProfileImportSheet(profiles: profiles, preview: checked) { _ in }, "import", scheme)
            try shot(JSONExportSheet.profiles(profiles, only: night, simulation: true), "export", scheme)
            try shot(ProfileRecoverySheet(preview: recovery) { }, "recovery", scheme)
            try shot(LocalProfileLibraryView(profiles: profiles, manager: manager, workspace: workspace)
                .frame(width: 700, height: 520), "library", scheme)
            try page("unread", scheme)
        }
        guard await session.operationLog == idle, manager.huntsmanEffectReadouts.isEmpty,
              manager.keyboardBrightnessReadouts.isEmpty else { throw CocoaError(.coderInvalidValue) }
        await manager.refreshProfileReadings(at: destination)
        for scheme in [ColorScheme.light, .dark] { try page("preview", scheme) }
        let expected = idle + ["brightness:\(keyboard.id)", "effect:\(keyboard.id)"]
        guard await session.operationLog == expected else { throw CocoaError(.coderInvalidValue) }
        let review = try await preview.prepare(.effect(effect), in: manager, profiles: profiles)
        guard case .effect(let plan) = review.change, plan.target == effect, await session.operationLog == expected
        else { throw CocoaError(.coderInvalidValue) }
        try await review.confirm(in: manager, profiles: profiles)
        guard let readings = manager.profileReadings(at: destination), readings.effect == effect,
              readings.brightnessPercent == 60, manager.brightnessWriteResults.isEmpty,
              manager.effectWriteResults[keyboard.id]?.outcome == .verified else { throw CocoaError(.coderInvalidValue) }
        try page("effect-verified", .dark)
        let saved = try profiles.saveReadings(readings, name: "已读取灯光", at: destination, manager: manager)
        guard saved.brightnessPercent == 60, saved.effect == effect, !preview.isCurrent(in: manager, profiles: profiles),
              await session.operationLog == expected + ["effect:\(keyboard.id)", "applyEffect:\(keyboard.id)", "effect:\(keyboard.id)"]
        else { throw CocoaError(.coderInvalidValue) }
    }

    @MainActor private func validateDamagedLibrary(_ directory: URL, workspace: AppWorkspace) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("profiles.json")
        let service = ProfileService(storageURL: file)
        let item = try service.create(name: "夜间", target: .reclusaMini65USB, brightnessPercent: 25)
        let original = Data("{".utf8)
        try original.write(to: file, options: .atomic)
        let damaged = ProfileService(storageURL: file)
        guard !damaged.canModify else { throw CocoaError(.coderInvalidValue) }
        let view = VStack(alignment: .leading, spacing: 0) {
            Label("模拟数据", systemImage: "testtube.2").font(.caption).foregroundStyle(.orange)
                .padding(.leading, 28).padding(.top, 14)
            LocalProfileLibraryView(profiles: damaged, manager: session.manager, workspace: workspace)
                .frame(width: 700, height: 410)
        }.background(RazerTheme(scheme: .dark).canvas).environment(\.colorScheme, .dark)
        try renderNative(view, scheme: .dark, at: directory.appendingPathComponent("profile-damaged-dark.png"))
        let preview = try damaged.previewRecovery()
        guard preview.current == .damaged, let saved = try damaged.restore(preview),
              try Data(contentsOf: saved) == original, damaged.profiles.first?.id == item.id,
              damaged.canModify else { throw CocoaError(.coderInvalidValue) }
    }

    @MainActor private func validateQuickControls(in directory: URL) async throws {
        let manager = session.manager
        guard manager.isSimulation else { throw CocoaError(.coderInvalidValue) }
        func pages(_ device: DeviceInfo, _ page: DevicePage, _ slug: String) throws {
            let state = DeviceDetailState()
            state.page = page
            for (name, scheme, width) in [("light", ColorScheme.light, CGFloat(698)), ("dark", .dark, 612)] {
                let view = VStack(alignment: .leading, spacing: 14) {
                    Label("离线模拟", systemImage: "testtube.2").font(.caption).foregroundStyle(.orange)
                    DevicePageContent(device: device, logs: [], state: state,
                        telemetry: manager.mouseReadouts[device.id], polling: manager.pollingReadouts[device.id],
                        charging: manager.chargingReadouts[device.id], dpiManager: manager, profiles: session.profiles)
                }.padding(24).frame(width: width).background(RazerTheme(scheme: scheme).canvas)
                    .environment(\.colorScheme, scheme).tint(RazerTheme(scheme: scheme).accent)
                try renderNative(view, scheme: scheme, at: directory.appendingPathComponent("\(slug)-\(name).png"))
            }
        }
        await session.load(.mixedBrands)
        guard let keyboard = manager.physicalDevices.first(where: { $0.productID == 0x02D8 }),
              let destination = manager.profileDestination(for: keyboard) else { throw CocoaError(.coderInvalidValue) }
        let start = await session.operationLog
        try renderDashboard("mixed", in: directory)
        try pages(keyboard, .overview, "quick-lighting")
        guard await session.operationLog == start else { throw CocoaError(.coderInvalidValue) }
        await manager.readInitialLighting(at: destination)
        try pages(keyboard, .overview, "quick-lighting-read")
        let selection = EffectSelection(.solid(.init(red: 10, green: 200, blue: 250)))
        for (id, tag) in [(1, "color"), (4, "wave")] {
            selection.id = UInt8(id)
            let sample = KeyboardPreview(preview: .init(effect: selection.target, percent: 90))
                .frame(width: 564).environment(\.colorScheme, .dark)
            try renderNative(sample, scheme: .dark, at: directory.appendingPathComponent("preview-\(tag).png"))
        }
        guard await session.operationLog == start + ["brightness:\(keyboard.id)", "effect:\(keyboard.id)"] else {
            throw CocoaError(.coderInvalidValue)
        }
        await session.load(.desktop)
        guard let reclusa = manager.physicalDevices.first(where: { $0.productID == 0x02F5 }) else {
            throw CocoaError(.coderInvalidValue)
        }
        try pages(reclusa, .controls, "reclusa-settings")
        try await validateLiveBrightnessOverview(reclusa)
        await session.load(.mouse)
        guard let mouse = manager.physicalDevices.first, let dpi = manager.mouseReadouts[mouse.id]?.dpi,
              let connection = manager.manualReadConnection(for: mouse) else { throw CocoaError(.coderInvalidValue) }
        let idle = await session.operationLog
        try pages(mouse, .overview, "quick-dpi")
        try pages(mouse, .controls, "performance")
        try renderDashboard("viper", in: directory)
        guard await session.operationLog == idle else { throw CocoaError(.coderInvalidValue) }
        await manager.prepareDPIStageSwitch(for: mouse, connection: connection, baseline: dpi, stage: 2)
        guard let plan = manager.pendingDPIChanges[mouse.id], plan.switchesStage, plan.changedStages.isEmpty,
              await session.operationLog == idle + ["prepare-switch:\(mouse.id)"] else { throw CocoaError(.coderInvalidValue) }
        manager.cancelDPIChange(for: mouse.id, planID: plan.id)
        guard manager.pendingDPIChanges.isEmpty, manager.mouseReadouts[mouse.id]?.dpi == dpi else {
            throw CocoaError(.coderInvalidValue)
        }
        for scenario in [OfflineScenario.unread, .timeout] {
            await session.load(scenario)
            guard let pointer = manager.physicalDevices.first else { throw CocoaError(.coderInvalidValue) }
            try pages(pointer, .controls, "performance-\(scenario.rawValue)")
        }
    }

    // Mount the actual overview. During submission the old reading disappears,
    // but the slider must remain mounted or its onDisappear will cancel the drag.
    @MainActor private func validateLiveBrightnessOverview(_ keyboard: DeviceInfo) async throws {
        let manager = session.manager
        guard manager.isSimulation, keyboard.productID == 0x02F5,
              manager.keyboardBrightnessReadouts[keyboard.id]?.percent != nil else {
            throw CocoaError(.coderInvalidValue)
        }
        let route = DeviceDetailView(device: keyboard, manager: manager, profiles: session.profiles,
                                     workspace: AppWorkspace())
        let host = NSHostingView(rootView: route.frame(width: 730, height: 600))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        defer { window.contentView = nil }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(80))
        manager.setKeyboardBrightness(for: keyboard.id, percent: 42)
        manager.setKeyboardBrightness(for: keyboard.id, percent: 55)
        for _ in 0..<80 where manager.isDeviceBusy(keyboard.id) {
            try await Task.sleep(for: .milliseconds(20))
            host.layoutSubtreeIfNeeded()
        }
        guard manager.keyboardBrightnessReadouts[keyboard.id]?.percent == 55,
              manager.brightnessWriteResults[keyboard.id]?.outcome == .verified,
              manager.liveBrightnessTargets[keyboard.id] == nil else { throw CocoaError(.coderInvalidValue) }
    }

    @MainActor private func validateBatteryDashboard(in directory: URL) async throws {
        let manager = session.manager
        await session.load(.desktop)
        guard let keyboard = manager.physicalDevices.first(where: { $0.productID == 0x02F5 }) else {
            throw CocoaError(.coderInvalidValue)
        }
        for (name, scheme) in [("light", ColorScheme.light), ("dark", .dark)] {
            try renderOverview(keyboard, scheme: scheme, at: directory.appendingPathComponent("reclusa-overview-\(name).png"))
        }

        // Start a fresh synthetic connection with no previously loaded readings.
        session.disconnect()
        session.reconnect()
        let devices = manager.physicalDevices
        guard devices.count == 2, devices.allSatisfy({ manager.batterySummary(for: $0) == nil }) else {
            throw CocoaError(.coderInvalidValue)
        }
        try renderDashboard("unread", in: directory)
        guard let result = await manager.refreshBatteries(manager.batteryBatchPlan),
              result.updated == 2, result.failed == 0, result.skipped == 0,
              devices == manager.physicalDevices,
              devices.allSatisfy({ manager.cardSummary(for: $0).batteryPercent != nil }) else {
            throw CocoaError(.coderInvalidValue)
        }
        try renderDashboard("refreshed", in: directory)
        guard let failure = await session.simulateBatteryTimeouts(), failure.failed == 2,
              devices.allSatisfy({ manager.cardSummary(for: $0).battery?.failureKind == .timeout &&
                  manager.batterySummary(for: $0) == nil }) else { throw CocoaError(.coderInvalidValue) }
        try renderDashboard("timeout", in: directory)
    }

    @MainActor private func renderDashboard(_ state: String, in directory: URL) throws {
        for (name, scheme) in [("light", ColorScheme.light), ("dark", .dark)] {
            let view = VStack(alignment: .leading, spacing: 0) {
                Label("模拟数据", systemImage: "testtube.2").font(.caption).foregroundStyle(.orange)
                    .padding(.leading, 28).padding(.top, 14)
                DeviceDashboardView(manager: session.manager, workspace: AppWorkspace())
                    .frame(width: 752, height: 475)
            }.background(RazerTheme(scheme: scheme).canvas).environment(\.colorScheme, scheme)
            try renderNative(view, scheme: scheme, at: directory.appendingPathComponent("dashboard-\(state)-\(name).png"))
        }
    }

    @MainActor private func renderOverview(_ device: DeviceInfo, scheme: ColorScheme, at url: URL) throws {
        let view = VStack(alignment: .leading, spacing: 14) {
            Label("模拟数据", systemImage: "testtube.2").font(.caption).foregroundStyle(.orange)
            DevicePageContent(device: device, logs: [], state: DeviceDetailState(),
                telemetry: session.manager.mouseReadouts[device.id], polling: session.manager.pollingReadouts[device.id],
                charging: session.manager.chargingReadouts[device.id], dpiManager: session.manager, profiles: session.profiles)
        }.padding(28).frame(width: 704).background(RazerTheme(scheme: scheme).canvas).environment(\.colorScheme, scheme)
        try renderNative(view, scheme: scheme, at: url)
    }

    // ImageRenderer draws a placeholder for AppKit-backed buttons and links.
    // Capture only this isolated view hierarchy, never the desktop.
    @MainActor private func renderNative<Content: View>(_ content: Content, scheme: ColorScheme, at url: URL) throws {
        let host = NSHostingView(rootView: content)
        host.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { throw CocoaError(.coderInvalidValue) }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        guard let data = bitmap.representation(using: .png, properties: [:]) else { throw CocoaError(.coderInvalidValue) }
        try data.write(to: url)
    }

    @MainActor private func render<Content: View>(_ content: Content, at url: URL) throws {
        let renderer = ImageRenderer(content: content)
        renderer.scale = 2
        guard let image = renderer.cgImage else { throw CocoaError(.coderInvalidValue) }
        let bitmap = NSBitmapImageRep(cgImage: image)
        guard let data = bitmap.representation(using: .png, properties: [:]) else { throw CocoaError(.coderInvalidValue) }
        try data.write(to: url)
    }
}
#endif
