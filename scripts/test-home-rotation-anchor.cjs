// Exercise the methods retained by CompileArkTS with changing native geometry.
const fs = require('node:fs');
const vm = require('node:vm');
const assert = require('node:assert/strict');
const ts = require('D:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const file = 'entry/build/default/cache/default/default@CompileArkTS/esmodule/debug/entry/src/main/ets/pages/HomePage.ts';
const source = fs.readFileSync(file, 'utf8');
const ast = ts.createSourceFile(file, source, ts.ScriptTarget.Latest, true);
const page = ast.statements.find(n => ts.isClassDeclaration(n) && n.name.text === 'HomePage');
const frame = ast.statements.find(n => ts.isClassDeclaration(n) && n.name.text === 'HomeLayoutFrameCallback');
const names = ['rememberHomeAnchor', 'cancelHomeSettle', 'beginHomeRelayout', 'finishHomeRelayout', 'afterHomeLayout',
  'updateHomeViewport', 'cardWidthVp', 'columnPreferenceKey', 'maximumColumns', 'loadColumnCountForOrientation',
  'rotatedCardTargetCheck'];
const members = names.map(name => {
  const member = page.members.find(n => ts.isMethodDeclaration(n) && n.name.getText(ast) === name);
  assert.ok(member, `${name} must survive CompileArkTS`);
  return member.getText(ast);
});
let loadPreferences = async () => ({ getSync: (_key, fallback) => fallback });
const flush = () => new Promise(resolve => setImmediate(resolve));
const ctx = { exports: {}, FrameCallback: class {}, logInfo() {}, logError() {}, clearTimeout, setTimeout,
  ScrollSource: { DRAG: 1, FLING: 2, OTHER_USER_INPUT: 3, SCROLL_BAR: 4, SCROLL_BAR_FLING: 5, SCROLLER: 6 },
  ScrollAlign: { START: 0, CENTER: 1, END: 2, AUTO: 3 },
  AppStorage: { get: () => false, set() {} },
  AppNavigation: { setChannelScrolling(channel, scrolling) { assert.equal(channel, 2); return scrolling; } },
  preferences: { getPreferences: () => loadPreferences() } };
const layoutFile = file.replace('pages/HomePage.ts', 'utils/RecommendLayout.ts');
const layoutContext = { exports: {}, require: () => ({}) };
vm.runInNewContext(ts.transpileModule(fs.readFileSync(layoutFile, 'utf8'), {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
}).outputText, layoutContext);
Object.assign(ctx, layoutContext.exports);
vm.runInNewContext(ts.transpileModule(`${frame.getText(ast)}\nexport class Subject {${members.join('\n')}}`, {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
}).outputText, ctx);
const scrollCallbacks = {};
function visit(node) {
  if (ts.isCallExpression(node) && ts.isPropertyAccessExpression(node.expression) &&
      node.arguments.length > 0 && ['onWillScroll', 'onDidScroll', 'onScrollStop'].includes(node.expression.name.text)) {
    scrollCallbacks[node.expression.name.text] = node.arguments[0].getText(ast);
  }
  ts.forEachChild(node, visit);
}
visit(page);
vm.runInNewContext(ts.transpileModule(`export function handlers() { return {
  will: ${scrollCallbacks.onWillScroll}, did: ${scrollCallbacks.onDidScroll}, stop: ${scrollCallbacks.onScrollStop}
}; }`, { compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 } }).outputText, ctx);

