const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const ts = require('D:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const root = 'entry/src/main/ets/';
const read = file => fs.readFileSync(root + file, 'utf8');
const timers = new Map();
const frames = [];
let timerId = 0;
const exported = {};
vm.runInNewContext(ts.transpileModule(read('utils/HomeRefreshReusePools.ets').replace(/^import .*;\r?\n/gm, ''), {
  compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS }
}).outputText, {
  exports: exported, FrameCallback: class {},
  setTimeout(callback, delay) { timers.set(++timerId, { callback, delay }); return timerId; },
  clearTimeout(id) { timers.delete(id); }
});
let allowed = true;
const cleaner = new exported.HomeRefreshReusePools(() => ({ postFrameCallback: cb => frames.push(cb) }), () => allowed);
function pool(count, capacity) {
  return { count, limit: capacity, changes: [],
    get maxCount() { return this.limit; },
    set maxCount(value) { this.limit = value; this.changes.push(value); },
    settle() { this.count = Math.min(this.count, this.limit); }
  };
}
function timer(delay) {
  assert.equal(timers.size, 1);
  const [id, task] = timers.entries().next().value;
  assert.equal(task.delay, delay);
  timers.delete(id);
  task.callback();
}
function idle(budget = 6_000_000) { assert.ok(frames.length); frames.shift().onIdle(budget); }
const recommend = pool(8, 100), anime = pool(6, 6), cinema = pool(5, 8);
cleaner.register(2, recommend);
cleaner.register(4, anime);
cleaner.register(5, cinema);
assert.equal(timers.size, 0, 'ordinary scrolling must retain its usual reuse capacity');
allowed = false;
cleaner.request(2);
assert.equal(timers.size, 0, 'refresh/drag/fling/channel transition blocks cleanup');
allowed = true;
cleaner.schedule();
timer(1500);
cleaner.schedule();
assert.equal(timers.size, 0, 'do not queue multiple cleanup frames while ArkUI is waiting to run one');
assert.equal(recommend.maxCount, 100, 'the quiet timer cannot destroy any card by itself');
idle(2_000_000);
assert.equal(recommend.maxCount, 100, 'defer when the idle budget is tight');
timer(80); idle();
assert.equal(recommend.maxCount, 5);
assert.equal(recommend.count, 8, 'simulate ArkUI asynchronous pool cleanup');
timer(80); idle();
assert.equal(recommend.maxCount, 5, 'wait for the previous batch before lowering the limit again');
recommend.settle();
timer(80); idle();
assert.equal(recommend.maxCount, 2);
recommend.settle();
timer(80); idle();
assert.equal(recommend.maxCount, 0);
assert.equal(cleaner.hasPending(2), true);
assert.equal(recommend.count, 2, 'setting zero is not proof that the pool has drained');
recommend.settle();
timer(80); idle();
assert.equal(recommend.maxCount, 100, 'restore the original capacity only after count reaches zero');
assert.equal(cleaner.hasPending(2), false);
assert.equal(timers.size, 0);

cleaner.request(4);
cleaner.request(5);
let delay = 1500;
while (timers.size) {
  timer(delay); idle();
  const before = anime.count + cinema.count;
  anime.settle(); cinema.settle();
  assert.ok(before - anime.count - cinema.count <= 3, 'at most three recycled cards across all channels per idle frame');
  delay = 80;
}
assert.equal(anime.count + cinema.count, 0);
assert.equal(anime.maxCount, 6);
assert.equal(cinema.maxCount, 8, 'poster channels retain their own original capacity');

recommend.count = 9;
cleaner.request(2);
timer(1500); idle();
assert.equal(recommend.maxCount, 6);
recommend.settle();
timer(80); // The callback is now queued inside ArkUI.
allowed = false;
cleaner.interrupt();
assert.equal(recommend.maxCount, 100, 'restore capacity immediately for a new user operation');
idle();
assert.equal(recommend.maxCount, 100, 'a stale idle callback must not destroy cards during the new scroll');
assert.equal(cleaner.hasPending(2), true, 'resume the pending flush after scrolling stops');
allowed = true;
cleaner.schedule();
timer(1500); idle();
assert.equal(recommend.maxCount, 3);
recommend.settle();
timer(80);
cleaner.register(2, undefined);
idle();
assert.equal(recommend.maxCount, 100, 'unmounting restores capacity and invalidates outstanding work');
assert.equal(cleaner.hasPending(2), false);
cleaner.request(0);
cleaner.request(1);
cleaner.request(3);
assert.equal(timers.size, 0, 'channels without reusable cards do not create pools');
cleaner.request(4);
timer(1500);
cleaner.dispose();
idle();
assert.equal(timers.size, 0);
assert.equal(anime.maxCount, 6);

