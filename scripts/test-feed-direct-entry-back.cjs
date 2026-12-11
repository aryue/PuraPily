const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const ts = require(process.env.ARK_TYPESCRIPT ||
  'D:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const source = fs.readFileSync('entry/build/default/cache/default/default@CompileArkTS/esmodule/debug/entry/src/main/ets/pages/VideoPlayerPage.ts', 'utf8');
function method(name) {
  const tree = ts.createSourceFile('page.ts', source, ts.ScriptTarget.Latest, true);
  let result;
  function visit(node) {
    if (ts.isMethodDeclaration(node) && node.name.getText(tree) === name) result = node.getText(tree);
    ts.forEachChild(node, visit);
  }
  visit(tree);
  assert.ok(result, `compiled ${name} must exist`);
  return result;
}
const context = { logInfo() {} };
vm.createContext(context);
vm.runInContext(ts.transpileModule(`class Page { ${method('onBackPress')} ${method('beginReturnCoverMorph')} }; globalThis.Page = Page;`,
  { compilerOptions: { target: ts.ScriptTarget.ES2020 } }).outputText, context);
const top = method('ReferenceTopBar');
const onBack = top.match(/onBack: \(\) => \{([\s\S]*?)\n\s*\},/);
assert.ok(onBack, 'compiled top bar back callback must exist');
vm.runInContext(`globalThis.topBack = function() { ${onBack[1]} };`, context);
function page(direct = false) {
  const p = new context.Page();
  Object.assign(p, {
    referenceFeed: true, referenceFeedDirectEntry: direct, calls: [],
    closePlaybackOptionPanel: () => false,
    referenceSetFeed: value => p.calls.push(['feed', value]),
    referenceSetFeedComments: value => p.calls.push(['comments', value]),
    toggleFS: () => p.calls.push(['fullscreen']),
    beginReturnCoverMorph: () => false,
    goBack: () => p.calls.push(['back']),
    closeCommentThread: () => p.calls.push(['thread'])
  });
  return p;
}
for (const direct of [false, true]) {
  const returning = new context.Page();
  Object.assign(returning, { referenceFeed: true, referenceFeedDirectEntry: direct,
    coverMorphOwned: true, coverMorphFrom: { width: 200, height: 350 }, coverMorphReturning: true });
  assert.equal(returning.beginReturnCoverMorph(), direct,
    'only direct feed entry may use the owned card return animation');
  returning.fs = true;
  assert.equal(returning.beginReturnCoverMorph(), false, 'fullscreen must exit before returning to card');
  returning.fs = false; returning.coverMorphOwned = false;
  assert.equal(returning.beginReturnCoverMorph(), false, 'never inherit another page card animation');
  let p = page(direct);
  assert.equal(p.onBackPress(), !direct, 'system back pops direct entry, collapses gesture entry');
  assert.deepEqual(p.calls, direct ? [] : [['feed', false]]);
  p = page(direct);
  context.topBack.call(p);
  assert.deepEqual(p.calls, direct ? [['back']] : [['feed', false]]);
  p = page(direct); p.referenceFeedComments = true;
  assert.equal(p.onBackPress(), true);
  assert.deepEqual(p.calls, [['comments', false]]);
  p = page(direct); p.referenceFeedComments = true;
  context.topBack.call(p);
  assert.deepEqual(p.calls, [['comments', false]]);
  p = page(direct); p.fs = true;
  assert.equal(p.onBackPress(), true);
  assert.deepEqual(p.calls, [['fullscreen']]);
}
const p = page(true);
p.referenceFeed = false;
assert.equal(p.onBackPress(), false, 'manually opened details still return to the previous route');
assert.deepEqual(p.calls, []);
console.log('PASS: compiled system/top-bar back, direct/gesture feed entries, comments priority, fullscreen and details');
