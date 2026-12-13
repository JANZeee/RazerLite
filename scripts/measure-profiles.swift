// Developer-only Release measurement. Run from the repository root after build-app.sh release.
// The original application, preferences and profile library are never edited.
// Example: xcrun swift scripts/measure-profiles.swift --also-hidden --cycles 5 --seconds 6
// Cycles sample the same instance and only unhide its existing window, never close/relaunch it.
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

struct Options {
    var processOnly = false
    var hidden = false
    var lighting = false
    var cycles = 1
    var seconds = 30

    init() throws {
        var args = CommandLine.arguments.dropFirst().makeIterator()
        while let flag = args.next() {
            switch flag {
            case "--process-only": processOnly = true
            case "--also-hidden": hidden = true
            case "--lighting": lighting = true
            case "--cycles":
                guard let arg = args.next(), let n = Int(arg), (1...20).contains(n) else { throw CocoaError(.coderInvalidValue) }
                cycles = n
            case "--seconds":
                guard let arg = args.next(), let n = Int(arg), (1...300).contains(n) else { throw CocoaError(.coderInvalidValue) }
                seconds = n
            default: throw CocoaError(.coderInvalidValue)
            }
        }
        guard !processOnly || !hidden, cycles == 1 || hidden else { throw CocoaError(.coderInvalidValue) }
    }
}

@MainActor func measure() async throws {
    let options = try Options()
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
    var testProfiles = profiles
    if options.lighting {
        let sample = root.appendingPathComponent("docs/examples/Huntsman-Lighting.json")
        guard let presets = try JSONSerialization.jsonObject(with: Data(contentsOf: sample)) as? [String: Any],
              presets["schemaVersion"] as? Int == 3,
              let rows = presets["profiles"] as? [[String: Any]], rows.count == 4 else {
            throw CocoaError(.coderInvalidValue)
        }
        testProfiles.append(contentsOf: rows)
    }
    let fixture = try JSONSerialization.data(withJSONObject: [
        "schemaVersion": options.lighting ? 3 : 2, "profiles": testProfiles
    ])
    print("Isolated profiles: \(testProfiles.count), lighting: \(options.lighting).")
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
    // An explicit, separately named sample is useful when window metadata is
    // unavailable. Never infer window visibility or startup time from this run.
    if options.processOnly {
        try await Task.sleep(for: .seconds(10))
        func verifyCopy() throws {
            guard isAlive(pid), try Data(contentsOf: file) == fixture else { throw CocoaError(.userCancelled) }
        }
        try verifyCopy()
        let output = build.appendingPathComponent("profile-process-\(pid).json")
        print("Process only. No window visibility check or startup measurement.")
        try run("/usr/bin/env", ["python3", "scripts/measure-native.py", String(pid),
                                 "--seconds", String(options.seconds), "--output", output.path])
        try verifyCopy()
        print("Samples: \(output.path)")
        return
    }
    while !hasMainWindow(pid) {
        guard isAlive(pid) else { throw CocoaError(.executableLoad) }
        guard ProcessInfo.processInfo.systemUptime - start < 10 else {
            print("No visible main window in 10 s. Discarding this run. Check the desktop state or use --process-only.")
            throw CocoaError(.executableLoad)
        }
        try await Task.sleep(for: .milliseconds(20))
    }
    let elapsed = ProcessInfo.processInfo.systemUptime - start
    print("Window on screen after \(elapsed) s.")
    var identity: NSArray?
    var medians: [String: [Double]] = [:]
    for cycle in 1...options.cycles {
        for visible in options.hidden ? [true, false] : [true] {
            let state = visible ? "window" : "hidden"
            let suffix = cycle == 1 ? "" : "-cycle\(cycle)"
            let output = build.appendingPathComponent("profile-\(state)-\(pid)\(suffix).json")
            guard isAlive(pid) else { throw CocoaError(.userCancelled) }
            if !visible || cycle > 1 {
                let sent = visible ? process.activate(options: [.activateAllWindows]) : process.hide()
                // NSRunningApplication state can lag in a script. Check the actual
                // window list after settling, even if the request reports false.
                print("Request visibility \(visible) returned \(sent).")
            }
            try await Task.sleep(for: .seconds(5))
            func verifyState(_ phase: String) throws {
                let alive = isAlive(pid)
                let present = hasMainWindow(pid, visible: false)
                let onScreen = hasMainWindow(pid)
                let unchanged = (try? Data(contentsOf: file)) == fixture
                guard alive, present, onScreen == visible, unchanged else {
                    print("Discard cycle \(cycle) \(state), \(phase) sampling. Alive \(alive), " +
                          "window present \(present), on screen \(onScreen), profiles unchanged \(unchanged).")
                    throw CocoaError(.userCancelled)
                }
            }
            try verifyState("before")
            try run("/usr/bin/env", ["python3", "scripts/measure-native.py", String(pid),
                                     "--seconds", String(options.seconds), "--output", output.path])
            try verifyState("after")
            guard let result = try JSONSerialization.jsonObject(with: Data(contentsOf: output)) as? [String: Any],
                  let processKey = result["identity"] as? NSArray,
                  identity == nil || identity == processKey,
                  let median = result["physicalFootprintBytesMedian"] as? Double else {
                throw CocoaError(.coderInvalidValue)
            }
            identity = processKey
            medians[state, default: []].append(median)
            print("Cycle \(cycle), \(state), \(median / 1_048_576) MiB median. Samples: \(output.path)")
        }
    }
    for state in ["window", "hidden"] {
        guard let values = medians[state], let first = values.first, let last = values.last, values.count > 1 else { continue }
        print("\(state) medians (MiB): \(values.map { $0 / 1_048_576 }). First to last: \((last - first) / 1_048_576) MiB.")
    }
}

do { try await measure() }
catch {
    fputs("Profile measurement failed: \(error)\n", stderr)
    exit(1)
}
