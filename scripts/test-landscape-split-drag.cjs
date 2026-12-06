/**
 * 横屏分栏拖动回归（2026-11-28）。
 *
 * 用户反馈：
 *   ①「每次拖动松手后都缩小重排一次」；
 *   ②「拖动前进四角圆弧还越来越大，重排后才正常」；
 *   ③「我原来的动画是拖动中实时更新才对」。
 *
 * 日志（MatePad Mini，1600×2560@横屏，`[ResizeMetrics]` + RSNode）：
 *   · 拖动期间 70–85Hz 的 pan 事件/布局，实时更新本身没坏；
 *   · 拖动中 Surface 盒子被冻结在起点 (`referenceResizeSurfaceW/H`)，实时尺寸靠 `.scale()`；
 *   · 松手那一拍才把盒子切回真实尺寸，同时持久 Surface 被重新挂到 RS 树
 *     （`RSNode::AddChild … name: Surface`）——这就是「缩小重排一次」的观感来源；
 *   · 圆角也画在这个被 scale 的节点上，所以视觉圆角 = cardBorderRadius × scale
 *     ——「四角圆弧越来越大」。
 *
 * 本脚本锁住：
 *   ① 松手必须先落最终 ratio、再把内层 Surface 与盒子同帧切到真实尺寸，最后才撤冻结标记；
 *   ② 拖动期间圆角按 scale 反向补偿（屏幕上的圆角恒为 cardBorderRadius）；
 *   ③ 两处视频节点（主 / 备用）的分栏圆角都走补偿函数；
 *   ④ 行为：放大拖动圆角折算变小、缩小拖动折算变大、非拖动态原值返回。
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

// ---- ① 松手三条分支：落 ratio → （全屏/无回弹）同帧 resize → 撤冻结；回弹则冻结保持到动画结束 ----
const finish = section('private async referenceLandscapeFinishResize(', 'private referenceLandscapeViewportWidth(');
const commit = finish.slice(finish.indexOf('if (cancel)'));
assert.ok(commit.includes('this.referenceLandscapeResize(offset);'), '提交分支必须先调用 referenceLandscapeResize(offset) 落最终比例');
assert.ok(!/if \(cancel\)[\s\S]{0,200}this\.surfaceNode\.resize\(/.test(finish),
  '取消拖动走 200ms 回弹动画，不要插一次性 resize');

// 全屏分支：resize → 撤冻结 → 再进全屏
const fsBranch = commit.slice(commit.indexOf('if (this.referenceLandscapeExpandProgress >= SPLIT_EXPAND_THRESHOLD)'), commit.indexOf('} else if (this.referenceLandscapeExpandProgress > 0.001) {'));
assert.ok(fsBranch.indexOf('this.surfaceNode.resize(') >= 0 && fsBranch.indexOf('this.surfaceNode.resize(') < fsBranch.indexOf('this.referenceLandscapeResizeActive = false;'),
  '拖进全屏：必须先 resize 再撤冻结（同一帧切回真实尺寸）');
assert.ok(fsBranch.indexOf('this.referenceLandscapeResizeActive = false;') < fsBranch.indexOf('enterFullscreenAnimated()'),
  '拖进全屏：撤冻结要在全屏动画取矩形之前');

// 回弹分支：冻结保持到动画结束，落位在 settle 里做，动画本身不得撤冻结
const spring = commit.slice(commit.indexOf('} else if (this.referenceLandscapeExpandProgress > 0.001) {'), commit.indexOf('// 无回弹'));
assert.ok(spring.includes('const settle = (): void => {'), '回弹必须有 settle 落位函数');
assert.ok(spring.includes('springGen !== this.resizeSpringGen_'), '回弹落位必须带代次守卫（动画中途再拖要作废旧回调）');
assert.ok(spring.indexOf('this.surfaceNode.resize(') > spring.indexOf('const settle'),
  '回弹期间不得提前 resize，只能在 settle 里切尺寸');
assert.ok(spring.includes('onFinish: settle'), '回弹动画结束必须回调 settle');
assert.ok(!spring.slice(spring.indexOf('this.getUIContext().animateTo(')).includes('this.referenceLandscapeResizeActive = false;'),
  '回弹动画期间必须保持冻结（否则盒子逐帧变、内层晚一帧）；撤冻结只能在 settle 里');

// 无回弹分支：同帧 resize → 撤冻结
const plain = commit.slice(commit.indexOf('// 无回弹'));
assert.ok(plain.indexOf('this.surfaceNode.resize(') >= 0 && plain.indexOf('this.surfaceNode.resize(') < plain.indexOf('this.referenceLandscapeResizeActive = false;'),
  '普通松手：必须先 resize 再撤冻结');

// ---- ② 圆角补偿 ----
const radiusFn = section('private referenceDragRadius(', '\n  }');
assert.match(radiusFn, /if \(!this\.referenceLandscapeResizeActive\) return radius;/, '只在拖动冻结期间补偿');
assert.match(radiusFn, /Math\.min\(this\.ovVideoW\(\) \/ Math\.max\(1, this\.referenceResizeSurfaceW\),\s*this\.ovVideoH\(\) \/ Math\.max\(1, this\.referenceResizeSurfaceH\)\)/,
  'scale 必须用与盒子/scale 同源的 ovVideo ÷ referenceResizeSurface');
assert.match(radiusFn, /return radius \/ scale;/, '视觉圆角 = 布局圆角 × scale ⇒ 布局圆角要除以 scale');

// ---- ③ 两处视频节点都接上 ----
const uses = source.split('\n').filter(line =>
  /\.borderRadius\(this\.referenceLayout \? \(this\.isLs \? this\.fsLerpRadius\(0, this\.referenceDragRadius\(this\.cardBorderRadius\)\) : 0\)/.test(line));
assert.equal(uses.length, 2, '主视频节点和备用 video 节点都要用 referenceDragRadius（两者共用同一套冻结几何）');

// ---- ④ 行为 ----
// ---- ④ 退全屏：视频节点必须跟随同一条插值（否则只有详情栏在动，视频直接跳到目标尺寸/位置）----
const exitAnimStart = source.indexOf('private fsSplitExitAnimating(): boolean {');
const exitAnimEnd = source.indexOf('private fsSplitExitAnim(): AnimateParam {', exitAnimStart);
assert.ok(exitAnimStart > 0 && exitAnimEnd > exitAnimStart, 'missing fsSplitExitAnimating / fsSplitExitAnim');
const exitAnim = source.slice(exitAnimStart, exitAnimEnd);
assert.match(exitAnim, /this\.fs && this\.fsLerpDir === 2 && this\.isLs/, '只在横屏分栏 dir=2 退出时启用');
assert.match(exitAnim, /!this\.fullscreenRotationTransition/, '旋转路径必须继续走原来的瞬时/冻结几何');
assert.match(exitAnim, /!this\.da/, '关动画（da）时不得启用');
const exitParams = source.slice(exitAnimEnd, exitAnimEnd + 400);
assert.match(exitParams, /duration: this\.FS_ANIM_DURATION/, '节点动画必须与退全屏 animateTo 同参（duration）');
assert.match(exitParams, /curve: Curve\.FastOutSlowIn/, '节点动画必须与退全屏 animateTo 同参（curve）');
assert.match(source, /\.animation\(this\.fsSplitExitAnimating\(\) \? this\.fsSplitExitAnim\(\) :\n\s*\(this\.referenceModeAnimating \? this\.referenceModeAnim\(\) :\n\s*\(this\.fullscreenRotationTransition \|\| this\.referenceLayout \? undefined :/,
  '主视频节点 width/height 的 animation 必须接上退全屏参数');
assert.match(source, /\.animation\(this\.fsSplitExitAnimating\(\) \? this\.fsSplitExitAnim\(\) :\n\s*\(this\.referenceModeAnimating \? this\.referenceModeAnim\(\) : undefined\)\)/,
  '主视频节点 position/scale 段的 animation(undefined) 必须接上退全屏参数（这正是"视频跳、详情栏动"的根因）');

// ---- ⑤ 行为 ----
const methodStart = source.indexOf('  private referenceDragRadius(');
const methodEnd = source.indexOf('\n  }', methodStart) + '\n  }'.length;
const context = { exports: {} };
vm.runInNewContext(ts.transpileModule(`export class Page {
  ${source.slice(methodStart, methodEnd)}
}`, {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
}).outputText, context);

const page = new context.exports.Page();
Object.assign(page, {
  referenceLandscapeResizeActive: false,
  referenceResizeSurfaceW: 800, referenceResizeSurfaceH: 450,
  ovVideoW: () => 1000, ovVideoH: () => 562.5,
  cardBorderRadius: 20
});
page.cardBorderRadius = 20;
assert.equal(page.referenceDragRadius(20), 20, '非拖动态原值返回');
page.referenceLandscapeResizeActive = true;
page.ovVideoW = () => 1000; page.ovVideoH = () => 562.5;   // scale = 1.25
assert.equal(page.referenceDragRadius(20), 16, '放大拖动：布局圆角 20/1.25 = 16，乘 scale 后视觉仍是 20');
page.ovVideoW = () => 600; page.ovVideoH = () => 337.5;    // scale = 0.75
assert.equal(page.referenceDragRadius(20), 20 / 0.75, '缩小拖动：布局圆角要放大，视觉仍 20');
page.ovVideoW = () => 0; page.ovVideoH = () => 0;
assert.ok(Number.isFinite(page.referenceDragRadius(20)), '非法 scale 不得产生 NaN/Infinity 圆角');

console.log('PASS test-landscape-split-drag');
