const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const ts = require(process.env.ARK_TYPESCRIPT || 'D:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');

const root = path.join(__dirname, '../entry/src/main/ets');
const read = file => fs.readFileSync(path.join(root, file), 'utf8');
function compile(source, globals) {
  const context = { exports: {}, ...globals };
  const options = { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 };
  vm.runInNewContext(ts.transpileModule(source, { compilerOptions: options }).outputText, context);
  return context.exports;
}

class BuilderNode {
  build(_builder, params) { this.params = params; params.loadState.ready = params.loadState.retained; }
  update(params) { this.params = params; }
  getFrameNode() { assert.ok(!this.disposed); return this; }
  dispose() { assert.ok(!this.disposed); this.disposed = true; }
}
const components = read('components/HomeCoverNode.ets')
  .replace(/@Builder[\s\S]*?(?=export class CoverFlight)/, 'function coverContent() {}\n');
const { CoverHomeHost } = compile(components, {
  wrapBuilder: b => b, require: () => ({ BuilderNode, NodeController: class { rebuild() {} } })
});
const deadlines = new Map();
let nextTimer = 0;
const { HomeCardMorph: morph } = compile(read('services/HomeCardMorph.ets'), {
  setTimeout(fn, ms) { assert.equal(ms, 2500); deadlines.set(++nextTimer, fn); return nextTimer; },
  clearTimeout(id) { deadlines.delete(id); },
  AppStorage: { get: () => true }, require: () => ({ logInfo() {}, logWarn() {} })
});
morph.exitInstant = true;
const home = new CoverHomeHost({ id: 'a', url: 'image', count: -1, duration: '' });
const node = home.makeNode({});
home.aboutToDisappear();
assert.ok(node.disposed, 'unmount releases an ordinary scrolled-away cover');

const switchable = new CoverHomeHost({ id: 'channel', url: 'cover', count: 1, duration: '0:05' });
const hostNode = switchable.makeNode({});
const firstLoad = hostNode.params.loadState;
switchable.setArtworkRetained(false);
assert.equal(hostNode.params.loadState.retained, false);
assert.equal(switchable.flight('channel'), undefined);
switchable.setArtworkRetained(true);
firstLoad.ready = true;
assert.equal(switchable.flight('channel'), undefined, 'a released image cannot mark a new load ready');
hostNode.params.loadState.ready = true;
const flight = switchable.flight('channel');
flight.retainForPlayback();
assert.equal(flight.makeNode({}), hostNode);
switchable.setArtworkRetained(false);
assert.ok(hostNode.params.loadState.retained, 'a borrowed cover must keep its image');
flight.restore();
flight.releaseFromPlayback();
assert.equal(hostNode.params.loadState.retained, false, 'the last playback owner honors the hidden channel');
assert.equal(switchable.makeNode({}), hostNode, 'channel changes retain the badge and cover host');
switchable.aboutToDisappear();

const rect = { x: 0, y: 0, width: 160, height: 90, radius: 8 };
const arm = flight => assert.ok(morph.arm('a', 'image', rect, 0, 0, undefined, 2, flight));
const borrowed = home.makeNode({});
arm(home.flight('a'));
home.aboutToDisappear(); // Source cell recycled before the player first builds.
assert.ok(morph.consume(morph.generation));
const player = morph.takeLiveCover();
assert.equal(player.makeNode({}), borrowed);
player.restore(); // Entry is over, but Back still needs the very same artwork.
assert.equal(player.makeNode({}), borrowed);
player.restore();
player.releaseFromPlayback();
assert.ok(borrowed.disposed);

const mounted = home.makeNode({});
arm(home.flight('a'));
morph.takeLiveCover().releaseFromPlayback();
assert.equal(home.makeNode({}), mounted, 'a mounted source retains the returned node');
arm(home.flight('a'));
home.aboutToDisappear();
morph.dispose();
assert.ok(mounted.disposed, 'abandoned navigation releases its pending cover');

async function failedNavigation() {
  const pushed = [];
  let allowedGeneration;
  const { AppNavigation: nav } = compile(read('services/AppNavigation.ets'), {
    AppStorage: { setOrCreate() {} }, NavigationOperation: { PUSH: 1 }, setTimeout() {}, clearTimeout() {},
    require: () => ({ HomeCardMorph: morph, FloatingVideoTransition: { active: () => false }, logWarn() {} })
  });
  nav.bind({ size: () => 0, pushPathByName(name, params) {
    if (name.endsWith('PlayerPage') && params.homeCoverGeneration !== allowedGeneration) throw Error('rejected push');
    pushed.push(name);
  } });
  nav.markIndexVisible(true);
  function register() {
    const node = home.makeNode({});
    arm(home.flight('a'));
    home.aboutToDisappear();
    return { node, generation: morph.generation };
  }
  const route = (generation, name = 'VideoPlayerPage') => ({
    url: 'pages/' + name, params: { homeCoverGeneration: generation }
  });
  for (const name of ['VideoPlayerPage', 'LivePlayerPage']) {
    const a = register();
    await assert.rejects(nav.pushUrl(route(a.generation, name)), /rejected push/);
    assert.ok(a.node.disposed);
    assert.equal(morph.consume(a.generation), false);
  }
  let resume;
  nav.setBeforeVideoPush(() => new Promise(done => { resume = done; }));
  const a = register();
  const delayed = nav.pushUrl(route(a.generation));
  const b = register();
  nav.setBeforeVideoPush(null);
  allowedGeneration = b.generation;
  await nav.pushUrl(route(b.generation));
  resume();
  await assert.rejects(delayed, /rejected push/);
  assert.ok(nav.navTransition({ name: 'Index' }, { name: 'VideoPlayerPage' }, 1),
    'the delayed failure must preserve the newer native transition');
  assert.equal(morph.consume(a.generation), false);
  assert.equal(morph.consume(0), false);
  assert.ok(morph.consume(b.generation));
  morph.discardPending(b.generation);
  const flight = morph.takeLiveCover();
  assert.equal(flight.makeNode({}), b.node);
  flight.releaseFromPlayback();
  assert.equal(deadlines.size, 0);

  const expired = register();
  const deadline = deadlines.get(nextTimer);
  deadline();
  assert.ok(expired.node.disposed, 'expiry also releases an abandoned cover without another navigation');
  const queued = register();
  deadline();
  assert.ok(!queued.node.disposed, 'late expiry cannot touch the next cover');
  nav.markIndexVisible(false);
  await nav.pushUrl(route(queued.generation));
  await nav.pushUrl({ url: 'pages/SearchPage' });
  nav.markIndexVisible(true);
  assert.ok(queued.node.disposed);
  assert.deepEqual(pushed, ['VideoPlayerPage', 'SearchPage']);
}
failedNavigation().then(() => console.log('PASS cover ownership across handoff, expiry and failed navigation'))
  .catch(error => { console.error(error); process.exitCode = 1; });
