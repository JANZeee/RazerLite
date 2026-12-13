# 本机 USB 型号识别记录

RazerLite 根据 macOS 发布的 HID 属性识别下列键盘。所有接口须来自非虚拟 USB 设备，VID 为 `1532`，PID 与产品名均符合对应条目，且至少一个接口包含键盘 Usage `01:06`。产品名匹配仅忽略大小写和首尾空白。型号记录帮助核对身份。私有查询与写入还需通过独立的适配器检查。

## Razer Huntsman Signature Edition · 1532:02D8

2026-12-13 在本机只读枚举到五个 HID 接口，归属于同一 USB 设备。表中长度均为 macOS 报告的最大字节数。

| 接口号 | Usage Page / Usage | 观察结果 |
| --- | --- | --- |
| 0、1 | `01:06` | 键盘 |
| 2 | `01:02` | 鼠标，属于键盘的复合接口 |
| 3 | `0C:01` | 消费者控制，Feature 90 字节 |
| 5 | `FF00:00` | 厂商自定义，Input 和 Output 各 64 字节 |

五个接口的 `bcdDevice` 和 `VersionNumber` 均为 `0x0101`。尚未查询固件版本。0.17.0 根据官方 728 模块加入[手动试读亮度](PHASE017_HUNTSMAN.md)。在 [0.19.0 的被动枚举](PHASE019_PROFILES.md)中，五个接口均匹配，3 号接口描述符通过唯一无编号 720 位 Feature 报告检查。

[0.19.1 真机读取记录](PHASE0191_HUNTSMAN.md)确认本机曾读到配置 1、灯区 `05`、原始值 114（45%）。这次查询未测量可见亮度，也未确认当前生效的配置、灯效或实体快捷键。其他固件待核验。

[0.20.0 亮度设置](PHASE020_HUNTSMAN.md)要求先手动读到唯一背光区 `05` 和有效亮度。1% 至 100% 的滑块只做预览，每次提交需检查变更并单独确认。设置可能保存到设备，真实响应、可见效果和持久性尚未验证。本轮未向真机发送设置命令。应用不切换模式或配置，不同步其他板载槽位，未开放回报率、按键、灯效或触发行程修改。

- [雷蛇官方产品支持页（RZ03-0551）](https://mysupport.razer.com/app/answers/detail/a_id/20362)列出 Chroma RGB 和最高 8000 Hz 回报率。实际回报率尚未读取。[Synapse Web 发布说明](https://insider.razer.com/synapse-web-68/27-january-2026-beta-synapse-web-85964)确认网页版支持此型号。这里的 VID、PID 和接口信息取自本机枚举。
- [EasyRazer 支持表](https://github.com/janeblower/easyrazer/blob/master/docs/en/supported.md)列出 `1532:02D8`，其中灯光和模拟触发等实现标记为未经真机验证。[OpenRazer 固定版本的键盘目录](https://github.com/openrazer/openrazer/blob/477f4d6d3ab7e9deb6310d5bd3742560c5cbe80d/driver/razerkbd_driver.h)未收录该 PID。

### 0.16.0 键盘操作提示

[官方指南第 10 页](https://dl.razerzone.com/master-guides/RazerSynapse4/HUNTSMANSIGNATURE-00000728-en.pdf#page=10)列出 Fn + F11 调暗、Fn + F12 调亮。[第 13 页](https://dl.razerzone.com/master-guides/RazerSynapse4/HUNTSMANSIGNATURE-00000728-en.pdf#page=13)列出 Fn + 右 Ctrl + 数字键的十种灯效。Safe Mode 固定红光，详见[第 9 页](https://dl.razerzone.com/master-guides/RazerSynapse4/HUNTSMANSIGNATURE-00000728-en.pdf#page=9)。总览仅展示按键说明，操作由用户在实体键盘执行。应用不模拟按键，不检测当前模式或灯效。

[EasyRazer 型号定义](https://github.com/janeblower/easyrazer/blob/695830eb6d4f6a343d3e804c9d66ab4607fc1e09/crates/core/devices/1532-02D8.json)和[协议笔记](https://github.com/janeblower/easyrazer/blob/695830eb6d4f6a343d3e804c9d66ab4607fc1e09/docs/en/devices/huntsman-v3-analog/protocol.md)将此型号标为未实测。RazerLite 按官方产品 728 有线模块选择设置灯区和事务号，不轮试其他参数。可用[本地 WebHID 工具](../tools/webhid/README.md)对比系统与浏览器暴露的集合，不据此开启私有操作。

## Razer Reclusa Mini 65% · 1532:02F5

[原始识别记录](PHASE0112_RECLUSA_IDENTITY.md)保留了首次观察到的四个接口和当时的验证范围。后续适配见[键盘亮度](PHASE012_KEYBOARD_BRIGHTNESS.md)和[键盘电量与回报率](PHASE013_KEYBOARD_BASICS.md)。
