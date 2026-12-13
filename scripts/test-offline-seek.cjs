// Run after DevEco: assembleHap (default/debug). Exercise the emitted component, not a copy of its queue.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const path = require('node:path');
const ts = require(path.join(process.env.DEVECO_SDK_HOME || 'D:/Program Files/Huawei/DevEco Studio/sdk',
  'default/openharmony/ets/build-tools/ets-loader/node_modules/typescript'));
const file = 'entry/build/default/cache/default/default@CompileArkTS/esmodule/debug/entry/src/main/ets/components/OfflineInlinePlayer.ts';
const ast = ts.createSourceFile(file, fs.readFileSync(file, 'utf8'), ts.ScriptTarget.Latest, true);
const component = ast.statements.find(n => ts.isClassDeclaration(n) && n.name.text === 'OfflineInlinePlayer');
const methods = ['setupL', 'setupAudioL', 'prepareTrack', 'startPrepared', 'seekTo', 'seekTracks', 'onBackground', 'hideLockButton',
  'onSeekBarChange_', 'onSeekBarTouch_', 'setTrackPlaying', 'applyPlayback', 'togglePlay', 'saveProgress',
  'releaseAll', 'failPlayback'].map(name => component.members.find(n =>
  ts.isMethodDeclaration(n) && n.name.getText(ast) === name).getText(ast)).join('\n');
