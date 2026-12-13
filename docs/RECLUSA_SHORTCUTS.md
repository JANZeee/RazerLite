# Reclusa Mini 65% 的实体快捷键

打开匹配的 Reclusa Mini 65% 的「设置」，展开「键盘快捷键」。以下组合键由用户在键盘上按下。展开和收起卡片不生成按键、不读写设备，也不启动动画或轮询。设置页原有的亮度和回报率读取流程仍独立运行。

## 亮度与电量

- 按 `Fn + [` 调暗，按 `Fn + ]` 调亮。
- **短按** `Fn + 退格键`，数字键显示电量。红色为 20% 及以下，橙色为 21–50%，黄色为 51–70%，绿色为 70% 以上。指示灯提供范围，应用不会据此推算百分比。
- 避免长按该组合键。按住 3 秒会切换无线节能模式，启用后会降低回报率、关闭灯光、暂停与雷云的连接。

## 灯效

按住 `Fn + 空格键`，再按一枚数字键。重复操作指的是再次按下同一组合键。

| 数字 | 灯效 | 重复操作 |
| --- | --- | --- |
| 1 | 关灯 | — |
| 2 | 常亮 | 换色 |
| 3 | 呼吸 | 换色 |
| 4 | 光谱循环 | — |
| 5 | 波浪 | 换方向 |
| 6 | 响应 | 换色 |
| 7 | 星光 | 换色 |
| 8 | 涟漪 | 换色 |
| 9 | 旋转 | 换方向 |
| 0 | 向外放射 | 换色 |

## 证据与边界

2026-12-13 对照 [Razer 简体中文用户指南](https://dl.razer.com/master-guides/RazerSynapse4/RECLUSAMINI65-00000756-zh-CN.pdf#page=13) 和 [Razer 英文用户指南](https://dl.razer.com/master-guides/RazerSynapse4/RECLUSAMINI65-00000756-en.pdf#page=13)。PDF 的第 9、10、13 页分别对应页脚 8、9、12，包含亮度、电量、节能模式警示和灯效表。文件 SHA-256 如下。

| 语言 | SHA-256 |
| --- | --- |
| 简体中文 | `174d1461af77e23d59bee0d55beeb935f6846613505e4e778c8b090869992232` |
| 英文 | `19d517df8b1ba1c8fba3bdfbb1fe3dfe60a4ce4ffee08841461cf7ce18b6a746` |

[官方产品模块](https://apps.razer.com/synapse/products/756/mw/main.4ac4b05541bb1859fa0e.js) 将产品 756 的接收器标为 757，其手册链接指向上述文件。卡片仅复用 [02F5 USB 接收器的现有识别条件](../Sources/RazerLiteCore/Devices/Keyboard/ReclusaLightingAdapter.swift)，并排除内置设备。它不为有线 02F4、蓝牙 02F6、Reclusa X 或 Huntsman 增加控制能力。

快捷键表中的数字仅表示键帽。公开的 [02F5 亮度证据](KEYBOARD_LIGHTING.md) 不足以验证接收器的 RGB 读写。此次没有执行实际按键、切换节能模式或发送灯效指令。当前设备的布局、快捷键自定义和工作模式可能影响结果。

运行 `./scripts/test.sh --filter ReclusaShortcutGuideTests` 核对型号限制、快捷键和重复按键规则。后续实机验收需分别记录键盘布局、工作模式、按键和可见变化，在明确确认前不改变设备设置。
