// Run after assembleHap. Exercise the emitted controls and actual page Back handler.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const path = require('node:path');
const ts = require(process.env.ARK_TYPESCRIPT || path.join(process.env.DEVECO_SDK_HOME ||
  'D:/Program Files/Huawei/DevEco Studio/sdk', 'default/openharmony/ets/build-tools/ets-loader/node_modules/typescript'));
const base = 'entry/build/default/cache/default/default@CompileArkTS/esmodule/debug/entry/src/main/ets/';
function extract(file, name, names, fields = []) {
  const ast = ts.createSourceFile(file, fs.readFileSync(base + file, 'utf8'), ts.ScriptTarget.Latest, true);
  const type = ast.statements.find(n => ts.isClassDeclaration(n) && n.name.text === name);
  const ctor = type.members.find(ts.isConstructorDeclaration);
  const init = fields.map(key => ctor.body.statements.find(stmt =>
    ts.isExpressionStatement(stmt) && stmt.expression.left?.getText(ast) === 'this.' + key).getText(ast));
  const methods = names.map(key => type.members.find(m =>
    ts.isMethodDeclaration(m) && m.name.getText(ast) === key).getText(ast));
  return 'export class ' + name + ' { constructor(){' + init.join('\n') + '} ' + methods.join('\n') + ' }';
}
const player = extract('components/OfflineInlinePlayer.ts', 'OfflineInlinePlayer', ['initialRender',
  'playerControls', 'scaleModeLabel', 'onTC', 'onLockChanged', 'toggleFromTouch', 'toggleControls', 'onBackground', 'hideLockButton', 'revealLockButton',
  'aboutToDisappear',
  'onSeekBarChange_', 'onSeekBarTouch_', 'updateControlInsets', 'prepareWindow', 'restoreWindow'],
  ['onVT', 'onAvoidChange']);
