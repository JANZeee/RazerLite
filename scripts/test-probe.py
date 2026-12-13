#!/usr/bin/env python3
"""Check the built CLI without requesting any device reports or settings."""
import json
from pathlib import Path
import subprocess
import sys

probe = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).resolve().parent.parent / "build/razerlite-probe"


def run(*arguments):
    return subprocess.run([str(probe.resolve()), *arguments], capture_output=True, text=True, timeout=10)


def is_razer(item):
    return item.get("vendorID") == 0x1532 or (
        item.get("vendorID") == 0x068E and item.get("transport") in ("Bluetooth", "Bluetooth LE", "BluetoothLowEnergy", "Bluetooth Low Energy"))


help_result = run("--help")
assert help_result.returncode == 0 and all(option in help_result.stdout for option in (
    "--read-battery", "--read-batteries", "--read-dpi", "--read-keyboard-brightness",
    "--read-huntsman-brightness", "--read-huntsman-effect", "--read-viper-buttons", "--check-bluetooth")), "Rebuild the probe first"
missing_dpi = ["--read-dpi", "--device-id", "razerlite-test-nonexistent-device"]
cases = [
    (["--read-huntsman-effect", "--read-viper-buttons"], "一次选择一个读取后端", False),
    (["--read-huntsman-effect", "--watch", "1"], "读取选项与 --watch 不能组合", False),
    (["--read-viper-buttons", "--include-inputs"], "指定型号读取不能", False),
    (["--read-huntsman-effect", "--device-id", "razerlite-test-missing"], "1532:02D8", True),
    (["--read-viper-buttons", "--device-id", "razerlite-test-missing"], "1532:00E6", True),
    (["--read-batteries", "--watch", "1"], "读取选项与 --watch 不能组合", False),
    (["--read-batteries", "--all"], "不能与 --device-id 或 --all", False),
    (["--read-batteries", "--device-id", "missing"], "不能与 --device-id 或 --all", False),
    (["--read-batteries", "--read-battery"], "一次选择一个读取后端", False),
    (["--include-inputs", "--all"], "不能组合", False),
    (["--include-inputs", "--read-system-battery", "--device-id", "razerlite-test-nonexistent-device"], "未找到唯一", True),
    (["--read-keyboard-brightness", "--read-mouse"], "一次选择一个读取后端", False),
    (["--read-keyboard-brightness", "--watch", "1"], "读取选项与 --watch 不能组合", False),
    (["--read-keyboard-brightness", "--device-id", "razerlite-test-nonexistent-device"], "未找到唯一", True),
    (["--read-huntsman-brightness", "--read-keyboard-brightness"], "一次选择一个读取后端", False),
    (["--read-huntsman-brightness", "--watch", "1"], "读取选项与 --watch 不能组合", False),
    (["--read-huntsman-brightness", "--device-id", "razerlite-test-nonexistent-device"], "1532:02D8", True),
    (["--read-battery", "--read-mouse"], "一次选择一个读取后端", False),
    (["--read-battery", "--read-charging"], "一次选择一个读取后端", False),
    (["--read-battery", "--watch", "1"], "读取选项与 --watch 不能组合", False),
    (["--device-id", "missing"], "--device-id 仅用于读取选项", False),
    (["--read-battery", "--device-id", "razerlite-test-nonexistent-device"], "未找到唯一", True),
    (missing_dpi, "1532:00E6", True),
    (missing_dpi + ["--watch", "1"], "读取选项与 --watch 不能组合", False),
    (missing_dpi + ["--read-dpi"], "--read-dpi 不能重复", False),
    (missing_dpi + ["--device-id", "another-missing-device"], "--device-id 不能重复", False),
    (missing_dpi + ["--help"], "--help 需要单独使用", False),
    (["--read-dpi", "--device-id", "  "], "--device-id 需要枚举结果", False),
    (["--read-dpi", "--device-id", "--read-battery"], "--device-id 需要枚举结果", False),
]
cases.extend((missing_dpi + [option], "一次选择一个读取后端", False) for option in (
    "--read-mouse", "--read-battery", "--read-batteries", "--read-system-battery", "--read-polling-rate",
    "--read-charging", "--read-keyboard-battery", "--read-keyboard-charging", "--read-keyboard-brightness",
    "--read-huntsman-brightness", "--read-viper-buttons", "--read-huntsman-effect"))
cases.extend((["--check-bluetooth", *other], "仅可与 --include-inputs 组合", False)
             for other in (["--watch", "1"], ["--all"], ["--device-id", "none"], ["--read-batteries"],
                           ["--read-battery"], ["--read-system-battery"], ["--read-dpi"], ["--read-keyboard-brightness"],
                           ["--read-huntsman-effect"], ["--read-viper-buttons"]))
for arguments, expected_error, discovery_allowed in cases:
    result = run(*arguments)
    assert result.returncode == 1 and not result.stdout and expected_error in result.stderr, (arguments, result)
    if not discovery_allowed:
        assert "discoveryReady=" not in result.stderr, arguments
    print("PASS rejection:", " ".join(arguments))

result = run()
assert result.returncode == 0, result.stderr
snapshot = json.loads(result.stdout)
assert snapshot["mode"] == "discovery-only; no feature queries requested"
assert all(is_razer(item) for device in snapshot["devices"] for item in device["interfaces"])
assert not snapshot.get("effectWriteResults")
assert not snapshot.get("huntsmanEffectReadouts") and not snapshot.get("viperSideButtonReadouts")
assert not snapshot.get("batteryReadouts") and not snapshot.get("mouseReadouts") and not snapshot.get("keyboardBrightnessReadouts")
print("PASS help and default passive discovery")

expanded = run("--include-inputs")
assert expanded.returncode == 0, expanded.stderr
devices = json.loads(expanded.stdout)
assert devices["mode"] == "discovery-only; no feature queries requested"
for device in devices["devices"]:
    interfaces = device["interfaces"]
    if any(not is_razer(item) for item in interfaces):
        routes = devices["adapterAssessments"][device["id"]]["capabilities"]
        assert {c["id"] for c in routes if c["routeAvailable"]} <= {"discovery", "battery"}
        assert all(not item.get("isBuiltIn") and not item["isVirtual"] for item in interfaces)
print("PASS expanded passive discovery")
