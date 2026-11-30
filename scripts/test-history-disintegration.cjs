const fs = require('node:fs'), vm = require('node:vm'), assert = require('node:assert/strict');
const ts = require('D:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const root = 'entry/build/default/cache/default/default@CompileArkTS/esmodule/debug/entry/src/main/ets/';
function methods(file, names) {
  const source = fs.readFileSync(root + file, 'utf8');
  return names.map(name => {
    const start = source.search(new RegExp(`^    (?:private )?(?:async )?${name}\\(`, 'm'));
    assert.ok(start >= 0, name);
    return source.slice(start, source.indexOf('\n    }', start) + 6);
  }).join('\n');
}
function subject(body, globals = {}) {
  const context = { exports: {}, ...globals };
  vm.runInNewContext(ts.transpileModule(`export class Subject {${body}}`, {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
  }).outputText, context);
  return new context.exports.Subject();
}
(async () => {
  let saved, dialogChoice;
  const pref = { getSync: () => JSON.stringify(saved), putSync: (_key, value) => { saved = JSON.parse(value); }, flushSync() {} };
  const historyContext = { exports: {}, require: () => ({}) };
  const storageSource = fs.readFileSync('entry/src/main/ets/utils/SearchHistory.ets', 'utf8');
  vm.runInNewContext(ts.transpileModule(storageSource, {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
  }).outputText, historyContext);
  const env = { Curve: { EaseOut: 0 }, preferences: { getPreferencesSync: () => pref }, ...historyContext.exports };
  const makePanel = (words, limit = 6) => {
    const panel = subject(methods('components/SearchHistoryPanel.ts', ['displayed', 'remove', 'finish', 'confirmClear']), env);
    Object.assign(panel, { words: words.slice(), limit, heldWords: [], dissolving: [], remaining: new Set(), expanded: false });
    panel.getUIContext = () => ({ getHostContext: () => ({}), animateTo: (_, apply) => apply(),
      getPromptAction: () => ({ showDialog: async () => ({ index: dialogChoice }) }) });
    return panel;
  };
  const reset = words => { saved = words.slice(); return makePanel(words); };
  let panel = reset(['A', 'B', 'C']);
  panel.remove('B');
  assert.deepEqual(Array.from(panel.displayed()), ['A', 'B', 'C'], 'retain layout while particles fly');
  assert.deepEqual(saved, ['A', 'C'], 'persist before the animation finishes');
  panel.remove('C'); panel.finish('not pending');
  assert.equal(panel.displayed().length, 3);
  panel.finish('B'); panel.finish('B');
  assert.deepEqual(Array.from(panel.displayed()), ['A', 'C'], 'late callbacks cannot delete another word');
  const words = Array.from({ length: 30 }, (_, i) => 'word-' + i);
  panel = reset(words);
  dialogChoice = 0; panel.confirmClear(); await new Promise(resolve => setImmediate(resolve));
  assert.deepEqual(saved, words, 'cancel keeps every entry');
  dialogChoice = 1; panel.confirmClear(); await new Promise(resolve => setImmediate(resolve));
  assert.equal(panel.remaining.size, 6);
  assert.deepEqual(saved, [], 'clear also persists the folded entries');
  panel.limit = 2;
  for (const word of words.slice(0, 5)) panel.finish(word);
  assert.equal(panel.displayed().length, 6, 'the batch keeps its original visible slots when the viewport changes');
  panel.finish(words[5]);
  assert.equal(panel.displayed().length, 0, 'folded entries do not need animation callbacks');

  panel = reset(words); panel.remove(words[2]); panel.finish(words[2]);
  assert.deepEqual(Array.from(panel.displayed()), words.filter(w => w !== words[2]).slice(0, 6), 'refill from folded entries');
  panel = reset(['A', 'B']); panel.remove('A');
  assert.deepEqual(Array.from(makePanel(saved).displayed()), ['B'], 'leaving during deletion cannot restore the word');
  const page = subject(methods('pages/SearchPage.ts', ['addToSearchHistory']), env);
  page.getUIContext = panel.getUIContext;
  page.addToSearchHistory('A');
  panel.words = page.searchHistory; panel.finish('A');
  assert.deepEqual(saved, ['A', 'B'], 'a subsequent explicit search can re-add the word');
  assert.deepEqual(Array.from(panel.displayed()), ['A', 'B'], 'late visual completion never overwrites a new search');

  let now = 0, frame, released = 0, gone = 0;
  const draws = [], transforms = [], alphas = [];
  const canvas = { clearRect() {}, save() {}, restore() {}, rotate() {},
    translate: (...args) => transforms.push(args), drawImage: (...args) => draws.push(args),
    set globalAlpha(value) { alphas.push(value); } };
  const bitmap = { getImageInfo: async () => ({ size: { width: 240, height: 60 } }),
    release: async () => { released++; } };
  const dust = subject(methods('components/HistoryDustChip.ts', ['startDust', 'drawDust', 'stopDust', 'aboutToDisappear']), {
    HistoryDustSnapshotQueue: { capture: action => action() }, logWarn() {}, errMsg: String,
    Date: { now: () => now }, setInterval: callback => { frame = callback; return 7; }, clearInterval() {}
  });
  Object.assign(dust, { canvasReady: true, dissolving: true, running: false, disposed: false,
    chipWidth: 120, chipHeight: 30, snapshotId: 'test', staggerMs: 0, context: canvas, timer: -1,
    onGone: () => { gone++; } });
  dust.getUIContext = () => ({ px2vp: pixels => pixels / 2,
    getComponentSnapshot: () => ({ get: async (id, options) => {
      assert.equal(id, 'test'); assert.equal(options.waitUntilRenderFinished, true); return bitmap;
    } }) });
  await dust.startDust();
  assert.equal(dust.captured, true);
  assert.ok(dust.tiles.length > 100 && dust.tiles.length < 600);
  assert.ok(draws.every(args => args[1] < 120 && args[2] < 30), 'API 18+ PixelMap source coordinates are vp');
  assert.ok(alphas.every(alpha => alpha === 1), 'snapshot handoff starts with intact pixels');
  draws.length = transforms.length = alphas.length = 0;
  now = 650; frame();
  assert.ok(alphas.some(alpha => alpha > 0 && alpha < 1), 'intermediate frames contain fading fragments');
  assert.ok(transforms.some((xy, i) => xy[0] > 24 + dust.tiles[i].x + dust.tiles[i].width / 2), 'fragments drift');
  now = 1200; frame(); assert.equal(gone, 1); assert.equal(released, 1);
  dust.aboutToDisappear(); assert.equal(released, 1, 'bitmap is released once');
  const queueFile = fs.readFileSync(root + 'components/HistoryDustChip.ts', 'utf8');
  const queueStart = queueFile.indexOf('export class HistoryDustSnapshotQueue');
  const queueSource = queueFile.slice(queueStart, queueFile.indexOf('\n}', queueStart) + 2);
  const queueContext = { exports: {} };
  vm.runInNewContext(ts.transpileModule(queueSource, {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
  }).outputText, queueContext);
  const queue = queueContext.exports.HistoryDustSnapshotQueue;
  let activeCaptures = 0, maximumCaptures = 0;
  await Promise.all([0, 1, 2, 3].map(index => queue.capture(async () => {
    activeCaptures++; maximumCaptures = Math.max(maximumCaptures, activeCaptures);
    await new Promise(resolve => setImmediate(resolve)); activeCaptures--;
    if (index === 1) throw Error('snapshot unavailable');
    return bitmap;
  }).catch(() => null)));
  assert.equal(maximumCaptures, 1, 'clear-all snapshots are serialized, including after a failed capture');
  console.log('PASS: compiled history dust: immediate persistence, atomic clear with folded entries, reentry, real pixel tiles, intermediate drift/fade, source units and cleanup.');
})().catch(error => { console.error(error); process.exitCode = 1; });