// Extract actual container methods to exercise interaction gating, including inertial scrolling.
const container = read('components/HomeChannelContainer.ets');
const names = ['canTrimRefreshPools', 'onCardRefreshState', 'onCardScrolling'];
const methods = names.map(name => container.match(new RegExp('  private ' + name + '\\([\\s\\S]*?\\n  \\}'))[0]).join('\n');
const activity = new Map([['homeFeedActive', true]]);
const Container = vm.runInNewContext(ts.transpileModule(`class Container { ${methods} }\nContainer`, {
  compilerOptions: { target: ts.ScriptTarget.ES2020 }
}).outputText, { AppStorage: { get: key => activity.get(key) } });
const requested = [];
const subject = Object.assign(new Container(), {
  activeChannel: 2, channelIndex: 2, artworkTransition: false, channelTouching: false,
  scrollingChannels: 0, refreshingChannels: 0,
  refreshReusePools: { request: channel => requested.push(channel) },
  cancelRecommendPoolTrim() {}, scheduleRecommendPoolTrim() {}
});
assert.equal(subject.canTrimRefreshPools(), true);
subject.onCardScrolling(2, true);
assert.equal(subject.canTrimRefreshPools(), false, 'finger up must not allow cleanup during a fling');
subject.onCardScrolling(2, false);
subject.onCardRefreshState(2, true);
assert.equal(subject.canTrimRefreshPools(), false);
subject.onCardRefreshState(2, false);
assert.deepEqual(requested, [2]);
assert.equal(subject.canTrimRefreshPools(), true);
subject.artworkTransition = true;
assert.equal(subject.canTrimRefreshPools(), false);
subject.artworkTransition = false;

// No home @Watch handler is called here: model a frozen home subtree under the player.
const coveredCleaner = new exported.HomeRefreshReusePools(
  () => ({ postFrameCallback: cb => frames.push(cb) }), () => subject.canTrimRefreshPools());
const coveredPool = pool(6, 100);
coveredCleaner.register(2, coveredPool);
activity.set('homeNavCovered', true);
activity.set('homeFeedActive', false);
activity.set('homeNavigationTransitioning', true);
subject.channelTouching = true;
subject.scrollingChannels = 1 << 2; // Old home gestures must not block cleanup forever while covered.
coveredCleaner.request(2);
assert.equal(timers.size, 0, 'pause while entering the playback page');
activity.set('homeNavigationTransitioning', false);
exported.HomeRefreshReusePools.notifyActivityChanged();
assert.equal(subject.canTrimRefreshPools(), true, 'settled playback can retire offscreen home cards');
timer(1500); idle();
assert.equal(coveredPool.maxCount, 3, 'resume on navigation completion without waiting for home to become visible');
coveredPool.settle();
timer(80);
activity.set('homeNavigationTransitioning', true);
exported.HomeRefreshReusePools.notifyActivityChanged();
idle();
assert.equal(coveredPool.maxCount, 100, 'a return/deeper navigation cancels the queued cleanup batch');
assert.equal(timers.size, 0);
activity.set('homeNavigationTransitioning', false);
activity.set('appInBackground', true);
exported.HomeRefreshReusePools.notifyActivityChanged();
assert.equal(timers.size, 0, 'do not schedule frames while the application is backgrounded');
activity.set('appInBackground', false);
exported.HomeRefreshReusePools.notifyActivityChanged();
timer(1500); idle();
assert.equal(coveredPool.maxCount, 0);
coveredPool.settle();
timer(80); idle();
assert.equal(coveredPool.count, 0);
assert.equal(coveredPool.maxCount, 100);
activity.set('homeNavCovered', false);
// A hidden main tab is also eligible after its ordinary quiet window.
assert.equal(subject.canTrimRefreshPools(), true);
activity.set('homeFeedActive', true);
assert.equal(subject.canTrimRefreshPools(), false, 'visible home still respects touch/fling state');
coveredCleaner.dispose();
exported.HomeRefreshReusePools.notifyActivityChanged();
assert.equal(timers.size, 0, 'disposed cleaners must unsubscribe from direct activity notifications');

