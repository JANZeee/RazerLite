"use strict";
const { test } = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const descriptor = require("./descriptor.js");

const target = { vendorId: 0x1532, productId: 0x02d8 };
const select = hid => descriptor.select(hid, "1532", "02d8");
const hidFor = collections => ({ requestDevice: async () => [{ ...target, collections }] });
const fields = (reportSize, reportCount) => ({ reportSize, reportCount });

test("启动不枚举，页面仅在点击按钮时请求设备，并阻止外部连接", () => {
  const file = name => fs.readFileSync(__dirname + "/" + name, "utf8");
  const code = file("page.js") + file("descriptor.js");
  assert.match(file("index.html"), /connect-src 'none'/);
  assert.match(code, /choose\.addEventListener\("click", async \(\) => \{[^]*?descriptor\.select\(/);
  assert.equal(code.match(/\.requestDevice\(/g).length, 1);
  assert.doesNotMatch(code, /\.open\(|inputreport|\.getDevices\(|\.(sendReport|sendFeatureReport|receiveFeatureReport)\(|innerHTML|localStorage|indexedDB|\bfetch\(/);
});

test("四位十六进制精确筛选，不读取名称、序列号或任何其他设备属性", async () => {
  const calls = [];
  const device = new Proxy({ ...target, collections: [] }, {
    get(object, key) {
      calls.push(key);
      return object[key];
    }
  });
  let options;
  const result = await select({ requestDevice: async filter => { options = filter; return [device]; } });
  assert.deepEqual(options, { filters: [target] });
  assert.deepEqual(calls, ["vendorId", "productId", "collections"]);
  assert.equal(result.model, "1532:02D8");
  assert.deepEqual(result.entries, [[]]);
});

test("其他品牌可按精确的 VID 和 PID 核对，独立展示多个条目", async () => {
  const other = { vendorId: 0x1234, productId: 0x000a };
  let options;
  const result = await descriptor.select({ requestDevice: async filter => {
    options = filter;
    return [{ ...other, collections: [] }, { ...other, collections: [{ usagePage: 1, usage: 2 }] }];
  } }, "1234", "000a");
  assert.deepEqual(options, { filters: [other] });
  assert.deepEqual(result.entries, [[], [["1", "0001:0002", "—", "—", "—"]]]);
});

test("输入非法时完全不弹出授权窗口", async () => {
  let called = false;
  const hid = { requestDevice() { called = true; } };
  for (const input of ["", "0x15", "1", "00000", "*", "02HG", "0010<"]) {
    assert.match((await descriptor.select(hid, input, "02D8")).message, /四位/);
    assert.match((await descriptor.select(hid, "1532", input)).message, /四位/);
  }
  assert.equal(called, false);
});

test("返回混合设备时丢弃整个结果，禁止显示不匹配的条目", async () => {
  const result = await select({ requestDevice: async () => [
    { ...target, collections: [] }, { ...target, productId: 0x02f5, collections: [] }
  ] });
  assert.equal(result.entries, undefined);
  assert.match(result.message, /不符/);
});

test("使用合成描述符核对报文类型、ID、位数与字节数，子集合单独计算", async () => {
  const result = await select(hidFor([
    { usagePage: 12, usage: 1, featureReports: [{ reportId: 0, items: [fields(8, 90)] }] },
    { usagePage: 0xff00, usage: 0,
      inputReports: [{ reportId: 2, items: [fields(8, 64)] }],
      outputReports: [{ reportId: 15, items: [fields(1, 5), fields(3, 1), fields(8, 63)] }],
      children: [{ usagePage: 0xff01, usage: 1, inputReports: [{ reportId: 2, items: [fields(8, 4)] }] }]
    }
  ]));
  assert.deepEqual(result.entries[0], [
    ["1", "000C:0001", "Feature", "00", "90 B"],
    ["2", "FF00:0000", "Input", "02", "64 B"],
    ["2", "FF00:0000", "Output", "0F", "64 B"],
    ["2.1", "FF01:0001", "Input", "02", "局部 32 bit"]
  ]);
});

test("不猜测缺失或非法长度，不假设非整字节的填充方式", async () => {
  const items = [[], [fields(8, 0)], [fields(-1, 1)], [fields(1.5, 2)], [fields(8, 65536)], [fields(3, 3)]];
  const result = await select(hidFor([{ usagePage: "<img>", usage: 1,
    featureReports: items.map(item => ({ reportId: "<script>", items: item })) }]));
  assert.deepEqual(result.entries[0].map(row => row.at(-1)), ["未知", "未知", "未知", "未知", "未知", "9 bit"]);
  assert.doesNotMatch(JSON.stringify(result), /img|script/);
});

test("不支持 WebHID、取消选择、权限拒绝和异常均无可复制结果", async () => {
  assert.equal((await select(null)).message, descriptor.unsupported);
  assert.match((await select({ requestDevice: async () => [] })).message, /未选择/);
  for (const [name, wording] of [["NotFoundError", /未选择/], ["AbortError", /未选择/],
    ["NotAllowedError", /许可/], ["SecurityError", /许可/], ["UnknownError", /重试/]]) {
    const result = await select({ requestDevice() { throw { name, message: "private-detail" }; } });
    assert.match(result.message, wording);
    assert.equal(result.entries, undefined);
    assert.doesNotMatch(JSON.stringify(result), /private-detail/);
  }
});
