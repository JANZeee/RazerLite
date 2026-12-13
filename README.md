# RazerLite（未完成）

原生 SwiftUI 菜单栏应用，本地管理 macOS 上的雷蛇外设。当前为 **0.23.0 · 键鼠快捷控制**。无需账号、云服务或第三方运行时。

[长期目标与下一步](docs/NEXT_DEVELOPMENT_PLAN.md) · [本版验证记录](docs/PHASE023_QUICK_CONTROLS.md) · [四款示例预设](docs/examples/Huntsman-Lighting.json) · [Huntsman 调光](docs/PHASE020_HUNTSMAN.md) · [Huntsman 读取实测](docs/PHASE0191_HUNTSMAN.md) · [独立 WebHID 开发工具](tools/webhid/README.md)

| 范围 | 当前能力与验证边界 |
| --- | --- |
| 日常界面 | 在“全部设备”和菜单栏一键刷新合适的设备，或点击卡片上的电量单独重试。按设备能力提供性能、按键、灯光和档案入口。单台外设直接进入详情。同型号设备的序号仅用于本次列表。 |
| 批量刷新 | 仅包含符合已核对 USB 版本和接口布局的 Viper 与 Reclusa，以及可读取 macOS 系统电量的蓝牙设备。每次点击最多获取一次蓝牙系统快照。跳过正在操作或等待确认的设备。 |
| [Viper 侧键](docs/VIPER_SIDE_BUTTONS.md) | 匹配的 00E6 接收器显示「按键」。手动读取配置 1 的主层侧键 4 和 5，仅识别后退、前进。模拟通过，本机查询返回超时，未开放重映射。 |
| [Reclusa 实体快捷键](docs/RECLUSA_SHORTCUTS.md) | 在「灯光 → 键盘快捷键」查看亮度、灯效和电量组合键，留意短按与长按区别。 |
| 鼠标性能 | Viper 总览提供电量与 DPI 联合查询。电量或 DPI 失败后自动分开按钮，单独重试任一项。性能页可单独读取 DPI 或回报率。近期查询超时或设备忙时，换页不会自动补发。 |
| 电量体验 | 独立手动电量读取不附带 DPI 查询；默认关闭自动刷新和提醒。调度含休眠暂停、退避及快照预算，目前仅离线应用开放，真实后端待真机和性能验收。提醒只处理新设备读数，不使用系统缓存；系统通知授权与投递待实测。 |
| 读取可靠性 | 断连、睡眠和取消使旧结果失效；底层返回前保留设备占用。独立电量查询清除旧电量来源，接口变化或响应身份不匹配明确失败，保留 DPI、充电状态及带时间的历史值。 |
| 适配与诊断 | 每项分别展示代码实现、历史验证和本次结果；接口匹配条件与适配清单共用。目录区分 273 条上游参考、内置适配清单和[本机识别记录](docs/OBSERVED_MODELS.md)。工具栏和空设备页可打开“检查连接”，页面本身不查询设备。 |
| 设备发现 | 枚举系统可见的 Razer HID、聚合接口、监听热插拔；USB VID `1532`，蓝牙侧 `068E` 仅接受 Bluetooth/BLE transport。未知 PID 正常展示；273 条型号目录仅供参考，不代表私有功能已支持。 |
| [查找蓝牙键鼠](docs/PHASE0202_BLUETOOTH.md) | 「检查连接 → 查找蓝牙键鼠」会临时核对各品牌的 HID 接口与系统蓝牙记录，可直接启用被隐藏的其他品牌键鼠。查找结果不包含设备名称、地址或电量。 |
| 其他品牌键鼠 | 默认关闭。在「设置 → 通用」启用「显示其他品牌的外接键鼠」。USB 显示匹配的接口，蓝牙可按需尝试读取 macOS 系统电量。未开放厂商私有功能，尚待其他品牌真机验证。 |
| Viper V4 Pro `1532:00E6` USB | 电量、X/Y DPI、全部 DPI 档位与配置回报率曾在本机读回；一次明确授权的第 3 档 2800/2800 写入已验证。充电查询已在本机返回“未充电”；充电中与状态切换待验收。不同固件与连接方式不自动继承兼容性。 |
| Huntsman Signature Edition `1532:02D8` USB | 灯光页提供实体调光与灯效快捷键。五个接口、版本属性与描述符全部匹配后，可手动读取亮度。[本机一次读到配置 1、灯区 05、原始值 114（45%）](docs/PHASE0191_HUNTSMAN.md)。读到唯一背光区后可预览 1% 至 100%，检查变更并确认一次。[读取灯效](docs/PHASE021_CONFIGURATION.md)曾取得 10 个编号与常亮色 #FFC182。按实际返回清单提供单色常亮、单色呼吸、光谱循环、横向波浪。**亮度与灯效设置仅通过模拟**，真机设置应答、可见变化与持久性待验证。未开放回报率与按键配置。 |
| BlackWidow V4 Low-profile TKL `1532:02D2` USB | 电量和充电仅供单独手动试读。打开总览和批量刷新均不查询。模拟协议测试通过，真实 macOS 查询待验证。 |
| Reclusa Mini 65% `1532:02F5` USB 接收器 | 亮度调节已在本机验证：安装版完成 100% → 50% 配置读回，独立 CLI 确认 raw 127；用户已确认实际灯光变化。0.13.0 改为实时滑块，合并连续请求并保留最终值；新增电量、充电及回报率查询，设置开放 125/250/500/1000 Hz。本机已只读取得 15% 电量、未充电及 1000 Hz 配置；回报率写入待真机验收。0% 关闭、断电保存和其他连接方式不继承支持。 |
| 蓝牙系统电量 | 优先同节点 HID 属性，缺失时按地址、VID/PID 精确关联一次有时限的系统快照；`BSK MOBILE 068E:00D5` 曾读到 100%。显示系统缓存及应用取得时间，不保存地址或原始快照。 |
| DPI 档位编辑 | Viper `00E6` USB 可编辑任意已有档位的 X/Y，支持逐档联动、载入当前值和输入提示；确认后一次提交并验证完整表。也可点击现有档位，确认后切换，并校验整张表。多档修改与主动切档已通过模拟验证，待真机验收。 |
| 回报率设置 | Viper `00E6` USB 的 125 / 500 / 1000 / 2000 / 4000 / 8000 Hz 配置选项；点击目标后核对并确认，单次提交后验证配置读回；Reclusa `02F5` 新增 125/250/500/1000 Hz 四档，暂不开放高档写入。公开实现与抓包已审查，模拟测试通过，真实设置与跨重启行为待验证；不代表实际输入频率。 |
| 本地档案 | 可离线创建、编辑和导入导出 Viper 的当前档 X/Y DPI 与回报率、Reclusa 的亮度与回报率、Huntsman Signature Edition 的亮度与灯效。按型号和参数搜索，导入前逐条查看新增、跳过和冲突副本。旧版纯 DPI 文件仍可读。 |
| 备份与恢复 | 「本地档案 → 管理」可重新载入、导入导出和预览备份。内容修改时保留一个有效版本，单独切换预设不会挤掉备份。恢复前可核对替换范围，能读出的损坏原文件会另存。 |
| 预览与应用 | 通过菜单栏或档案库选择当前连接。预览不查询设备，可手动读取设置并保存。各项分别比较、检查、确认和读回。连接或接口变化会撤销原确认。未开放同型号自动绑定。 |
| 设置与菜单栏 | 跟随系统/浅色/深色，关闭主窗口后保留菜单栏或退出，恢复顶层页面和原生窗口位置/尺寸。默认保留菜单栏。设置不保存设备会话、读数、写入许可，也不自动恢复设备参数。 |
| 安装与登录启动 | 固定安装脚本校验签名/版本类型，更新失败尝试恢复旧包，并发和运行中覆盖被拒绝。首次安装及启动已本机验证。macOS 13+ `SMAppService` 只在用户操作时注册；登录重启及 Developer ID 分发仍待验收。 |
| 尚未实现 | 逐键灯光、固件查询、按键重映射、宏、板载档案和自动应用。 |

