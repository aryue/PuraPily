// Exercise CompileArkTS output with native rotation arriving before/after layout.
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const assert = require('node:assert/strict');
const ts = require('D:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const root = 'entry/build/default/cache/default/default@CompileArkTS/esmodule/debug/entry/src/main/ets';
let nextTimer = 0;
const timers = new Map();
const context = { exports: {},
  setTimeout(callback) { timers.set(++nextTimer, callback); return nextTimer; },
  clearTimeout(id) { timers.delete(id); } };
vm.runInNewContext(ts.transpileModule(fs.readFileSync(path.join(root, 'utils/WindowViewport.ts'), 'utf8'), {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
}).outputText, context);
const WindowViewport = context.exports.WindowViewport;
function drain() {
  while (timers.size) {
    const [id, callback] = timers.entries().next().value;
    timers.delete(id);
    callback();
  }
}
function nativeWindow(width = 1320, height = 2232) {
  let rect = { width, height };
  const listeners = new Set();
  return {
    on(event, listener) { assert.equal(event, 'windowSizeChange'); listeners.add(listener); },
    off(event, listener) { assert.equal(event, 'windowSizeChange'); assert.ok(listeners.delete(listener)); },
    getWindowProperties: () => ({ windowRect: rect }),
    rotate(w, h) { rect = { width: w, height: h }; for (const f of listeners) f(rect); },
    listeners
  };
}
function subject(apply = () => {}) {
  const commits = [];
  let inTransaction = false;
  const ui = {
    px2vp: value => value / 3,
    animateToImmediately(param, callback) {
      assert.equal(param.duration, 0);
      inTransaction = true;
      callback();
      inTransaction = false;
    }
  };
  const viewport = new WindowViewport(() => ui, (width, height) => {
    assert.ok(inTransaction, 'dimensions and dependent layout must commit synchronously');
    commits.push([width, height]);
    apply(width, height);
  });
  return { viewport, commits };
}

// Initial layout has no native window yet: state changes wait until layout ends.
{
  const { viewport, commits } = subject();
  viewport.updateFromLayout(440, 744);
  assert.equal(commits.length, 0);
  drain();
  assert.deepEqual(commits, [[440, 744]]);
  viewport.unbind();
}

// A native rotation cancels an already queued old-layout result.
{
  const { viewport, commits } = subject();
  viewport.updateFromLayout(440, 744);
  const staleLayout = [...timers.values()][0];
  const win = nativeWindow();
  viewport.bind(win);
  win.rotate(2232, 1320);
  assert.deepEqual(commits, [[440, 744], [744, 440]], 'target layout is available before the native callback returns');
  staleLayout();
  drain();
  assert.equal(commits.length, 2, 'old layout cannot overwrite the new orientation');

  // Even when the old layout arrives AFTER the native event, read the current window.
  viewport.updateFromLayout(440, 744);
  drain();
  assert.equal(commits.length, 2);
  viewport.updateFromLayout(440, 744);
  win.rotate(1320, 2232);
  drain();
  assert.deepEqual(commits.at(-1), [440, 744], 'rapid reversal keeps the newest native viewport');
  win.rotate(1320, 2232);
  win.rotate(0, 2232);
  win.rotate(NaN, 2232);
  assert.equal(commits.length, 3, 'duplicates and invalid dimensions never trigger another layout');

  const oldListener = [...win.listeners][0];
  viewport.updateFromLayout(744, 440);
  const disposedLayout = [...timers.values()][0];
  viewport.unbind();
  disposedLayout();
  oldListener({ width: 2232, height: 1320 });
  viewport.updateFromLayout(744, 440);
  drain();
  assert.equal(commits.length, 3, 'hidden/disposed pages ignore queued callbacks');
  const replacement = nativeWindow(2232, 1320);
  viewport.bind(replacement);
  oldListener({ width: 1320, height: 2232 });
  assert.deepEqual(commits.at(-1), [744, 440], 'an old window binding cannot overwrite the replacement');
  viewport.bind(replacement);
  assert.equal(replacement.listeners.size, 1, 'reinitialization does not duplicate subscriptions');
  viewport.unbind();
  assert.equal(replacement.listeners.size, 0);
}

// Run the player's real orientation methods for both ordinary and feed playback.
const playerFile = path.join(root, 'pages/VideoPlayerPage.ts');
const playerText = fs.readFileSync(playerFile, 'utf8');
const ast = ts.createSourceFile(playerFile, playerText, ts.ScriptTarget.Latest, true);
const player = ast.statements.find(n => ts.isClassDeclaration(n) && n.name.text === 'VideoPlayerPage');
const methods = ['onPlaybackWindowViewport', 'applyPlaybackWindowSize', 'applyOrientationState'].map(name =>
  player.members.find(n => ts.isMethodDeclaration(n) && n.name.getText(ast) === name).getText(ast));
const playerContext = { exports: {}, setTimeout: () => 0, clearTimeout() {} };
vm.runInNewContext(ts.transpileModule(`export class Player { ${methods.join('\n')} }`, {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
}).outputText, playerContext);
for (const feed of [false, true]) {
  let resizes = 0;
  const p = Object.assign(new playerContext.exports.Player(), {
    referenceAlive: true, referenceFeed: feed, cw: 0, ch: 0, isLs: false,
    coverMorphOwned: false, coverMorphActive: false, vidShrink: 0,
    commitFullscreenRotationLayout() {}, updateIsLandscapeVertical() {}, manageSB() {},
    updateVideoSize() { resizes++; }, updateLSVSize() {}, recalcSmartGripPosition() {}
  });
  const { viewport } = subject((w, h) => p.onPlaybackWindowViewport(w, h));
  const win = nativeWindow();
  viewport.bind(win);
  for (const [w, h] of [[2232, 1320], [1320, 2232], [2232, 1320]]) {
    win.rotate(w, h);
    assert.equal(p.cw, w / 3);
    assert.equal(p.ch, h / 3);
    assert.equal(p.isLs, w > h);
    assert.equal(p.referenceFeed, feed, 'rotation does not switch playback mode');
  }
  const beforeDuplicate = resizes;
  p.applyPlaybackWindowSize(p.cw, p.ch);
  assert.equal(resizes, beforeDuplicate, 'duplicate layout callbacks do not rebuild player geometry');
  let releases = 0;
  Object.assign(p, { fullscreenRotationTransition: true, fullscreenRotationEntering: true,
    fullscreenRotationTarget: false, commitFullscreenRotationLayout() { releases++; } });
  win.rotate(2200, 1320);
  assert.equal(p.cw, 744, 'old-direction resize ignored while rotating');
  win.rotate(1320, 2232);
  assert.deepEqual([p.cw, p.ch, p.isLs, releases], [440, 744, false, 1],
    'entry commits in the target viewport callback');
  p.fullscreenRotationEntering = false;
  p.fullscreenRotationTarget = true;
  win.rotate(2232, 1320);
  assert.deepEqual([p.cw, p.ch, p.isLs, releases], [744, 440, true, 2], 'exit still commits immediately');
  viewport.unbind();
}

const sourceRoot = 'entry/src/main/ets';
const home = fs.readFileSync(path.join(sourceRoot, 'pages/HomePage.ets'), 'utf8');
const playerSource = fs.readFileSync(path.join(sourceRoot, 'pages/VideoPlayerPage.ets'), 'utf8');
for (const [source, owner] of [[home, 'homeViewport'], [playerSource, 'playerViewport']]) {
  assert.match(source, new RegExp(`private ${owner}: WindowViewport = new WindowViewport`));
  assert.match(source, new RegExp(`this\\.${owner}\\.bind\\(`));
  assert.match(source, new RegExp(`this\\.${owner}\\.unbind\\(\\)`));
  assert.match(source, new RegExp(`this\\.${owner}\\.updateFromLayout\\(`));
}
assert.match(home, /async onPageShow\(\)[\s\S]{0,180}this\.watchWindowSizeChange\(\);/,
  'reused home pages resubscribe after returning from playback');
assert.match(home, /onPageShowReset\(\)[\s\S]{0,180}this\.watchWindowSizeChange\(\);/,
  'tab re-show also restores the subscription');
assert.match(home, /private updateHomeViewport\([\s\S]{0,500}this\.rememberHomeAnchor\(\);\s*this\.beginHomeRelayout\(\);/,
  'the resize path snapshots the current anchor before the late scroll-stop callback');
assert.match(home, /@State @Watch\('syncFeedSections'\) columnCount/,
  'WaterFlow section column counts follow the synchronized orientation');
assert.match(home, /itemsCount: Math\.max\(1, this\.feedItemCount\)/,
  'the content section never uses the forbidden zero item count');
assert.match(home, /replaceForViewport\([\s\S]{0,220}this\.onCountChange\?\.\(\);/,
  'the first published feed batch updates its section count immediately');
assert.doesNotMatch(home, /matchMediaSync\('\(orientation: landscape\)'\)/,
  'the recommendation layout must not keep a second direction subscription');
assert.doesNotMatch(playerSource, /setTimeout\(\(\) => this\.applyPlaybackWindowSize/,
  'ordinary rotation must not wait for a post-layout timer');
assert.match(playerSource, /\(width: number, height: number\) => this\.onPlaybackWindowViewport\(width, height\)/,
  'the player must use the tested viewport callback');
assert.equal(timers.size, 0);
console.log('PASS window viewport: native synchronous commit, stale layout, reversal, lifecycle, ordinary/feed player and shared wiring');
