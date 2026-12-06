// 真实控制器/轨道/渲染器联测：最小显示区满轨时，自发弹幕仍立即带框上屏。
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const assert = require('node:assert/strict');
const ts = require(process.env.ARK_TYPESCRIPT || 'D:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const root = path.join(__dirname, '../entry/src/main/ets');
const modules = new Map();
function load(relative) {
  if (modules.has(relative)) return modules.get(relative);
  const source = fs.readFileSync(path.join(root, relative + '.ets'), 'utf8');
  const output = { exports: {} };
  const compiled = ts.transpileModule(source, { compilerOptions: {
    module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020
  } }).outputText;
  vm.runInNewContext(compiled, {
    module: output, exports: output.exports, console,
    AppStorage: { setOrCreate() {}, get() {} },
    setTimeout() { return 1 }, clearTimeout() {},
    require(name) {
      if (name.includes('Logger')) return { logInfo() {}, logWarn() {}, logError() {} };
      if (name === '@kit.NetworkKit') return { http: { createHttp: () => ({}) } };
      if (name.startsWith('@') || name.includes('SignUtils')) return {};
      return load(path.posix.normalize(path.posix.join(path.posix.dirname(relative), name)));
    }
  }, { filename: relative });
  modules.set(relative, output.exports);
  return output.exports;
}
const { DanmakuItem, DanmakuConfig, DanmakuType } = load('model/DanmakuItem');
const { createSentDanmaku } = load('services/DanmakuService');
const { DanmakuController } = load('services/DanmakuController');

function canvas() {
  const calls = [];
  const stack = [];
  const ctx = {
    font: '28px sans-serif', globalAlpha: 1, fillStyle: '', strokeStyle: '', lineWidth: 0,
    clearRect() {},
    measureText(text) { return { width: text.length * (Number(/([\d.]+)px/.exec(this.font)?.[1]) || 28) } },
    fillText(text, x, y) { calls.push({ kind: 'text', text, x, y, alpha: this.globalAlpha }) },
    strokeText() {},
    fillRect(x, y, w, h) { calls.push({ kind: 'fill', color: this.fillStyle, x, y, w, h }) },
    strokeRect(x, y, w, h) { calls.push({ kind: 'frame', color: this.strokeStyle, x, y, w, h }) },
    save() { stack.push({ fillStyle: this.fillStyle, strokeStyle: this.strokeStyle,
      globalAlpha: this.globalAlpha, lineWidth: this.lineWidth, shadowBlur: this.shadowBlur }) },
    restore() { Object.assign(this, stack.pop()) }
  };
  return { ctx, calls };
}
function setup(area = 0.1) {
  const config = new DanmakuConfig({ displayArea: area, maxCount: 1, opacity: 1 });
  const controller = new DanmakuController(config);
  const drawing = canvas();
  controller.setRenderContext(drawing.ctx);
  controller.setCanvasSize(440, 247.5);
  controller.currentTime = 5000;
  return { config, controller, ...drawing };
}
let count = 0;
for (const [mode, type] of [[1, DanmakuType.ROLL], [4, DanmakuType.BOTTOM], [5, DanmakuType.TOP]]) {
  const { controller, config, calls } = setup();
  assert.equal(controller.trackManager.trackRows, 1);
  const ordinary = new DanmakuItem({ content: '原有弹幕', time: 5000, type });
  controller.addDanmaku(ordinary);
  assert.equal(ordinary.track, 0);
  // 注入前缓存已经存在：自发项不能在下一轮候选更新时消失。
  controller.cachedCandidates = [ordinary];
  controller.lastUpdateTime = 5000;
  const own = createSentDanmaku(123 + mode, '我发的', 2000, mode, 0xFFFFFF, 25);
  calls.length = 0;
  controller.addDanmaku(own);
  assert.equal(own.isSelf, true);
  assert.equal(own.time, 5000, '加载等待不应吃掉本地回显的停留时间');
  assert.equal(own.track, 0, '满轨时自发项必须获得唯一可见行');
  assert.equal(own.dropped, false);
  assert.ok(own.x >= 0 && own.x < 440 && own.y > 0 && own.y < 247.5);
  assert.ok(calls.some(c => c.kind === 'text' && c.text === own.content && c.alpha > 0),
    '暂停时发送也应立即画出文字，静止弹幕不能停在透明度为零的首帧');
  assert.ok(calls.some(c => c.kind === 'frame' && c.color === '#FFD54F'), '立即显示金色外框');
  assert.equal(ordinary.missed, true, '同一可见行的普通弹幕让位，避免叠字');
  config.showScroll = config.showTop = config.showBottom = false;
  config.keywordFilterEnabled = true;
  config.blockKeywords = ['我发的'];
  config.blockWeight = 11;
  config.maxCount = 0;
  controller.updateVisibleDanmaku();
  assert.ok(controller.visibleDanmaku.includes(own), '类型、关键词、权重和数量限制不得吞掉自发回显');
  assert.equal(controller.visibleDanmaku.includes(ordinary), false);
  controller.currentTime += 2000;
  controller.updateVisibleDanmaku();
  assert.ok(controller.visibleDanmaku.includes(own), '刷新后不丢失已上屏自发项');
  count++;
}

// 发出时有多行，随后缩到最小区域：自发项应迁入剩余行。
{
  const { controller, config } = setup(1);
  const own = createSentDanmaku(200, '缩小区域', 5000, 1, 0xFFFFFF, 25);
  controller.addDanmaku(own);
  own.track = 5;
  own.y = controller.trackManager.trackBaselineY(5, 'scroll');
  config.displayArea = 0.1;
  controller.applyDisplaySettings(440, 247.5);
  assert.equal(own.track, 0);
  assert.equal(own.missed, false);
  assert.ok(controller.visibleDanmaku.includes(own));
  assert.ok(own.y < 40);
  count++;
}

// 高密度优化不能取消自发外框，绘制外框也不能污染普通文字的 Canvas 样式缓存。
{
  const { controller, config, calls, ctx } = setup();
  config.massiveMode = true;
  config.massiveThreshold = 0;
  config.borderWidth = 0;
  const own = createSentDanmaku(201, '高密度', 5000, 1, 0xFFFFFF, 25);
  controller.addDanmaku(own);
  assert.ok(calls.some(c => c.kind === 'frame' && c.color === '#FFD54F'));
  assert.equal(ctx.fillStyle, own.getColorString());
  const normal = new DanmakuItem({ content: '普通', time: 5000 });
  normal.track = 0;
  normal.x = 50;
  normal.y = own.y;
  normal.width = 56;
  calls.length = 0;
  controller.renderer.render([normal], 5000, 0);
  assert.equal(calls.some(c => c.kind === 'frame'), false, '普通弹幕不画自发外框');
  // 被自发优先逻辑移除的滚动项不能让另一套轨道永久占满。
  const tm = controller.trackManager;
  const stale = new DanmakuItem({ content: '让位后', type: DanmakuType.REVERSE });
  tm.assignTrack(stale, 5000);
  stale.missed = true;
  const next = new DanmakuItem({ content: '后来的', type: DanmakuType.REVERSE });
  assert.equal(tm.assignTrack(next, 5000), 0);
  count++;
}
console.log(`PASS self danmaku priority: ${count} scenario groups (rolling/top/bottom, paused, filters/cap, resize, frame/state)`);
