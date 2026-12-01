const fs = require('node:fs');
const path = require('node:path');
const assert = require('node:assert/strict');

const root = path.resolve(__dirname, '..');
const read = (file) => fs.readFileSync(path.join(root, file), 'utf8').replace(/\r\n/g, '\n');
const codeOnly = (source) => source.replace(/\/\*[\s\S]*?\*\//g, '').replace(/\/\/.*$/gm, '');
const pagesDir = path.join(root, 'entry/src/main/ets/pages');
const pageFiles = fs.readdirSync(pagesDir).filter((name) => name.endsWith('.ets'));
const routes = [
  'AboutPage', 'AudioOutputLab', 'BilibiliLoginPage', 'CommentDetailPage', 'DashPocPage',
  'DynamicDetailPage', 'FavoritesPage', 'HotRankingPage', 'IjkLab', 'LevelBarLab',
  'LivePlayerPage', 'LocalWallpaperPage', 'MessagesPage', 'MsgNoticePage', 'OfflineCachePage',
  'QrCodeLoginPage', 'RecommendDetectionPage', 'SearchPage', 'SettingsPage', 'SettingsSectionPage',
  'SponsorBlockPage', 'SurfaceRebindLab', 'UpSpacePage', 'VideoPlayerPage', 'WatchHistoryPage',
  'WhisperDetailPage'
];

const mainPages = JSON.parse(read('entry/src/main/resources/base/profile/main_pages.json'));
assert.deepEqual(mainPages.src, ['pages/Index'], 'only Index may be registered as a router page');

const entryPages = pageFiles.filter((name) => /@Entry\b/.test(read(`entry/src/main/ets/pages/${name}`)));
assert.deepEqual(entryPages, ['Index.ets'], 'only Index may keep @Entry inside pages');

for (const file of [...pageFiles.map((name) => `entry/src/main/ets/pages/${name}`),
  'entry/src/main/ets/entryability/EntryAbility.ets']) {
  const source = read(file);
  const code = codeOnly(source);
  assert.ok(!/@ohos\.router/.test(code), `${file}: must not import @ohos.router`);
  assert.ok(!/getRouter\(\)/.test(code), `${file}: must not use UIContext.getRouter()`);
  assert.ok(!/\brouter\.(pushUrl|replaceUrl|back|getParams|getState)\b/.test(code),
    `${file}: must not call the legacy router API`);
}

const index = read('entry/src/main/ets/pages/Index.ets');
assert.match(index, /private readonly pageStack: NavPathStack = new NavPathStack\(\)/,
  'Index must own the single navigation stack');
assert.match(index, /Navigation\(this\.pageStack\)/, 'Index must bind that stack to Navigation');
assert.match(index, /\.navDestination\(this\.PageMap\)/, 'Index must install the destination builder');
assert.match(index, /\.customNavContentTransition\(/, 'Index must own navigation transitions');
assert.match(index, /\.id\('main-navigation'\)/,
  'Navigation id is required by the official PiP restore path');
assert.match(index, /NavRouteShell\(\{ routeName: name, routeParam:/, 'PageMap must delegate to NavRouteShell');
assert.match(index, /pageStack\.setInterception\(\{[\s\S]{0,300}?didShow:/,
  'Index must synchronize stack state after system pops');
assert.match(index, /navStackDepth === 0/, 'floating chrome must be gated by stack depth');
assert.ok(!/pageTransition\(\)/.test(index), 'Index must not keep PageTransition');
assert.match(index, /homeEntranceSettleRevision/,
  'returning to a visible home surface must publish an entrance-settle revision');
assert.match(index, /homeSurfaceInitialized && surfaceActive && !this\.homeSurfaceActive/,
  'settle revision must trigger on every home re-activation, not only the first launch');
const homeCard = read('entry/src/main/ets/components/RecommendCardEntrance.ets');
const channelCard = read('entry/src/main/ets/components/HomeChannelCardEntrance.ets');
for (const source of [homeCard, channelCard]) {
  assert.match(source, /homeEntranceSettleRevision/, 'card entrance must listen for the settle revision');
  assert.match(source,
    /private settleEntrance\(\): void \{[\s\S]{0,800}?this\.entranceScale = 1\.0001;[\s\S]{0,400}?this\.entranceScale = 1;/,
    'settle must invalidate a frozen tween and then land the card at full size');
}

const nav = read('entry/src/main/ets/services/AppNavigation.ets');
assert.ok(!/@ohos\.router/.test(nav), 'AppNavigation must be stack-only');
assert.match(nav, /pushPathByName\(/, 'push must go through NavPathStack');
assert.match(nav, /replacePathByName\(/, 'replace must go through NavPathStack');
assert.match(nav, /const animated = options\?\.animated \?\? true;/, 'ordinary back keeps the system transition');
assert.match(nav, /this\.stack\.pop\(animated\)/, 'back must honor the selected transition');
assert.match(nav, /this\.stack\.clear\(animated\)/, 'back to Index must honor the selected transition');
assert.match(nav, /requestPopHold\(scrollChannel: number = -1, leavePlayer/, 'player returns must be able to hold the exiting destination');
// Execute the production hold/settle methods against an owned navigation proxy.
const timers = new Map();
let nextTimer = 0;
const hold = { popTouches: new Set(), popIdleTimer: -1 };
const storage = new Map([['homeFeedActive', true], ['homeChannelIndex', 4]]);
const appStorage = { get: key => storage.get(key), set: (key, value) => storage.set(key, value),
  setOrCreate: (key, value) => storage.set(key, value) };
const touchTypes = { Down: 0, Move: 1, Up: 2, Cancel: 3 };
for (const [method, args] of [
  ['requestPopHold', ['scrollChannel = -1', 'leavePlayer']], ['settlePopCover', ['retirePlayer']],
  ['setChannelScrolling', ['channel', 'scrolling']], ['isChannelReturnScrolling', ['channel']],
  ['finishPopHold', []], ['resetPopHold', []],
  ['cancelPopIdle', []], ['schedulePopIdle', []], ['onChannelTouch', ['channel', 'event']]
]) {
  const body = nav.match(new RegExp('  (?:private )?' + method + '\\([^\n]*?\\): (?:void|boolean) \\{([\\s\\S]*?)\\n  \\}'))[1];
  const make = new Function('setTimeout', 'clearTimeout', 'TouchType', 'AppStorage',
    `return function(${args.join(',')}){${body.replace(/AppStorage\.get<(boolean|number)>/g, 'AppStorage.get')}}`);
  hold[method] = make(fn => { timers.set(++nextTimer, fn); return nextTimer; }, id => timers.delete(id), touchTypes, appStorage);
}
hold.setChannelScrolling(4, true);
assert.equal(storage.get('homeScrollingChannel'), 4);
hold.setChannelScrolling(5, true);
hold.setChannelScrolling(5, false);
assert.equal(storage.get('homeScrollingChannel'), 4, 'an adjacent feed cannot end the visible feed scroll');
hold.setChannelScrolling(4, false);
assert.equal(storage.get('homeScrollingChannel'), -1);
function idle() {
  assert.equal(timers.size, 1);
  const [id, fn] = timers.entries().next().value;
  timers.delete(id);
  fn();
}
let releases = 0;
for (const channel of [0, 2, 3, 4, 5]) {
  const before = releases;
  hold.requestPopHold(channel);
  hold.popProxy = { finishTransition() { releases++; } };
  assert.equal(hold.setChannelScrolling(channel === 4 ? 5 : 4, true), false);
  assert.equal(hold.setChannelScrolling(channel, true), true);
  assert.equal(hold.isChannelReturnScrolling(channel), true);
  assert.equal(hold.isChannelReturnScrolling(channel === 4 ? 5 : 4), false);
  let removed;
  assert.equal(hold.settlePopCover(done => { removed = done; }), true);
  hold.setChannelScrolling(channel === 4 ? 5 : 4, false);
  assert.equal(timers.size, 0, 'another tab cannot release a scrolling return');
  hold.setChannelScrolling(channel, false);
  assert.equal(hold.isChannelReturnScrolling(channel), false);
  hold.setChannelScrolling(channel, false);
  assert.equal(releases, before, 'stop must not synchronously dispose either tree');
  const touch = (type, id) => hold.onChannelTouch(channel, { type, changedTouches: [{ id }] });
  touch(touchTypes.Down, 0);
  touch(touchTypes.Down, 1);
  touch(touchTypes.Up, 0);
  assert.equal(timers.size, 0, 'one finger is still down');
  touch(touchTypes.Up, 1);
  hold.setChannelScrolling(channel, true);
  assert.equal(timers.size, 0, 'the next fling cancels pending destruction');
  hold.setChannelScrolling(channel, false);
  idle();
  assert.equal(typeof removed, 'function');
  assert.equal(timers.size, 0, 'wait for the actual disappearance of the player');
  removed();
  touch(touchTypes.Down, 0);
  assert.equal(timers.size, 0, 'new input can also interrupt navigation cleanup');
  touch(touchTypes.Cancel, 0);
  idle();
  removed();
  assert.equal(timers.size, 0, 'late lifecycle notification from the old route is harmless');
  assert.equal(releases, before + 1, 'exactly one release after both quiet periods');
}
hold.requestPopHold(1);
hold.popProxy = { finishTransition() { releases++; } };
hold.setChannelScrolling(1, true);
assert.equal(hold.settlePopCover(), true);
assert.equal(timers.size, 0, 'live teardown must also wait for the fling');
hold.setChannelScrolling(1, false);
idle();
assert.equal(releases, 6);
hold.requestPopHold();
hold.popProxy = { finishTransition() { releases++; } };
assert.equal(hold.setChannelScrolling(4, true), false);
assert.equal(hold.settlePopCover(), false);
assert.equal(releases, 7, 'ordinary returns finish with the animation');
hold.requestPopHold(4);
hold.popProxy = { finishTransition() { releases++; } };
let oldRemoval;
assert.equal(hold.settlePopCover(done => { oldRemoval = done; }), true);
idle();
hold.finishPopHold(); // A new route is pushed before the old subtree reports disappearance.
hold.requestPopHold(5);
hold.popProxy = { finishTransition() { releases++; } };
oldRemoval();
assert.equal(timers.size, 0);
assert.equal(releases, 8, 'a late callback cannot finish a newer transition');
assert.equal(hold.settlePopCover(), true);
hold.finishPopHold();
assert.equal(timers.size, 0, 'explicit navigation cancels the pending timeout');
assert.match(nav, /finishTransition\(\)/, 'held player returns must finish the navigation transition');
assert.match(nav, /HomeCardMorph\.peekArmed\(generation\)/, 'cover morph must arm its own player push');
assert.match(nav, /FloatingVideoTransition\.active\(\)/, 'floating restore pushes must stay instant');
assert.match(nav, /pushHoldArmed/, 'cover morph push must be held so the home page stays live');
assert.match(nav, /pushIntent/, 'push intent must survive background queueing');
assert.match(nav, /this\.instantPushArmed = morph \|\| pushIntent === 'floating';\s*this\.pushHoldArmed = this\.instantPushArmed/,
  'floating window restore and card morph must hold the push instead of dropping the from page');
assert.match(nav, /armInstantPop\(\)/, 'minimizing to the floating window must force an instant pop');
const pip = read('entry/src/main/ets/services/FloatingPiP.ets');
assert.match(pip, /AppNavigation\.pushUrl\(\{ url: 'pages\/VideoPlayerPage'/,
  'PiP restore must keep a fallback push when the system restore does not arrive');
assert.match(pip, /navigationId: 'main-navigation'/,
  'system stack restore must use the root Navigation id');
assert.match(pip, /setAutoStartEnabled\(true\)/,
  'the system must be allowed to restore the cached player page');
assert.match(pip, /armSystemRestorePush\(\)/,
  'system-initiated restore push must be armed before the cached page lands');
assert.match(nav, /armSystemRestorePush\(\): void/,
  'AppNavigation must expose the restore-push interception');
assert.match(nav, /\(this\.instantPushArmed \|\| FloatingVideoTransition\.active\(\)\)/,
  'a system restore push must not fall back to the platform slide animation');
assert.match(pip, /FloatingVideoSurface\.release\(\)/,
  'closing or finishing a PiP restore must detach the overlay input wrapper');
assert.match(nav, /finishPushHold\(\)/, 'cover morph must release the held push');
assert.match(read('entry/src/main/ets/pages/VideoPlayerPage.ets'), /AppNavigation\.finishPushHold\(\)/,
  'the player must release the push hold when the cover lands');
assert.match(nav, /NavigationOperation\.POP/, 'player return hold must be scoped to POP');
assert.match(nav, /subscribeTopChanged\(/, 'continuation must subscribe to stack changes');

const shell = read('entry/src/main/ets/components/NavRouteShell.ets');
assert.match(shell, /NavDestination\(\) \{/, 'every route must render a NavDestination');
assert.match(shell, /\.hideTitleBar\(true\)/, 'pages own their chrome, so the destination title bar is hidden');
assert.match(shell, /NavPageHost/, 'page lifecycle must be bridged to the destination lifecycle');
for (const route of routes) {
  assert.match(shell, new RegExp(`this\\.routeName === '${route}'`), `${route} must be in the route map`);
  const page = read(`entry/src/main/ets/pages/${route}.ets`);
  assert.match(page, new RegExp(`export struct ${route}\\b`), `${route} must be exported for Navigation`);
  assert.ok(!/@Entry\b/.test(page), `${route} must not retain @Entry`);
}

for (const [route, lifecycle] of Object.entries({
  AudioOutputLab: 'onPageShow', DynamicDetailPage: 'onPageHide', FavoritesPage: 'onBackPress',
  LevelBarLab: 'onPageShow', LivePlayerPage: 'onPageShow', LocalWallpaperPage: 'onBackPress',
  SearchPage: 'onBackPress', UpSpacePage: 'onBackPress', VideoPlayerPage: 'onPageShow',
  WatchHistoryPage: 'onPageShow'
})) {
  const page = read(`entry/src/main/ets/pages/${route}.ets`);
  assert.match(page, new RegExp(`navHost: NavPageHost`), `${route} must declare a lifecycle bridge`);
  assert.match(page, new RegExp(`this\\.navHost\\.attach\\(`), `${route} must attach ${lifecycle}`);
  assert.match(page, new RegExp(`this\\.${lifecycle}\\(`), `${route} must keep its ${lifecycle} behavior`);
}

for (const route of ['CommentDetailPage', 'DynamicDetailPage', 'HotRankingPage', 'LivePlayerPage',
  'MsgNoticePage', 'QrCodeLoginPage', 'SearchPage', 'SettingsSectionPage', 'SurfaceRebindLab',
  'UpSpacePage', 'VideoPlayerPage', 'WhisperDetailPage']) {
  const page = read(`entry/src/main/ets/pages/${route}.ets`);
  assert.match(page, /navParams:/, `${route} must consume destination params`);
  assert.ok(!/router\.getParams\(\)/.test(page), `${route} must not read router params`);
}

const ability = read('entry/src/main/ets/entryability/EntryAbility.ets');
assert.match(ability, /AppNavigation\.pushUrl\(/, 'deep links must enter the navigation stack');
assert.match(ability, /AppNavigation\.subscribeTopChanged\(/, 'continuation must follow navigation changes');
assert.match(ability, /AppNavigation\.currentPath\(\)/, 'background/continuation snapshots must read the navigation stack');

for (const file of pageFiles) {
  const source = read(`entry/src/main/ets/pages/${file}`);
  assert.ok(!/^\s*pageTransition\(\)/m.test(source), `${file}: PageTransition is replaced by navigation transitions`);
}

console.log('PASS: full Navigation routing — single root stack, no legacy router, all pages registered, lifecycle bridged, player pop held.');
