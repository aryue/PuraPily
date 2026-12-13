const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const assert = require('node:assert/strict');
const ts = require(process.env.ARK_TYPESCRIPT || 'D:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const source = fs.readFileSync(path.resolve(__dirname, '../entry/src/main/ets/pages/VideoPlayerPage.ets'), 'utf8').replace(/\r\n/g, '\n');
function between(start, end) {
  const from = source.indexOf(start);
  assert.ok(from >= 0, start);
  const to = source.indexOf(end, from + start.length);
  assert.ok(to > from, end);
  return source.slice(from, to);
}
const methods = [
  between('  private fullscreenTargetLandscape():', '  // ⭐ 退出全屏后恢复系统栏'),
  between('  private snapshotPreFsBranch():', '  /** ⭐ 关灯+竖屏非全屏'),
  between('  private contentBranchKey():', '  /** ⭐ 转场状态翻转'),
  between('  private manageSB(', '  async initW()'),
  between('  private async restoreOrientationOnly(', '  private restoreFullscreenSource():'),
  between('  private restoreFullscreenSource():', '  // ⭐ 带动画进入全屏'),
  between('  private onPlaybackWindowViewport(', '  private resetFullscreenVideo('),
  between('  private referenceSetFeed(value:', '  private referenceStopFeedMotion()'),
  between('  private portraitPlateByArea():', '  /**\n   * ⭐ 全屏相关的圆角')
].join('\n');
const context = { exports: {}, window: { Orientation: { AUTO_ROTATION: 0, PORTRAIT: 1, AUTO_ROTATION_LANDSCAPE: 2, AUTO_ROTATION_PORTRAIT: 3 } },
  AppStorage: { setOrCreate() {} },
  setTimeout, clearTimeout, logInfo() {}, logWarn() {}, Date, Math };
const windowControls = fs.readFileSync(path.resolve(__dirname, '../entry/src/main/ets/services/PlaybackWindow.ets'), 'utf8')
  .replace(/^import .*$/gm, '');
const viewport = fs.readFileSync(path.resolve(__dirname, '../entry/src/main/ets/utils/PlaybackViewport.ets'), 'utf8');
const windowViewport = fs.readFileSync(path.resolve(__dirname, '../entry/src/main/ets/utils/WindowViewport.ets'), 'utf8')
  .replace(/^import .*$/gm, '');
vm.runInNewContext(ts.transpileModule(`${windowControls}
${windowViewport}
${viewport}
export class Page {
  playbackWindow_ = new PlaybackWindow();
  ${methods}
}`, {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
}).outputText, context);
const pause = ms => new Promise(resolve => setTimeout(resolve, ms));

async function test(feed) {
  const p = new context.exports.Page();
  const orientations = [];
  const windowEvents = [];
  p.playbackWindow_.applyBars = () => { windowEvents.push('bars'); };
  const listeners = new Set();
  let rect = { width: 1320, height: 2232 };
  const notify = (width, height) => {
    rect = { width, height };
    for (const callback of listeners) callback(rect);
  };
  Object.assign(p, { referenceAlive: true, playerPageVisible: true, referenceLayout: true, referenceFeed: feed, referenceFeedProgress: feed ? 1 : 0,
    referenceFeedComments: false, referenceInfoHidden: true, referencePanelOffset: -23,
    isLs: false, isLandscapeVertical: false, cw: 440, ch: 744, ar: 16 / 9,
    fs: false, fsEntering: false, isAnimatingToFS: true, rotationInProgress: false,
    fsLerpSnapX: 0, fsLerpSnapY: 39, fsLerpSnapW: 440, fsLerpSnapH: 247.5,
    fsLerpSnapVW: 440, fsLerpSnapVH: 247.5,
    fullscreenDeviceOrientation: { start() {}, stop() {} },
    mw: { getPreferredOrientation: () => 42, disableLandscapeMultiWindow: async () => { windowEvents.push('leave landscape'); },
      setPreferredOrientation: async orientation => { orientations.push(orientation); },
      getWindowProperties: () => ({ windowRect: rect }),
      on: (event, callback) => { assert.equal(event, 'windowSizeChange'); listeners.add(callback); },
      off: (event, callback) => { assert.equal(event, 'windowSizeChange'); assert.ok(listeners.delete(callback)); } },
    getUIContext: () => ({ px2vp: px => px / 3, animateToImmediately: (_, apply) => apply() }),
    updateLSVSize() {}, recalcSmartGripPosition() {},
    referenceAreaTop: () => 39, referenceAreaHeight: () => 247.5,
    updateIsLandscapeVertical() {},
    updateVideoSize() {
      this.videoDisplayWidth = Math.min(this.cw, this.ch * this.ar);
      this.videoDisplayHeight = this.videoDisplayWidth / this.ar;
    },
    initOverlayRectSync() {}, resetFullscreenVideo() {},
    loadReferenceIntroExtras() {}
  });
  p.playerViewport = new context.exports.WindowViewport(p.getUIContext, (w, h) => p.onPlaybackWindowViewport(w, h));
  p.playerViewport.bind(p.mw);
  p.snapshotPreFsBranch();
  function assertLandscapeFrame() {
    assert.equal(p.rotationInProgress, true);
    assert.equal(p.fullscreenRotationTransition, true, 'keep the rotation guard during handoff');
    assert.equal(p.fsEntering, false, 'release the snapshot with the target viewport');
    assert.deepEqual([p.ovRectW(), p.ovRectH()], [744, 440]);
    assert.deepEqual([p.ovVideoW(), p.ovVideoH()], [744, 418.5], 'resize the surface in the same callback');
  }
  p.prepareFullscreenEnvironment = async () => {
    // A resolved orientation API must not be mistaken for a resolved viewport change.
    setTimeout(() => {
      if (feed) p.playerViewport.updateFromLayout(744, 440);
      notify(2232, 1320);
      assert.deepEqual([p.cw, p.ch, p.isLs], [744, 440, true], 'one native event updates the actual viewport');
      assertLandscapeFrame();
      if (!feed) p.playerViewport.updateFromLayout(440, 744); // late old layout
      p.onPlaybackWindowViewport(440, 744);
      assert.equal(p.isLs, true, 'an old-direction event cannot undo target geometry');
    }, 40);
  };
  const entering = p.rotateReferenceFullscreen(true, true);
  await pause(5);
  assert.equal(p.fsEntering, true, 'hold the original picture until the window really rotates');
  assert.equal(p.contentBranchKey(), 'portrait', 'do not mount landscape details during rotation');
  assert.equal(p.ovRectW(), 440); assert.equal(p.ovRectY(), 39);
  assert.equal(p.ovVideoW(), 440); assert.equal(p.ovVideoH(), 247.5);
  // Delayed panel gestures cannot turn half-screen details into the feed.
  p.referenceSetFeed(!feed);
  assert.equal(p.referenceFeed, feed);
  await entering;
  assert.equal(p.rotationInProgress, false, 'finish the transition only after rotation settles');
  assert.deepEqual([p.cw, p.ch, p.isLs], [744, 440, true]);
  assert.equal(p.fs, true); assert.equal(p.fsEntering, false);
  assert.equal(p.referenceFeed, feed); assert.equal(p.fsLerpDir, 0);

  // Simulate unrelated state changes while fullscreen; returning restores the captured source.
  p.referenceFeed = !feed; p.referencePanelOffset = 0; p.referenceInfoHidden = false;
  windowEvents.length = 0;
  p.mw.setPreferredOrientation = async orientation => {
    orientations.push(orientation);
    windowEvents.push('request portrait');
    setTimeout(() => {
      assert.equal(listeners.size, feed ? 1 : 2);
      notify(2232, 1320);
      assert.equal(p.fs, true, 'ignore landscape window sizes while returning to portrait');
      notify(1320, 2232);
      assert.equal(p.fs, false, 'hand off when the window reports its portrait size');
      if (!feed) {
        assert.equal(p.ovRectY(), 39, 'land directly below the status bar');
        assert.equal(p.ovRectW(), 440);
        assert.equal(p.ovRectH(), 247.5, 'land at the destination playback size');
      }
      windowEvents.push('portrait layout');
      p.manageSB(true);
      assert.deepEqual(windowEvents, ['request portrait', 'portrait layout'], 'window mode and bars stay fixed while rotation is active');
    }, 40);
  };
  p.isAnimatingToFS = true;
  const exiting = p.rotateReferenceFullscreen(false, false);
  await pause(5);
  assert.equal(p.fs, true, 'do not show landscape detail layout before portrait viewport arrives');
  assert.equal(p.fsEntering, true);
  await exiting;
  assert.equal(p.fs, false); assert.equal(p.referenceFeed, feed);
  assert.equal(p.referenceFeedProgress, feed ? 1 : 0);
  assert.equal(p.referencePanelOffset, -23); assert.equal(p.referenceInfoHidden, true);
  assert.equal(p.fsPanProgress, 0); assert.equal(p.isAnimatingToFS, false);
  assert.equal(listeners.size, 1, 'remove only the dedicated listener after the rotation');
  assert.deepEqual(orientations, [42], 'restore the original policy in one request');
  assert.deepEqual(windowEvents, ['request portrait', 'portrait layout', 'leave landscape', 'bars']);

  // No native event. The real window moved by the deadline; do not roll back to stale portrait.
  let waits = 0;
  const stable = p.playbackWindow_.waitForStableViewport.bind(p.playbackWindow_);
  p.prepareFullscreenEnvironment = async () => {};
  p.playbackWindow_.waitForStableViewport = async (settled, current) => {
    if (++waits === 1) {
      assert.equal(settled(), false);
      rect = { width: 2232, height: 1320 };
      return false;
    }
    assertLandscapeFrame();
    return stable(settled, current);
  };
  await p.rotateReferenceFullscreen(true, true);
  assert.equal(waits, 2);
  assert.deepEqual([p.fs, p.cw, p.ch, p.isLs], [true, 744, 440, true]);
  notify(1320, 2232);
  assert.equal(p.isLs, false, 'the reverse orientation must not get lost to viewport deduplication');

  // A real timeout must restore the source and the window policy, not leave a frozen surface.
  p.fs = false;
  p.mw.setPreferredOrientation = async orientation => { orientations.push(orientation); };
  p.playbackWindow_.waitForStableViewport = async () => false;
  await p.rotateReferenceFullscreen(true, true);
  assert.deepEqual([p.fs, p.fsEntering, p.isAnimatingToFS, p.fsPanProgress, p.cw, p.ch], [false, false, false, 0, 440, 744]);
  assert.deepEqual(orientations, [42, 42]);
  p.playerViewport.unbind();
  assert.equal(listeners.size, 0);
}
(async () => {
  const { fullscreenEntryProgress, fullscreenViewportExtent, fullscreenSurfaceExtent, fullscreenCornerRadius } = context.exports;
  assert.equal(fullscreenEntryProgress(0.3, 0.5), 0);
  assert.equal(fullscreenEntryProgress(0.75, 0.5), 0.5);
  assert.equal(fullscreenEntryProgress(1, 1), 1);
  assert.equal(fullscreenViewportExtent(744, 440, 500, 1, 0.75, 0.5), 622);
  assert.equal(fullscreenViewportExtent(744, 440, 500, 2, 0.25, 0), 516);
  assert.equal(fullscreenSurfaceExtent(440, 744, true, 2, 0.25, 0), 516);
  assert.equal(fullscreenSurfaceExtent(0, 744, false, 0, 0, 0), 1);
  assert.equal(fullscreenCornerRadius(0, 20, true, 1, 0.75, 0.5), 10);
  assert.equal(fullscreenCornerRadius(0, 20, true, 2, 0.25, 0), 15);
  const directionPage = new context.exports.Page();
  const requested = [];
  Object.assign(directionPage, { referenceLayout: true, isPcDevice: false,
    fullscreenDeviceOrientation: { start() {}, refreshRotationLock() {} },
    getUIContext: () => ({ getHostContext: () => ({}) }),
    mw: { enableLandscapeMultiWindow: async () => {}, setPreferredOrientation: async value => requested.push(value) } });
  for (const isLandscape of [false, true]) for (const ar of [9/16, 3/4, 1, 16/9]) {
    Object.assign(directionPage, { ar, isLs: isLandscape, fullscreenSource: { isLandscape } });
    const expected = isLandscape || ar >= 1;
    assert.equal(directionPage.fullscreenTargetLandscape(), expected);
    await directionPage.prepareFullscreenEnvironment();
    assert.equal(requested.at(-1), expected ? 2 : 3, 'landscape half-screen portrait media stays landscape in fullscreen');
  }
  const compiledFile = path.resolve(__dirname, '../entry/build/default/cache/default/default@CompileArkTS/esmodule/debug/entry/src/main/ets/pages/VideoPlayerPage.ts');
  if (fs.existsSync(compiledFile)) {
    const compiled = fs.readFileSync(compiledFile, 'utf8');
    const bodies = ['fullscreenTargetLandscape', 'prepareFullscreenEnvironment'].map(name => {
      const start = Math.max(compiled.indexOf(`    private ${name}(`), compiled.indexOf(`    private async ${name}(`));
      assert.ok(start >= 0, `CompileArkTS must retain ${name}`);
      return compiled.slice(start, compiled.indexOf('\n    }', start) + 6);
    }).join('\n');
    vm.runInNewContext(ts.transpileModule(`export class CompiledPage { ${bodies} }`, {
      compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
    }).outputText, context);
    const compiledPage = new context.exports.CompiledPage();
    Object.assign(compiledPage, { referenceLayout: true, isPcDevice: false, isLs: true,
      ar: 9/16, fullscreenSource: { isLandscape: true }, mw: directionPage.mw,
      playbackWindow_: directionPage.playbackWindow_,
      fullscreenDeviceOrientation: directionPage.fullscreenDeviceOrientation,
      getUIContext: () => ({ getHostContext: () => ({}) }) });
    await compiledPage.prepareFullscreenEnvironment();
    assert.equal(requested.at(-1), 2, 'compiled portrait video fullscreen must preserve landscape');
  }
  await test(false);
  await test(true);
  const p = new context.exports.Page();
  let alive = true;
  const settling = p.playbackWindow_.waitForStableViewport(() => true, () => alive);
  alive = false;
  assert.equal(await settling, false, 'an exiting page must stop waiting for a stable viewport');
  const applied = [];
  Object.assign(p, { referenceLayout: true, isPcDevice: false,
    isLs: true,
    getUIContext: () => ({ getHostContext: () => ({}) }),
    fullscreenDeviceOrientation: { stop() {}, returnLandscape: (policy, current) => {
      assert.equal(policy, 42);
      // current 是"非全屏态方向"（fullscreenSource.isLandscape），不是全屏中的 isLs：
      // 本用例从竖屏进入（isLandscape=false），锁定开时手机端必须据此回竖屏。
      assert.equal(current, false, 'current must be the non-fullscreen direction');
      return true;
    } },
    fullscreenSource: { isLandscape: false, orientation: 42 },
    mw: { disableLandscapeMultiWindow: async () => {}, setPreferredOrientation: async value => { applied.push(value); } } });
  p.fullscreenRotationTransition = true;
  assert.equal(p.fullscreenReturnLandscape(), true, 'landscape posture overrides portrait entry geometry');
  await p.restoreOrientationOnly();
  assert.deepEqual(applied, [42], 'rotating exit restores auto orientation directly');
  p.fullscreenRotationTransition = false;
  await p.restoreOrientationOnly();
  assert.equal(applied.at(-1), 42, 'same-orientation exit must retain the original orientation policy');
  console.log('Fullscreen origin: real viewport wait, frozen geometry, detail/feed return and gesture isolation passed.');
})().catch(error => { console.error(error); process.exitCode = 1; });
