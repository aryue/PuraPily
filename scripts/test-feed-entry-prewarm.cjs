const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const ts = require(process.env.ARK_TYPESCRIPT ||
  'D:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const file = 'entry/build/default/cache/default/default@CompileArkTS/esmodule/debug/entry/src/main/ets/pages/VideoPlayerPage.ts';
const tree = ts.createSourceFile(file, fs.readFileSync(file, 'utf8'), ts.ScriptTarget.Latest, true);
function member(name) {
  let found;
  function visit(node) {
    if ((ts.isMethodDeclaration(node) || (ts.isPropertyDeclaration(node) && node.initializer)) &&
      node.name?.getText(tree) === name) found = node.getText(tree);
    if (ts.isBinaryExpression(node) && node.left.getText(tree) === `this.${name}` &&
      ts.isArrowFunction(node.right)) found = `${name} = ${node.right.getText(tree)};`;
    ts.forEachChild(node, visit);
  }
  visit(tree);
  assert.ok(found, `missing compiled ${name}`);
  return found;
}
let timers = [];
const context = { logInfo() {}, setTimeout: (run, delay) => timers.push({ run, delay }) };
vm.createContext(context);
vm.runInContext(ts.transpileModule(`class Page {
  ${member('prepareReferenceFeedEntry')}
  ${member('onReferencePreviewXc')}
  ${member('requestReferenceFeedPreview')}
}; globalThis.Page = Page;`, { compilerOptions: { target: ts.ScriptTarget.ES2020 } }).outputText, context);
function page(hasNeighbor) {
  const p = new context.Page(), next = { id: 'BVnext', videoWidth: 1080, videoHeight: 1920 };
  const calls = [];
  Object.assign(p, { referenceAlive: true, referenceFeed: true, referenceLayout: true,
    waitingForFirstFrame: true, referencePreviewSurfaceId: '', referencePreviewRequestedId: '',
    referenceStillFrames: new Map(), feedPreviewDetails_: new Map(), referenceDecodeRatios: new Map(),
    referenceSecondSurfaceActive: false, neighbor: hasNeighbor ? next : null,
    referenceFeedNeighbor: step => step === 1 ? p.neighbor : null,
    referencePreviewXc: { getXComponentSurfaceId: () => 'spare-surface' },
    requestReferenceDetail: id => calls.push(['detail', id]),
    referencePublishStill: () => false,
    referenceDecodeStill: item => { calls.push(['decode', item.id]); return Promise.resolve(false); }
  });
  return { p, next, calls };
}
async function main() {
  let { p, calls } = page(true);
  timers = [];
  p.prepareReferenceFeedEntry();
  assert.equal(p.referenceSpareSurfaceMounted, true, 'mount spare before requesting neighbour decode');
  assert.equal(p.referenceFeedTouchDirection, 1);
  assert.ok(calls.some(c => c[0] === 'detail'), 'fetch detail even before Surface loads');
  assert.ok(!calls.some(c => c[0] === 'decode'));
  p.onReferencePreviewXc();
  assert.equal(p.referencePreviewSurfaceId, 'spare-surface');
  assert.ok(!calls.some(c => c[0] === 'decode'), 'do not compete with initial first frame');
  p.waitingForFirstFrame = false;
  timers.find(t => t.delay === 700).run();
  assert.deepEqual(calls.filter(c => c[0] === 'decode'), [['decode', 'BVnext']],
    'entry retry must warm the decoder when Surface and initial frame become ready');
  p.referenceFeed = false;
  const count = calls.length;
  timers.find(t => t.delay === 1600).run();
  assert.equal(calls.length, count, 'late retries must stop after leaving feed');

  for (const leaveEarly of [false, true]) {
    const state = page(false); p = state.p; calls = state.calls;
    let resolveQueue;
    p.ensureReferenceRecommendQueue = () => new Promise(resolve => { resolveQueue = resolve; });
    p.prepareReferenceFeedEntry();
    assert.equal(p.referenceSpareSurfaceMounted, true, 'cold queue must still mount spare immediately');
    p.neighbor = state.next; p.waitingForFirstFrame = false;
    if (leaveEarly) p.referenceAlive = false;
    resolveQueue(); await Promise.resolve();
    if (leaveEarly) assert.equal(calls.length, 0, 'queue response must not restart a destroyed page');
    else {
      p.onReferencePreviewXc();
      assert.deepEqual(calls.filter(c => c[0] === 'decode'), [['decode', 'BVnext']],
        'late queue plus late Surface must produce a warm neighbour before switching');
    }
  }
  console.log('PASS: compiled feed entry — spare mount, cold queue, delayed Surface/first frame, retry and exit guards');
}
main().catch(error => { console.error(error); process.exitCode = 1; });
