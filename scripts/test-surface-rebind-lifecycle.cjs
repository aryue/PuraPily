const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const ts = require('D:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');

const source = fs.readFileSync('entry/src/main/ets/pages/SurfaceRebindLab.ets', 'utf8');
function method(start, end) {
  const from = source.indexOf(start);
  const to = source.indexOf(end, from + start.length);
  assert.ok(from >= 0 && to > from);
  return source.slice(from, to);
}
const js = ts.transpileModule('class Lab {' + method('  private stopComparison()', '  private note(') +
  method('  private async run()', '  build()') + '}\nnew Lab()', {
  compilerOptions: { target: ts.ScriptTarget.ES2020 }
}).outputText;

async function compare(leaveDuringA) {
  let resumeComparison;
  let firstFrame;
  const atFirstFrame = new Promise(resolve => { firstFrame = resolve; });
  const players = [];
  class Bridge { async stopIfRunning() { this.stopped = true; } }
  const media = {
    createMediaSourceWithUrl: url => url,
    async createAVPlayer() {
      const p = {
        state: 'prepared', on() {}, async setMediaSource() {}, async prepare() {}, async stop() {},
        setVolume(value) { this.volume = value; },
        async play() { assert.equal(this.volume, 0, 'automatic frame probes must always be silent'); },
        async release() { assert.ok(!this.released, 'a player must only be released once'); this.released = true; }
      };
      players.push(p);
      return p;
    }
  };
  const lab = vm.runInNewContext(js, {
    media, DashPlayerBridge: Bridge, UA: 'test',
    setTimeout(fn, delay) {
      if (delay === 6000) { resumeComparison = fn; firstFrame(); }
      else queueMicrotask(fn);
    }
  });
  Object.assign(lab, {
    visible: true, warmSurface: 'warm', mainSurface: 'main', comparisonRevision: 0,
    source: async () => 'url', waitFrame: async () => 1, note() {}
  });
  const pending = lab.run();
  await atFirstFrame;
  const bridge = lab.bridge;
  if (leaveDuringA) {
    lab.stopComparison();
    assert.equal(players[0].released, true, 'navigation away releases the playing probe immediately');
  }
  resumeComparison();
  await pending;
  assert.equal(players.length, leaveDuringA ? 1 : 2);
  assert.ok(players.every(p => p.released));
  assert.ok(bridge.stopped);
  assert.equal(lab.playerA, null);
}
assert.match(source, /navHost\?\.attach\([\s\S]*?this\.visible = false;\s*this\.stopComparison\(\)/);
assert.match(source, /aboutToDisappear\(\): void \{[^}]*this\.stopComparison\(\)/);
Promise.all([compare(true), compare(false)]).then(() => console.log('PASS silent A/B probes, cancellation and teardown'))
  .catch(error => { console.error(error); process.exitCode = 1; });
