const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const ts = require('D:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');

const compiled = 'entry/build/default/cache/default/default@CompileArkTS/esmodule/debug/entry/src/main/ets/';
const timers = new Map();
let nextTimer = 1;
let returnScrollChannel = -1;
function setTimer(callback, delay) {
  assert.ok(delay === 750 || delay === 520 || delay === 16, `unexpected entrance timer ${delay}`);
  const id = nextTimer++;
  timers.set(id, callback);
  return id;
}
function runTimer(id) {
  const callback = timers.get(id);
  assert.ok(callback, 'fallback is scheduled');
  timers.delete(id);
  callback();
}
function loadCard(componentName, methodNames) {
  const source = fs.readFileSync(compiled + 'components/' + componentName + '.ts', 'utf8');
  assert.match(source, /new ObservedPropertySimplePU\(0\.2, this, "entranceScale"\)/,
    'first construction must not render a full-size card');
  const ast = ts.createSourceFile(componentName + '.ts', source, ts.ScriptTarget.Latest, true);
  const component = ast.statements.find(node => ts.isClassDeclaration(node) && node.name.text === componentName);
  const methods = methodNames.map(name => {
    const member = component.members.find(node => ts.isMethodDeclaration(node) && node.name.getText(ast) === name);
    assert.ok(member, `Compiled ${componentName} should contain ${name}`);
    return member.getText(ast);
  });
  const constants = ast.statements.filter(node => ts.isVariableStatement(node) &&
    node.declarationList.declarations.some(decl => /^ENTRANCE_(FALLBACK|COMPLETION|SETTLE_RESTORE)_MS$/.test(decl.name.getText(ast))));
  assert.equal(constants.length, 3);
  const output = ts.transpileModule(`${constants.map(node => node.getText(ast)).join('\n')}\nclass Card { ${methods.join('\n')} }; Card;`, {
    compilerOptions: { target: ts.ScriptTarget.ES2020 }
  }).outputText;
  const Card = vm.runInNewContext(output, {
    AppNavigation: { isChannelReturnScrolling: channel => channel === returnScrollChannel },
    Curve: { EaseOut: 0 }, setTimeout: setTimer, clearTimeout: id => timers.delete(id)
  });
  return { source, Card };
}

const { source, Card } = loadCard('RecommendCardEntrance',
  ['aboutToAppear', 'aboutToDisappear', 'prepareEntrance',
    'clearEntranceTimers', 'revealEntrance', 'startEntrance', 'completeEntrance', 'openCard', 'settleEntrance']);
const revealedCardIds = new Set();
const animations = [];
const animateToImmediately = (options, update) => {
  assert.deepEqual({ ...options.expectedFrameRateRange }, { min: 60, max: 120, expected: 120 });
  assert.equal(options.duration, 450);
  assert.equal(options.curve, 0);
  animations.push(options);
  update();
};
const getUIContext = () => ({ animateToImmediately });
const opened = [];
const card = Object.assign(new Card(), { item: { id: 'first' }, revealedCardIds, getUIContext,
  entranceScale: 1, entranceRevision: 0, entranceTimer: -1, entranceCompletionTimer: -1,
  entranceSettleTimer: -1, onCardClick: item => opened.push(item.id) });
const duplicate = Object.assign(new Card(), { item: { id: 'first' }, revealedCardIds, getUIContext,
  entranceScale: 1, entranceRevision: 0, entranceTimer: -1, entranceCompletionTimer: -1, entranceSettleTimer: -1 });

card.aboutToAppear();
duplicate.aboutToAppear();
const firstTimer = card.entranceTimer;
assert.equal(animations.length, 0, 'creation does not immediately animate a cached card');
assert.equal(card.entranceScale, 0.2, 'the first rendered size is compact');
card.revealEntrance();
assert.equal(card.entranceScale, 1);
assert.equal(timers.has(firstTimer), false);
assert.ok(timers.has(card.entranceCompletionTimer), 'completion watchdog is scheduled');
card.openCard();
assert.deepEqual(opened, [], 'wait for the resting cover rectangle when clicked mid-animation');
runTimer(card.entranceCompletionTimer);
assert.equal(card.entranceScale, 1.0001, 'the watchdog invalidates a frozen tween target');
runTimer(card.entranceSettleTimer);
assert.equal(card.entranceScale, 1, 'the forced frame settles at the exact final scale');
assert.deepEqual(opened, ['first']);
duplicate.revealEntrance();
assert.equal(duplicate.entranceScale, 1, 'an existing compact duplicate still reaches full size');
card.revealEntrance();
assert.equal(animations.length, 1, 'returning to the viewport does not replay');