const timers = new Set();
const mode = { Begin: 0, Moving: 1, End: 2, Click: 3 };
const context = {
  exports: {}, require: () => ({}), media: { SeekMode: { SEEK_CLOSEST: 3 } },
  SliderChangeMode: mode, TouchType: { Down: 0, Cancel: 3 },
  setTimeout(fn, ms) { const handle = { fn, ms }; timers.add(handle); return handle; },
  clearTimeout(handle) { timers.delete(handle); }
};
function run(src, isolated = false) {
  const code = ts.transpileModule(src, { compilerOptions: {
    module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020
  } }).outputText;
  vm.runInNewContext(isolated ? '(function(){' + code + '\n})();' : code, context);
}
run(fs.readFileSync('entry/src/main/ets/utils/OfflineCachePresentation.ets', 'utf8'));
run('export class Subject { ' + methods + ' }');
const tick = () => new Promise(resolve => setImmediate(resolve));
class Track {
  state = 'playing';
  duration = 41000;
  currentTime = 0;
  plays = 0;
  events = {};
  seeks = [];
  on(event, cb) { this.events[event] = cb; }
  async play() { this.plays++; this.state = 'playing'; }
  async pause() { this.state = 'paused'; }
  async setPlaybackRange(ms, end, mode) { assert.equal(end, -1); assert.equal(mode, 3); this.currentTime = ms; }
  async prepare() { this.state = 'prepared'; }
  seek(ms, mode) { this.seeks.push([ms, mode]); }
  ack(ms) { this.currentTime = ms; this.events.seekDone(ms); }
}
function player(split = true) {
  const video = new Track();
  const audio = split ? new Track() : null;
  const positions = [];
  const page = Object.assign(new context.exports.Subject(), {
    playbackResources_: { video, audio, release() { this.video = this.audio = null; } },
    duration: 41, currentTime: 0, active_: true, playing: true, loading: false, startRequested: true,
    audioPath: split ? 'file' : '', pendingSeekMs_: -1, lastSeekBarCommitV_: -1, startTimer: -1,
    onPosition: t => positions.push(t), scheduleHide() {}, showGestureHint() {},
    cancelSpeedSync() {}, startSpeedSync() {}
  });
  page.setupL();
  page.setupAudioL();
  const click = t => {
    page.onSeekBarTouch_({ type: 0 });
    page.onSeekBarChange_(t, mode.Begin);
    page.onSeekBarChange_(t, mode.Click);
    page.onSeekBarChange_(t, mode.End);
  };
  return { page, video, audio, click, positions };
}
// The real startup and fd-binding methods run without a network-capable API, even when a track is missing.
async function verifyLocalOnly() {
  const opened = [];
  const files = {
    OpenMode: { READ_ONLY: 0 },
    openSync(file) {
      opened.push(file);
      if (file === '/missing') throw Error('missing');
      return { fd: opened.length };
    }
  };
  context.require = name => {
    if (name === '@kit.MediaKit') return { media: { createAVPlayer: async () => new Track() } };
    if (name === '@kit.CoreFileKit') return { fileIo: files };
    return {};
  };
  for (const file of ['PlaybackStartupSource', 'PlaybackResources']) {
    run(fs.readFileSync('entry/src/main/ets/services/' + file + '.ets', 'utf8'), true);
  }
  const { PlaybackResources, startOfflinePlayback } = context.exports;
  const deadline = { isCancelled: () => false, wait: task => task };
  const load = (resources, audioPath) => startOfflinePlayback(resources, deadline, {
    current: () => true, videoPath: '/video', audioPath, observeVideo() {}, observeAudio() {}
  });
  const split = new PlaybackResources();
  await load(split, '/audio');
  assert.equal(split.video.fdSrc.fd, 1);
  assert.equal(split.audio.fdSrc.fd, 2);
  const single = new PlaybackResources();
  await load(single, '');
  assert.equal(single.video.fdSrc.fd, 3);
  assert.equal(single.audio, null);
  await assert.rejects(load(new PlaybackResources(), '/missing'), /missing/);
  assert.deepEqual(opened, ['/video', '/audio', '/video', '/video', '/missing']);
}
async function verify() {
  await verifyLocalOnly();
  assert.equal(context.exports.offlineResume(33.479, 41), 33.479);
  assert.equal(context.exports.offlineResume(40, 41), 0);
  {
    const { page, video, audio, click, positions } = player();
    click(33.400001525878906);
    await tick();
    assert.equal(audio.state, 'paused');
    assert.equal(video.state, 'paused');
    assert.deepEqual(video.seeks, [[33400, 3]]);
    assert.deepEqual(audio.seeks, [[33400, undefined]]);
    audio.ack(33400);
    assert.equal(timers.size, 1);
    assert.ok([...timers][0].ms > 1500, 'a 1.4 s decode must not release the barrier at 900 ms');
    click(13);
    click(7.1);
    video.events.timeUpdate(29888);
    assert.equal(page.currentTime, 7.1);
    video.ack(33400);
    await tick();
    assert.deepEqual(video.seeks, [[33400, 3], [7100, 3]]);
    assert.deepEqual(audio.seeks, [[33400, undefined], [7100, undefined]]);
    audio.ack(7100);
    video.events.seekDone(33400);
    await tick();
    assert.equal(audio.plays, 0, 'old ACK must not release new audio');
    video.ack(7100);
    await tick();
    assert.equal(audio.plays, 1);
    assert.equal(video.plays, 1);
    video.events.timeUpdate(33400);
    assert.equal(page.currentTime, 7.1, 'a queued old clock cannot overwrite last target');
    assert.deepEqual(positions, [7.1]);
    click(33);
    await tick();
    page.appInBackground = true;
    page.onBackground();
    video.ack(33000);
    audio.ack(33000);
    await tick();
    assert.equal(audio.state, 'paused');
    assert.equal(video.state, 'paused');
    assert.equal(audio.plays, 1);
  }
  for (const fallback of [false, true]) {
    const { page, video, audio } = player();
    Object.assign(page, { resumeAt: 33.479, loading: true, startRequested: false, playing: false });
    if (fallback) audio.setPlaybackRange = async () => { throw Error('pre-seek unavailable'); };
    await Promise.all([page.prepareTrack(video), page.prepareTrack(audio)]);
    const started = page.startPrepared();
    assert.deepEqual(video.seeks, [], 'no second video seek after successful pre-position');
    if (fallback) {
      assert.deepEqual(audio.seeks, [[33479, undefined]]);
      assert.equal(video.plays, 0);
      audio.ack(33479);
    } else assert.deepEqual(audio.seeks, []);
    await started;
    assert.equal(page.currentTime, 33.479);
    assert.equal(audio.plays, 1);
    assert.equal(video.plays, 1);
  }
  {
    const { page, video, click } = player(false);
    await page.togglePlay();
    page.onSeekBarChange_(4, mode.Begin);
    page.onSeekBarChange_(23, mode.Moving);
    page.onSeekBarChange_(31.2, mode.Moving);
    assert.equal(video.seeks.length, 0);
    page.onSeekBarChange_(31.2, mode.End);
    video.ack(31200);
    await tick();
    assert.equal(video.state, 'paused');
    assert.deepEqual(video.seeks, [[31200, 3]]);
    click(33);
    page.releaseAll();
    video.ack(33000);
    await tick();
    assert.equal(video.plays, 0);
  }
  {
    const { page, video, audio, click } = player();
    click(9.2);
    await tick();
    video.ack(9200);
    audio.currentTime = 9200;
    [...timers][0].fn();
    await tick();
    assert.equal(audio.plays, 1, 'a missing ACK requires actual clock alignment');
    click(18);
    await tick();
    [...timers][0].fn();
    await tick();
    assert.ok(page.err);
    assert.equal(audio.plays, 1, 'a timeout alone never authorizes playback');
  }
  assert.equal(timers.size, 0);
  console.log('PASS: local-only fd startup, compiled offline resume, click/drag, dual-track barrier, last intent, pause, timeout and release.');
}
verify().catch(error => { console.error(error); process.exitCode = 1; });

