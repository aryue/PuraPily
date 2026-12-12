const fs = require('node:fs');
const vm = require('node:vm');
const assert = require('node:assert/strict');
const ts = require('D:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const source = fs.readFileSync('entry/build/default/cache/default/default@CompileArkTS/esmodule/debug/entry/src/main/ets/pages/VideoPlayerPage.ts', 'utf8');
function method(start, end) {
  const a = source.indexOf(start), b = source.indexOf(end, a + start.length);
  assert.ok(a >= 0 && b > a, start);
  return source.slice(a, b);
}
const context = { exports: {}, logInfo() {}, LiveViewHelper: { updatePlayState() {} },
  StatusBarUtils: { restoreThemeStatusBarContent() {} },
  previewVisible: false, isCommentImagePreviewVisible() { return context.previewVisible; },
  PlaybackAudioSession: { async activate() {} },
  PlayerService: { getInstance: () => ({ hasActivePlayer: false }) } };
const helpers = method('    private pagePlaybackAllowed(', '    /**') +
  method('    private pausePlaybackForCoveredPage(', '    // Native play()') +
  method('    private playbackIsTerminal(', '    /**') +
  method('    private async startPagePlayback(', '    /**');
const hide = method('    onPageHide()', '    /**') + method('    onAppBackgroundConfirmed()', '    /**');
vm.runInNewContext(ts.transpileModule('export class Page {' + helpers + hide + '}', {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
}).outputText, context);
function gate() { let resolve; const promise = new Promise(r => { resolve = r; }); return { promise, resolve }; }
function fixture() {
  const p = new context.exports.Page();
  const track = () => ({ state: 'prepared', plays: 0, pauses: 0,
    async play() { this.plays++; this.state = 'playing'; },
    async pause() { this.pauses++; this.state = 'paused'; } });
  Object.assign(p, { referenceAlive: true, playerPageVisible: true, bgp: false, appInBackground: false,
    playbackWindow_: { keepScreenOn() {}, cancelBarsRefresh() {} },
    viewportStops: 0, playerViewport: { unbind() { p.viewportStops++; } },
    userPaused_: false, play: false, playbackResources_: { video: track(), audio: track() },
    playbackListPrefetch: { pause() {} }, releaseReferenceFeedPreview() {},
    danmakuSaves: 0, saveDanmakuDisplaySettings() { this.danmakuSaves++; }, referenceCancelFeedPlayerTouch() {},
    progressSaves: 0, saveWatchHistory() { this.progressSaves++; },
    fullscreenDeviceOrientation: { stop() {} }, currentTopPage: () => '', markAutoPlay() {},
    isTopPlayerPageInstance: () => true, backgroundTopPage: () => 'pages/VideoPlayerPage', appBgTimestamp: 1,
    getUIContext: () => ({ getHostContext() {} }) });
  return p;
}
async function main() {
  context.previewVisible = true;
  for (const bgp of [false, true]) {
    const preview = fixture(); preview.bgp = bgp;
    preview.currentTopPage = () => 'pages/VideoPlayerPage';
    await preview.startPagePlayback(preview.playbackResources_.video); preview.play = true;
    preview.onPageHide();
    assert.equal(preview.playerPageVisible, true, 'comment preview retains page playback eligibility');
    assert.equal(preview.viewportStops, 0, 'comment preview keeps the active page subscribed to rotation');
    assert.equal(preview.playbackResources_.video.state, 'playing');
    assert.equal(preview.playbackResources_.audio.state, 'playing');
    preview.appInBackground = true; preview.onAppBackgroundConfirmed();
    assert.equal(preview.playerPageVisible, false, 'background is handled even when preview already hid the page');
    assert.equal(preview.playbackResources_.video.state, bgp ? 'playing' : 'paused');
    assert.equal(preview.playbackResources_.audio.state, bgp ? 'playing' : 'paused');
  }
  const manualPause = fixture(); manualPause.currentTopPage = () => 'pages/VideoPlayerPage';
  manualPause.userPaused_ = true; manualPause.playbackResources_.video.state = 'paused';
  manualPause.onPageHide();
  assert.equal(manualPause.playbackResources_.video.state, 'paused', 'preview preserves manual pause');
  assert.equal(await manualPause.startPagePlayback(manualPause.playbackResources_.video), false);
  for (const sameRoute of [false, true]) {
    const covered = fixture(); covered.play = true;
    covered.playbackResources_.video.state = covered.playbackResources_.audio.state = 'playing';
    covered.currentTopPage = () => sameRoute ? 'pages/VideoPlayerPage' : 'pages/UpSpacePage';
    covered.isTopPlayerPageInstance = () => !sameRoute;
    covered.onPageHide();
    assert.equal(covered.playbackResources_.video.state, 'paused', 'preview must not bypass navigation pause');
    assert.equal(covered.playbackResources_.audio.state, 'paused');
  }
  context.previewVisible = false;
  for (const bgp of [false, true]) {
    const p = fixture(); p.bgp = bgp;
    p.onPageHide();
    assert.equal(p.viewportStops, 1, 'hidden playback stops native viewport notifications');
    assert.equal(p.danmakuSaves, 1, 'hide commits pending danmaku edits in either background mode');
    assert.equal(p.progressSaves, 1, 'hide anchors the last playback position once (page may never come back)');
    assert.equal(await p.startPagePlayback(p.playbackResources_.video), false, 'late prepare after navigation must not start');
    assert.equal(p.playbackResources_.video.plays + p.playbackResources_.audio.plays, 0);
    assert.equal(p.playbackResources_.video.pauses, 0, 'preparing/prepared player cannot be paused');
    p.playerPageVisible = true;
    assert.equal(await p.startPagePlayback(p.playbackResources_.video), true, 'return resumes a prepared player');
    assert.equal(p.playbackResources_.audio.plays, 1);
    p.play = true; p.onPageHide();
    assert.equal(p.playbackResources_.video.state, 'paused'); assert.equal(p.playbackResources_.audio.state, 'paused');
  }
  for (const duringAudio of [false, true]) {
    const p = fixture(), pending = gate(), track = duringAudio ? p.playbackResources_.audio : p.playbackResources_.video;
    track.play = async function () { this.plays++; await pending.promise; this.state = 'playing'; };
    const starting = p.startPagePlayback(p.playbackResources_.video);
    await Promise.resolve();
    p.onPageHide(); pending.resolve();
    assert.equal(await starting, false, 'native play completion after hide must be stopped');
    assert.notEqual(p.playbackResources_.video.state, 'playing'); assert.notEqual(p.playbackResources_.audio.state, 'playing');
    if (!duringAudio) assert.equal(p.playbackResources_.audio.plays, 0);
  }
  const seek = fixture(), waiting = gate();
  const resume = (async () => { await waiting.promise; return seek.startPagePlayback(seek.playbackResources_.video); })();
  seek.onPageHide(); waiting.resolve();
  assert.equal(await resume, false, 'late resume seek must not start');
  const paused = fixture(); paused.userPaused_ = true;
  assert.equal(await paused.startPagePlayback(paused.playbackResources_.video), false);
  const background = fixture(); background.bgp = true; background.appInBackground = true;
  background.onPageHide();
  assert.equal(await background.startPagePlayback(background.playbackResources_.video), true, 'confirmed background playback remains allowed');
  const retired = fixture(), old = retired.playbackResources_.video; retired.playbackResources_.video = {};
  assert.equal(await retired.startPagePlayback(old), false);
  // Verify actual compiled startup callbacks route every audible start through the guard.
  const prepared = method('    private async applyPreparedState(', '    private confirmFirstFrame(');
  assert.ok(prepared.includes('startPagePlayback(player, false)'));
  assert.ok(prepared.includes('startPagePlayback(player)'));
  assert.equal((prepared.match(/\.play\(\)/g) || []).length, 1, 'only muted feed-frame preparation may play directly');
  console.log('PASS: compiled hidden-page prepare/seek/native-play races, dual-track pause, return, user pause, background and retired ownership');
}
main().catch(e => { console.error(e); process.exitCode = 1; });
