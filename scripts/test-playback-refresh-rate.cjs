const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const assert = require('node:assert/strict');
const ts = require(process.env.ARK_TYPESCRIPT ||
  'D:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const root = path.resolve(__dirname, '..');
const requests = [];
let callback;
const native = {
  source: () => '/mock-source', createPlayer: fn => { callback = fn; return 1; },
  preparePlayer: () => 0, releasePlayer: () => Promise.resolve(),
  controlPlayer: (_handle, op) => op === 7 ? 10000 : 0
};
const mocks = {
  '@kit.PerformanceAnalysisKit': { hilog: { info() {} } },
  '@kit.AudioKit': { audio: {
    StreamUsage: { STREAM_USAGE_MOVIE: 1 },
    getAudioManager: () => ({ getStreamManager: () => ({
      getCurrentAudioRendererInfoArraySync: () => [], on() {}, off() {}
    }) })
  } },
  '@kit.MediaKit': { media: { VideoScaleType: { VIDEO_SCALE_TYPE_FIT: 1 } } },
  '@kit.CoreFileKit': { fileIo: { unlink: () => Promise.resolve() } },
  './PlayerService': { PlayerService: { getAppContext: () => ({ cacheDir: '/mock-cache' }) } },
  './HighRefreshService': { HighRefreshService: { getInstance: () => ({
    setPlaybackActive: (...args) => requests.push(args)
  }) } },
  '../utils/Logger': { logInfo() {}, logWarn() {} },
  'libpurapily_ijk.so': { default: native }
};
function readModule(file) {
  const context = { exports: {}, AppStorage: { get() {} },
    setInterval: () => 1, clearInterval() {},
    require: name => {
      assert.ok(name in mocks, 'unexpected dependency ' + name);
      return mocks[name];
    } };
  vm.runInNewContext(ts.transpileModule(fs.readFileSync(path.join(root, file), 'utf8'), {
    compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS }
  }).outputText, context);
  return context.exports;
}
mocks['../utils/DashQuality'] = readModule('entry/src/main/ets/utils/DashQuality.ets');
mocks['../utils/PlaybackCdn'] = readModule('entry/src/main/ets/utils/PlaybackCdn.ets');
mocks['./PlaybackEventBus'] = readModule('entry/src/main/ets/services/PlaybackEventBus.ts');
const { IjkPlaybackPlayer } = readModule('entry/src/main/ets/services/IjkPlaybackPlayer.ets');
const result = (quality, streams) => ({ dash: {
  quality, timelength: 10000, videoStreams: streams,
  audioStreams: [{ baseUrl: 'https://audio.test/track' }]
} });
const track = (id, frameRate) => ({ id, frameRate, codecid: 7, baseUrl: 'https://video.test/track' });

(async () => {
  for (const fps of ['120', '120000/1001', '60', undefined]) {
    const player = new IjkPlaybackPlayer();
    player.load(result(80, [track(120, '120'), track(80, fps)]));
    const owner = requests.at(-1)[1];
    assert.deepEqual(requests.at(-1), [false, owner, fps || '']);
    player.surfaceId = 'test';
    const prepared = player.prepare();
    callback(200, 0, 0);
    await prepared;
    await player.play();
    assert.deepEqual(requests.at(-1), [true, owner, fps || ''], 'use the selected stream, not highest advertised');
    await player.pause();
    assert.deepEqual(requests.at(-1), [false, owner, fps || '']);
    await player.play();
    callback(300, 0, 0);
    assert.deepEqual(requests.at(-1), [false, owner, fps || ''], 'completion releases');
    await player.release();
    assert.deepEqual(requests.at(-1), [false, owner, fps || ''], 'release removes only its own registration');
  }
  const player = new IjkPlaybackPlayer();
  player.load(result(80, [{ ...track(80), frame_rate: '120000/1001' }]));
  const oldOwner = requests.at(-1)[1];
  assert.equal(requests.at(-1)[2], '120000/1001', 'accept snake-case metadata');
  await player.reset();
  assert.deepEqual(requests.at(-1), [false, oldOwner, '120000/1001']);
  player.load(result(80, [track(80, '60')]));
  assert.notEqual(requests.at(-1)[1], oldOwner);
  assert.equal(requests.at(-1)[2], '60', 'reload replaces the previous source frame rate');
  await player.release();
  console.log('Playback refresh: selected-stream fps, rational/snake-case metadata, pause/completion/release and reload passed.');
})().catch(error => { console.error(error); process.exitCode = 1; });