const index = read('pages/Index.ets');
assert.match(index, /willShow:[\s\S]*?homeNavigationTransitioning', true\)[\s\S]*?HomeRefreshReusePools\.notifyActivityChanged\(\)/);
assert.match(index, /didShow:.*this\.onNavigationChanged\(\)/);
assert.match(index, /private onNavigationChanged\([\s\S]*?homeNavigationTransitioning', false\)[\s\S]*?this\.updateHomeActivity\(\)/);
assert.match(index, /this\.homeSurfaceInitialized = true;\s*HomeRefreshReusePools\.notifyActivityChanged\(\)/,
  'activity updates must notify the cleaner directly even if its component is frozen');

for (const channel of [0, 1, 2, 3, 4, 5]) {
  assert.ok(container.includes(`this.onCardRefreshState(${channel}, refreshing)`));
  assert.ok(container.includes(`this.onCardScrolling(${channel}, scrolling)`));
}
for (const page of ['HomePage', 'DiscoverPage', 'RegionChannelPage', 'LivePage', 'PgcChannelPage']) {
  const source = read(`pages/${page}.ets`);
  assert.match(source, /onCardRefreshState\?\.\(true\)/);
  assert.match(source, /finally\s*\{[\s\S]*?onCardRefreshState\?\.\(false\)/, `${page}: finish cleanup even on an empty/error response`);
  assert.match(source, /\.onScrollStart\([\s\S]*?onCardScrolling\?\.\(true\)/);
  assert.match(source, /\.onScrollStop\([\s\S]*?onCardScrolling\?\.\(false\)/);
  assert.match(source, /revealedCardIds\.(?:forEach|clear)\(/, `${page}: do not keep animation IDs for removed cards`);
}
const region = read('pages/RegionChannelPage.ets');
assert.match(region, /id\.startsWith\(prefix\) && !retainedIds\.has\(id\)/,
  'refreshing one category preserves the animation state of other retained categories');
const home = read('pages/HomePage.ets');
assert.match(home, /7 \* 24 \* 60 \* 60 \* 1000/, 'the seven-day expiry remains unchanged');
async function checkPersistedDedup() {
  const storage = new Map();
  const service = {};
  vm.runInNewContext(ts.transpileModule(read('services/UserBehaviorService.ets'), {
    compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS }
  }).outputText, {
    exports: service, require: () => ({ logInfo() {} }),
    AppStorage: { get: key => storage.get(key), setOrCreate: (key, value) => storage.set(key, value) }
  });
  const { UserBehaviorService } = service;
  const watch = id => UserBehaviorService.addWatchedVideo(String(id));
  for (let i = 0; i < 1001; ++i) watch(i);
  assert.equal(UserBehaviorService.isWatched('0'), true, 'the old 1,000-entry cutoff must not leak watched videos');
  for (let i = 1001; i < 50000; ++i) watch(i);
  assert.equal(storage.get('watchedVideos').size, 50000);
  watch(0);
  watch(50000);
  assert.equal(storage.get('watchedVideos').size, 50000);
  assert.equal(UserBehaviorService.isWatched('0'), true, 'rewatching refreshes one slot');
  assert.equal(UserBehaviorService.isWatched('1'), false, 'only the oldest entry should fall out');

  const methods = ['rememberWatched', 'trimWatchedCache', 'loadWatchHistoryForDedup', 'saveSeenVideos',
    'scheduleSaveSeenVideos', 'autoRecordWatched', 'filterWatched', 'loadMore'].map(name =>
    home.match(new RegExp('  private (?:async )?' + name + '\\([\\s\\S]*?\\n  \\}'))[0]);
  const now = Date.now(), week = 7 * 24 * 60 * 60 * 1000;
  let saved, writes = 0, duringFlush;
  const pending = new Map();
  const Subject = vm.runInNewContext(ts.transpileModule('class Subject { ' + methods.join('\n') + ' }\nSubject', {
    compilerOptions: { target: ts.ScriptTarget.ES2020 }
  }).outputText, {
    UserBehaviorService, Date: { now: () => now },
    preferences: { getPreferences: async () => ({
      get: async () => saved,
      put: async (_key, value) => { saved = value; writes++; },
      flush: async () => { duringFlush?.(); }
    }) },
    WatchHistoryHelper: { getInstance: () => ({ init() {}, queryAllHistory: async () => [] }) },
    setTimeout(callback) { pending.set(++timerId, callback); return timerId; },
    clearTimeout(id) { pending.delete(id); },
    logInfo() {}, logWarn(error) { throw new Error(error); }, logError(error) { throw new Error(error); }
  });
  const subject = Object.assign(new Subject(), {
    seenVideosDirty: true, pendingSaveTimer: -1, SAVE_DEBOUNCE_TIME: 5000, WATCHED_EXPIRE_TIME: week,
    SEEN_VIDEOS_KEY: 'seen_video_ids_v2',
    watchedVideoIds: new Map(Array.from({ length: 50010 }, (_, i) => [String(i), now - 1])),
    getUIContext: () => ({ getHostContext: () => ({}) })
  });
  await subject.saveSeenVideos();
  const rows = JSON.parse(saved);
  assert.equal(rows.length, 50000);
  assert.equal(rows[0].id, '10');
  assert.equal(rows.at(-1).id, '50009');
  assert.equal(subject.seenVideosDirty, false);

  // Restore an oversized legacy snapshot; both expiry and capacity apply to the write-back.
  subject.watchedVideoIds.clear();
  saved = JSON.stringify([...rows, { id: 'expired', timestamp: now - week }, { id: 'fromHome', timestamp: now }]);
  await subject.loadWatchHistoryForDedup();
  assert.equal(subject.watchedVideoIds.size, 50000);
  assert.equal(subject.watchedVideoIds.has('10'), false);
  assert.equal(subject.watchedVideoIds.has('expired'), false);
  assert.equal(JSON.parse(saved).length, 50000);
  subject.autoRecordWatched({ id: 'swipe' });
  subject.autoRecordWatched({ id: 'swipe' });
  subject.autoRecordWatched({ id: 'next' });
  assert.equal(subject.watchedVideoIds.size, 50000);
  assert.equal(subject.watchedVideoIds.keys().next().value, '13');
  assert.equal(pending.size, 1);
  assert.equal(writes, 2, 'scrolling should not write 50,000 records per card');
  duringFlush = () => subject.autoRecordWatched({ id: 'duringFlush' });
  await pending.get(subject.pendingSaveTimer)();
  assert.equal(subject.seenVideosDirty, true, 'a new card during async flush must not be lost');
  duringFlush = undefined;
  await pending.get(subject.pendingSaveTimer)();
  assert.equal(JSON.parse(saved).at(-1).id, 'duringFlush');

  // Exercise the actual recommendation pagination path with both dedup sources enabled.
  const visible = [];
  Object.assign(subject, {
    isPageActive: true, playbackHomeActive: true, playbackHomeChannel: 2, hasMore: true,
    recommendationGeneration: 0, pageSize: 20, refreshIdx: 1,
    dataSource: { isPublishing: () => false, getRawItems: () => [], addItems: items => visible.push(...items) },
    fetchRecommendVideos: async () => ['0', '1', 'fromHome', 'swipe', 'unseen'].map(id => ({ id }))
  });
  await subject.loadMore();
  assert.deepEqual(visible.map(item => item.id), ['1', 'unseen']);
  console.log('PASS refresh pool draining, async batches, interaction cancellation, all-channel hooks and 50,000-record watched eviction, expiry, debounced writes and pagination');
}
checkPersistedDedup().catch(error => { console.error(error); process.exitCode = 1; });