function subject() {
  const frames = [], rects = new Map(), movements = [], listeners = new Set();
  let offset = 720;
  const p = Object.assign(new ctx.exports.Subject(), {
    viewportWidth: 673, viewportHeight: 1077, isLandscape: false,
    homeLayoutRevision: 0, columnRequestRevision: 0, homeLayoutPending: false,
    homeLayoutCallbacks: new Set(),
    homeAnchorIndex: -1, homeAnchorTop: 0, isPageActive: true,
    statusBarHeight: 40, hideStatusBar: false, columnCount: 3,
    showHomeCarouselPortrait: true, showHomeCarouselLandscape: true, banners: [1, 2],
    playbackVisibleIndexes: new Set([12, 9, 10]), headerContentHeight: () => 48,
    recalcCarouselHeight() {}, recalcLandscapeCarouselWidth() {}, updatePaddings() {},
    syncFeedSections() {},
    getUIContext: () => ({
      animateToImmediately: (param, body) => { assert.equal(param.duration, 0); body(); },
      // Node position is vp, measured height is px: deliberately use density 2.
      px2vp: n => n / 2, getHostContext: () => ({}),
      getFrameNodeById: id => id === 'home-recommend-flow' ? {
        getPositionToParent: () => ({ y: 0 }), getPositionToWindow: () => ({ y: 0 }),
        getMeasuredSize: () => ({ width: 0, height: 0 })
      } : rects.get(Number(id.split('-').at(-1))),
      getUIObserver: () => ({ on: (_event, f) => listeners.add(f), off: (_event, f) => listeners.delete(f) }),
      postFrameCallback: () => frames.push({ onIdle: () => [...listeners].forEach(f => { if (listeners.has(f)) f(); }) })
    }),
    externalScroller: {
      currentOffset: () => ({ yOffset: offset }),
      scrollBy: (_x, y) => { movements.push(y); offset += y; },
      scrollTo: ({ yOffset }) => { movements.push(yOffset - offset); offset = yOffset; },
      scrollToIndex: (waterIndex) => {
        const index = waterIndex;
        const target = rects.get(index);
        const estimated = target ? 0 : ctx.recommendWaterfallTop(
          p.dataSource?.getRawItems() ?? [], index, p.columnCount, p.cardWidthVp(), p.cardListMargin,
          p.homeCardDetailHeight, p.REFRESH_SEPARATOR_ID);
        const next = Math.max(0, (target?.getPositionToParent().y ?? estimated) -
          p.headerContentHeight() - p.homeAnchorTop);
        movements.push(next - offset);
        offset = next;
      }
    }
  });
  function rect(index, top, height = 400) {
    const contentTop = top + offset;
    rects.set(index, { getPositionToWindow: () => ({ y: top }),
      getPositionToParent: () => ({ y: contentTop }), getMeasuredSize: () => ({ height }) });
  }
  rect(9, 62); rect(10, 62); rect(12, 270);
  return { p, rect, frames, movements, setOffset: n => { offset = n; } };
}

