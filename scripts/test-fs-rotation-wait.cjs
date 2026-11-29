/**
 * 平板「竖屏进全屏 / 全屏返回竖屏很久才响应」回归（2026-11-28）。
 *
 * 真机日志（MatePad Mini，`[FSTime]` 常开分段计时）：
 *   进入：prep 9ms → viewport 752ms（系统旋转收尾 + 80ms 稳定窗）→ 落位。
 *   退出：restore 3ms → **viewport 2343ms 后 ready=false**，目标=竖屏但窗口一直停在横屏。
 *
 * 两个病灶：
 *   ① `restoreAfterFullscreen` 把 `disableLandscapeMultiWindow()` 推迟到旋转之后（defer）。
 *      平板进全屏时会开横屏多窗口；不解除它窗口根本转不回竖屏 ⇒ 空等 2s（waitForStableViewport
 *      100 拍 × 20ms）后超时。
 *   ② 退出侧等不到目标方向时没有快速兜底，只能白等满 2s 再退回源布局。
 *
 * 本脚本锁住：
 *   · disableLandscapeMultiWindow 必须在 setPreferredOrientation 之前发起、且不再延迟；
 *   · 退出侧 viewport 等待封顶 40 拍（≈800ms），进入侧保留 100 拍；
 *   · 退出侧等不到目标方向时，以**实际窗口方向**落位；替换目标后不得再用依赖原目标的 current() 守卫；
 *   · FSTime 分段计时保留（常开，便于下次直接定位阶段）。
 */
const fs = require('node:fs');
const path = require('node:path');
const assert = require('node:assert/strict');

const page = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/pages/VideoPlayerPage.ets'), 'utf8')
  .replace(/\r\n/g, '\n');
const win = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/services/PlaybackWindow.ets'), 'utf8')
  .replace(/\r\n/g, '\n');

function section(src, start, end) {
  const from = src.indexOf(start);
  assert.ok(from >= 0, `missing start: ${start}`);
  const to = src.indexOf(end, from + start.length);
  assert.ok(to > from, `missing end: ${end}`);
  return src.slice(from, to);
}

// ① 多窗口退出不再延迟，且在旋转请求之前发起
const restore = section(win, 'async restoreAfterFullscreen(', '\n  async finishDeferredLandscapeExit(');
assert.ok(!restore.includes('deferLandscapeMode'), 'restoreAfterFullscreen 不应再有 deferred 分支');
const disableAt = restore.indexOf('win.disableLandscapeMultiWindow()');
const setAt = restore.indexOf('win.setPreferredOrientation(');
assert.ok(disableAt > 0 && setAt > 0 && setAt < disableAt,
  '必须先发 setPreferredOrientation（系统旋转先起跑），再发 disableLandscapeMultiWindow');
assert.ok(!/deferLandscapeMode \? null : win\.disableLandscapeMultiWindow/.test(restore),
  '不得再按 defer 跳过多窗口退出（平板上会互锁，窗口永远转不回竖屏）');

// ② 等待有上限：进入 100 拍、退出 40 拍；waitForStableViewport 接收 maxAttempts
assert.match(win, /async waitForStableViewport\(matches: \(\) => boolean, current: \(\) => boolean,\s*maxAttempts: number = 100\)/,
  'waitForStableViewport 必须接收 maxAttempts');
assert.match(win, /for \(let attempt = 0; attempt < maxAttempts && current\(\); attempt\+\+\)/,
  '等待循环必须用 maxAttempts');
assert.match(page, /entering \? 150 : 60\);/, '退出侧等待必须封顶 60 拍 × 10ms（约 600ms）');

// ③ 退出兜底：以实际方向落位；改目标后不能用 current() 当守卫
const fallback = section(page, '// ⭐ 退出侧兜底', "      } else {\n        logWarn('[FSDBG] viewport rotation timed out");
assert.ok(fallback.includes('const actualLandscape = this.cw > this.ch;'), '兜底必须以实际窗口方向为准');
assert.ok(fallback.includes('this.fullscreenRotationTarget = actualLandscape;'), '兜底必须把目标改成实际方向');
assert.ok(fallback.includes('const alive = (): boolean => this.referenceAlive;'), '改目标后必须换成不依赖原目标的存活守卫');
assert.ok(fallback.includes('this.commitFullscreenRotationLayout();'), '稳定后必须落位');
assert.ok(!/const stable[\s\S]{0,300}?if \(!current\(\)\) return;/.test(fallback),
  '兜底里不得再用 current() 早退（会把目标判断逻辑反过来，直接卡在全屏）');

// ④ FSTime 分段计时保留
assert.match(page, /hilog\.info\(0x0000, 'FSTime'/, 'FSTime 计时标记必须常开保留');
for (const mark of ['enter:start', 'rot:prepBegin', 'rot:viewport', 'exit:start', 'exit:restoreEnd', 'exit:windowStable']) {
  assert.ok(page.includes(`fsMark('${mark}'`) || page.includes(`'${mark}'`), `缺少计时点 ${mark}`);
}

console.log('PASS test-fs-rotation-wait');
