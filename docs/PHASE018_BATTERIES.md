# RazerLite 0.18.0 · 多设备电量与独立 DPI 读取

2026-12-13，macOS 27.3，Apple Silicon，Swift 6.4。构建号 31。

## 日常操作

- 在菜单栏点击“刷新电量”。有至少两台合适的设备时，“全部设备”也提供同一按钮。卡片右上角只刷新这一台。菜单展开和卡片渲染不发查询。
- 电量读数附带取得时间。蓝牙系统缓存的设备采样时间未知。在设备子菜单可查看来源、失败原因及可用的历史读数。失败后卡片不展示过期百分比，可手动重试。
- Viper 的性能页按需读取缺失的 DPI 和回报率。点击“刷新 DPI”只发档位查询，保留电量原值、时间或错误。总览中“电量与 DPI”仍按顺序查询，前一条失败时停止。
- 不自动重试超时，不开启真实设备的定时电量查询。设置与写入权限没有扩大。

## 设备与读取边界

| 对象 | 一键刷新条件 | 路径 |
| --- | --- | --- |
| Viper V4 Pro | USB 1532:00E6，两个 USB 版本属性均为 0101 | 已有 Viper 电量 GET |
| Reclusa Mini 65% | USB 1532:02F5，两个 USB 版本属性均为 0404 | 已有 Reclusa 电量 GET，独立的事务号 |
| 符合条件的蓝牙设备 | 现有系统电量适配器。其他品牌需先在设置中开启外接键鼠 | 先取同一 HID 节点的属性，缺失时按地址和 VID/PID 核验 macOS 蓝牙快照 |
| BlackWidow 02D2、Huntsman 02D8 等 | 不参与私有批量电量查询 | BlackWidow 仅单独手动试读电量或充电。Huntsman 仅提供独立亮度试读及实体快捷键说明 |

USB 必须通过型号适配器检查。批量入口还要求同一 USB 父设备、完整产品名、非内置且非虚拟的接口、3 号控制接口和唯一无编号 720 位 Feature 报告。版本属性指 versionNumber 和 bcdDevice，未读取固件。单台设备手动读取沿用各自的适配条件。

每次点击绑定当时的设备、连接会话和操作版本，按顺序读取，USB 优先。忙碌、等待确认、重新连接或有更新操作的项目会跳过。每批蓝牙回退最多加载一次，失败也在本批共享。取消会传递给快照任务。快照仅在内存中短暂保留必要匹配字段，每台设备都要复核身份，下一次操作重新获取。诊断保留电量来源，不导出蓝牙地址或原始系统快照。

一个设备失败不阻断其余设备。读取期间若发生连接变化，或者单台设备已被更新的读取替代，旧批次的汇总不再展示。物理设备休眠、链路、供电和其他软件干扰都不能从一次失败推断。

## 真机记录

本机被动枚举得到 Reclusa 4 个 HID 接口、Viper 5 个，另有 1 个雷蛇虚拟接口。两个物理接收器都匹配上述范围，均未在检查的 HID 属性中发布电量。官方 Razer 软件及本机旧版 RazerLite 0.15.0 在运行。没有结束进程或改动驱动绑定。

2026-12-13 18:48:56（新加坡时间），用本轮 Release 构建执行一次 `--read-batteries`。每台接收器只发送一条既有的 `07/80` 电量 GET。查询以 HID SetReport 发送请求、GetReport 接收响应，未发任何设置命令。

| 设备 | 本次结果 |
| --- | --- |
| Reclusa Mini 65% | 收到校验、事务和命令匹配的响应，状态 0x04，无有效百分比 |
| Viper V4 Pro | 收到校验、事务和命令匹配的响应，状态 0x04，无有效百分比 |

[OpenRazer 的状态定义](https://github.com/openrazer/openrazer/blob/477f4d6d3ab7e9deb6310d5bd3742560c5cbe80d/driver/razercommon.h#L70-L76)也将 0x04 归为命令超时。这里有匹配的回复，区别于 IOKit 未收到回复。CLI 输出了两项失败诊断并以 1 退出。没有自动重发、查询其他字段、改回报率、改亮度或改 DPI。后续提示文字及并发修复使用模拟服务验证，没有再向真机发查询。

[历史 Viper 读取](PHASE0113_READ_VALIDATION.md)和[历史 Reclusa 读取](PHASE013_KEYBOARD_BASICS.md)记录过成功。仍待验证两台同时获得有效电量、实际断连与睡眠恢复、其他品牌的系统电量及生产界面交互。重测时先确认设备活动情况，记录软件共存条件，核对每台的诊断，再决定下一步。保留历史值与当前失败的区别。

## 测试与复现

下列验证步骤不执行私有设备查询。离线应用使用模拟服务。独立诊断工具的 Node 测试仅用于开发，应用运行不依赖 Node。

```sh
./scripts/test.sh
./scripts/build-scenarios.sh
dest="$(mktemp -d)"
"$(realpath build/RazerLite-Scenarios.app)/Contents/MacOS/RazerLite" --validate-capabilities-dir "$dest"
cat "$dest/success.txt"
./scripts/build-app.sh release
python3 scripts/test-probe.py
python3 scripts/test-install.py
node --test tools/webhid/descriptor.test.js
./build/razerlite-probe
```

- Swift 364 项测试、58 个测试套件通过。新增双接收器模拟超时、单台刷新覆盖旧汇总、读到 0%、拒绝错误版本与描述符、会话变化、取消、等待确认、跨品牌快照复用与失败隔离、DPI 单独读取等测试。模拟超时测试检查两条电量 GET、两个接收、两个关闭及无重发。未使用真实 USB 抓包作为模拟输入。
- 浅色与深色模拟界面均渲染了双设备未读、刷新成功、刷新超时及两种键盘总览。仅验证渲染与状态，菜单点击、辅助功能、弹窗和真实窗口交互需另验。
- CLI 拒绝组合 17 项及默认、扩展被动枚举通过。隔离安装测试 13 项，WebHID 描述符测试 8 项通过。
- Release 构建成功。arm64 压缩包约 2 MiB，解包后通过 `codesign --verify --deep --strict`。仅本机 ad hoc 签名，无 Developer ID 签名或公证。CLT 构建仍有链接搜索路径警告。
- 显式验收命令为 `./build/razerlite-probe --read-batteries`。可选 `--include-inputs` 扩展范围，禁止与 `--all`、`--device-id`、`--watch` 和其他查询混用。有失败时应同时检查退出码与诊断 JSON。常规测试不运行这条验收命令。

## 性能抽样

仅测 Release 命令行探针，过程无热插拔和主动设备读取。

```sh
./build/razerlite-probe --watch 29 >build/watch.json 2>build/watch.log &
pid=$!
sleep 3
python3 scripts/measure-native.py "$pid" --seconds 20 --output build/probe-metrics.json
wait "$pid"
```

一次空闲样本为 20.009 秒，平均 CPU 约 0.00017%，物理内存占用中位数 3,097,056 字节，1 次中断唤醒。首次枚举就绪约 10.56 毫秒。单次双超时命令从启动到退出约 104 毫秒，含枚举和序列化。两项均为本机短样本，不能外推到 SwiftUI 窗口、菜单栏进程、成功读数或蓝牙快照耗时。完整应用的启动与长时间资源基线需另测。