发现服务、属性刷新和热插拔只读系统属性；菜单展开不查询设备。打开匹配版本和布局的 Reclusa 总览或灯光页、Viper 性能页时，按需填补缺失的读数。前一项失败时停止，取消和超时不会在切页后自动重试。没有后台电量轮询。查询只共享打开白名单中的控制接口。Huntsman 手动读取，选色和拖动只更改本地预览。亮度检查时另行重读。两项均需在 60 秒内确认，复核接口与原值后最多提交一次，设置响应有效才读回。设置可能保存到设备。Reclusa 亮度拖动即应用，每次有限频、单次许可和读回；DPI 与回报率仍需明确确认。不独占外设、不捕获输入。

0.23.0 通过 527 项 Swift 测试。设备卡片直达常用设置。Viper 可在总览点选 DPI 档位并核对变更，Reclusa 调光时保持滑块可见，Huntsman 可手动读取亮度和灯效，在键盘图上预览配色。具体机型限制和真机验证进度见[快捷控制](docs/PHASE023_QUICK_CONTROLS.md)。

0.22.0 通过 519 项 Swift 测试。可直接将灯效草稿存为预设，使用行末菜单单独导出。在「本地档案 → 管理 → 导入」试用[四款配色与灯效](docs/examples/Huntsman-Lighting.json)。导入与菜单栏预览均不会修改设备。Huntsman 亮度和灯效分别确认，写入仍待真机验证。详见[操作和复测说明](docs/PHASE022_LIGHTING_PROFILES.md)。

