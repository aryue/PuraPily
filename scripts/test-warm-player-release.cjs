const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { test } = require('node:test');
const vm = require('node:vm');
const ts = require(process.env.ARK_TYPESCRIPT ||
  'D:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');

const sourcePath = path.resolve(__dirname, '../entry/src/main/ets/services/PlaybackWarmPlayer.ets');
const compiled = ts.transpileModule(fs.readFileSync(sourcePath, 'utf8'), {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
}).outputText;
const tick = () => new Promise(resolve => setImmediate(resolve));

class FakePlayer {
  releases = 0;
  on(event, listener) {
    if (event === 'stateChange') this.changeState = listener;
  }
  setVolume() {}
  setMediaSource() {
    return new Promise((resolve, reject) => {
      this.acceptSource = resolve;
      this.rejectSource = reject;
    });
  }
  emitState(state) {
    this.state = state;
    this.changeState(state);
  }
  async release() { this.releases++; }
}

function fixture() {
  const players = [];
  const timers = new Set();
  const imports = {
    '@kit.MediaKit': { media: {
      async createAVPlayer() {
        const player = new FakePlayer();
        players.push(player);
        return player;
      },
      createMediaSourceWithUrl: url => url
    } },
    '@kit.PerformanceAnalysisKit': { hilog: { info() {} } },
    './DashPlayerBridge': { DashPlayerBridge: class {
      async buildAndStart() { return 'local-mpd'; }
      async stopIfRunning() {}
    } },
    './WarmSurfaceHost': { WarmSurfaceHost: { get: () => 'warm-surface' } },
    './PlaybackFactory': { ijkPlaybackRequested: () => false },
    '../utils/NetworkGate': { NetworkGate: { isMetered: () => false } }
  };
  const context = {
    exports: {}, require: name => imports[name],
    AppStorage: { get: key => key === 'playbackWarmPlayer' },
    setTimeout(callback, ms) {
      const timer = { callback, ms };
      timers.add(timer);
      return timer;
    },
    clearTimeout: timer => timers.delete(timer)
  };
  vm.runInNewContext(compiled, context);
  const pool = context.exports.PlaybackWarmPlayer.get();
  async function start(cid) {
    const index = players.length;
    pool.start(cid, { dash: { quality: 80 }, audioUrl: 'audio' });
    await tick();
    assert.equal(players.length, index + 1);
    assert.equal(typeof players[index].acceptSource, 'function', 'player reached setMediaSource');
    return players[index];
  }
  function expire(ms) {
    for (const timer of timers) {
      if (timer.ms === ms) {
        timers.delete(timer);
        timer.callback();
      }
    }
  }
  return { pool, start, expire };
}

test('setMediaSource rejection releases immediately and later cancellation cannot release twice', async () => {
  const { pool, start } = fixture();
  const player = await start(1);
  player.rejectSource(new Error('source rejected'));
  await tick();
  assert.equal(player.releases, 1);
  pool.abort();
  assert.equal(player.releases, 1);
});

for (const outcome of ['error', 'timeout']) {
  test('preparation ' + outcome + ' releases the active player exactly once', async () => {
    const { pool, start, expire } = fixture();
    const player = await start(1);
    player.acceptSource();
    await tick();
    if (outcome === 'error') player.emitState('error');
    else expire(6000);
    await tick();
    assert.equal(player.releases, 1);
    pool.abort();
    assert.equal(player.releases, 1);
  });
}

for (const outcome of ['source rejection', 'error', 'prepared']) {
  test('late ' + outcome + ' after cancellation leaves the replacement available for handoff', async () => {
    const { pool, start, expire } = fixture();
    const old = await start(1);
    const waiting = pool.take(1, 20);
    pool.abort();
    assert.equal(old.releases, 1);
    const replacement = await start(2);
    if (outcome === 'source rejection') {
      old.rejectSource(new Error('cancelled source rejected'));
    } else {
      old.acceptSource();
      old.emitState(outcome);
    }
    await tick();
    expire(20);
    assert.equal(await waiting, null, 'old take reports cancellation');
    assert.equal(old.releases, 1);
    assert.equal(replacement.releases, 0);

    replacement.acceptSource();
    replacement.emitState('prepared');
    await tick();
    const entry = await pool.take(2, 100);
    assert.equal(entry?.player, replacement);
    pool.abort();
    pool.release();
    assert.equal(replacement.releases, 0, 'caller owns the prepared player after take');
    entry.release();
    assert.equal(replacement.releases, 1);
  });
}
