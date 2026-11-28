/**
 * 竖片进出小窗「错位一帧」回归（2026-11-28）。
 *
 * 真机反馈：竖片进入小窗时有一帧「被放大的左上角画面」，恢复时有一帧「缩小到左上角的小画面」；
 * 横片没有。逐帧对照后确认不是快照/尺寸策略的问题，而是**同一帧里两个尺寸基准不一致**：
 *
 *   · 竖屏非全屏走 `portraitBase + scale`（基准框 = 竖屏最大可视区域，scale = 可见/基准）；
 *   · 进小窗/恢复时 `minimizingToPip_` 把盒子切成「可见尺寸 + scale=1」，
 *     但内层持久 XComponent 原先只在 `onAreaChange` 里回写尺寸，而 `onAreaChange` 是**布局之后**
 *     才回调 ⇒ 内层晚一帧。这一帧盒子已经变小、内层还是满高基准框，被 `.clip(true)` 裁成左上角，
 *     就是「放大」；恢复方向反过来，是「缩小」。
 *   · 横片/方片基准框 == 可见尺寸（`portraitScaleFactor()` 恒 1），没有切换，所以不闪。
 *
 * 修法：改 `minimizingToPip_` 的同时显式 `syncSurfaceToPipGeometry()`，让内层尺寸与盒子同帧生效。
 * 本脚本锁住：
 *   ① 四个切换点（进入 / 进入失败回滚 / 恢复开始 / 恢复完成）都必须紧跟着同步，中间不得 await；
 *   ② `onAreaChange` 仍然保留回写（拖面板等其它几何变化要靠它）；
 *   ③ 同步用的尺寸必须和盒子表达式逐项一致（可见 ↔ ovVideo，基准 ↔ portraitBase），否则会换成另一种错位；
 *   ④ 行为：竖片两个方向分别写 217.7/387 与 418.5/744，横片两向相等，非该通道不写。
 */
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const assert = require('node:assert/strict');
const ts = require(process.env.ARK_TYPESCRIPT || 'D:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');

const source = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/pages/VideoPlayerPage.ets'), 'utf8')
  .replace(/\r\n/g, '\n');

function section(start, end) {
  const from = source.indexOf(start);
  assert.ok(from >= 0, `missing start: ${start}`);
  const to = source.indexOf(end, from + start.length);
  assert.ok(to > from, `missing end: ${end}`);
  return source.slice(from, to);
}

// ---- ① 四个切换点必须同帧同步 ----
function assertFlagThenSync(slice, flag, label) {
  const re = new RegExp(`this\\.minimizingToPip_ = ${flag};[\\s\\S]{0,220}?this\\.syncSurfaceToPipGeometry\\(\\);`);
  assert.ok(re.test(slice), `${label}: minimizingToPip_ = ${flag} 之后必须紧接 syncSurfaceToPipGeometry()`);
  const gap = slice.slice(slice.indexOf(`this.minimizingToPip_ = ${flag};`),
    slice.indexOf('this.syncSurfaceToPipGeometry();', slice.indexOf(`this.minimizingToPip_ = ${flag};`)));
  assert.doesNotMatch(gap, /\bawait\b/, `${label}: 切尺寸与同步之间不得 await（会让盒子先单独生效一帧）`);
}

const minimize = section('private async minimizeToFloatingNode(): Promise<void> {', 'private clearEnteringPipCover(): void {');
assertFlagThenSync(minimize, 'true', '进入小窗');
assertFlagThenSync(section('logWarn(\'[Minimize:node] openWithNode failed\');', 'this.clearEnteringPipCover();'), 'false', '进入失败回滚');

const restoreBegin = section('private beginExistingPageFloatingRestore(): void {', 'private onFloatingPiPActiveChanged(): void {');
assertFlagThenSync(restoreBegin, 'true', '恢复开始');

const restoreDone = section('private finishNodeRestore(): void {', 'private finishFloatingRestore(): void {');
assertFlagThenSync(restoreDone, 'false', '恢复完成');
assert.ok(restoreDone.indexOf('this.surfaceNode.moveToPageHost();') < restoreDone.indexOf('this.minimizingToPip_ = false;'),
  '恢复完成必须先 moveToPageHost（拿到系统交还的 Surface）再切回基准尺寸');

// ---- ② onAreaChange 回写必须保留（拖面板等其它几何变化）----
assert.match(source, /\.onAreaChange\(\(_oldArea: Area, newArea: Area\) => \{\s*this\.surfaceNode\.resize\(Number\(newArea\.width\) \|\| 1, Number\(newArea\.height\) \|\| 1\);\s*\}\)/,
  'onAreaChange 仍要回写 Surface 尺寸，不能因为新增同步就删掉');

