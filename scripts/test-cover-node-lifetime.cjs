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
  build(_builder, params) { params.loadState.ready = true; }
  getFrameNode() { assert.ok(!this.disposed); return this; }
  dispose() { assert.ok(!this.disposed); this.disposed = true; }
}
const components = read('components/HomeCoverNode.ets')
  .replace(/@Builder[\s\S]*?(?=export class CoverFlight)/, 'function coverContent() {}\n');
const { CoverHomeHost } = compile(components, {
  wrapBuilder: b => b, require: () => ({ BuilderNode, NodeController: class { rebuild() {} } })
});
const { HomeCardMorph: morph } = compile(read('services/HomeCardMorph.ets'), {
  AppStorage: { get: () => true }, require: () => ({ logInfo() {}, logWarn() {} })
});
morph.exitInstant = true;
const home = new CoverHomeHost({ id: 'a', url: 'image', count: -1, duration: '' });
const node = home.makeNode({});
home.aboutToDisappear();
assert.ok(node.disposed, 'unmount releases an ordinary scrolled-away cover');

const rect = { x: 0, y: 0, width: 160, height: 90, radius: 8 };
const arm = flight => assert.ok(morph.arm('a', 'image', rect, 0, 0, undefined, 2, flight));
const borrowed = home.makeNode({});
arm(home.flight('a'));
home.aboutToDisappear(); // Source cell recycled before the player first builds.
assert.ok(morph.consume());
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
console.log('PASS cover node lifetime across recycling, handoff, return and abandoned navigation');
