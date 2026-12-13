# RazerLite 0.17.0 · Huntsman 亮度试读

2026-12-13，macOS 27.3，Apple Silicon。适配范围仅为有线 Huntsman Signature Edition `1532:02D8`。公开实现已核对，软件与模拟测试通过。**本轮没有连接这款键盘，描述符、真实固件、查询结果和灯光表现均待真机验证。** 未向任何设备发送 Feature Report。

## 使用与兼容边界

打开键盘总览能看到实体灯光快捷键。通过全部匹配条件时，点击“读取亮度”才会发起一次查询，结果为配置 1 的背光百分比。切换页面、菜单展开、刷新设备和重连都不会触发该型号的私有查询。应用不测量可见亮度，不切换模式、灯效或配置，不提供此型号的写入、电量、回报率、模拟触发或按键映射。

- 使用[本机先前的被动枚举](OBSERVED_MODELS.md)核对名称、USB VID/PID、共享 USB 祖先和五个不同 HID 接口。要求接口 0、1 为键盘，2 为鼠标，3 为消费者控制，5 为厂商接口且输入、输出各 64 字节。每个接口的 `VersionNumber` 和 `bcdDevice` 均须为 `0x0101`。这些属性不证明固件版本。虚拟、内置、额外接口或含照明用法页的不同布局均不匹配。
- 3 号接口要求主用法 `0C:01`，最大输入、输出、Feature 分别为 0、0、90 字节。解析系统发布的 HID 描述符，必须只有一个无编号的 720 位 Feature 报告。缺少描述符、布局不符或无法解析时只显示设备信息和快捷键。手动试读在后台串行队列执行，打开前和第二次查询前均重新枚举核对 USB 组，传输层另行核对目标接口。休眠、拔插或组内其他接口变化会让旧读数失效。
- 依据 [USB HID 1.11 第 6.2.2、8.1 节](https://www.usb.org/sites/default/files/hid1_11.pdf)汇总各类型和编号的位数，包含填充，不含编号前缀。只解析有限的短项目，限制长度、嵌套与累计位数。诊断格式 11 新增可选的 `reportLayout`，不保存原始描述符或输入。旧文件仍可解码。相同的布局不能证明命令或设备兼容。
- Reclusa 的自动读取、实时亮度、回报率与电量仍由其自己的适配器控制。跨品牌系统电量和鼠标功能不使用本次新增的查询。菜单栏和设备卡片发起电量读取前会复核设备和连接会话，已回升至阈值以上的过期低电量提醒会撤销。模拟调度器不会因改变频率或启停开关而清除协议、权限等错误。真实自动电量刷新仍关闭。

## 协议依据与保守处理

静态核对 Synapse Web 为产品 728 分发的四个文件，只记录事实和定位信息。未运行第三方脚本，产物不包含这些脚本，不在运行时访问雷蛇服务。下表为当时文件的 SHA-256 和从零开始的 UTF-8 字节位置。

| 官方模块 | SHA-256 | 核查位置 |
| --- | --- | --- |
| [产品配置](https://apps.razer.com/synapse/products/728/mw/main.039a833a917e40d6e5e4.js) | `1daa63ba4aec0c02323fbb79789b43b92c275de7bfa607209c1588c094723be2` | 34112 型号，34294 VID/PID，34351 USB 接口 |
| [设备选择与调用](https://apps.razer.com/synapse/products/728/mw/6737.5dcc84de849ac7bac4d0.js) | `7aa38e06aae21e936d1f9436f52ad7cfb18acaa2d77ec2bba9bc5e8dd57538dc` | 845045 类选择，856714 默认配置，918710 灯区 |
| [初始化](https://apps.razer.com/synapse/products/728/mw/3689.ed3344654365a007a41d.js) | `90acd66bdccfb6697b2bddb60d0a6fc3eda84541e52405b36f514c587c012d51` | 4928 事务初值 |
| [有线 rzDevice25](https://apps.razer.com/synapse/products/728/mw/rzDevice25.f691a9c9ef363ddda896.js) | `f8f2372833de8e8960dbb52367a9fd4fa55f793bad55b5fbe92a7a19289319d7` | 47606 与 47809 查询，79197 与 81624 解析，111754 校验，111823 事务递增，113446 响应 |

[EasyRazer 的 02D8 设备记录](https://github.com/janeblower/easyrazer/blob/695830eb6d4f6a343d3e804c9d66ab4607fc1e09/crates/core/devices/1532-02D8.json)和[该项目的协议说明](https://github.com/janeblower/easyrazer/blob/695830eb6d4f6a343d3e804c9d66ab4607fc1e09/docs/en/devices/huntsman-v3-analog/protocol.md)用于交叉核对。这里按有线模块的初始化和递增规则生成事务号，不尝试其他实现的固定事务号或 Reclusa 的 DualLink 编号。

1. 从实例的初始事务 00 开始，用 90 字节无编号 Feature Report 发送 `0F/80`，参数长度 80，内容全零，校验字节 DF。只接受一条五字节区域记录且区域为 05。无记录、多个区域或未知区域一律停止。
2. 下一事务 01 发送 `0F/84`，参数 `01 05 00`，校验字节 8C。要求响应恰好包含配置 1、区域 05、原始值三个字节。百分比按 `ceil(raw × 100 / 255)` 计算。
3. 两条都是 GET 命令，通过系统 SetReport 发送查询帧，GetReport 接收响应。检查长度、异或校验、保留位、分包、事务、命令类、命令与状态。02 成功，01 仅再次接收，每条最多接收 16 次，间隔 35 毫秒。其他异常停止，不重发、不猜区域。严格检查可能导致真实固件返回的其他格式暂时不可读。

## 复现与验收

```sh
./scripts/test.sh
./scripts/build-scenarios.sh
open build/RazerLite-Scenarios.app --args --scenario mixedBrands
./scripts/build-app.sh release
python3 scripts/test-probe.py
python3 scripts/test-install.py
node --test tools/webhid/descriptor.test.js
./build/razerlite-probe
```

在离线混合品牌场景中，Huntsman 未自动读取，手动读取显示模拟 60%。诊断文件标明模拟来源。真实设备先检查以上最后一条命令导出的接口与能力。匹配后可在总览显式点击一次，或使用 `./build/razerlite-probe --read-huntsman-brightness --device-id 当前枚举ID`。同一时间只用一个控制程序。核对响应或失败类别，断开后检查旧值消失。旧的 `--read-keyboard-brightness` 仍只接受 Reclusa。独立试读不能与其他查询或 `--watch` 合并。

- Swift Testing 344 项、56 个套件通过。覆盖精确字节、忙状态、错灯区、错误响应、旧文件、过期操作和超过 40 种不匹配场景。Debug 原生离线场景与 Release 构建成功。检查了浅色、深色未读与模拟读回界面。未覆盖真实窗口的完整交互。
- CLI 13 项拒绝路径、默认及扩展被动枚举通过。隔离安装测试 13 项、独立 WebHID 诊断测试 8 项通过。Release 0.17.0 build 30，arm64，压缩后解包并通过本地临时签名校验。CLT 仍有开发目录缺失的链接警告。未验证 Intel、macOS 13、Developer ID、公证和真实登录启动。
- 本机仅被动发现 Reclusa 4 个接口、Viper 5 个接口，以及 1 个雷蛇虚拟接口。前两者 3 号接口均为单个无编号 720 位 Feature 报告。使用临时 Debug 验证程序在后台重枚举，这两组真实接口均匹配，故意移除一个接口的快照均被拒绝。两者的描述符只用作布局解析与离线场景样例，不能算作 Huntsman 样本。
- Release 命令行工具执行 `--watch 29`，本次首轮枚举约 7.54 毫秒。预热 3 秒后以 `scripts/measure-native.py` 采样 20 秒，平均 CPU 约为单核的 0.00017%，物理内存占用中位数约 2.92 MiB。仅测被动发现进程，未计入 SwiftUI、菜单栏或私有查询的开销。单次短样本不足以判定性能变化。完整应用的测量方法见[性能测试](PERFORMANCE.md)。