// ---- ③ 同步尺寸必须与盒子表达式一致 ----
const syncBody = section('private syncSurfaceToPipGeometry(): void {', '\n  }');
assert.match(syncBody, /if \(!this\.portraitScaleByTransform\(\)\) return;/, '同步只在 portraitBase+scale 通道生效');
assert.match(syncBody, /this\.minimizingToPip_ \? this\.ovVideoW\(\) : this\.portraitBaseW\(\)/, '宽度：可见 ↔ ovVideoW / 基准 ↔ portraitBaseW');
assert.match(syncBody, /this\.minimizingToPip_ \? this\.ovVideoH\(\) : this\.portraitBaseH\(\)/, '高度：可见 ↔ ovVideoH / 基准 ↔ portraitBaseH');
assert.match(syncBody, /this\.surfaceNode\.resize\(/, '必须同步内层持久 Surface 的尺寸');

// 盒子/scale 表达式（两个 Surface 槽位）必须继续用同一组基准
for (const expr of [
  /\.width\(this\.referenceSecondSurfaceActive \? this\.referenceWarmSurfaceWidth\(\) : \([^\n]*this\.portraitScaleByTransform\(\) \? \(this\.minimizingToPip_ \? this\.ovVideoW\(\) : this\.portraitBaseW\(\)\) : this\.ovVideoW\(\)\)/,
  /\.height\(this\.referenceSecondSurfaceActive \? this\.referenceWarmSurfaceHeight\(\) : \([^\n]*this\.portraitScaleByTransform\(\) \? \(this\.minimizingToPip_ \? this\.ovVideoH\(\) : this\.portraitBaseH\(\)\) : this\.ovVideoH\(\)\)/,
  /\.scale\(\{[^\n]*\(this\.minimizingToPip_ \? 1 : this\.portraitScaleFactor\(\)\)/,
]) assert.match(source, expr, '盒子几何表达式必须与同步方法同源');

// ---- ④ 行为 ----
const methodStart = source.indexOf('  private syncSurfaceToPipGeometry(): void {');
const methodEnd = source.indexOf('\n  }', methodStart) + '\n  }'.length;
const context = { exports: {}, logInfo() {}, logWarn() {} };
vm.runInNewContext(ts.transpileModule(`export class Page {
  ${source.slice(methodStart, methodEnd)}
}`, {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
}).outputText, context);

function makePage(aspect, visibleW, visibleH) {
  const page = new context.exports.Page();
  const calls = [];
  const cw = 440; const ch = 744;
  Object.assign(page, {
    minimizingToPip_: false,
    ar: aspect,
    cw, ch,
    portraitScaleByTransform: () => true,
    ovVideoW: () => visibleW,
    ovVideoH: () => visibleH,
    portraitBaseW: function () { return Math.max(1, Math.min(Math.max(1, cw), Math.max(1, ch) * Math.max(0.2, this.ar || 16 / 9))); },
    portraitBaseH: function () { return Math.max(1, this.portraitBaseW() / Math.max(0.2, this.ar || 16 / 9)); },
    surfaceNode: { resize: (w, h) => calls.push([w, h]) }
  });
  return { page, calls };
}

// 竖片 9:16：基准 = 744*9/16 = 418.5 x 744；可见 = 217.67 x 387
{
  const { page, calls } = makePage(9 / 16, 217.66666666666666, 387);
  page.minimizingToPip_ = true; page.syncSurfaceToPipGeometry();
  page.minimizingToPip_ = false; page.syncSurfaceToPipGeometry();
  assert.equal(calls.length, 2);
  assert.ok(Math.abs(calls[0][0] - 217.66666666666666) < 1e-6, '进入小窗按可见宽同步');
  assert.ok(Math.abs(calls[0][1] - 387) < 1e-6, '进入小窗按可见高同步');
  assert.ok(Math.abs(calls[1][0] - 418.5) < 1e-6, '恢复按基准宽同步');
  assert.ok(Math.abs(calls[1][1] - 744) < 1e-6, '恢复按基准高同步');
}

// 横片 16:9：基准 == 可见（440 x 247.5），两向数值相同 —— 这就是横片本来不闪的原因
{
  const { page, calls } = makePage(16 / 9, 440, 247.5);
  page.minimizingToPip_ = true; page.syncSurfaceToPipGeometry();
  page.minimizingToPip_ = false; page.syncSurfaceToPipGeometry();
  assert.deepEqual(calls, [[440, 247.5], [440, 247.5]]);
}

// 不在该通道（全屏/横屏/连刷/fill 等）不得动 Surface 尺寸
{
  const { page, calls } = makePage(9 / 16, 217.67, 387);
  page.portraitScaleByTransform = () => false;
  page.minimizingToPip_ = true; page.syncSurfaceToPipGeometry();
  page.minimizingToPip_ = false; page.syncSurfaceToPipGeometry();
  assert.equal(calls.length, 0);
}

console.log('PASS test-pip-portrait-frame-sync');