0.21.0 通过 497 项 Swift 测试和原生离线界面检查。真机仅手动查询了 Huntsman 的灯效及 Viper 侧键。详见[协议、结果和复测方法](docs/PHASE021_CONFIGURATION.md)。

0.20.2 通过 456 项 Swift 测试、8 项网页诊断测试、13 项隔离安装测试、42 项命令行拒绝检查、2 项被动发现检查和原生离线渲染。真机检查时没有已连接的蓝牙键鼠，跨品牌电量和重连待验收。详见[蓝牙查找与验证记录](docs/PHASE0202_BLUETOOTH.md)。

0.20.1 通过 432 项 Swift 测试、8 项网页诊断测试、13 项隔离安装测试、34 项命令行拒绝检查、2 项被动发现检查和原生界面离线渲染。[本机单独读 DPI](docs/PHASE0201_RECEIVER.md) 时，Viper 接收器返回查询超时 0x04，未取得档位。未修改设备设置。

0.20.0 通过 407 项 Swift 测试、8 项网页诊断工具测试、13 项隔离安装测试、命令行检查和原生离线界面渲染。真机只做被动发现，未调整亮度。详见[实验调光范围、验证和资源记录](docs/PHASE020_HUNTSMAN.md)。

0.19.1 通过 394 项 Swift 测试、8 项网页诊断工具测试、13 项隔离安装测试及原生离线窗口验收。已验证本机 Huntsman 的亮度查询，未修改外设设置。详见[恢复步骤、验证和资源记录](docs/PHASE0191_RECOVERY.md)。

0.19.0 通过 381 项 Swift 测试、8 项网页诊断工具测试、13 项隔离安装测试、命令行及离线原生窗口检查。详见[本地档案使用与验证](docs/PHASE019_PROFILES.md)。0.19.0 只被动枚举了 Huntsman 与 Viper，未发私有指令。

**从旧版更新前请先退出旧进程。** 首次修改前可在旧版「本地档案」导出备份。包含 Huntsman 的档案库或导出文件使用格式 3，0.21.0 及更早版本无法打开。仅含原有型号的文件继续使用格式 1 或 2。不要同时运行两个版本修改同一份档案。

0.18.0 通过 364 项 Swift 测试、8 项网页诊断工具测试、13 项隔离安装测试、CLI 与模拟界面检查。[本次真机批量读取](docs/PHASE018_BATTERIES.md)中两个接收器均返回超时 `0x04`，未取得电量。两款设备过去曾单独读回电量，双设备同批成功仍待验证。

前期工作见 [0.17.0 Huntsman 亮度试读](docs/PHASE017_HUNTSMAN.md)及 [0.16.0 跨品牌发现](docs/PHASE016_EXTERNAL_INPUTS.md)。

0.15.0 通过 318 项核心测试及 13 项隔离安装测试，见[多设备总览与验证记录](docs/PHASE015_DASHBOARD.md)。

