/**
 * 备用 XComponent（reference_feed_video_xc）按需挂载（2026-11-28）。
 *
 * 用户反馈：「普通播放页不要搞什么备用 XComponent，没有意义还白占资源。」
 *
 * 它本来只服务两件事：
 *   ① 连刷邻片预热（referenceSetFeed(true) 时把邻片的静帧/播放器放到这条 Surface 上）；
 *   ② 切画质时给候选播放器做落点（switchQ 里 QualityPlaybackSession 绑这条 Surface）。
 * 但 `aboutToAppear`（接管已有播放器）和 `startRenderFrame`（任意页面首帧）都无条件置了
 * `referenceSpareSurfaceMounted = true`，导致普通播放页/横屏分栏页也一直挂着一条不可见的
 * Surface：视频区每次重排它都被重新挂载（日志：每个 pan 采样一条
 * `RSNode::AddChild … reference_feed_video_xcSurface` + 一条 NAPI 报错）。
 *
 * 本脚本锁住：只有连刷/切画质才挂，普通页面首帧不再挂；渲染条件本身保留。
 */
const fs = require('node:fs');
const path = require('node:path');
const assert = require('node:assert/strict');

const source = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/pages/VideoPlayerPage.ets'), 'utf8')
  .replace(/\r\n/g, '\n');

function section(start, end) {
  const from = source.indexOf(start);
  assert.ok(from >= 0, `missing start: ${start}`);
  const to = source.indexOf(end, from + start.length);
  assert.ok(to > from, `missing end: ${end}`);
  return source.slice(from, to);
}

// ① 普通页面首帧 / 接管已有播放器时不得挂备胎
assert.doesNotMatch(source, /if \(this\.restoreBlackoutPending_\) this\.finishRestoreBlackout\(\);\s*\n\s*this\.referenceSpareSurfaceMounted = true;/,
  'startRenderFrame（任意页面首帧）不得再挂备用 XComponent');
assert.doesNotMatch(source, /this\.waitingForFirstFrame = false;\s*\n\s*this\.referenceSpareSurfaceMounted = true;/,
  'aboutToAppear 接管已有播放器时不得再挂备用 XComponent');

// ② 连刷入口仍然要挂（否则邻片预热拿不到 Surface）
const feedEntry = section('private referenceSetFeed(value: boolean): void {', '\n  private ');
assert.match(feedEntry, /if \(value\) this\.prepareReferenceFeedEntry\(\);/, '下拉进入必须准备连刷资源');
const feedPreparation = section('private prepareReferenceFeedEntry(): void {', '\n  private ');
assert.match(feedPreparation, /this\.referenceSpareSurfaceMounted = true;/, '连刷准备必须挂备用 Surface');
const appear = section('async aboutToAppear() {', '\n  /** 尝试初始化 GL');
assert.match(appear, /if \(this\.referenceFeed\) this\.prepareReferenceFeedEntry\(\);/,
  '直进连刷必须与下拉入口共用准备流程，普通详情不挂备用 Surface');

// ③ 切画质仍然要挂（候选播放器的落点 Surface）
const switchQ = section('async switchQ(n: number) {', '\n  private ');
assert.match(switchQ, /this\.referenceSpareSurfaceMounted = true;/, '切画质时必须挂备用 Surface（候选播放器落点）');

// ④ 渲染条件保留：active / 已挂 / 旧布局（无 referenceLayout）三种
assert.match(source, /if \(this\.referenceSpareSurfaceMounted \|\| this\.referenceSecondSurfaceActive \|\| !this\.referenceLayout\) \{/,
  '备用 XComponent 的挂载条件必须保留（不能整块删掉）');
assert.match(source, /XComponent\(\{ id: 'reference_feed_video_xc'/,
  '备用 XComponent 本身必须还在（连刷/切画质依赖它）');

console.log('PASS test-spare-surface-lazy');
