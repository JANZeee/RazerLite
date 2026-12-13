# RazerLite 0.23.0 · 键鼠快捷控制

2026-12-14 · 构建 39 · 本地测试版

## 常用操作

- **全部设备**　点击卡片直达性能、按键、灯光或档案，入口按设备能力显示。电量保留时间、来源和重试。菜单栏也能直达支持的功能，展开菜单不会查询硬件。
- **Viper V4 Pro**　匹配 `1532:00E6` 接收器后，可在总览读取 DPI，点选已有档位并核对整张表。进入「性能」可调整当前档或展开所有档位。勾选「联动 X/Y」只需输入一次。侧键页只提供试读，未开放重映射。
- **Reclusa Mini 65%**　匹配 `1532:02F5` 接收器后，在总览或「灯光」调亮度。沿用拖动即应用，可能保存到设备。连续拖动合并请求，核对最终读数时保持滑块可见。
- **回报率**　Viper 和 Reclusa 读取成功后显示各自可选的频率。点选后核对设备原值并等待确认。高亮反映设备报告的配置值，实际输入频率需另测。
- **Huntsman Signature Edition**　匹配 `1532:02D8` 有线接口后，在「灯光」点「读取灯光」。首次先查亮度，再查灯效。失败、断连或离开页面后停止后续查询。已有读数时，可分别刷新。提供七个常用颜色和系统取色器。常亮、呼吸、光谱和波浪用静态示意图预览，按设备返回的支持情况开放。修改预览不发送设置，亮度与灯效仍分别确认。

## 验证边界

- 沿用已有协议和适配条件，未新增厂商指令、后台查询或动画计时器。支持情况仍取决于连接方式、接口和版本，单凭型号或 VID/PID 无法判断。
- DPI 快捷换档与回报率复核绑定当前设备、连接、读数和确认单。60 秒过期。同型号另一台设备、睡眠前的点击或旧确认不能替代当前确认。取消或过期不会提交。实际提交后必须读回，未核实的结果不会高亮为成功。
- 以前的真机记录覆盖 Viper 第三档数值写入、Reclusa 调光以及 Huntsman 亮度和灯效读取。仍待实机验收的有主动换档、两款设备的回报率修改、Huntsman 灯光写入和这版的交互。此版未扩大对其他品牌的控制范围。
- 仅用模拟服务验证设置流程。离线测试挂载了真实 SwiftUI 详情视图，向模拟 Reclusa 连续提交 42% 和 55%，核对最终读回和待处理状态。另核对首屏不触发 Huntsman 查询、合并读取次序、换档检查与取消。原生菜单点击、鼠标拖动和实际灯光效果仍需实测。

## 复测

在仓库根目录运行。场景版的设备和档案独立，适合无外设时体验操作。场景验收会将浅色、深色及不同宽度的截图写入新目录。

```sh
./scripts/test.sh
./scripts/build-scenarios.sh
out="$(mktemp -d "$PWD/build/quick-check-XXXXXX")"
"$(realpath build/RazerLite-Scenarios.app)/Contents/MacOS/RazerLite" --validate-capabilities-dir "$out"
cat "$out/success.txt"
./scripts/build-app.sh release
python3 scripts/test-probe.py
python3 scripts/test-install.py
node --test tools/webhid/descriptor.test.js
./build/razerlite-probe --include-inputs
xcrun swift scripts/measure-profiles.swift --lighting --process-only --seconds 30
```

用 `open build/RazerLite-Scenarios.app` 打开模拟版。要运行本地构建，先退出其他版本，再用 `open build/RazerLite.app`。若设备页没有预期控件，先查「信息」的接口和匹配条件。接收器存在但设备未应答时，先唤醒设备再手动重试。遇到设置结果未知时，先单独读取当前值，不重复提交。

## 本轮结果

| 项目 | 结果 |
| --- | --- |
| Swift | 82 个套件，527 项通过，含同型号隔离、过期确认、重复点击、亮度查询中取消和失败后的单独刷新 |
| 界面 | 使用离线服务生成 104 张 SwiftUI 截图，抽查深浅配色、窄窗口、无读数、超时、混合品牌和预览 |
| 辅助工具 | 51 项探针参数拒绝、2 项被动发现、13 项隔离安装测试和 8 项独立 WebHID 测试均通过 |
| 本机发现 | Release 探针返回 0 个匹配接口。没有发送真实设备的 Feature Report 查询或设置 |
| 构建 | macOS 27.3、arm64、Swift 6.4。CLT 提示部分链接搜索路径不存在，测试框架最低系统高于部署目标 macOS 13。未在旧系统或 Intel 机器上验证 |

使用 6 条隔离预设，对本地 Release 副本做 30 秒进程采样。平均 CPU 为单个核心的 0.0068%，物理内存占用中位数为 47.64 MiB。只测此进程，不保证窗口可见，未测启动时间、菜单栏单独运行或连接外设后的负载。

本地包 `build/RazerLite-0.23.0-macOS-arm64.zip`，2,749,826 字节。使用 ad hoc 签名，打包前和解压后均通过严格签名校验，两份主程序逐字节相同。未做 Developer ID 签名或公证，未覆盖已安装版本。

SHA-256 为 `409c1922ce123bef40caa50894a93b605740281bd769dabbb678fdc4cdbfab6a`。
