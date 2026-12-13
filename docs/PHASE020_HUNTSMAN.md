# RazerLite 0.20.0 · Huntsman 亮度设置

有线 Huntsman Signature Edition（`1532:02D8`）支持手动读取后预览亮度，每次提交都需要明确确认。**本轮没有向真机发送亮度 SET。** [0.19.1 的真机记录](PHASE0191_HUNTSMAN.md)仅证明当时读到配置 1、灯区 `05`、原始值 114（45%），不能作为本次设置的基线。

## 使用与保护

1. 在总览手动读取亮度。要求[同一个 USB 设备的五个接口](OBSERVED_MODELS.md)全部匹配，两项版本属性均为 `0x0101`，接口 3 只提供无编号的 720 位 Feature 报告。只有读到唯一背光区 `05` 和有效亮度后，才能预览 1% 至 100%。拖动滑块仅改变本地目标。
2. 检查变更时重新读取配置 1。显示百分比或原始值与目标相同就停止，例如 113 和 114 均显示 45%。核对型号、当前值和目标后再确认。每次确认仅对应当前连接、一次设置，检查结果 60 秒后失效。
3. 确认后打开新会话，复核完整 USB 组、灯区和原始值。任何一项变化都中止设置。提交后先检查响应，再独立查询灯区和亮度。只有原始值、百分比和连接均符合预期才报告配置读回成功。
4. 提交后若响应异常或读回不符，设置可能已生效。应用显示结果未确认，停止操作，不重发、不回滚。若中途断连或休眠，应用丢弃旧会话结果。重连后需要手动重新读取。忙状态仅再次接收，每条命令最多接收 16 次。

## 公开依据与实现范围

静态核对 Synapse Web 产品 728 的有线模块。下列位置为从零开始的 UTF-8 字节偏移，文件哈希见 [0.17.0 核查记录](PHASE017_HUNTSMAN.md)。

