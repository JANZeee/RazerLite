# WebHID 描述符核对

本工具供开发时对照浏览器与原生 HID 的可见范围，独立于 macOS 应用和构建脚本。默认目标是 Huntsman Signature Edition `1532:02D8`。更改 VID 和 PID 可以核对其他型号和品牌。

## 在 Mac 上使用

在项目根目录执行以下命令，或将本目录的 `index.html` 拖入支持 WebHID 的桌面版 Chrome 或 Edge。

```sh
open -a "Google Chrome" tools/webhid/index.html
```

1. 确认两个 ID，每项四位十六进制，不带 `0x`。本工具没有全设备模式。
2. 点击“选择设备…”。仅当你愿意授权时，在浏览器的选择框中确认设备。可以随时取消。浏览器可能记住该站点的设备权限，用完可在浏览器网站设置中撤销。
3. 对照原生工具被动枚举的 Usage 和长度。需要分享时点“复制脱敏摘要”。如果自动复制受限，可以按 ⌘C 手动复制选中的文字。

若浏览器限制本地文件的 WebHID 权限，可使用回环地址。从项目根目录运行下方命令，仅共享本工具目录，然后手动打开 [本机页面](http://127.0.0.1:8765)。用完按 Ctrl+C 停止服务，建议撤销该地址的设备权限再复用同一端口。此备选方式需要本机已有 Python 3。

```sh
python3 -m http.server 8765 --bind 127.0.0.1 --directory tools/webhid
```

## 如何解读结果

- 工具只在点击后调用一次 [requestDevice](https://developer.mozilla.org/en-US/docs/Web/API/HID/requestDevice)，再次核对返回对象的 VID/PID 后遍历 [collections](https://developer.mozilla.org/en-US/docs/Web/API/HIDDevice/collections)。不打开设备，不监听输入，不发送、接收或保存报文，不联网。页面只保留本次摘要，重新选择或修改 ID 会清空结果。浏览器权限与剪贴板由系统管理。
- 条目编号与集合路径仅表示本次显示顺序。输入、输出和特征报文分开列出，Report ID 采用十六进制。表格不包含设备名、序列号、蓝牙地址或时间。VID/PID 和报文布局仍可能识别型号。
- 对每条报文单独合计 [reportSize × reportCount](https://github.com/chromium/chromium/blob/main/third_party/blink/renderer/modules/hid/hid_report_item.idl)，计入已声明的填充位，不计 Report ID 字节。非整字节显示位数，信息缺失时标为未知。[子集合](https://github.com/chromium/chromium/blob/main/third_party/blink/renderer/modules/hid/hid_report_info.idl)仅覆盖局部字段，不叠加到父集合。
- 浏览器可能[隐藏受保护的集合](https://developer.chrome.com/docs/capabilities/hid)，同一台外设也可能对应多个条目。请勿用条目序号推断 USB 接口号、实体设备数或连接方式。[本机记录](../../docs/OBSERVED_MODELS.md)中的 90 和 64 字节是系统报告的最大值。即使长度一致，也无法据此推断亮度命令、固件兼容或读写权限。

## 无设备测试

本地页面无需安装依赖。自动测试使用 Node.js 内置测试模块，无需安装 npm 包。

```sh
node --test tools/webhid/descriptor.test.js
```

测试使用合成描述符，覆盖筛选、权限、取消、异常、脱敏、层级与长度计算。未对真实设备发起浏览器授权或报文操作。真实浏览器的授权结果和该型号可见的集合仍待用户自愿核对。
