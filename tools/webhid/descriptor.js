"use strict";

const descriptor = (() => {
  const valid = (value, max) => Number.isInteger(value) && value >= 0 && value <= max;
  const hex = (value, width = 4) => valid(value, width === 4 ? 65535 : 255)
    ? value.toString(16).toUpperCase().padStart(width, "0") : "未知";

  // A subcollection describes a portion of a report. Never add it to its parent.
  function length(items, partial) {
    if (!Array.isArray(items) || !items.length) return "未知";
    let bits = 0;
    for (const { reportSize, reportCount } of items) {
      if (!valid(reportSize, 65535) || !valid(reportCount, 65535) || !reportSize || !reportCount) return "未知";
      bits += reportSize * reportCount;
      if (!Number.isSafeInteger(bits)) return "未知";
    }
    if (partial) return `局部 ${bits} bit`;
    return bits % 8 ? `${bits} bit` : `${bits / 8} B`;
  }

  function rows(collections) {
    const output = [];
    function walk(list, prefix) {
      for (const [index, collection] of list.entries()) {
        const path = prefix + (index + 1);
        const usage = hex(collection.usagePage) + ":" + hex(collection.usage);
        const before = output.length;
        for (const type of ["Input", "Output", "Feature"]) {
          const reports = collection[type.toLowerCase() + "Reports"] ?? [];
          for (const { reportId, items } of reports) {
            output.push([path, usage, type, hex(reportId, 2), length(items, !!prefix)]);
          }
        }
        if (output.length === before) output.push([path, usage, "—", "—", "—"]);
        walk(collection.children ?? [], path + ".");
      }
    }
    walk(collections, "");
    return output;
  }

  const unsupported = "当前页面无法使用 WebHID。请用桌面版 Chrome 或 Edge 打开本地文件，或使用本地回环地址。";
  const cancelled = "未选择设备。若列表为空，请核对 VID、PID 与浏览器权限。";
  const supported = hid => typeof hid?.requestDevice === "function";

  async function select(hid, vid, pid) {
    if (!supported(hid)) return { message: unsupported };
    if (![vid, pid].every(text => /^[0-9a-f]{4}$/i.test(text.trim()))) {
      return { message: "VID 和 PID 各需四位十六进制数字，例如 1532 和 02D8。" };
    }
    const vendorId = parseInt(vid, 16);
    const productId = parseInt(pid, 16);
    try {
      const devices = await hid.requestDevice({ filters: [{ vendorId, productId }] });
      if (!devices.length) return { message: cancelled };
      if (devices.some(device => device.vendorId !== vendorId || device.productId !== productId)) {
        return { message: "返回的设备与筛选条件不符，已丢弃结果。" };
      }
      return {
        message: `已取得 ${devices.length} 个 WebHID 条目。快照不会自动刷新。`,
        model: hex(vendorId) + ":" + hex(productId),
        entries: devices.map(device => rows(device.collections))
      };
    } catch (error) {
      if (["NotFoundError", "AbortError"].includes(error?.name)) return { message: cancelled };
      if (["NotAllowedError", "SecurityError"].includes(error?.name)) {
        return { message: "未获得访问许可，请检查浏览器的网站权限。" };
      }
      return { message: "无法解析描述符，请检查设备连接后重试。" };
    }
  }

  return { supported, unsupported, select };
})();

if (typeof module === "object") module.exports = descriptor;