| 官方模块 | 核对结果 |
| --- | --- |
| [产品配置](https://apps.razer.com/synapse/products/728/mw/main.039a833a917e40d6e5e4.js) 21324、21446、34585–34868 | 有线 `rzDevice25`，未启用双模式亮度，未指定其他默认灯区。板载功能包含亮度，应按设置可能保存到设备处理。 |
| [普通调光](https://apps.razer.com/synapse/products/728/mw/6737.5dcc84de849ac7bac4d0.js) 710325–710946、918710–918768 | 设置配置 1，默认选全部灯区 `00`。背光区编号为 `05`。 |
| [有线协议](https://apps.razer.com/synapse/products/728/mw/rzDevice25.f691a9c9ef363ddda896.js) 47822、81970–82332、207097–207473 | GET 将 `00` 解析为首个具体灯区。SET 直接传入 `00`，命令 `0F/04` 的三个参数为 `01 00 raw`，其中 `raw = floor(百分比 × 255 / 100)`。 |
| [事务初值](https://apps.razer.com/synapse/products/728/mw/3689.ed3344654365a007a41d.js) 4933 及有线协议 111827–111980 | 从 `00` 递增到 `1E` 再归零。按此规则推导确认后同一会话的事务顺序。 |

[设置服务](../Sources/RazerLiteCore/Services/DeviceControlService/HuntsmanBrightnessControlService.swift)在每条命令前核对 USB 组。手动读取、准备确认分别只做两条 GET。确认后的完整顺序如下，任一步失败即停止。

| 事务 | 命令 | 作用 |
| --- | --- | --- |
| `00`、`01` | `0F/80`、`0F/84` | 复核唯一灯区 `05` 与配置 1 的原始亮度 |
| `02` | `0F/04` | 消耗一次性许可，仅提交一次配置 1、全部灯区 `00` 的目标值 |
| `03`、`04` | `0F/80`、`0F/84` | 响应通过后重新查询灯区和亮度 |

**SET 响应校验是保守的模拟假设。** 有线协议 81531、114286、114769、115124 按返回长度截取数据并读取前三个参数，未要求响应恰好三字节或全部回显。[本地解码器](../Sources/RazerLiteCore/Core/Protocol/HuntsmanBrightnessProtocol.swift)要求成功响应的参数完整等于 `01 00 raw`。若硬件返回空响应、具体灯区 `05` 或其他布局，应用会停止并报告未确认。不能从 SET 请求长度推断真实响应格式。

## 尚待真机验证

官方[上层流程](https://apps.razer.com/synapse/products/728/mw/6737.5dcc84de849ac7bac4d0.js)初始化时可能切入驱动模式（174683、843118），调光后还可能按当前档案同步其他板载槽位（1232412、1238702、711322、778748）。RazerLite 不切换模式或配置，不同步其他槽位，不更改熄灯计时或灯效，也不通过档案、命令行或自动刷新提交此设置。

实际固件、当前模式和生效配置均未知。首次真机验证须单独确认目标及可能的持久化影响，避免其他程序同时调光。分别记录响应是否通过、独立查询结果和用户观察到的灯光变化。断电保存、其他固件和与官方驱动并发工作仍需独立验证。

## 本版验证记录

2026-12-13，macOS 27.3（26C5056a）、Apple Silicon、Swift 6.4，版本 0.20.0（34）。

- Swift Testing 通过 407 项测试，覆盖 63 个测试组。新增[协议与传输测试](../Tests/RazerLiteCoreTests/HuntsmanBrightnessControlTests.swift)和[会话测试](../Tests/RazerLiteCoreTests/HuntsmanBrightnessSessionTests.swift)。覆盖目标边界、完整报文、设备忙、错误回显、超时和读回不一致，也检查了旧确认、重复确认、取消、过期、睡眠和重连。设备忙时仅继续接收，不重发。
- 原生离线应用输出 42 张界面图。检查了明暗主题、亮度读取、确认及模拟读回。60% 改为 35% 只发生在模拟服务中。自动化调用了管理器和渲染器，未替代真实鼠标拖动、键盘导航或关闭菜单交互测试。
- Release 构建成功。命令行通过 17 项无效参数或目标拒绝检查和 2 项被动发现检查，隔离安装测试通过 13 项，WebHID 描述符测试通过 8 项。命令行没有键盘设置入口。
- 12:31:55 UTC 的被动枚举显示 Viper V4 Pro 与 Huntsman Signature Edition 各五个接口。两者都匹配当前适配器。Huntsman 初始只开放发现与手动亮度查询。没有其他品牌硬件样本。本次未发真机私有查询或设置。
- 本地 arm64 ZIP 解压后通过严格签名检查。使用 ad hoc 签名，未做 Developer ID 签名或公证。没有替换已安装的版本。构建工具仍提示部分 Command Line Tools 的链接搜索目录缺失，未阻止构建和测试。

### 复测与调试

从项目根目录运行下列命令。离线验证输出写到新目录，失败时检查其中的 `error.txt`。逐条排查可先运行 `./scripts/test.sh --filter HuntsmanBrightness`，本版单独复跑了 3 个测试组共 22 项。离线应用选择「跨品牌 · 键盘与蓝牙鼠标」可手动测试滑条和取消流程。

```sh
./scripts/test.sh
./scripts/build-scenarios.sh
dest="$(mktemp -d "$PWD/build/huntsman-views-XXXXXX")"
"$(realpath build/RazerLite-Scenarios.app)/Contents/MacOS/RazerLite" --validate-capabilities-dir "$dest"
cat "$dest/success.txt"
./scripts/build-app.sh release
python3 scripts/test-probe.py
python3 scripts/test-install.py
node --test tools/webhid/descriptor.test.js
./build/razerlite-probe --include-inputs
xcrun swift scripts/measure-profiles.swift --process-only --seconds 30
```

### 资源样本与限制

窗口测量期间桌面已锁定，脚本在 10 秒内未观察到可用主窗口。丢弃这些尝试，未记录窗口耗时或前后台切换结果。新增[只采样进程模式](PERFORMANCE.md#只采样独立进程)，把窗口状态未知的样本单独保存。已检查冲突参数和无效采样时长会被拒绝。

12:34:07 UTC 开始对隔离 Release 副本采样，预热 10 秒，每秒记录一次，共 30.01 秒。桌面锁定，旧版与雷蛇后台未主动退出。进程平均 CPU 为单个逻辑核心的 0.086%，物理内存占用中位数为 59.03 MiB，范围 44.52 至 59.06 MiB。仅为一次短时进程样本。不能代表可见窗口、关闭窗口后仅菜单栏运行、主动调光或长期使用时的资源占用。后续需在桌面可用时复测。
