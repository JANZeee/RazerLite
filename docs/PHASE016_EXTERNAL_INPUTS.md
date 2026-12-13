# 0.16.0 · 跨品牌键鼠发现与灯光快捷键

2026-12-13 · 构建 29 · macOS 27.3 arm64 · Apple Swift 6.4

## 日常使用

- 在「设置 → 通用」开启「显示其他品牌的外接键鼠」。开关默认关闭，随本机设置保存，切换时重新订阅匹配事件。保持连接且接口未变的雷蛇设备继续使用原来的会话。关闭开关后，隐藏设备的电量读数失效。
- 其他品牌 USB 键鼠可查看设备名称、制造商、VID/PID、连接方式和匹配接口。蓝牙键鼠可以从主页、设备页或菜单栏按需尝试获取[系统电量](SYSTEM_BATTERY.md)。macOS 可能不提供电量，系统缓存也可能滞后。当前不支持其他品牌的私有设置。
- [Huntsman Signature Edition](OBSERVED_MODELS.md) 的卡片可直接打开硬件灯光快捷键。所有操作由用户在键盘上完成。原生应用尚未读写此型号的亮度或 RGB。
- [独立 WebHID 核对页](../tools/webhid/README.md)供开发人员比对接口，未打包进应用。它只读取用户在浏览器中选择的设备的可见描述符，没有设备打开、输入监听或报文发送代码。授权可能由浏览器保留。

## 匹配和隐私

雷蛇仍走既有 VID 匹配。启用扩展范围时，IOHIDManager 额外匹配通用桌面页的鼠标和键盘用途。每次刷新和插拔复用相同过滤规则。其他品牌须有有效 VID/PID 和键鼠用途，排除标成内置或已识别为虚拟的接口。USB 要求找到真实 USB 祖先，仅展示匹配的键鼠接口。复合接收器可能只有一个条目，也可能无法区分具体类型。带有键鼠用途的复合设备也可能出现，系统缺少元数据时不能保证识别准确。

蓝牙接受 Bluetooth、BluetoothLowEnergy、Bluetooth Low Energy 和 Bluetooth LE。即使共享一个 USB 蓝牙适配器，也按注册表节点分开管理。对于同一台设备的不同蓝牙节点，宁可分开显示也不按名称合并。USB 组保留传输属性缺失的同源接口，避免遗漏身份冲突。

其他品牌的蓝牙清单仅开放系统电量。不得根据相似的名称、PID 或报文长度复用雷蛇控制器。启用开关不会读取键鼠输入或启动定时任务。插拔和系统电量日志使用标识而非个性化产品名。手动导出诊断包含已显示的设备名和制造商，分享前应检查。

## 复验

```sh
./scripts/test.sh
./scripts/build-scenarios.sh
open build/RazerLite-Scenarios.app --args --scenario mixedBrands
./scripts/build-app.sh release
python3 scripts/test-probe.py
python3 scripts/test-install.py
./build/razerlite-probe --include-inputs
node --test tools/webhid/descriptor.test.js
```

- Swift Testing 326 项、54 个套件通过。包括同名不同 VID、相同 PID、混合 USB 身份、单个蓝牙适配器下的多个外设、隐藏设备后读数清理、系统电量身份核对和离线重连。
- Debug 离线应用与 Release 构建、临时签名校验、13 项隔离安装测试、10 项 CLI 拒绝路径和两种被动枚举检查通过。CLT 仍提示若干开发目录缺失，Swift Testing 运行时要求 macOS 14 或更新版本。未验证 macOS 13 与 Intel。
- 浅色和深色离线详情页用原生视图渲染复查。模拟蓝牙鼠标的 64% 仅供布局测试。开发用 WebHID 页面通过 8 项 Node.js 测试，Chrome 验证本地加载与模拟结果。未授予浏览器真实设备权限。
- 本机 Release 探针默认及扩展模式均枚举到 Reclusa Mini 65% 的 4 个接口、Viper V4 Pro 的 5 个接口及 1 个雷蛇虚拟接口。全量模式另有内置接口及非键鼠设备，未混入扩展范围。这次没有符合条件的其他品牌实物键鼠。未发送设备控制报文。
- 临时程序链接本次 Release 核心库，在主线程启动 DeviceManager，连续切换 12 次发现范围，每次间隔 120 毫秒。相同雷蛇会话保留，无额外电量或鼠标状态查询。随后保留扩展范围，使用 `scripts/measure-native.py` 采样 20 秒。该次核心测试进程的平均 CPU 约为单核的 0.0015%，物理内存中位数约 3.7 MiB。该进程不含 SwiftUI 窗口和菜单栏，不用于估算整机应用资源或判定性能提升。完整应用的测量方法见[性能测试](PERFORMANCE.md)。

仍待验收的项目包括其他品牌 USB 和蓝牙实物、真实插拔和睡眠唤醒、设置窗口中的开关操作、全应用长时资源，以及 Huntsman 快捷键在不同模式下的表现。应用保留本地临时签名，未公证。
