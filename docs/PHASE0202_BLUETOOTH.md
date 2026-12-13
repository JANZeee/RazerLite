# RazerLite 0.20.2 · 查找蓝牙键鼠

2026-12-13，macOS 27.3（26C5056a），Apple Silicon，Swift 6.4，构建 36。

## 使用

在工具栏或空设备页打开「检查连接」，点击「查找蓝牙键鼠」。打开面板本身只显示已有信息。查找时会刷新当前列表，再用一次临时 HID 枚举和一份 macOS 蓝牙快照核对各品牌的蓝牙键鼠。结果按接口或尚未匹配的记录列出，行数可能多于实际设备数。

| 结果 | 含义和下一步 |
| --- | --- |
| 已列出 | 当前列表有这个接口。可从设备页手动读取系统电量 |
| 已隐藏 | 该接口符合其他品牌键鼠的显示条件。点击「显示其他品牌的外接键鼠」后，设置中的 USB 和蓝牙键鼠开关一并开启 |
| 已连接但未核对到 HID 接口 | 系统快照把它列为已连接的鼠标或键盘。唤醒外设，核对系统蓝牙连接后重试。单条系统记录不会创建可操作设备 |
| 身份不完整或有冲突 | 系统可能分别列出同一外设的多条记录。应用不按名称或型号猜测关联，独立的 HID 节点仍可使用本节点有效的电量属性 |
| 未找到可识别记录 | 系统没有发布可用的蓝牙键鼠接口或可识别的已连接记录。可能缺少类型信息，不能据此断定设备已关机 |
| 快照获取失败 | 保留可确认的 HID 信息并显示错误，稍后可重新查找 |

查找不会改变发现范围。启用扩展范围需要用户单独点击。结果附带检查时间，重新刷新设备、切换显示范围、可见设备变化或关闭窗口时清除。当前范围外的设备不会被持续监听，需要时请重新查找。结果不包含电量，电量来自设备页的独立读取。

## 实现范围

- [HID 订阅](../Sources/RazerLiteCore/Services/HotplugMonitor/HIDDiscovery.swift)使用 Apple [IOHIDManager 匹配接口](https://developer.apple.com/documentation/iokit/1438371-iohidmanagersetdevicematching) 和本机 SDK 的 IOHIDKeys.h。勾选其他品牌时，除键鼠用途外，也订阅四种已识别的蓝牙传输属性，再过滤非键鼠、内置和已识别的虚拟设备。其他品牌的蓝牙 HID 在 VID 或 PID 缺失或为零时，须具有有效地址和键鼠用途才能显示。USB 仍要求有效 VID/PID 和 USB 祖先。
- [对照服务](../Sources/RazerLiteCore/Services/HotplugMonitor/BluetoothInputCheck.swift)仅按需读取已发布属性，前后比较蓝牙 HID 清单。只把系统快照中已连接且类型明确为 Mouse 或 Keyboard 的未匹配条目作为单独线索。名称、已配对但未连接的记录、产品名中的关键词均不用于识别。字段来自本机观察，系统格式、语言或设备类型值不同可能造成遗漏。
- [连接身份](../Sources/RazerLiteCore/Core/HIDTransport/BluetoothIdentity.swift)只接受 12 位十六进制或统一分隔符的六对字节，拒绝全零、全 FF 和混排。使用进程内随机密钥生成比较值。地址变化、出现、消失或可见节点地址冲突变化时，丢弃该会话的电量、历史、批次和旧操作。应用不存储地址，也不把比较值写入诊断或本地档案。
- [电量读取](SYSTEM_BATTERY.md)在获取同一节点的 BatteryPercent 前后核对身份。跨来源关联额外检查同地址的其他 HID 节点，包括显示范围之外的接口。慢速快照返回后优先采用同节点新出现的有效电量。系统未提供匹配记录、无效百分比及实际接口消失分别处理。单次读取撤销可取消排队中或运行中的系统快照。批量读取使用独立的取消范围，一台设备变化不撤销其余设备共用的快照。
- 未新增定时任务、系统扩展、蓝牙扫描或私有协议。未向外设发送控制报文。其他品牌仍仅支持系统信息。完整设备诊断仍包含已显示的设备名和制造商，分享前应检查。

## 验证

| 本机操作 | 结果 |
| --- | --- |
| 13:37:55 UTC，Release 探针扩展范围被动枚举 | Huntsman Signature Edition 1532/02D8 与 Viper V4 Pro 接收器 1532/00E6 各 5 个 USB 接口。没有其他品牌样本 |
| 13:37:55 UTC，默认与扩展范围分别执行蓝牙查找 | 两次成功，均仅返回 checkedAt 和空 rows。系统蓝牙快照当时没有已连接设备。历史 BSK MOBILE 记录不计入本版真机验证 |
| 13:38:08 UTC，独立临时 Release 进程 | 锁屏，预热 10 秒后采样 30.01 秒。平均 CPU 为一个逻辑核心的 0.087%，物理内存中位数 58.99 MiB，范围 44.49 至 59.05 MiB。未验证前台窗口、仅菜单栏、启动耗时或长时运行 |
| 自动验证 | 456 项 Swift 测试、71 个套件通过。42 项 CLI 拒绝检查、2 项被动发现检查、13 项隔离安装测试和 8 项 WebHID 诊断测试通过。生成 56 张原生离线渲染图，复查了查找结果的浅色和深色布局 |
| 打包 | Release 成功。CLT 仍有链接搜索目录缺失警告。arm64 ZIP 解压后签名校验及主程序比对通过。使用本地临时签名，未公证，未覆盖安装 |

测试中发现一份非键鼠模拟接口复用了键盘地址，触发冲突识别。已将无关接口改用不同地址，并单独断言重复地址时拒绝关联。新增回归覆盖 [地址与会话](../Tests/RazerLiteCoreTests/BluetoothIdentityTests.swift)、[系统电量](../Tests/RazerLiteCoreTests/BluetoothBatteryAccuracyTests.swift) 和 [匹配、重连及取消](../Tests/RazerLiteCoreTests/BluetoothInputCheckTests.swift)。

## 复测

在项目根目录执行以下命令。命令行查找独立输出，不能与电量、设备 ID、全量枚举或监听参数合用。若系统快照失败，可能仍有 HID 行，退出码为 1。

```sh
./scripts/test.sh
./scripts/build-scenarios.sh
dest="$(mktemp -d "$PWD/build/bluetooth-views-XXXXXX")"
"$(realpath build/RazerLite-Scenarios.app)/Contents/MacOS/RazerLite" --validate-capabilities-dir "$dest"
cat "$dest/success.txt"
./scripts/build-app.sh release
python3 scripts/test-probe.py
python3 scripts/test-install.py
node --test tools/webhid/descriptor.test.js
./build/razerlite-probe --include-inputs
./build/razerlite-probe --check-bluetooth
./build/razerlite-probe --check-bluetooth --include-inputs
xcrun swift scripts/measure-profiles.swift --process-only --seconds 30
```

待验收时分别连接一台雷蛇蓝牙鼠标和一台其他品牌键鼠。先核对系统已连接列表与 HID 行，再从隐藏入口启用扩展范围，单独读取目标设备的电量。记录来源、取得时间和系统值是否一致。断开并重新连接，确认恢复前无旧值，旧按钮和未完成的读取不能应用于新连接。再验证睡眠唤醒、查找中关闭面板和同型号双设备。硬件交互与系统电量读取通过前，仅计入软件测试。