0.14.0 通过 297 项测试、Debug/Release 构建及原生离线切档验证，见 [DPI 验证记录](docs/DPI_WRITE.md#0140-鼠标性能页与切档)。键盘交互与协议见 [0.13.0 键盘基础功能](docs/PHASE013_KEYBOARD_BASICS.md)。旧版亮度写入记录见 [0.12.0](docs/PHASE012_KEYBOARD_BRIGHTNESS.md)。

0.11.6 修复接口变化后的电量旧值回流、过期通知等待及通知互相干扰，并补安装更新失败恢复。222 项核心测试、13 项安装测试通过，Debug/Release 和 CLI 检查通过，见 [0.11.6 记录](docs/PHASE0116_DAILY_RELIABILITY.md)。本轮没有设置写入、拔插或真实睡眠操作；自动电量仍未对生产后端开放。

菜单栏反馈和本地预设改进见 [0.11.5 记录](docs/PHASE0115_MENU_PROFILES.md)；DPI 联动与取消可靠性修复见 [0.11.4 记录](docs/PHASE0114_DPI_EDITING.md)。

0.11.3 完成 Viper 电量、充电、DPI 与回报率的只读复验，新增独立电量 CLI，并修复连接复核与电量诊断模式。202 项测试通过，见 [0.11.3 记录](docs/PHASE0113_READ_VALIDATION.md)。

0.11.2 修正 Reclusa Mini 65% `1532:02F5 USB` 的键盘类型展示，并标注本机识别来源；不新增私有查询或控制能力。200 项测试通过，详见 [0.11.2 记录](docs/PHASE0112_RECLUSA_IDENTITY.md)。上一轮 Viper 回报率配置读回为 1000 Hz；设置仍待真机验收。回报率设置、运行与验证说明见 [0.11.1 记录](docs/PHASE0111_POLLING_CONTROL.md)。多档编辑、协议参考和后续基本功能优先级见 [0.11.0 记录](docs/PHASE011_DPI_STAGES.md)。界面与资源验收见 [0.10.3 记录](docs/PHASE0103_LIGHTWEIGHT.md)，电量流程见 [0.10.2 记录](docs/PHASE0102_BATTERY.md)，读取生命周期见 [0.10.1 记录](docs/PHASE0101_READ_LIFECYCLE.md)，适配清单与连接诊断见 [0.10.0 记录](docs/PHASE010_CAPABILITIES.md)。0.10.3 含无设备场景的 CPU、physical footprint 与唤醒计数短测，不代表长期运行或硬件负载表现。历史协议和功能说明见 [功能演进](docs/FEATURE_HISTORY.md)、[验证记录](docs/VALIDATION.md)。下一阶段见 [更新开发计划](docs/NEXT_DEVELOPMENT_PLAN.md)，包含雷云及开源项目对照、优先级和验收条件。

没有外设时可运行 `./scripts/build-scenarios.sh`，打开 `build/RazerLite-Scenarios.app`。17 个场景替换所有设备服务（含跨品牌、键鼠同时连接、同型号鼠标、刷新失败与 Reclusa 灯光），档案保存在临时目录；界面设置使用独立的 `local.RazerLite.Scenarios.Preferences` 域，不影响正式版。所有模拟界面与诊断均标注来源，Release 不含场景实现。说明见 [离线场景](docs/PHASE09_OFFLINE_SCENARIOS.md)。

## 环境与运行

需要 macOS、Apple Swift 6.2 或更新版本、macOS SDK。无需 Homebrew、第三方库或完整 Xcode。已在本机 macOS 27.3 arm64 / CLT Swift 6.4 实测。部署目标为 macOS 13，旧版本及 Intel 尚未真机验证；当前工具链附带的 Swift Testing 测试运行时要求 macOS 14+。

```sh
./scripts/test.sh
./scripts/build-app.sh
open build/RazerLite.app
```

默认关闭主窗口后菜单栏继续监听插拔；菜单栏可重开窗口、刷新或退出。可在设置中改变关闭行为与外观。关闭主窗口会取消尚未发送的实时亮度调整，并使待确认的 DPI、回报率计划失效。

脚本默认构建 Release；开发时可运行 `./scripts/build-app.sh debug`。使用现有 Apple SDK，不下载依赖。编译缓存存于 `$TMPDIR/RazerLite-build-<工作目录校验值>`，避免 Documents 文件提供程序给测试 bundle 附加 FinderInfo 而影响签名；可用 `RAZERLITE_BUILD_PATH` 指向其他**本地、非同步**缓存目录。产物仍在本项目 `build/`。

`test.sh` 使用自带 Swift Testing，显式加载当前 CLT 中存在的 Testing 宏插件；不使用缺失的 XCTest。SDK 27 的新 `@State` 宏插件在当前 CLT 中缺失，界面使用同样公开、稳定的 `StateObject` + `ObservableObject` 管理选择状态。

本地 `.app` 使用 ad hoc 签名及 Hardened Runtime，未经过 Developer ID 签名或公证，不是公开发布包。Documents 文件提供程序会重加 FinderInfo，因此 `build/RazerLite.app` 链接到 `~/Library/Caches/RazerLite/<工作目录校验值>/RazerLite.app`。缓存可被清理，重新构建即可恢复。脚本只处理自身产物，无需 sudo、SIP 修改或安装驱动。没有自动更新、后台联网或遥测。外部链接只在点击后交给默认浏览器，应用不向网页传递设备标识或授予访问权限。

需要稳定安装位置时，在 Release 构建后执行：

```sh
./scripts/install-local.sh
# 更新前退出已安装副本；旧包会保留在 Application Support/RazerLite/InstallBackups。
./scripts/install-local.sh --replace
```

安装到 `~/Applications/RazerLite.app`；脚本不启动应用、不注册登录项、不覆盖档案。更新失败时尝试恢复旧版本，恢复失败会输出保留的备份路径；强制终止或断电后的恢复不作保证。安装事务可通过 `python3 scripts/test-install.py` 在临时目录验证。随后从安装位置打开，在设置中自行开启“登录时启动”。系统可能要求批准，注册失败会显示错误；首次安装及启动验证不等于登录启动已验收。

## 诊断与调试

```sh
# 默认仅 Razer；stdout 为 JSON，stderr 为诊断耗时/事件。
./build/razerlite-probe > build/devices.json

# 额外列出符合条件的其他品牌外接键鼠，不读取电量或输入。
./build/razerlite-probe --include-inputs > build/inputs.json

# 临时核对各品牌蓝牙键鼠和已连接清单。加 --include-inputs 对照扩展范围。
./build/razerlite-probe --check-bluetooth

# 枚举所有系统可见 HID 接口（不读取输入）。
./build/razerlite-probe --all > build/all-hid.json

# 监听插拔 30 秒；输出最终快照，不会轮询设备。
./build/razerlite-probe --watch 30 > build/after-hotplug.json

# 可选，手动执行一次适配设备的批量电量查询。部分失败时仍输出诊断 JSON，退出码为 1。
# ./build/razerlite-probe --read-batteries > build/batteries.json

# 可选，单独读取 Viper 的 DPI 档位，不访问电量或回报率。一次选择一个查询。
# ./build/razerlite-probe --read-dpi > build/dpi-only.json

# 显式读取一个匹配的 Viper V4 Pro USB 接收器，电量成功后才读 DPI。
./build/razerlite-probe --read-mouse > build/mouse-status.json

# 按需读取一台蓝牙 Razer 的系统电量，不发送 HID Feature Report。
./build/razerlite-probe --read-system-battery > build/system-battery.json

# Viper V4 Pro 独立回报率配置读回，不改变频率，不测量输入事件。
./build/razerlite-probe --read-polling-rate > build/polling-rate.json

# 独立读取同一已适配接口的充电标志，不读取 DPI 或改变设置。
./build/razerlite-probe --read-charging > build/charging.json

# 02D2 USB 键盘试验查询，一次只选一项；硬件兼容性尚待验证。
./build/razerlite-probe --read-keyboard-battery > build/keyboard-battery.json
./build/razerlite-probe --read-keyboard-charging > build/keyboard-charging.json

# 02F5 USB 接收器：只读灯区与配置通道 1 亮度，不改变灯光。
./build/razerlite-probe --read-keyboard-brightness > build/keyboard-brightness.json

# 02D8 USB 有线键盘，实验性手动亮度查询。先核对本次枚举的设备 ID。
# ./build/razerlite-probe --read-huntsman-brightness --device-id usb-<ID>

# 02D8 有线灯效清单与配置 1，或 00E6 接收器主层侧键。每次只查一项，使用本次设备 ID。
# ./build/razerlite-probe --read-huntsman-effect --device-id usb-<ID>
# ./build/razerlite-probe --read-viper-buttons --device-id usb-<ID>

# 多台匹配鼠标时，使用本次枚举的 ID 指定其中一台（ID 随重连变化）。
# ./build/razerlite-probe --read-mouse --device-id usb-<ID>

# 服务统一日志；应用内另保留最近 200 条日志。
log show --last 10m --info --predicate 'subsystem == "local.RazerLite"'
```

窗口工具栏“导出诊断”现使用应用内导出页：显示完整文件夹路径与文件名，默认 Downloads，可手动输入已有绝对目录或选择文件夹，点击“保存 JSON”后显示实际结果。采用排他创建，同名文件会明确拒绝，不会覆盖。Release 窗口已实际在 `/private/tmp` 保存并解析成功，也已验证重复保存不改变原文件。此前系统 NSSavePanel 的根因没有确认，当前流程已替代该失效入口；目录选择器和其他目标位置的系统权限仍需按环境验证。

导出会包含设备名和制造商，分享前请检查个人信息。当前 JSON schema 11 保留系统、设备接口及各项读数，adapterManifests、adapterAssessments 与 connectionCheck 分别记录内置适配依据、逐设备实现/证据/会话状态和排查建议。设备查询错误和对应能力会话可选的 deviceStatus 表示已校验的设备返回码，系统超时没有此字段。能力会话新增可选 value / previous，并区分等待旧操作结束、读取取消；新增独立 batteryReadouts、keyboardBrightnessReadouts 和 brightnessWriteResults，旧导出缺少这些可选字段仍可解码。模拟模式有顶层 dataOrigin 标识；每个 assessment 也独立标识模拟来源，模拟成功不提升真机证据等级。失败分类区分超时、权限、无系统属性、设备拒绝、协议不匹配等。系统电量不导出蓝牙地址；configuredHertz 表明回报率是配置值。读取失败返回非零 CLI 退出码；设备在读取期间未变化时，仍输出错误和有效的部分值。默认不收集序列号或输入内容。USB 的 VersionNumber / bcdDevice 不当作真实固件版本。

如列表为空，先确认 USB 接收器或蓝牙连接，再手动刷新，并用 `--all`、`hidutil list` 和 `ioreg` 交叉核对。当前版本不以“授予全部隐私权限”作为排障方法。接收器存在不保证无线外设在线。Razer/Synapse 驱动被观察到时，界面会提示，程序不会停止或卸载它们。

## 工程结构

```text
Sources/RazerLite/          App / MenuBar / SwiftUI UI
Sources/RazerLiteCore/
  Core/DeviceManager/      业务状态、设备模型、有限日志
  Core/HIDTransport/       属性读取、非独占 Feature Report 传输
  Core/Protocol/           固定查询编码、响应与校验解析
  Core/Configuration/      可版本化的诊断 JSON
  Devices/DeviceAdapters/  精确 PID + transport 的证据目录
  Devices/Mouse/           Viper V4 Pro 接口白名单与身份检查
  Services/HotplugMonitor/ IOHIDManager 发现与移除事件
  Services/DeviceReadService/ 手动查询服务
  Services/DeviceControlService/ DPI 确认计划、单次许可与读回校验
Sources/RazerLiteProbe/    与 UI 共用核心的只读 CLI
Tests/RazerLiteCoreTests/  分组、能力、诊断、生命周期、模拟报文与查询竞态
Resources/Info.plist       原生 app 元数据
scripts/                   测试、打包、性能采样
docs/                      调研报告、实测结果和后续门槛
```

UI 仅依赖业务核心，不 import IOKit。Transport 只传输，Protocol 编解码，Adapter 匹配具体接口，Service 串行查询，DeviceManager 管理结果和生命周期。DeviceReadRegistry 为 USB 专属协议与通用蓝牙系统元数据分别选择读取后端；型号目录不启用查询。断连、接口身份变化和系统睡眠会清理状态、丢弃旧请求结果；唤醒时重新枚举，可见的适配页面按需补读。`ProfileService` 独立处理本地 Codable JSON，不持有 Transport、写入计划或设备会话身份。任何实际参数或板载修改都按用户原始要求，先说明具体变更并取得明确确认。

0.6 同时修正菜单栏选档案后的性能页跳转，以及编辑器目标变动后的状态提示；重新载入档案只填本地值。2026-10-19 的 Release 窗口实际读到第 3 档 2846/2846，而本地预设仍为 2800/2800；没有自动恢复到预设，差异原因和板载持久性未作推断。

阅读：[技术可行性与架构](docs/FEASIBILITY.md)、[本地档案](docs/PHASE019_PROFILES.md)、[性能测量](docs/PERFORMANCE.md)、[验证记录](docs/VALIDATION.md)、[研究来源 revision](docs/research-sources.json)。