(async () => {
  for (const [width, height] of [[440, 744], [744, 440]]) {
    const { p } = subject();
    let items = [{ id: 'first' }, { id: 'clicked' }];
    let gridWidth = height;
    const widthPx = 392;
    const cover = { x: 6, y: 92, width: widthPx / 2, height: widthPx / 2 * 9 / 16 };
    p.dataSource = { getRawItems: () => items, getData: i => items[i] };
    p.getUIContext = () => ({
      px2vp: n => n / 2,
      getFrameNodeById: id => ({
        getPositionToWindow: () => ({ y: 0 }),
        getMeasuredSize: () => ({ width: id === 'home-recommend-flow' ? gridWidth * 2 : widthPx,
          height: id === 'home-recommend-flow' ? height * 2 : widthPx * 9 / 16 + 168 })
      })
    });
    p.viewportWidth = width;
    p.isLandscape = width > height;
    p.cardWidthVp = () => widthPx / 2;
    const moves = [];
    p.finishHomeRelayout = () => moves.push(p.homeAnchorIndex);
    const check = p.rotatedCardTargetCheck('clicked');
    assert.equal(check(width, height, cover), false, 'old native grid size');
    gridWidth = width;
    p.homeLayoutPending = true;
    assert.equal(check(width, height, cover), false, 'column change still pending');
    p.homeLayoutPending = false;
    assert.equal(check(width, height, cover), true, 'already reflowed before POP, identical samples are valid');
    p.homeUserScrollActive = true;
    assert.equal(check(width, height, cover), true, 'visible landing stays available during a user scroll');
    assert.equal(check(width, height, undefined), false, 'do not reposition under a scrolling finger');
    p.homeUserScrollActive = false;
    assert.deepEqual(moves, [], 'visible target preserves the reading position');
    items = [{ id: 'clicked' }, { id: 'first' }];
    assert.equal(check(width, height, undefined), false, 'virtualized cover needs to be realized');
    assert.deepEqual(moves, [0], 'reposition by current item identity');
    p.homeLayoutPending = false;
    assert.equal(check(width, height, { ...cover, y: height + 2 }), false, 'offscreen rectangle');
    assert.equal(check(width, height, { ...cover, width: 300 }), false, 'previous column width');
    assert.deepEqual(moves, [0], 'do not repeatedly scroll for one layout');
    assert.equal(check(width, height, cover), true, 'use measured cover after scroll');
    items = [{ id: 'replacement' }];
    assert.equal(check(width, height, cover), false, 'removed card may not land on a replacement');
  }

  const { p, rect, frames, movements } = subject();
  p.rememberHomeAnchor();
  assert.equal(p.homeAnchorIndex, 9, 'lowest visible card index, independent of callback order');
  assert.equal(p.homeAnchorTop, -26, 'keep a partially obscured card relative to the header');
  const rev = p.beginHomeRelayout();
  rect(9, -300);
  p.rememberHomeAnchor();
  assert.equal(p.homeAnchorTop, -26, 'intermediate layout must not overwrite the old anchor');
  p.statusBarHeight = 0;
  p.finishHomeRelayout(rev);
  frames.shift().onIdle(1);
  assert.deepEqual(movements, [-322], 'restore using the measured card index and current header');
  frames.shift().onIdle(1);
  assert.equal(p.homeLayoutPending, false);

  const old = p.beginHomeRelayout();
  p.finishHomeRelayout(old);
  const current = p.beginHomeRelayout();
  const stale = frames.shift(); stale.onIdle(1);
  assert.equal(movements.length, 1);
  assert.equal(p.homeLayoutPending, true, 'stale frame cannot end a newer rotation');
  p.finishHomeRelayout(current);
  p.isPageActive = false;
  frames.shift().onIdle(1);
  assert.equal(movements.length, 1, 'an exited page must not move');

  const columns = subject(); columns.p.rememberHomeAnchor();
  columns.p.finishHomeRelayout(columns.p.beginHomeRelayout());
  columns.p.columnRequestRevision++;
  columns.frames.shift().onIdle(1);
  assert.equal(columns.movements.length, 0, 'a new column read invalidates an already queued frame');
  assert.equal(columns.p.homeLayoutPending, true);

  const top = subject(); top.setOffset(0); top.p.rememberHomeAnchor();
  top.p.finishHomeRelayout(top.p.beginHomeRelayout()); top.frames.shift().onIdle(1);
  assert.equal(top.movements.length, 0, 'top-of-feed stays at the top');
  const covered = subject(); covered.rect(9, -150); covered.p.rememberHomeAnchor();
  assert.equal(covered.p.homeAnchorIndex, 10, 'exclude cards entirely behind the header using px height');
  const lag = subject(); lag.setOffset(731); lag.p.rememberHomeAnchor();
  assert.equal(lag.p.homeAnchorTop, 51 - 88, 'current controller offset must win over a stale window transform');
  const width = subject();
  width.p.sidePadding = 6; width.p.cardListMargin = 6;
  width.p.rememberHomeAnchor();
  const widthRevision = width.p.beginHomeRelayout();
  width.p.viewportWidth = 1077; width.p.columnCount = 4;
  const pendingNode = width.p.getUIContext().getFrameNodeById('home-recommend-card-9');
  let nativeWidth = 432;
  pendingNode.getMeasuredSize = () => ({ width: nativeWidth, height: 400 });
  width.p.finishHomeRelayout(widthRevision);
  width.frames.shift().onIdle(1);
  assert.equal(width.movements.length, 1, 'restore by card index even while the old node width is still mounted');
  nativeWidth = 523.5;
  assert.equal(width.movements.length, 1, 'sliding-window index restoration is complete after the first layout callback');
  const settling = subject();
  settling.p.sidePadding = 6;
  settling.p.cardListMargin = 6;
  settling.p.dataSource = { getData: () => ({ id: 9 }) };
  const anchor = settling.p.getUIContext().getFrameNodeById('home-recommend-card-9');
  anchor.getMeasuredSize = () => ({ width: settling.p.cardWidthVp() * 2, height: 400 });
  let contentY = 618;
  anchor.getPositionToParent = () => ({ y: contentY });
  anchor.getPositionToWindow = () => ({ y: contentY - settling.p.externalScroller.currentOffset().yOffset });
  settling.p.rememberHomeAnchor();
  settling.p.finishHomeRelayout(settling.p.beginHomeRelayout());
  settling.frames.shift().onIdle(1);
  contentY -= 16;
  for (let i = 0; settling.frames.length && i < 20; i++) settling.frames.shift().onIdle(1);
  assert.equal(anchor.getPositionToWindow().y, settling.p.homeAnchorTop + 88,
    'a lazy row measured again after the scroll must return to its original screen position');
  assert.equal(settling.p.homeLayoutPending, false);

  const waterfall = subject();
  const waterfallItems = [
    { id: 'portrait', videoWidth: 1080, videoHeight: 1920 },
    { id: 'a' }, { id: 'b' }, { id: 'c' }
  ];
  Object.assign(waterfall.p, {
    recommendLayout: 'waterfall', homeAnchorLayout: 'grid',
    viewportWidth: 384, sidePadding: 6, cardListMargin: 12, columnCount: 2,
    homeAnchorIndex: 3, homeAnchorTop: 0, homeCardDetailHeight: 88,
    homeAnchorViewportWidth: 384, homeAnchorColumns: 2, homeAnchorScrollOffset: 720,
    dataSource: { getRawItems: () => waterfallItems, getData: i => waterfallItems[i] }
  });
  waterfall.p.finishHomeRelayout(waterfall.p.beginHomeRelayout());
  waterfall.frames.shift().onIdle(1);
  assert.equal(waterfall.p.externalScroller.currentOffset().yOffset, 354.5,
    'an unrealized waterfall card jumps by index and uses the shortest-column estimate');
  waterfall.p.cancelHomeSettle();
  waterfall.p.isPageActive = false;

  // Variable title heights and the lazy waterfall's estimated leading extent
  // can put a real, resized card far from an all-items/single-height estimate.
  const deepWaterfall = subject();
  const deepItems = Array.from({ length: 65 }, (_, i) => ({ id: String(i), videoWidth: 1920, videoHeight: 1080 }));
  Object.assign(deepWaterfall.p, {
    recommendLayout: 'waterfall', homeAnchorIndex: 60, homeAnchorTop: 20,
    homeCardDetailHeight: 88, viewportWidth: 384, sidePadding: 6,
    cardListMargin: 12, columnCount: 2,
    dataSource: { getRawItems: () => deepItems, getData: i => deepItems[i] }
  });
  deepWaterfall.rect(60, 2200 - 720);
  const deepNode = deepWaterfall.p.getUIContext().getFrameNodeById('home-recommend-card-60');
  deepNode.getMeasuredSize = () => ({ width: deepWaterfall.p.cardWidthVp() * 2, height: 400 });
  deepNode.getPositionToWindow = () => ({ y: 2200 - deepWaterfall.p.externalScroller.currentOffset().yOffset });
  deepWaterfall.p.finishHomeRelayout(deepWaterfall.p.beginHomeRelayout());
  deepWaterfall.frames.shift().onIdle(1);
  assert.equal(deepWaterfall.p.externalScroller.currentOffset().yOffset, 2200 - 88 - 20 + 40,
    'a measured waterfall anchor uses index restoration before the first resized frame is drawn');
  deepWaterfall.frames.shift().onIdle(1);
  assert.equal(deepWaterfall.movements.length, 2,
    'index restoration is followed by one measured header-alignment correction');
  deepWaterfall.p.cancelHomeSettle();
  deepWaterfall.p.isPageActive = false;

  const portraitAnchor = subject();
  portraitAnchor.p.recommendLayout = 'waterfall';
  portraitAnchor.p.playbackVisibleIndexes = new Set([9, 10]);
  portraitAnchor.p.dataSource = { getData: () => waterfallItems[0] };
  portraitAnchor.rect(9, -400, 816);
  portraitAnchor.rect(10, 240);
  portraitAnchor.p.getUIContext().getFrameNodeById('home-recommend-card-10').getMeasuredSize =
    () => ({ width: 360, height: 816 });
  portraitAnchor.p.rememberHomeAnchor();
  assert.equal(portraitAnchor.p.homeAnchorIndex, 10,
    'waterfall anchors the card closest below the header, not the lowest stale index');
  assert.equal(portraitAnchor.p.homeCardDetailHeight, 88, 'a portrait cover must not inflate the metadata height');

  const partialWaterfall = subject();
  Object.assign(partialWaterfall.p, {
    recommendLayout: 'waterfall', playbackVisibleIndexes: new Set([20, 24]),
    dataSource: { getData: i => ({ id: String(i) }) }
  });
  partialWaterfall.rect(20, -400, 500);
  partialWaterfall.rect(24, 70, 400);
  partialWaterfall.p.rememberHomeAnchor();
  assert.equal(partialWaterfall.p.homeAnchorIndex, 24,
    'a complete card below the header wins over a long card already cut by the header');

  const events = subject(), handlers = ctx.exports.handlers.call(events.p);
  const appStorage = ctx.AppStorage;
  const publishedOffsets = [];
  let offsetReads = 0;
  const currentOffset = events.p.externalScroller.currentOffset;
  events.p.externalScroller.currentOffset = () => { offsetReads++; return currentOffset(); };
  Object.defineProperty(events.p, 'homeScrollOffset', {
    get: () => publishedOffsets.at(-1) ?? 0,
    set: value => publishedOffsets.push(value)
  });
  ctx.AppStorage = {
    get: key => key === 'homeFeedActive' ? true : 2,
    set: key => assert.notEqual(key, 'homeScrollOffset', 'the storage link owns offset publication')
  };
  events.p.barScrollTracker = { update() {}, onScrollStop() {} };
  events.p.playbackListPrefetch = { noteHomeScroll() {} };
  events.p.showHomeCarouselPortrait = false;
  handlers.will(10, 0, ctx.ScrollSource.DRAG); handlers.did();
  assert.equal(offsetReads, 1, 'reuse the settled offset for anchor geometry');
  assert.deepEqual(publishedOffsets, [720]);
  handlers.did();
  assert.deepEqual(publishedOffsets, [720], 'unchanged offsets do not publish again');
  events.p.showHomeCarouselPortrait = true;
  events.setOffset(20);
  handlers.will(10, 0, ctx.ScrollSource.DRAG);
  assert.equal(events.p.carouselParallaxY, 4, 'wheel and touch retain the pre-scroll parallax sample');
  assert.equal(events.p.carouselTitleOpacity, 0.6);
  assert.equal(events.p.carouselDotsFade, 0.6);
  events.setOffset(720);
  ctx.AppStorage = appStorage;
  assert.equal(events.p.homeAnchorIndex, 9);
  events.rect(9, 51);
  handlers.stop();
  events.frames.shift().onIdle(1);
  assert.equal(events.p.homeAnchorTop, 51 - 88, 'sample settled native geometry after the final fling update');
  events.rect(5, 62); events.p.playbackVisibleIndexes = new Set([5, 9, 10]);
  handlers.will(-400, 0, ctx.ScrollSource.SCROLLER); handlers.did();
  handlers.stop();
  assert.equal(events.frames.length, 0, 'programmatic restoration must not schedule another anchor sample');
  assert.equal(events.p.homeAnchorIndex, 9, 'restoring scroll must not replace anchor with an earlier item in its new row');
  handlers.will(10, 0, ctx.ScrollSource.DRAG); handlers.did();
  assert.equal(events.p.homeAnchorIndex, 5, 'subsequent user scrolling updates the reading position');
  events.setOffset(0);
  handlers.will(-500, 0, ctx.ScrollSource.SCROLLER); handlers.did();
  assert.equal(events.p.homeAnchorIndex, -1, 'programmatic return to top clears the old reading anchor');

  // Same preference key, different viewport widths. Complete the newest read first.
  const racing = subject(), reads = [];
  racing.p.rememberHomeAnchor();
  loadPreferences = () => new Promise(resolve => reads.push(value => resolve({ getSync: () => value })));
  racing.p.updateHomeViewport(1000, 673);
  await flush();
  racing.p.updateHomeViewport(1200, 673);
  await flush();
  assert.equal(reads.length, 2);
  reads[1](5);
  await flush();
  reads[0](3);
  await flush();
  assert.equal(racing.p.columnCount, 5, 'late same-key preference read cannot overwrite current columns');
  assert.equal(racing.p.isLandscape, true);
  assert.equal(racing.p.viewportWidth, 1200);
  racing.frames.forEach(f => f.onIdle(1));
  assert.equal(racing.movements.length, 1, 'only latest layout restores the anchor');
  const count = reads.length;
  racing.p.updateHomeViewport(1200, 673);
  await Promise.resolve();
  assert.equal(reads.length, count, 'duplicate size notifications do not start another layout');
  racing.p.columnPreferences = { getSync: () => 3 };
  const rotationUi = racing.p.getUIContext();
  const commits = [];
  rotationUi.animateToImmediately = (param, body) => {
    assert.equal(param.duration, 0);
    const previousWidth = racing.p.viewportWidth;
    body();
    commits.push({ previousWidth, width: racing.p.viewportWidth, columns: racing.p.columnCount,
      landscape: racing.p.isLandscape });
  };
  racing.p.getUIContext = () => rotationUi;
  const viewportContext = { exports: {}, setTimeout, clearTimeout };
  vm.runInNewContext(ts.transpileModule(fs.readFileSync(file.replace('pages/HomePage.ts', 'utils/WindowViewport.ts'), 'utf8'), {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
  }).outputText, viewportContext);
  rotationUi.px2vp = n => n / 2;
  const viewport = new viewportContext.exports.WindowViewport(() => rotationUi,
    (width, height) => racing.p.updateHomeViewport(width, height));
  viewport.bind({ on() {}, off() {}, getWindowProperties: () => ({ windowRect: { width: 2000, height: 1346 } }) });
  assert.equal(racing.p.columnCount, 3, 'apply cached column preference in the same update as the new width');
  assert.deepEqual(commits, [{ previousWidth: 1200, width: 1000, columns: 3, landscape: true }],
    'one immediate transaction submits width, direction and columns before returning to the window rotation');
  assert.equal(reads.length, count);

  // Portrait -> landscape -> portrait while the landscape preference is still pending.
  const reverse = subject(), turns = [];
  reverse.p.rememberHomeAnchor();
  loadPreferences = () => new Promise(resolve => turns.push(value => resolve({ getSync: () => value })));
  reverse.p.updateHomeViewport(1077, 673); await flush();
  reverse.p.updateHomeViewport(673, 1077); await flush();
  turns[1](3); await flush();
  turns[0](5); await flush();
  assert.equal(reverse.p.columnCount, 3);
  assert.equal(reverse.p.isLandscape, false);
  assert.equal(reverse.p.carouselVisible, true);
  reverse.frames.forEach(f => { f.onIdle(1); f.onIdle(1); });
  assert.equal(reverse.movements.length, 1, 'rapid reversal restores once and ignores the old direction');
  const channelSource = fs.readFileSync(file.replace('pages/HomePage.ts', 'utils/HomeChannelReadingPosition.ts'), 'utf8');
  const channelContext = { exports: {}, ScrollSource: ctx.ScrollSource, setTimeout, clearTimeout,
    require: () => ({ PlaybackViewportFrameCallback: class { constructor(callback) { this.onFrame = callback; } } }) };
  vm.runInNewContext(ts.transpileModule(channelSource, {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
  }).outputText, channelContext);
  const position = new channelContext.exports.HomeChannelReadingPosition();
  let scrollY = 500, cellWidth = 120, neighborContentY = 640;
  const callbacks = [], nodes = new Map();
  const channelUi = { px2vp: px => px / 2, getFrameNodeById: id => nodes.get(id),
    postFrameCallback: callback => callbacks.push(callback) };
  const scroller = { currentOffset: () => ({ yOffset: scrollY }), scrollBy: (_x, dy) => { scrollY += dy; } };
  const node = { getPositionToWindow: () => ({ y: neighborContentY - scrollY }),
    getMeasuredSize: () => ({ width: cellWidth * 2, height: 220 }) };
  position.mount('original', () => 9); nodes.set('original', node);
  position.mount('cached', () => -1);
  nodes.set('cached', { ...node, getPositionToWindow: () => ({ y: 80 }) });
  position.remember(channelUi, scroller, 80);
  position.unmount('original'); nodes.delete('original');
  position.mount('neighbor', () => 15); nodes.set('neighbor', node);
  position.resize(channelUi, scroller, 80, 3, 200, 10);
  callbacks.shift().onFrame();
  assert.equal(scrollY, 500, 'ignore nodes still measured at the old width');
  cellWidth = 200; neighborContentY = 900;
  callbacks.shift().onFrame();
  assert.equal(scrollY, 520, 'recover an unmounted anchor using the measured pitch of its neighboring rows');
  position.onScroll(ctx.ScrollSource.DRAG);
  neighborContentY += 100;
  while (callbacks.length) callbacks.shift().onFrame();
  assert.equal(scrollY, 520, 'user drag cancels pending channel scroll corrections');
  console.log('PASS: compiled home rotation anchor, density, header insets, stale frames, exit, top boundary and preference races.');
})().catch(error => { console.error(error); process.exitCode = 1; });
