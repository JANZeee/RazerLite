# RazerLite 0.20.1 · 接收器与单项重试

2026-12-13，macOS 27.3（26C5056a），Apple Silicon，Swift 6.4，构建 35。

## 日常使用

- 「USB 接收器」表示接口、产品、版本属性和报文布局符合已核对的 Viper V4 Pro 或 Reclusa Mini 65% 接收器。首次显示「已发现接收器」。未匹配的 USB 设备仍按系统连接方式展示，蓝牙电量标出缓存来源。设备状态和各次读数分开显示。
- Viper 总览可以读取电量与 DPI。若第一条电量查询超时，后面的 DPI 尚未查询。移动鼠标唤醒后，点击「重试电量」或「读取 DPI」即可单独操作。DPI 失败也可单独重试。去性能页手动读取回报率，去总览单独读取充电状态。
- Reclusa 总览的电量查询失败或取消后，可以分别查询电量和充电状态。设置页中亮度未读到时，不自动继续查询回报率。仍可使用各自的刷新按钮。
- 打开已匹配的性能或设置页面只补缺项。本次连接有未解决的查询超时或设备忙时，页面不自动发起下一轮读取。档案页的「读取设置」是显式操作，首项成功后才读回报率。已有的回报率保留自己的原始时间，不会被首项失败刷新。
- 同一连接中，读失败的字段清空当前值。以前成功过的值收在「上次成功读数」，不当作新结果。断开或休眠使读取失效。点击「检查连接」只分析已有结果。

## 真机证据

| 时间（UTC） | 本机操作 | 观察 |
| --- | --- | --- |
| 13:03:13 | Release 被动枚举，含其他品牌外接键鼠 | 找到 Viper V4 Pro 接收器 `1532:00E6`、Huntsman Signature Edition `1532:02D8`，各有五个 USB HID 接口。没有其他品牌样本 |
| 13:03:25 | 用同次枚举的接收器 ID 显式执行一次 `--read-dpi` | 收到已校验的状态 0x04，未获得有效档位。CLI 返回 1，仍导出诊断 JSON。连接检查只列一条 DPI 超时，电量、充电、回报率三项均为未读 |

目标接口 3 的版本属性均为 `0101`，无编号 Feature Report 长度 720 位。使用已有的 [00E6 查询协议](READ_ONLY_PROTOCOL.md) 和 [独立 DPI 读取路径](PHASE018_BATTERIES.md)，只请求 `04/86`，未发送设备设置、切换模式、回滚或自动重试。设备查询请求经 HID SetReport 发出，响应经 GetReport 接收。命令种类和数量依据已测服务实现与此次诊断，未做 USB 抓包。

状态 0x04 表示该次查询超时。[同型号的协议记录](PHASE06_PROTOCOL_REVIEW.md)显示关机时也可能出现这一状态。它无法确定鼠标是否休眠、关机或无线连接异常。现场桌面锁定，旧版 RazerLite 和 RazerGameManagerService 仍在运行，未干预进程，未证实存在驱动冲突。本次绕开电量查询仍超时，不能把失败仅归因于电量接口。开机活动状态下的成功读数、实际唤醒、拔插和恢复均待验收。

## 实现和边界

1. [读取取消](../Sources/RazerLiteCore/Services/DeviceReadService/HIDReadScope.swift)随每个操作传给串行工作队列。在打开、发送和接收前检查，在接收后再次检查。取消、休眠、停止发现、控制会话变化会阻止后续步骤。已经进入 IOKit 的同步调用不能强行中断，返回前同一设备保留占用。写入许可、写后读回和自动电量策略没有改动。
2. [设置页与档案读取](../Sources/RazerLiteCore/Core/Configuration/ProfilePreview.swift)绑定同一次连接。自动入口要求已审查的 USB 版本和报告布局。用户仍可逐项手动查询。多次进页不会重试之前失败或取消的字段。配置检查、确认后读回若成功，清除对应字段的旧取消标记。
3. [诊断会话](../Sources/RazerLiteCore/Devices/DeviceAdapters/AdapterCatalog.swift)和错误记录的可选 `deviceStatus` 保存经过协议校验的返回码。IOKit 超时未取得有效响应，不填设备返回码。两种情况均归入 `timeout`，旧诊断可继续解码。单个错误不代表整台外设离线。DPI 当前值和档位共用一条查询，连接检查合并这两条相同的失败原因。
4. 单独查询复用现有 HID 通道，无新增定时器、后台扫描、驱动或运行依赖。未验证型号不会因名称或连接标签取得新的控制能力。

## 复测

```sh
./scripts/test.sh
./scripts/build-scenarios.sh
dest="$(mktemp -d "$PWD/build/receiver-views-XXXXXX")"
"$(realpath build/RazerLite-Scenarios.app)/Contents/MacOS/RazerLite" --validate-capabilities-dir "$dest"
cat "$dest/success.txt"
./scripts/build-app.sh release
python3 scripts/test-probe.py
python3 scripts/test-install.py
node --test tools/webhid/descriptor.test.js
./build/razerlite-probe --include-inputs > build/inputs.json
xcrun swift scripts/measure-profiles.swift --process-only --seconds 30
```

需要在鼠标处于活动状态时单独核对档位，可从本次枚举确定唯一目标后运行下列命令。多台符合条件时必须带当前设备 ID。失败后先看诊断，避免连续查询。

```sh
./build/razerlite-probe --read-dpi --device-id '<本次枚举的 Viper ID>' > build/dpi-only.json
```

- Swift Testing 通过 68 组共 432 项测试。新增 [HID 取消](../Tests/RazerLiteCoreTests/HIDReadScopeTests.swift)、[失效会话](../Tests/RazerLiteCoreTests/ReadScopeLifecycleTests.swift)、[接收器标签](../Tests/RazerLiteCoreTests/DeviceConnectionLabelTests.swift)、[分项恢复与诊断](../Tests/RazerLiteCoreTests/ReceiverRecoveryTests.swift)及[设置刷新](../Tests/RazerLiteCoreTests/SettingsRefreshTests.swift)等测试。老的键盘测试原先等待失败后自动发充电请求，现验证不自动续发并手动读第二项。
- 原生离线渲染生成 54 张界面图，包括未查询、接收器应答超时、通信超时、部分成功、重试失败、浅色与深色。未通过真机点击完成原生交互验收。
- 34 项无效参数和目标拒绝检查、2 项被动发现检查、13 项隔离安装测试与 8 项 WebHID 诊断工具测试通过。
- Release 编译及 ZIP 解压后严格签名验证通过。仍有 Command Line Tools 链接搜索目录缺失的警告。arm64 本地 ad hoc 签名，未做 Developer ID 签名或公证。原安装保持不变。

## 性能样本

13:03:48 UTC 开始，对单独启动的临时 Release 副本预热 10 秒后，每秒采样一次，共 30.00 秒。桌面锁定，进程平均 CPU 为单个逻辑核心的 0.097%，物理内存中位数为 58.80 MiB，范围 44.34 至 58.84 MiB。这是独立进程的一次短时观察，不能当作可见窗口、仅菜单栏、首帧耗时或长期运行的证据。详见[性能测量方法](PERFORMANCE.md)。
