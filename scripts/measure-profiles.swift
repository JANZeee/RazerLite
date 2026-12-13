// Developer-only Release measurement. Run from the repository root after build-app.sh release.
// The original application, preferences and profile library are never edited.
import AppKit
import Foundation

func run(_ tool: String, _ arguments: [String]) throws {
    let child = Process()
    child.executableURL = URL(fileURLWithPath: tool)
    child.arguments = arguments
    try child.run()
    child.waitUntilExit()
    guard child.terminationStatus == 0 else { throw CocoaError(.executableRuntimeMismatch) }
}

// Read only window metadata. Do not capture any screen content or window titles.
func hasMainWindow(_ pid: pid_t, visible: Bool = true) -> Bool {
    let options: CGWindowListOption = visible ? [.optionOnScreenOnly, .excludeDesktopElements] : [.excludeDesktopElements]
    let windows = CGWindowListCopyWindowInfo(options, kCGNullWindowID)
        as? [[String: Any]] ?? []
    return windows.contains { window in
        guard window[kCGWindowOwnerPID as String] as? Int32 == pid,
              window[kCGWindowLayer as String] as? Int == 0,
              let bounds = window[kCGWindowBounds as String] as? [String: NSNumber] else { return false }
        return (bounds["Width"]?.doubleValue ?? 0) >= 800 && (bounds["Height"]?.doubleValue ?? 0) >= 460
    }
}

// A command-line process doesn't always receive NSWorkspace update events.
// Signal zero only checks process existence. Never signal any process to force a quit.
func isAlive(_ pid: pid_t) -> Bool { kill(pid, 0) == 0 || errno != ESRCH }

@MainActor func stopCopy(_ process: NSRunningApplication) {
    guard isAlive(process.processIdentifier) else { return }
    process.terminate()
    let until = Date().addingTimeInterval(3)
    while isAlive(process.processIdentifier) && Date() < until {
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
    }
}

@MainActor func measure() async throws {
    let fm = FileManager.default
    let root = URL(fileURLWithPath: fm.currentDirectoryPath)
    let build = root.appendingPathComponent("build")
    let source = build.appendingPathComponent("RazerLite.app").resolvingSymlinksInPath()
    let id = "local.RazerLite.Metrics.p" + UUID().uuidString
    let home = source.deletingLastPathComponent().appendingPathComponent(id)
    let app = home.appendingPathComponent("RazerLite.app")
    let storage = home.appendingPathComponent("Library/Application Support/RazerLite")
    let file = storage.appendingPathComponent("profiles.json")
    guard let info = Bundle(url: source)?.infoDictionary,
          info["CFBundleIdentifier"] as? String == "local.RazerLite",
          info["RazerLiteBuildConfiguration"] as? String == "release" else {
        throw CocoaError(.executableLoad)
    }
    try run("/usr/bin/codesign", ["--verify", "--strict", source.path])
    try fm.createDirectory(at: storage, withIntermediateDirectories: true)
    var mayRemove = true
    defer {
        UserDefaults.standard.removePersistentDomain(forName: id)
        if mayRemove { try? fm.removeItem(at: home) }
        else { print("Kept running copy at \(home.path)") }
    }
    try run("/usr/bin/ditto", ["--norsrc", "--noextattr", source.path, app.path])
    try run("/usr/bin/plutil", ["-replace", "CFBundleIdentifier", "-string", id,
                                app.appendingPathComponent("Contents/Info.plist").path])
    try run("/usr/bin/codesign", ["--force", "--sign", "-", "--options", "runtime", app.path])
    try run("/usr/bin/codesign", ["--verify", "--strict", app.path])

    let profiles: [[String: Any]] = [true, false].map { mouse in
        let target: [String: Any] = ["kind": mouse ? "viper-v4-pro-dpi" : "reclusa-mini-65-usb",
            "vendorID": 0x1532, "productID": mouse ? 0x00E6 : 0x02F5, "transport": "USB"]
        var value: [String: Any] = ["id": UUID().uuidString, "target": target, "name": mouse ? "测试 · 游戏" : "测试 · 夜间",
            "createdAt": "2026-01-01T00:00:00Z", "updatedAt": "2026-01-01T00:00:00Z", "pollingHertz": 1000]
        if mouse { value["x"] = 1600; value["y"] = 1600 }
        else { value["brightnessPercent"] = 25 }
        return value
    }
    let fixture = try JSONSerialization.data(withJSONObject: ["schemaVersion": 2, "profiles": profiles])
    try fixture.write(to: file)
    let launch = NSWorkspace.OpenConfiguration()
    launch.createsNewApplicationInstance = true
    launch.addsToRecentItems = false
    launch.activates = true
    launch.environment = ["HOME": home.path, "CFFIXED_USER_HOME": home.path]
    launch.arguments = ["-ui.section", "profiles", "-battery.automaticRefresh", "NO",
                        "-battery.alerts", "NO", "-discovery.otherInputs", "NO"]
    let start = ProcessInfo.processInfo.systemUptime
    let process = try await NSWorkspace.shared.openApplication(at: app, configuration: launch)
    mayRemove = false
    guard process.bundleIdentifier == id, process.processIdentifier > 0,
          process.bundleURL?.resolvingSymlinksInPath().path == app.resolvingSymlinksInPath().path else {
        throw CocoaError(.executableLoad)
    }
    defer {
        stopCopy(process)
        mayRemove = !isAlive(process.processIdentifier)
    }
    let pid = process.processIdentifier
    while !hasMainWindow(pid) {
        guard isAlive(pid), ProcessInfo.processInfo.systemUptime - start < 10 else {
            throw CocoaError(.executableLoad)
        }
        try await Task.sleep(for: .milliseconds(20))
    }
    let elapsed = ProcessInfo.processInfo.systemUptime - start
    try await Task.sleep(for: .seconds(5))
    guard isAlive(pid), hasMainWindow(pid) else { throw CocoaError(.userCancelled) }
    let output = build.appendingPathComponent("profile-window-\(pid).json")
    try run("/usr/bin/env", ["python3", "scripts/measure-native.py", String(pid),
                             "--seconds", "30", "--output", output.path])
    guard isAlive(pid), hasMainWindow(pid), try Data(contentsOf: file) == fixture else {
        throw CocoaError(.userCancelled)
    }
    print("Window on screen after \(elapsed) s. Samples: \(output.path)")
    if CommandLine.arguments.contains("--also-hidden") {
        let sent = process.hide()
        try await Task.sleep(for: .seconds(5))
        guard isAlive(pid), hasMainWindow(pid, visible: false), !hasMainWindow(pid) else {
            print("Could not confirm that the window is off screen (hide returned \(sent)). No hidden sample.")
            throw CocoaError(.userCancelled)
        }
        let hidden = build.appendingPathComponent("profile-hidden-\(pid).json")
        try run("/usr/bin/env", ["python3", "scripts/measure-native.py", String(pid),
                                 "--seconds", "30", "--output", hidden.path])
        guard isAlive(pid), hasMainWindow(pid, visible: false), !hasMainWindow(pid),
              try Data(contentsOf: file) == fixture else { throw CocoaError(.userCancelled) }
        print("Window off screen after hide request, not closed. Samples: \(hidden.path)")
    }
}

do { try await measure() }
catch {
    fputs("Profile measurement failed: \(error)\n", stderr)
    exit(1)
}
