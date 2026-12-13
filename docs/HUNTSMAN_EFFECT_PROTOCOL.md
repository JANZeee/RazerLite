# Huntsman Signature Edition · 有线灯效协议依据

2026-12-13，范围仅限 USB `1532:02D8`。以下为公开资料静态核对，未执行官方脚本，未将其打包进应用。[本轮实测与安全边界](PHASE021_CONFIGURATION.md)另列。[历史亮度试读](PHASE0191_HUNTSMAN.md)确认过背光区 `05`，灯效能力、配置读回、可见变化和断电保存需分别验证。

## 官方模块

Synapse Web 产品 728，位置为从零开始的 UTF-8 字节偏移。下列五份文件已重新下载核对 SHA-256。

| 模块 | SHA-256 | 核对位置 |
| --- | --- | --- |
| [产品配置](https://apps.razer.com/synapse/products/728/mw/main.039a833a917e40d6e5e4.js) | `1daa63ba4aec0c02323fbb79789b43b92c275de7bfa607209c1588c094723be2` | 21339 有线类，34112–34351 型号、PID、VID 和接口 3，34538 波浪方向轴，35500–36600 快捷效果选项 |
| [设备调用](https://apps.razer.com/synapse/products/728/mw/6737.5dcc84de849ac7bac4d0.js) | `7aa38e06aae21e936d1f9436f52ad7cfb18acaa2d77ec2bba9bc5e8dd57538dc` | 845045 设备类选择，860716 侧灯条设置，1298894–1299069 蓝牙分支的效果读取 |
| [事务初值](https://apps.razer.com/synapse/products/728/mw/3689.ed3344654365a007a41d.js) | `90acd66bdccfb6697b2bddb60d0a6fc3eda84541e52405b36f514c587c012d51` | 4933 从 0 开始 |
| [灯区与效果枚举](https://apps.razer.com/synapse/products/728/mw/3159.7946068e5d7e9ef3c334.js) | `b7b0748fc646fc1d2f4f3989f1d67fc5b7c41b1bee95830eccba02c685ba8bc8` | 10091 模块 90582，10246 背光区，11253 RGB 格式，11344 固件效果编号 |
| [有线 rzDevice25](https://apps.razer.com/synapse/products/728/mw/rzDevice25.f691a9c9ef363ddda896.js) | `f8f2372833de8e8960dbb52367a9fd4fa55f793bad55b5fbe92a7a19289319d7` | 47167–47726 命令表，78791 导入模块 90582，79100–81483 灯效编解码，111754–112106 封包，114309–115124 响应，116486 发送，204062–206731 方法入口 |

## 查询与应答

沿用[已核对的有线接口条件](PHASE017_HUNTSMAN.md)。接口 3 使用 90 字节无编号 Feature Report。第 1 字节为事务号，按 `00` 到 `1E` 循环。字节 5 是参数长度，6、7 是命令类和命令，参数从 8 开始。字节 88 为 2 至 87 的逐字节异或，字节 89 保留。字节序号从零开始。

下表请求按有线方法的默认长度 80 字节（`50`）构造，所列参数外补零。校验值由字段推算。选择配置 1 和灯区 05 是限定试读范围，不能推断配置 1 当前生效。

| GET | 参数开头 | 校验 | 应答参数的解释 |
| --- | --- | --- | --- |
| `0F/80` | 全零 | `DF` | 每组 5 字节依次为区域、更新率、数据类型、X、Y。仅接受已知单一背光区 `05` |
| `0F/81` | `05` | `DB` | 首字节应为目标区域，其后每字节为一个设备公布的效果编号 |
| `0F/82` | `01 05` | `D9` | 配置、区域、效果、标志、速率、颜色数，之后为每色 3 字节 RGB |

只解析应答实际声明的参数长度。核对事务号、命令、长度、分包、校验和状态。状态 `02` 表示该请求成功，`01` 为忙。遇到忙状态仅可有限次继续接收，不重发。区域或配置不符、颜色数据截断、重复或矛盾证据均应停止相应操作。未知效果保留原编号，不默认解释为关闭。能力列表与当前配置是两个独立结果。

## 设置字段与限制

有线模块 81017–81483 规定 `0F/02` 使用与效果读回相同的字段顺序，发送长度为 6 加颜色字节数。有线方法 205984–206731 将配置、具体区域、效果、标志、速率和颜色传入该编码器。表中省略配置 1 与背光区 05 的前缀。**设置只经过静态与模拟核对。** 本机读取验证了这组配置、区域和单色常亮的格式，未实测设置响应。

| 效果 | 候选参数后缀 | 限制 |
| --- | --- | --- |
| 静态单色 | `01 00 00 01 R G B` | 颜色顺序为红、绿、蓝，每色分量 8 位 |
| 单色呼吸 | `02 01 00 01 R G B` | 标志和颜色数均为 1，不能用随机呼吸替代 |
| 光谱循环 | `03 00 00 00` | 无颜色参数 |
| 波浪 | `04 direction 28 00` | 方向 01 向左、02 向右。速率固定为十进制 40，未开放自定义速率 |

上表依据产品配置 34538 的横向轴、248298 起的四项编号和设备调用模块 1805025–1807410。后者在 1805469 起定义各项标志，1806127 处右向为 2、默认方向为 1，1806264 为波浪固定速率 40，1806529 与 1806733 起为颜色解析和数组。只采用这套产品配置允许的两种横向方向。颜色数量由三字节 RGB 的组数决定。方向与肉眼看到的运动仍待实测。

在有线协议枚举中，`00` 为关闭，`05` 为响应，`06` 为涟漪，`07` 为星光，`08` 为自定义帧，`09` 为火焰，0C 为色轮。实机还报告了 0F，该编号保留原值，不根据键帽推测。快捷效果菜单编号与固件编号存在差异。设备公布某个编号也不足以证明可安全设置。官方共享模块中配置 1、区域 0 的效果查询位于蓝牙分支，区域 11 的设置针对侧灯条。两者都不能当作本机有线背光调用记录。

## 开源交叉核对

- EasyRazer 的 [02D8 清单](https://github.com/janeblower/easyrazer/blob/695830eb6d4f6a343d3e804c9d66ab4607fc1e09/crates/core/devices/1532-02D8.json#L1-L24)列出扩展协议和区域 05。[V3 资料](https://github.com/janeblower/easyrazer/blob/695830eb6d4f6a343d3e804c9d66ab4607fc1e09/docs/en/devices/huntsman-v3-analog/protocol.md#L5-L51)明确 02D8 未实测。该族配置 0 作为工作副本，非零配置可能写入闪存。切换驱动模式可能改变活动槽和 Snap Tap。不能据此保证 02D8 临时写入、固定事务 `1F` 或 LampArray 可用。[效果模板](https://github.com/janeblower/easyrazer/blob/695830eb6d4f6a343d3e804c9d66ab4607fc1e09/crates/core/protocols/extended.json#L2-L15)及[编解码](https://github.com/janeblower/easyrazer/blob/695830eb6d4f6a343d3e804c9d66ab4607fc1e09/crates/core/src/lighting.rs#L138-L201)可交叉核对字段和应答补零。不要复制其设置灯效后另写亮度的流程。
- OpenRazer 的[键盘清单](https://github.com/openrazer/openrazer/blob/d2ef6275b0a4b8accc30df10993dd0c2ed7f26dd/driver/razerkbd_driver.h#L116-L135)和 OpenRGB 的[产品表](https://gitlab.com/CalcProgrammer1/OpenRGB/-/blob/8e12f5b645977b1445a01595d0fe9942b04d8e0e/Controllers/RazerController/RazerDevices.h#L125-127)未找到 02D8。OpenRazer 的[扩展命令](https://github.com/openrazer/openrazer/blob/d2ef6275b0a4b8accc30df10993dd0c2ed7f26dd/driver/razerchromacommon.c#L481-L544)、[光谱和呼吸](https://github.com/openrazer/openrazer/blob/d2ef6275b0a4b8accc30df10993dd0c2ed7f26dd/driver/razerchromacommon.c#L605-L678)可核对负载。不同型号的波浪方向取值有差异。其[活动槽读取](https://github.com/openrazer/openrazer/blob/d2ef6275b0a4b8accc30df10993dd0c2ed7f26dd/driver/razerkbd_driver.c#L706-L731)仅列出其他型号。
- OpenSynapse 的[键盘清单](https://github.com/A1mAssist/OpenSynapse/blob/70457b7d297f59bf8c7d16093cf0b3963e56f0bb/src/OpenSynapse.Windows/Devices/RazerKeyboardService.cs#L47-L94)将 02D8 归入 `0F` 类。[协议实现](https://github.com/A1mAssist/OpenSynapse/blob/70457b7d297f59bf8c7d16093cf0b3963e56f0bb/src/OpenSynapse.Windows/Protocols/RazerLegacyChromaProtocol.cs#L27-L140)同样使用 80 字节 GET，但默认区域来自 BLE。[早期矩阵表](https://github.com/A1mAssist/OpenSynapse/blob/dd82dfeb9aefacf0cf37836f45b8839015742663/docs/CHROMA_SUPPORTED_DEVICES.md#L209)引用 02CF，不能据此开放逐键写入。

实际设置需独立核对型号、版本、配置、区域和能力，明确确认一次具体变更。禁止自动切换驱动模式或配置槽、强占灯光控制、试探其他事务号或追加恢复命令。即使应答和读回均成功，也应单独确认灯光的可见效果。