card.aboutToDisappear();
const second = Object.assign(new Card(), { item: { id: 'second' }, entranceCenterX: -6, revealedCardIds,
  getUIContext, entranceRevision: 0, entranceTimer: -1, entranceCompletionTimer: -1, entranceSettleTimer: -1,
  onCardClick: item => opened.push(item.id) });
second.aboutToAppear();
assert.equal(second.entranceScale, 0.2, 'a new video gets a fresh compact entrance');
runTimer(second.entranceTimer);
assert.equal(animations.length, 2);
assert.equal(second.entranceScale, 1, 'a missed visibility edge still reaches full size');
second.openCard();
second.aboutToDisappear();
animations[1].onFinish();
assert.deepEqual(opened, ['first'], 'a removed list item clears its queued click');
duplicate.aboutToDisappear();
assert.equal(animations.length, 2);
assert.match(source, /Stack\.scale\(\{ x: this\.entranceScale, y: this\.entranceScale, centerX: this\.entranceCenterX/);
assert.match(source, /observeRecycleComponentCreation\("VideoCardComponent"/,
  'the entrance must host the reusable card body');
const body = fs.readFileSync(compiled + 'components/VideoCardComponent.ts', 'utf8');
assert.doesNotMatch(body, /entranceScale/, 'cross-video reuse must exclude the entrance transform and its state');
const compiledVisibility = source.match(/Stack\.onVisibleAreaChange\(\[0, 0\.5\], ([\s\S]*?\n\s*\})\);/);
assert.ok(compiledVisibility, 'one viewport observer handles both card thresholds');
const visibilityObserver = ts.transpileModule('const callback = ' + compiledVisibility[1] + '; callback;', {
  compilerOptions: { target: ts.ScriptTarget.ES2020 }
}).outputText;
let reveals = 0;
const halfVisible = [];
const onVisibility = vm.runInNewContext(visibilityObserver, {
  revealEntrance: () => reveals++, onHalfVisible: visible => halfVisible.push(visible)
});
for (const [up, ratio] of [[true, 0.01], [true, 0.5], [false, 0.49], [false, 0], [true, 1]]) {
  onVisibility(up, ratio);
}
assert.equal(reveals, 3);
assert.deepEqual(halfVisible, [false, true, false, false, true]);
const home = fs.readFileSync(compiled + 'pages/HomePage.ts', 'utf8');
assert.match(home, /new RecommendCardEntrance\(this,/);
assert.doesNotMatch(home, /observeRecycleComponentCreation\("RecommendCardEntrance"/,
  'each lazy item owns its entrance for its entire lifetime');
assert.match(home, /revealedCardIds: this\.revealedCardIds/);
assert.match(home, /entranceCenterX: this\.cardEntranceCenterX\(index\)/);

const { Card: ChannelCard } = loadCard('HomeChannelCardEntrance',
  ['aboutToAppear', 'aboutToDisappear', 'clearEntranceTimers', 'clearEntranceFallback',
    'updateEntrance', 'reveal', 'startReveal', 'completeEntrance', 'anchorId', 'entranceCenterX', 'settleEntrance']);
const channelCard = Object.assign(new ChannelCard(), {
  cardKey: 'channel-card', gridId: 'grid', channelIndex: 3, activeChannel: 2, paneActive: true,
  homeActive: true, visible: false, entranceScale: 1, entranceTimer: -1,
  entranceCompletionTimer: -1, entranceSettleTimer: -1, entranceRevision: 0, revealedCardIds: new Set(),
  getUIContext: () => ({ animateToImmediately })
});
for (const columns of [2, 3, 5, 7]) {
  const cellWidth = 128, gap = 8, width = columns * cellWidth + (columns - 1) * gap;
  for (let index = columns; index < columns * 2; index++) {
    Object.assign(channelCard, { rowWidth: width, columnGap: gap, rowColumns: columns, cellIndex: index });
    assert.equal((index % columns) * (cellWidth + gap) + channelCard.entranceCenterX(), width / 2);
  }
}
channelCard.aboutToAppear();
assert.equal(channelCard.entranceScale, 0.2, 'a card waiting for its channel starts compact');
assert.equal(channelCard.entranceTimer, -1);
channelCard.activeChannel = 3;
channelCard.updateEntrance();
const inactiveTimer = channelCard.entranceTimer;
assert.ok(timers.has(inactiveTimer));
channelCard.activeChannel = 2;
channelCard.updateEntrance();
assert.equal(timers.has(inactiveTimer), false);
channelCard.activeChannel = 3;
channelCard.updateEntrance();
runTimer(channelCard.entranceTimer);
assert.equal(animations.length, 3);
assert.equal(channelCard.entranceScale, 1, 'the channel fallback animates a missed visibility edge');
assert.equal(channelCard.entranceLayer, true);
runTimer(channelCard.entranceCompletionTimer);
assert.equal(channelCard.entranceScale, 1.0001, 'the channel watchdog invalidates a frozen tween target');
runTimer(channelCard.entranceSettleTimer);
assert.equal(channelCard.entranceScale, 1);
assert.equal(channelCard.entranceLayer, false);
channelCard.visible = true;
channelCard.updateEntrance();
assert.equal(animations.length, 3);
assert.match(source, /homeNavCovered/, 'compiled card must skip entrance while Navigation covers home');
assert.match(source, /homeEntranceSettleRevision/, 'compiled card must listen for the Navigation return settle signal');
const settledCard = Object.assign(new Card(), {
  item: { id: 'settled' }, revealedCardIds: new Set(), navCovered: false, entranceScale: 0.2,
  entranceRevision: 0, entranceTimer: -1, entranceCompletionTimer: -1, entranceSettleTimer: -1
});
settledCard.settleEntrance();
assert.equal(settledCard.entranceScale, 1.0001, 'Navigation return invalidates a frozen card tween target');
runTimer(settledCard.entranceSettleTimer);
assert.equal(settledCard.entranceScale, 1, 'Navigation return lands the card at full size');
assert.ok(settledCard.revealedCardIds.has('settled'));
const coveredCard = Object.assign(new Card(), {
  item: { id: 'covered' }, revealedCardIds: new Set(), navCovered: true, entranceScale: 0.2,
  entranceRevision: 0, entranceTimer: -1, entranceCompletionTimer: -1, entranceSettleTimer: -1
});
coveredCard.aboutToAppear();
assert.equal(coveredCard.entranceScale, 1, 'cards created while Navigation covers home never start compact');
assert.ok(!timers.size);
const settledChannel = Object.assign(new ChannelCard(), {
  cardKey: 'settled-channel', gridId: 'grid', channelIndex: 3, activeChannel: 3, paneActive: true,
  homeActive: true, navCovered: false, visible: true, entranceScale: 0.2, entranceTimer: -1,
  entranceCompletionTimer: -1, entranceSettleTimer: -1, entranceRevision: 0,
  revealedCardIds: new Set(), entranceLayer: true
});
for (const channel of [0, 1, 3, 4, 5]) {
  returnScrollChannel = channel;
  const returningCard = Object.assign(new ChannelCard(), {
    ...settledChannel, channelIndex: channel, activeChannel: channel,
    cardKey: 'new-card', entranceLayer: false, revealedCardIds: new Set()
  });
  returningCard.startReveal(0);
  assert.equal(returningCard.entranceScale, 1);
  assert.equal(returningCard.entranceLayer, false);
  assert.ok(returningCard.revealedCardIds.has(returningCard.cardKey));
}
returnScrollChannel = 2;
const returningRecommendation = Object.assign(new Card(), {
  ...settledCard, item: { id: 'new-recommendation' }, entranceScale: 0.2,
  revealedCardIds: new Set(), onCardClick: item => opened.push(item.id)
});
returningRecommendation.openCard();
assert.equal(returningRecommendation.entranceScale, 1);
assert.ok(returningRecommendation.revealedCardIds.has('new-recommendation'));
assert.equal(opened.at(-1), 'new-recommendation');
returnScrollChannel = -1;
settledChannel.settleEntrance();
assert.equal(settledChannel.entranceScale, 1.0001, 'channel cards also invalidate a frozen tween target');
assert.equal(settledChannel.entranceLayer, false);
runTimer(settledChannel.entranceSettleTimer);
assert.equal(settledChannel.entranceScale, 1, 'channel cards land at full size on Navigation return');
assert.equal(timers.size, 0);
for (const visibleFirst of [true, false]) {
  const preview = Object.assign(new ChannelCard(), {
    ...channelCard, cardKey: 'movie', channelIndex: 5, activeChannel: 4,
    artworkMask: 1 << 4, visible: false, revealedCardIds: new Set()
  });
  const before = animations.length;
  preview.aboutToAppear();
  const showNeighbor = () => { preview.artworkMask |= 1 << 5; };
  const showCard = () => { preview.visible = true; };
  (visibleFirst ? showCard : showNeighbor)();
  preview.updateEntrance();
  assert.equal(preview.entranceScale, 0.2);
  assert.equal(preview.entranceTimer, -1, 'unselected cards do not arm the fallback');
  (visibleFirst ? showNeighbor : showCard)();
  preview.updateEntrance();
  assert.equal(animations.length, before + 1, 'visible neighbor starts before selection changes');
  animations[before].onFinish();
  preview.artworkMask = 1 << 4;
  preview.visible = false;
  preview.updateEntrance();
  preview.aboutToAppear();
  assert.equal(preview.entranceScale, 1, 'after a canceled swipe a seen card reopens full size');
  preview.activeChannel = 5;
  preview.visible = true;
  preview.updateEntrance();
  assert.equal(animations.length, before + 1);
}
assert.equal(timers.size, 0);
console.log('PASS home card first frame, visibility fallback, pivot and reuse');
const rowSource = fs.readFileSync(compiled + 'utils/HomeEntranceRows.ts', 'utf8');
const rowTimers = new Map();
let rowClock = 1000;
const rowContext = { exports: {}, Date: { now: () => rowClock },
  setTimeout(callback) { rowTimers.set(1, callback); return 1; },
  clearTimeout(id) { rowTimers.delete(id); } };
vm.runInNewContext(ts.transpileModule(rowSource, {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
}).outputText, rowContext);
const { HomeEntranceRows, HomeEntranceCell } = rowContext.exports;
for (const columns of [1, 3, 5, 7]) {
  const rows = new HomeEntranceRows();
  const delays = new Map();
  const cells = Array.from({ length: columns * 4 + 1 }, (_, i) => {
    const cell = new HomeEntranceCell(() => i, delay => delays.set(i, delay));
    rows.mount(cell);
    return cell;
  });
  const flush = () => { const callback = rowTimers.get(1); rowTimers.delete(1); callback(); };
  // Only the rightmost column crosses the viewport edge, bottom row first.
  [2, 0, 1].forEach(row => rows.request(cells[(row + 1) * columns - 1], columns));
  flush();
  for (let i = 0; i < columns * 3; i++) assert.equal(delays.get(i), Math.floor(i / columns) * 36);
  assert.equal(delays.size, columns * 3);
  rowClock += 10;
  rows.request(cells[columns * 3], columns);
  flush();
  assert.equal(delays.get(columns * 3), 98, 'the next publication frame continues the row sequence');
  rowClock += 1000;
  const last = cells[cells.length - 1];
  rows.request(last, columns);
  rows.unmount(last);
  assert.equal(rowTimers.size, 0, 'an unmounted row leaves no pending work');
  rows.mount(last);
  rows.request(last, columns);
  flush();
  assert.equal(delays.get(cells.length - 1), 0, 'a later partial row starts promptly');
}
