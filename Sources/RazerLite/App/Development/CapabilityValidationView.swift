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
                for scenario in [OfflineScenario.unread, .keyboard, .bluetooth, .partial, .retryFailed, .timeout, .empty, .mixedBrands] {
                    await session.load(scenario)
                    try session.manager.snapshotData().write(to: directory.appendingPathComponent("\(scenario.rawValue).json"))
                    for (name, scheme) in [("light", ColorScheme.light), ("dark", .dark)] {
                        if scenario == .mixedBrands {
                            for device in session.manager.devices {
                                try renderOverview(device, scheme: scheme, at: directory.appendingPathComponent("mixed-\(device.kind.rawValue)-\(name).png"))
                            }
                            continue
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
                        for (name, scheme) in [("light", ColorScheme.light), ("dark", .dark)] {
                            try renderOverview(keyboard, scheme: scheme, at: directory.appendingPathComponent("mixed-keyboard-read-\(name).png"))
                        }
                    }
                }
                try await validateBatteryDashboard(in: directory)
                try Data("Capability content and the two-device battery dashboard rendered with synthetic services only. Connection-check JSON is included. Native scrolling, disclosure, toolbar, menu and export interactions require separate verification.\n".utf8)
                    .write(to: directory.appendingPathComponent("success.txt"))
            } catch {
                try? Data(error.localizedDescription.utf8).write(to: directory.appendingPathComponent("error.txt"))
            }
            session.manager.stop()
            NSApp.terminate(nil)
        }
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
                dpiManager: session.manager, profiles: session.profiles)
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
