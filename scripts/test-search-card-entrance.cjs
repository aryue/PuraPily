// 搜索页卡片入场动效：与热门页 HomeChannelCardEntrance 同款（0.2→1 缩放 + 淡入、同排错峰）。
// 读 CompileArkTS 产物，改源码后请先 assembleHap。
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const ts = require('D:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');

const compiled = 'entry/build/default/cache/default/default@CompileArkTS/esmodule/debug/entry/src/main/ets/';
const timers = new Map();
let nextTimer = 1;
function setTimer(callback, delay) {
  assert.ok([750, 520, 16].includes(delay), `unexpected entrance timer ${delay}`);
  const id = nextTimer++;
  timers.set(id, callback);
  return id;
}
function runTimer(id) {
  const callback = timers.get(id);
  assert.ok(callback, 'expected a scheduled entrance timer');
  timers.delete(id);
  callback();
}

// ── 组件结构 / 行为 ──
const source = fs.readFileSync(compiled + 'components/SearchCardEntrance.ts', 'utf8');
assert.match(source, /new ObservedPropertySimplePU\(0\.2, this, "entranceScale"\)/,
  'first construction must render at the compact 0.2 scale');
assert.match(source, /onVisibleAreaChange\(\[0\]/, 'entrance must react to the card entering the viewport');
assert.match(source, /HomeEntranceRows/, 'entrance must reuse the row-stagger scheduler');
assert.match(source, /revealedCardIds/, 'entrance must remember already-revealed cards');

const ast = ts.createSourceFile('SearchCardEntrance.ts', source, ts.ScriptTarget.Latest, true);
const component = ast.statements.find(node => ts.isClassDeclaration(node) && node.name.text === 'SearchCardEntrance');
const names = ['aboutToAppear', 'aboutToDisappear', 'clearEntranceTimers', 'clearEntranceFallback', 'armFallback',
  'onVisibilityChanged', 'reveal', 'startReveal', 'completeEntrance'];
const methods = names.map(name => {
  const member = component.members.find(node => ts.isMethodDeclaration(node) && node.name.getText(ast) === name);
  assert.ok(member, `compiled SearchCardEntrance must contain ${name}`);
  return member.getText(ast);
});
const constants = ast.statements.filter(node => ts.isVariableStatement(node) &&
  node.declarationList.declarations.some(decl => /^ENTRANCE_(FALLBACK|COMPLETION|SETTLE_RESTORE)_MS$/.test(decl.name.getText(ast))));
assert.equal(constants.length, 3);
const output = ts.transpileModule(`${constants.map(node => node.getText(ast)).join('\n')}\nclass Card { ${methods.join('\n')} }; Card;`, {
  compilerOptions: { target: ts.ScriptTarget.ES2020 }
}).outputText;

const animations = [];
const animateToImmediately = (options, update) => {
  assert.deepEqual({ ...options.expectedFrameRateRange }, { min: 60, max: 120, expected: 120 });
  assert.equal(options.duration, 450);
  assert.equal(options.curve, 0);
  animations.push(options);
  update();
};
const Card = vm.runInNewContext(output, {
  Curve: { EaseOut: 0 }, setTimeout: setTimer, clearTimeout: id => timers.delete(id)
});
const make = (overrides) => Object.assign(new Card(), {
  cardKey: 'k', revealedCardIds: new Set(), entranceScale: 1, entranceLayer: false, visible: false,
  entranceTimer: -1, entranceCompletionTimer: -1, entranceSettleTimer: -1, entranceRevision: 0,
  entranceAnimating: false, getUIContext: () => ({ animateToImmediately })
}, overrides);

// A brand-new card starts compact, then the visibility/fallback path animates it to full size once.
const fresh = make({});
fresh.aboutToAppear();
assert.equal(fresh.entranceScale, 0.2, 'a new card starts compact');
assert.ok(timers.has(fresh.entranceTimer), 'a new card arms the visibility fallback');
runTimer(fresh.entranceTimer);
assert.equal(fresh.entranceScale, 1);
assert.equal(animations.length, 1, 'the fallback plays the entrance tween');
assert.ok(fresh.revealedCardIds.has('k'), 'revealed cards are remembered');
runTimer(fresh.entranceCompletionTimer);
assert.equal(fresh.entranceScale, 1.0001, 'the watchdog invalidates a frozen tween target');
runTimer(fresh.entranceSettleTimer);
assert.equal(fresh.entranceScale, 1, 'the forced frame settles at the exact final scale');

// A card already seen renders at full size and never replays.
const cached = make({ revealedCardIds: new Set(['k']) });
cached.aboutToAppear();
assert.equal(cached.entranceScale, 1, 'an already-seen card opens full size');
assert.equal(cached.entranceTimer, -1, 'no entrance is armed for a seen card');
cached.onVisibilityChanged(true);
assert.equal(animations.length, 1, 'returning to the viewport does not replay');

// A card that never fired visibility still reveals through reveal().
const late = make({});
late.aboutToAppear();
late.reveal();
assert.equal(late.entranceScale, 1);
assert.equal(animations.length, 2);
late.aboutToDisappear();

// ── 页面接线 ──
const page = fs.readFileSync(compiled + 'pages/SearchPage.ts', 'utf8');
assert.match(page, /new SearchCardEntrance\(this,/,
  'search results must wrap each lazy item in SearchCardEntrance');
assert.match(page, /entranceRows: this\.resultEntranceRows/, 'the page owns a shared row scheduler');
assert.match(page, /revealedCardIds: this\.revealedResultCardIds/, 'the page shares the revealed set');
assert.match(page, /rowColumns: this\.resultColumnCount\(\)/, 'the page reports the current column count');
assert.match(page, /this\.revealedResultCardIds\.clear\(\)/,
  'a fresh search/order change resets the revealed set so cards replay');

console.log('PASS search card entrance mirrors the home popular entrance and is wired into results');
