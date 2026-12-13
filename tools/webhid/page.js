"use strict";

const byId = id => document.getElementById(id);
const choose = byId("choose");
const copy = byId("copy");
const manual = byId("manual");
const ids = [byId("vid"), byId("pid")];
const message = text => { byId("status").textContent = text; };
const columns = ["集合", "Usage Page:Usage", "报文类型", "ID (hex)", "字段长度"];
let summary = "";

function reset() {
  byId("result").hidden = true;
  byId("entries").replaceChildren();
  manual.hidden = true;
  manual.value = summary = "";
  choose.disabled = !descriptor.supported(navigator.hid);
  message(choose.disabled ? descriptor.unsupported : "选择设备后，在浏览器弹窗中确认授权。");
}

function cell(parent, tag, text) {
  const node = document.createElement(tag);
  node.textContent = text;
  parent.append(node);
}

function render({ model, entries }) {
  const container = byId("entries");
  const lines = [`WebHID · ${model} · 仅可见字段，不含 Report ID 字节`];
  entries.forEach((rows, index) => {
    const title = `条目 ${index + 1} · ${model}`;
    cell(container, "h3", title);
    lines.push("", title);
    if (!rows.length) {
      const missing = "浏览器未提供可见集合。";
      cell(container, "p", missing);
      lines.push(missing);
      return;
    }
    const scroll = document.createElement("div");
    scroll.className = "scroll";
    const table = document.createElement("table");
    table.setAttribute("aria-label", title);
    for (const row of [columns, ...rows]) {
      const tr = table.insertRow();
      row.forEach(item => cell(tr, row === columns ? "th" : "td", item));
      lines.push(row.join("\t"));
    }
    scroll.append(table);
    container.append(scroll);
  });
  summary = lines.join("\n");
  byId("result").hidden = false;
}

ids.forEach(field => field.addEventListener("input", reset));
choose.addEventListener("click", async () => {
  reset();
  choose.disabled = true;
  ids.forEach(field => { field.disabled = true; });
  message("等待选择设备…");
  try {
    const result = await descriptor.select(navigator.hid, ids[0].value, ids[1].value);
    if (result.entries) render(result);
    message(result.message);
  } finally {
    ids.forEach(field => { field.disabled = false; });
    choose.disabled = false;
  }
});

copy.addEventListener("click", async () => {
  const text = summary;
  if (!text) return;
  try {
    await navigator.clipboard.writeText(text);
    if (text === summary) message("已复制描述符摘要，包含 VID、PID 与表格，不含设备名称或序列号。");
  } catch {
    if (text !== summary) return;
    manual.value = text;
    manual.hidden = false;
    manual.select();
    message("浏览器未允许自动复制，请按 ⌘C 手动复制。");
  }
});

reset();