const page = extract('pages/OfflineCachePage.ts', 'OfflineCachePage', ['consumeBack']);
const props = { realStatusBarHeight: 40, navIndicatorHeight: 20 };
const areas = [];
let rect = { width: 1320, height: 2232 };
let callback;
const bars = [];
const win = {
  getWindowProperties() { return { windowRect: rect }; },
  getWindowAvoidArea(id) {
    if (!areas[id]) throw Error('unsupported');
    return { leftRect: {}, topRect: {}, rightRect: {}, bottomRect: {}, ...areas[id] };
  },
  on(type, fn) { assert.equal(type, 'avoidAreaChange'); callback = fn; },
  off(type, fn) { assert.equal(type, 'avoidAreaChange'); assert.equal(fn, callback); callback = null; }
};
const timers = new Map();
let nextTimer = 1;
const context = {
  exports: {},
  setTimeout: (cb, ms) => {
    const id = nextTimer++;
    timers.set(id, { cb, ms });
    return id;
  },
  clearTimeout: id => timers.delete(id), TouchType: { Down: 0, Move: 1, Up: 2, Cancel: 3 },
  window: { getLastWindow: async () => win, AvoidAreaType: {
    TYPE_SYSTEM: 0, TYPE_CUTOUT: 1, TYPE_NAVIGATION_INDICATOR: 4, TYPE_SYSTEM_GESTURE: 2
  } },
  StatusBarUtils: { async setSystemBars(_win, status, nav) { bars.push([status, nav]); } }, AppStorage: { get: key => props[key] },
  ButtonType: {}, Color: {}, FlexAlign: {}, FontWeight: {}, GestureMode: {}, GesturePriority: {},
  GradientDirection: {}, HitTestMode: {}, ProgressType: {}, SliderStyle: {}, TextAlign: {}, TextOverflow: {},
  XComponentType: {}, offlineTime: String
};
let calls;
for (const name of ['Stack', 'Button', 'Row', 'Column', 'Text', 'XComponent', 'Blank', 'If', 'Image', 'Slider',
  'Gesture', 'GestureGroup', 'TapGesture', 'LoadingProgress', 'Progress']) {
  context[name] = new Proxy({}, { get: (_, key) => (...args) => { calls.push([name, key, ...args]); } });
}
vm.runInNewContext(ts.transpileModule(player + '\n' + page, { compilerOptions: {
  module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020
} }).outputText, context);
const host = Object.assign(new context.exports.OfflineCachePage(), { playerLocked: false, current: {} });
let toggles = 0;
const view = Object.assign(new context.exports.OfflineInlinePlayer(), {
  active_: true, playing: true, controlsVisible: true, hideTimer: -1, ghTimer_: -1, lockHideTimer: -1,
  observeComponentCreation2(fn) { fn(1, true); }, ifElseBranchUpdateFunction(i, fn) { fn(); },
  scheduleHide() {}, togglePlay() { toggles++; },
  getUIContext() { return { getHostContext() {}, px2vp: n => n / 3, vp2px: n => n * 3 }; }
});
Object.defineProperty(view, 'locked', {
  get: () => host.playerLocked, set: value => { host.playerLocked = value; view.onLockChanged(); }
});
const all = (name, key) => calls.filter(c => c[0] === name && c[1] === key).map(row => row[2]);
const render = () => { calls = []; view.initialRender(); };
async function verify() {
  areas[0] = { topRect: { top: 0, height: 120 }, bottomRect: { top: 2184, height: 48 } };
  areas[1] = { topRect: { top: 18, height: 90 } };
  areas[4] = { bottomRect: { top: 2172, height: 60 } };
  await view.prepareWindow();
  render();
  const resize = all('Stack', 'onSizeChange')[0];
  assert.equal(all('Row', 'padding')[0].top, 52);
  assert.equal(all('Column', 'padding')[0].bottom, 32);
  assert.equal(all('XComponent', 'width')[0], '100%');
  assert.equal(all('XComponent', 'padding').length, 0);
  areas[0] = {};
  areas[1] = { topRect: { top: 24, height: 120 } };
  callback();
  assert.equal(view.safeTop, 48);
  rect = { width: 2232, height: 1320 };
  areas[1] = { leftRect: { left: 24, width: 90 }, rightRect: { left: 2112, width: 96 } };
  areas[4] = { bottomRect: { top: 1248, height: 72 } };
  resize({ width: 440, height: 744 }, { width: 744, height: 440 });
  assert.deepEqual(bars, [[false, false], [false, false]]);
  resize({ width: 744, height: 440 }, { width: 742, height: 440 });
  assert.equal(bars.length, 2, 'no bar writes on same-orientation resize');
  const getProps = win.getWindowProperties;
  win.getWindowProperties = () => { throw Error('window gone'); };
  callback();
  win.getWindowProperties = getProps;
  render();
  assert.deepEqual({ ...all('Stack', 'padding')[0] }, { left: 38, right: 40, top: 0, bottom: 24 });
  assert.equal(all('Column', 'padding')[0].right, 54);
  assert.equal(all('Row', 'padding')[0].left, 50);
  const staleSeek = all('Slider', 'onChange')[0];
  assert.ok(all('Button', 'accessibilityText').includes('锁定播放控件'));
  all('Button', 'onClick').at(-1)();
  render();
  assert.deepEqual(all('Button', 'id'), ['offline-player-lock']);
  assert.deepEqual(all('Button', 'accessibilityText'), ['解锁播放控件']);
  assert.equal(all('Slider', 'create').length, 0);
  const firstLockTimer = view.lockHideTimer;
  const firstTimeout = timers.get(firstLockTimer);
  assert.equal(firstTimeout.ms, 3500);
  timers.delete(firstLockTimer);
  firstTimeout.cb();
  render();
  assert.equal(all('Button', 'id').length, 0, 'only lock button hides, still locked');
  assert.equal(host.playerLocked, true);
  staleSeek(75, 2);
  const [doubleTap, singleTap] = all('TapGesture', 'onAction');
  doubleTap();
  assert.equal(view.lockButtonVisible, false, 'double tap does not show or alter playback');
  singleTap();
  render();
  assert.deepEqual(all('Button', 'id'), ['offline-player-lock']);
  const restoredTimer = view.lockHideTimer;
  singleTap();
  assert.equal(timers.has(restoredTimer), false, 'single tap restarts lock timeout');
  assert.equal(timers.get(view.lockHideTimer).ms, 3500);
  for (const type of [0, 1, 2, 3]) all('XComponent', 'onTouch')[0]({ type });
  assert.equal(toggles, 0);
  assert.equal(view.controlsVisible, false);
  view.appInBackground = true;
  view.onBackground();
  assert.equal(toggles, 1, 'the background pause still executes');
  assert.equal(timers.size, 0, 'background cancels lock timer');
  assert.equal(view.lockButtonVisible, false);
  const current = host.current;
  assert.equal(host.consumeBack(), true);
  assert.equal(host.playerLocked, false);
  assert.equal(host.current, current);
  view.appInBackground = false;
  view.onLockChanged();
  render();
  assert.ok(all('Button', 'id').includes('offline-player-back'));
  view.playing = false;
  all('Button', 'onClick').at(-1)();
  assert.equal(timers.get(view.lockHideTimer).ms, 3500, 'paused lock still auto-hides');
  render();
  all('Button', 'onClick').at(-1)();
  assert.equal(host.playerLocked, false, 'explicit unlock stays in player');
  assert.equal(host.current, current);
  assert.equal(timers.size, 0);
  assert.equal(host.consumeBack(), true);
  assert.equal(host.current, null);
  assert.equal(host.consumeBack(), false);
  host.playerLocked = true;
  view.onLockChanged();
  assert.equal(timers.size, 1);
  view.saveProgress = () => {};
  view.releaseAll = () => {};
  view.aboutToDisappear();
  assert.equal(timers.size, 0, 'component teardown cancels lock timer');
  assert.equal(callback, null);
  assert.deepEqual(bars.at(-1), [true, true]);
  console.log('PASS: compiled offline control insets, rotation/cutout, lock, gesture suppression, Back and cleanup.');
}
verify().catch(err => { console.error(err); process.exitCode = 1; });

