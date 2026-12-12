const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const ets = path.join(__dirname, '..', 'entry', 'src', 'main', 'ets');
const read = (file) => fs.readFileSync(path.join(ets, file), 'utf8');

const container = read('components/HomeChannelContainer.ets');
const channelBodies = Array.from(container.matchAll(/Stack\(\)\s*\{\s*if \(this\.channelRequested\((\d+)\)\)\s*\{\s*(\w+Page)\(/g),
  match => [Number(match[1]), match[2]]);
assert.deepEqual(channelBodies, [[1, 'LivePage'], [2, 'HomePage'], [3, 'DiscoverPage'],
  [0, 'RegionChannelPage'], [4, 'PgcChannelPage'], [5, 'PgcChannelPage']],
  'each native slot builds the feed for its requested channel');
assert.deepEqual(Array.from(container.matchAll(/\.visibility\(this\.slotVisibility\((\d)\)\)/g), m => +m[1]),
  [0, 1, 2, 3, 4, 5]);
assert.match(container, /\.displayCount\('auto'\)/, 'hidden pages must take up zero travel distance');
const jumpMethods = container.slice(container.indexOf('  private slotVisibility('), container.indexOf('  aboutToAppear()'))
  .replace(/\bprivate /g, '').replace('index: number', 'index').replace(/\): (?:Visibility|void) \{/g, ') {');
const pager = new Function('Visibility', `return new (class { ${jumpMethods} })()`)({ Visible: true, None: false });
for (let from = 0; from < 6; from++) {
  for (let to = 0; to < 6; to++) {
    pager.jump = { from, to };
    const step = Math.sign(to - from);
    assert.equal(pager.slotVisibility(from), true);
    assert.equal(pager.slotVisibility(to), true);
    for (let i = from + step; i !== to; i += step) assert.equal(pager.slotVisibility(i), false);
  }
}
pager.jump = { from: 1, to: 5 };
const controllerCalls = [];
pager.pagerController = {
  finishAnimation() { controllerCalls.push('finish'); pager.jump = undefined; },
  changeIndex(index, animate) { controllerCalls.push([index, animate]); }
};
pager.finishChannelJump();
pager.finishChannelJump();
assert.deepEqual(controllerCalls, ['finish', [5, false]], 'a touch hands the committed destination to the native gesture');
assert.ok(Array.from({ length: 6 }, (_, i) => pager.slotVisibility(i)).every(Boolean));
assert.doesNotMatch(container, /\.cachedMaxCount\(/,
  'switching channels must keep their data, filter selections and scroll position');
assert.match(read('pages/HomePage.ets'), /reusePool: 'perInstance', poolAccepts: \[VideoCardComponent\]/,
  'the recommendation page must expose its card pool without changing the other channels');
assert.match(container, /onAnimationEnd\(\(index: number\) => \{[\s\S]*?this\.artworkTransition = false;\s*this\.onTabsChange/,
  'pool cleanup must wait for the committed channel after the transition');

const poolMethods = container.slice(container.indexOf('  private setRecommendReusePool('),
  container.indexOf('  private cancelArtworkRelease('))
  .replace(/\bprivate /g, '')
  .replace(/pool\?: IReusableInfo|event: TouchEvent/g, param => param.split(/[?:]/)[0])
  .replace(/: number/g, '')
  .replace(/\): (?:void|boolean) \{/g, ') {')
  .replace(/\.get<boolean>/g, '.get')
  .replace(/recommendReusePool!/g, 'recommendReusePool');
const restoreMethod = container.match(/  private showArtwork\([\s\S]*?\n  \}/)[0]
  .replace('private ', '').replace(/: number|: void/g, '');
const settleMethods = ['channelHasSettled', 'markChannelSettled'].map(name =>
  container.match(new RegExp('  private ' + name + '\\([\\s\\S]*?\\n  \\}'))[0]
    .replace('private ', '').replace(/: (?:number|boolean|void)/g, '')).join('\n');
const timerQueue = new Map();
const idleQueue = [];
let timerId = 0;
const appStorage = { get: key => key === 'homeFeedActive', setOrCreate() {} };
const touch = { Down: 0, Move: 1, Up: 2, Cancel: 3 };
const createChannel = new Function('AppStorage', 'TouchType', 'setTimeout', 'clearTimeout', 'ChannelIdleFrame', `
  const HIDDEN_RECOMMEND_CARD_LIMIT = 8;
  const RECOMMEND_POOL_QUIET_MS = 1500;
  const RECOMMEND_POOL_BATCH_SIZE = 3;
  const RECOMMEND_POOL_BATCH_INTERVAL_MS = 80;
  const RECOMMEND_POOL_IDLE_BUDGET_NS = 5_000_000;
  return new (class {
    ${poolMethods}
    ${restoreMethod}
    ${settleMethods}
  })();
`);
const channel = createChannel(appStorage, touch, (callback, delay) => {
  timerQueue.set(++timerId, { callback, delay });
  return timerId;
}, id => timerQueue.delete(id), class {
  constructor(run) { this.run = run; }
});
Object.assign(channel, {
  refreshReusePools: { interrupt() {}, register() {}, schedule() {}, hasPending: () => false },
  scrollingChannels: 0, refreshingChannels: 0,
  activeChannel: 2, channelIndex: 2, requestedChannels: 1 << 2, artworkTransition: false, channelTouching: false,
  recommendTrimTimer: -1, recommendTrimRevision: 0,
  getUIContext: () => ({ postFrameCallback: cb => idleQueue.push(cb) })
});
let maxCount = 100;
const pool = {
  count: 14,
  get maxCount() { return maxCount; },
  set maxCount(value) {
    maxCount = value;
    this.count = Math.min(this.count, value);
  }
};
channel.setRecommendReusePool(pool);
assert.equal(timerQueue.size, 0, 'recommendation must keep its regular pool while visible');
channel.activeChannel = channel.channelIndex = 3;
channel.artworkTransition = true;
channel.scheduleRecommendPoolTrim();
assert.equal(timerQueue.size, 0, 'never trim during the transition');
channel.artworkTransition = false;
channel.scheduleRecommendPoolTrim();
channel.onChannelTouch({ type: touch.Down });
assert.equal(timerQueue.size, 0, 'a new touch cancels pending cleanup');
channel.onChannelTouch({ type: touch.Up });
function finishDelay(expectedDelay = 1500) {
  assert.equal(timerQueue.size, 1);
  const [[id, { callback, delay }]] = timerQueue;
  assert.equal(delay, expectedDelay);
  timerQueue.delete(id);
  callback();
}
finishDelay();
channel.cancelRecommendPoolTrim();
idleQueue.shift().run(6_000_000);
assert.equal(pool.maxCount, 100, 'an already queued idle callback must be invalidated');
channel.scheduleRecommendPoolTrim();
finishDelay();
assert.equal(pool.maxCount, 100, 'wait for an actual idle frame');
idleQueue.shift().run(2_000_000);
assert.equal(pool.maxCount, 100, 'a tight frame budget must defer the cleanup');
finishDelay(80);
idleQueue.shift().run(6_000_000);
assert.equal(pool.maxCount, 11, 'release a small batch before scheduling more work');
finishDelay(80);
idleQueue.shift().run(6_000_000);
assert.equal(pool.maxCount, 8);
channel.showArtwork(3, 2);
assert.equal(pool.maxCount, 100, 'restore the original pool limit before showing recommendation');
assert.equal(channel.requestedChannels, (1 << 3) | (1 << 2));
channel.showArtwork(2, 5);
channel.showArtwork(5);
assert.equal(channel.requestedChannels, (1 << 2) | (1 << 3) | (1 << 5),
  'a distant tap requests the destination and keeps visited feeds without mounting the skipped channels');
channel.showArtwork(5, 4);
channel.showArtwork(5);
assert.ok(channel.requestedChannels & (1 << 4), 'a previewed neighbor stays mounted after a cancelled swipe');
channel.settledChannels = 0;
channel.markChannelSettled(2);
channel.showArtwork(2, 3);
channel.showArtwork(2);
assert.equal(channel.channelHasSettled(3), false, 'cancelling a preview must not start offscreen prefetch');
for (const id of [3, 0, 1, 5, 4, 2]) {
  channel.markChannelSettled(id);
  assert.ok(channel.channelHasSettled(id));
}
assert.equal(channel.settledChannels, 63, 'warm visits retain the normal cache for every committed channel');
assert.match(container, /this\.markChannelSettled\(this\.activeChannel\)/);
assert.match(container, /this\.activeChannel = index;\s*this\.scrollingChannels &= 1 << index;\s*this\.markChannelSettled\(index\)/);
for (const id of [3, 0, 4, 5]) assert.ok(container.includes(`prepareOffscreenRows: this.channelHasSettled(${id})`));
assert.match(read('pages/DiscoverPage.ets'), /\.cachedCount\(this\.prepareOffscreenRows \? 4 : 0\)/);
assert.match(read('pages/RegionChannelPage.ets'), /\.cachedCount\(this\.prepareOffscreenRows \? 8 : 0\)/);
const dynamics = read('pages/DynamicsPage.ets');
const mainTabs = read('pages/Index.ets');
assert.match(mainTabs, /this\.dynamicsHasSettled = this\.activeTab === 1/);
assert.match(mainTabs, /DynamicsPage\(\{ prepareOffscreenRows: this\.dynamicsHasSettled/);
const mainChange = new Function('index', mainTabs.match(/\.onChange\(\(index: number\) => \{([\s\S]*?)\n\s*\}\)/)[1]);
const mainState = { activeTab: 0, dynamicsHasSettled: false };
for (const [tab, expected] of [[2, false], [0, false], [1, true], [0, true]]) {
  mainChange.call(mainState, tab);
  assert.equal(mainState.dynamicsHasSettled, expected);
}
const feedChange = new Function('index', dynamics.match(/private onFeedTabChange\(index: number\): void \{([\s\S]*?)\n  \}/)[1]);
const feedCache = new Function('index', 'return ' + dynamics.match(/\.cachedCount\((this\.prepareOffscreenRows[^\n]+)\)/)[1]);
const feedState = { prepareOffscreenRows: false, settledFeedTabs: 2, switchFilter(type) { this.filterType = type; } };
const cacheCounts = () => [0, 1].map(index => feedCache.call(feedState, index));
assert.deepEqual(cacheCounts(), [0, 0]);
feedState.prepareOffscreenRows = true;
assert.deepEqual(cacheCounts(), [0, 4]);
feedChange.call(feedState, 0);
feedChange.call(feedState, 1);
assert.deepEqual(cacheCounts(), [4, 4], 'returning to All preserves the previously visited Video cache');

const home = read('pages/HomePage.ets');
assert.match(home, /WaterFlow\(\{\s*scroller: this\.externalScroller!,\s*layoutMode: WaterFlowLayoutMode\.SLIDING_WINDOW,\s*sections: this\.feedSections\s*\}\)/,
  'HomePage owns one sliding-window viewport for both equal-height grid and waterfall styles');
assert.match(home, /RecommendationItems\(\)\s*\{\s*LazyForEach\(this\.dataSource,[\s\S]*?FlowItem\(\)\s*\{\s*this\.RecommendationItem\(item, index\)/,
  'cards stay lazily created inside the WaterFlow viewport');
assert.doesNotMatch(home, /\b(?:Scroll\(this\.externalScroller!\)|LazyColumnLayout\(\)|LazyVGridLayout\(\)|LazyVWaterFlowLayout\(\))/,
  'the old nested Scroll and two lazy layout containers are gone');

const live = read('pages/LivePage.ets');
assert.match(live, /Scroll\(this\.[^)]*Scroller!?\)\s*\{\s*LazyColumnLayout\(\)/i,
  'live still forwards its outer viewport through its own lazy column');
assert.match(live, /LazyVGridLayout\(\)\s*\{\s*LazyForEach\(this\.dataSource,/);

const seasons = read('pages/PgcChannelPage.ets');
assert.match(seasons, /List\(\{ scroller: this\.scroller \}\) \{/);
assert.match(seasons, /ListItemGroup\(\{ space: this\.cardListMargin, footer: this\.seasonListFooter \}\) \{\s*LazyForEach\(this\.dataSource,[\s\S]*?ListItem\(\) \{/);
assert.match(seasons, /\.lanes\(this\.gridColumns\(\), this\.cardListMargin\)/);
const seasonPageSize = Number(seasons.match(/readonly PAGE_SIZE: number = (\d+);/)[1]);
for (const columns of [3, 4]) {
  assert.equal(seasonPageSize % columns, 0, 'a page boundary must not split a poster row on these layouts');
}
assert.match(seasons, /PGC_IDLE_CACHE_ROWS: number = PGC_PREFETCH_ROWS \+ 1;/,
  'prepare one more complete row while idle than during ordinary scrolling');
assert.match(seasons, /\.cachedCount\(\{ minCount: this\.prepareOffscreenRows \? this\.cacheMinRows : 0,\s*maxCount: this\.prepareOffscreenRows \? PGC_IDLE_CACHE_ROWS : 0 \}, false\)/);
assert.match(seasons, /cacheMinRows: number = PGC_IDLE_CACHE_ROWS;/);
assert.match(seasons, /\.onScrollStop\(\(\) => \{\s*this\.cacheMinRows = PGC_IDLE_CACHE_ROWS;/,
  'raising only the cache ceiling does not prepare the complete row on this list');
assert.match(seasons, /this\.cacheMinRows = returning \? 0 : PGC_PREFETCH_ROWS;/,
  'prepare offscreen posters while idle without requiring extra rows during a fling');
assert.match(seasons, /remaining <= PGC_PREFETCH_ROWS \* this\.gridColumns\(\)/,
  'request the next page before scrolling reaches the end of the prepared rows');
assert.doesNotMatch(seasons, /Scroll\(this\.scroller\)|LazyVGridLayout\(/,
  'the list owns the scrolling viewport and its idle-time row cache');

console.log('PASS home retained channel state and viewport-driven card layouts');
