const fs = require('node:fs');
const vm = require('node:vm');
const path = require('node:path');
const assert = require('node:assert/strict');
const ts = require('D:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const root = path.resolve(__dirname, '..');
const read = file => fs.readFileSync(path.join(root, file), 'utf8');
const storage = new Map([['continuationMainTab', 2], ['homeChannelIndex', 0]]);
function compile(code, requireFn = () => ({})) {
  const context = { exports: {}, require: requireFn, AppStorage: {
    get: key => storage.get(key), setOrCreate: (key, value) => storage.set(key, value)
  }, PersistentStorage: { persistProp() {} }, LocalStorage: class {}, setTimeout, clearTimeout, logInfo() {} };
  vm.runInNewContext(ts.transpileModule(code, { compilerOptions: {
    target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS
  } }).outputText, context);
  return context.exports;
}
const service = compile(read('entry/src/main/ets/services/AppContinuation.ets'));
const { AppContinuation: continuation, CONTINUATION_KEY: key } = service;
const video = { page: 'pages/VideoPlayerPage', params: {
  bvid: 'BV1xx411c7mD', cid: 22, aid: 33, initialProgress: 91.25,
  continuationPaused: true, continuationRate: 1.5, cookie: 'secret',
  offlineVideoPath: '/data/private/file', url: 'https://stream/?token=secret'
} };
const snapshot = continuation.fromPage(video);
assert.equal(snapshot.tab, 2);
assert.equal(snapshot.channel, 0);
assert.equal(snapshot.destination.params.initialProgress, 91.25);
assert.equal(snapshot.destination.params.continuationPaused, true);
assert.equal(snapshot.destination.params.continuationRate, 1.5);
for (const field of ['cookie', 'offlineVideoPath', 'url']) assert.equal(snapshot.destination.params[field], undefined);
for (const bvid of ['170001', 'BV1xx411c7mD']) {
  assert.ok(continuation.fromPage({ page: video.page, params: { bvid, initialProgress: 0 } }));
}
assert.ok(continuation.fromPage({ page: video.page, params: { epId: 12345, seasonId: 22 } }));
assert.ok(continuation.fromPage({ page: 'pages/LivePlayerPage', params: { roomId: 123 } }));
assert.equal(continuation.fromPage({ page: 'pages/LivePlayerPage', params: { roomId: '123' } }), null);
for (const page of ['pages/QrCodeLoginPage', 'pages/WhisperDetailPage', '../private', 'pages/OfflineCachePage',
  'pages/Index', 'pages/SearchPage', 'pages/SettingsPage', 'pages/FavoritesPage', 'pages/UpSpacePage',
  'pages/WatchHistoryPage', 'pages/HotRankingPage', 'pages/AboutPage']) {
  assert.equal(continuation.fromPage({ page, params: {} }), null);
  continuation.register({}, page, () => ({ page, params: {} }));
  assert.equal(continuation.snapshot(page, {}), null);
}
for (const raw of [undefined, {}, 'null', '{bad', 'x'.repeat(16385), JSON.stringify({ ...snapshot, schema: 2 }),
  JSON.stringify({ ...snapshot, destination: { page: video.page, params: {} } })]) {
  assert.equal(continuation.decode(raw), null);
}
for (const params of [
  { bvid: true }, { title: true }, { cid: 1.5 }, { aid: '33' }, { epId: false },
  { seasonId: -1 }, { initialProgress: '91.25' }, { continuationPaused: 'false' },
  { continuationRate: true }
]) {
  assert.equal(continuation.fromPage({ ...video, params: { ...video.params, ...params } }), null,
    `reject malformed continuation fields: ${JSON.stringify(params)}`);
}
assert.equal(continuation.fromPage({ page: video.page, params: { bvid: '170001' } })
  .destination.params.continuationPaused, false, 'missing pause state still marks a continuation restore');
assert.equal(continuation.playbackProgress(0, 91.25, 0), 91.25);
assert.equal(continuation.playbackProgress(65432, 0, 60), 65.432);
assert.equal(continuation.playbackProgress(0, 0, 60), 0, 'an actual zero clock remains zero');
assert.equal(continuation.playbackProgress(undefined, 0, 60), 60);
assert.equal(continuation.playbackProgress(NaN, 0, NaN), 0);
const old = {}, current = {};
continuation.register(old, video.page, () => video);
continuation.register(current, video.page, () => ({ ...video, params: { ...video.params, initialProgress: 155 } }));
continuation.unregister(old);
assert.equal(continuation.snapshot('/pages/VideoPlayerPage.ets', {}).destination.params.initialProgress, 155);
assert.equal(continuation.snapshot('pages/VideoPlayerPage.js', {}).destination.params.initialProgress, 155);
assert.equal(continuation.snapshot('pages/Index', {}), null);
continuation.unregister(current);
assert.equal(continuation.snapshot(video.page, {}), null);

// Execute Ability lifecycle methods against platform mocks, including the hot-start restore path.
const calls = [];
let route = { path: 'pages/', name: 'Index' };
let routeParams = {};
const uiRouter = { getState: () => route, getParams: () => routeParams,
  pushUrl: async options => calls.push(['push', options]) };
const navListeners = [];
const AppNavigationMock = {
  currentPath: () => route.path.endsWith('/') ? route.path + route.name : route.path,
  getParams: () => routeParams,
  pushUrl: async options => calls.push(['push', options]),
  prepareForWindowReload() {},
  subscribeTopChanged(listener) { navListeners.push(listener); },
  unsubscribeTopChanged(listener) {
    const index = navListeners.indexOf(listener);
    if (index >= 0) navListeners.splice(index, 1);
  }
};
const win = { getUIContext: () => ({ getRouter: () => uiRouter, getPromptAction: () => ({ showToast: () => {} }) }) };
const stage = { getMainWindowSync: () => win, loadContent: (url, cb) => { calls.push(['load', url]); cb({ code: 0 }, {}); } };
const hosted = { hasActivePlayer: false, playerState: null, release: () => calls.push(['release']) };
const constants = { OnContinueResult: { AGREE: 0, REJECT: 1, MISMATCH: 2 }, LaunchReason: { CONTINUATION: 3 },
  ContinueState: { ACTIVE: 0, INACTIVE: 1 } };
const observer = { RouterPageState: { ON_PAGE_SHOW: 2, ON_PAGE_HIDE: 3 }, on() {}, off() {} };
function compileAbility(navigation = AppNavigationMock) {
return compile(read('entry/src/main/ets/entryability/EntryAbility.ets'), name => {
  if (name === '@kit.AbilityKit') return { UIAbility: class {}, AbilityConstant: constants,
    wantConstant: { Params: { SUPPORT_CONTINUE_PAGE_STACK_KEY: 'stack', SUPPORT_CONTINUE_SOURCE_EXIT_KEY: 'exit' } } };
  if (name === '@kit.PerformanceAnalysisKit') return { hilog: { info() {}, warn() {}, error() {} } };
  if (name === '@kit.ArkUI') return { uiObserver: observer };
  if (name.endsWith('/AppNavigation')) return { AppNavigation: navigation,
    EMPTY_ROUTE_PARAMS: {}, AppRoutes: { INDEX: 'Index', VIDEO_PLAYER: 'VideoPlayerPage', LIVE_PLAYER: 'LivePlayerPage' } };
  if (name.endsWith('/ReferenceAppearance')) return { syncThemeConfiguration() {} };
  if (name.endsWith('/BackgroundPlaybackPreference')) return { restoreBackgroundPlayback() {} };
  if (name.endsWith('/PrivacyLog')) return { redactPrivateLog: value => value };
  if (name.endsWith('/StatusBarUtils')) return { StatusBarUtils: { updateStatusBarColor() {} } };
  if (name.endsWith('/BiliLinkParser')) return { BiliLinkParser: { parse: () => null }, BiliLinkResult: class {} };
  if (name.endsWith('/FormUtils')) return { default: { updateCardPlayStatus() {} } };
  if (name.endsWith('/CredentialStore')) return { initializeLoginCredentials: async () => {} };
  if (name.endsWith('/AppContinuation')) return service;
  if (name.endsWith('/PlayerService')) return { PlayerService: { getInstance: () => hosted, setAppContext() {} } };
  if (name.endsWith('/FloatingPiP')) return { FloatingPiP: { getInstance: () => ({ detach: async () => calls.push(['detach']) }) } };
  if (name.endsWith('/HighRefreshService')) return { HighRefreshService: { getInstance: () => ({ setMainWindow() {}, initialize() {} }) } };
  if (name.endsWith('/QualityPreferenceService')) return { QualityPreferenceService: { getInstance: () => ({ initialize() {} }) } };
  // 2.0.3 起启动时有静默更新检查，本用例只验接续，桩成「已是最新」即可。
  if (name.endsWith('/UpdateChecker')) return { checkForUpdate: async () => ({ status: 0 }),
    UpdateCheckStatus: { UP_TO_DATE: 0, UPDATE_AVAILABLE: 1, ERROR: 2 } };
  // 字号/密度在 loadContent 之前由 AppScaleService 下发，本用例不关心，全部空实现。
  if (name.endsWith('/AppScaleService')) return { AppScaleService: { watchSystemFontScale() {}, applyFromPrefsAtStartup: async () => {} } };
  if (name.endsWith('/ErrorLogCollector')) return { setErrorLogContext() {} };
  if (name.endsWith('/Logger')) return { errMsg: String, setVerboseLog() {} };
  return {};
}).default;
}
const ability = compileAbility();
const a = new ability();
a.context = { config: {}, windowStage: stage, setMissionContinueState: async state => calls.push(['mission', state]),
  restoreWindowStage: () => calls.push(['restore']) };
a.setupImmersiveWindow = async () => {};
a.applyOrientationLockFromPrefs = async () => {};
a.applyAppScale = async () => {};
let params = { version: service.CONTINUATION_MIN_VERSION };
assert.equal(a.onContinue(params), constants.OnContinueResult.REJECT);
assert.equal(a.onContinue({ version: service.CONTINUATION_MIN_VERSION - 1 }), constants.OnContinueResult.MISMATCH);
route = { path: 'pages/WhisperDetailPage', name: 'WhisperDetailPage' };
assert.equal(a.onContinue({}), constants.OnContinueResult.REJECT);
route = { path: 'pages/VideoPlayerPage.js', name: 'VideoPlayerPage' };
continuation.register(current, video.page, () => video);
params = {};
assert.equal(a.onContinue(params), constants.OnContinueResult.AGREE);
assert.equal(params.stack, false);
assert.equal(params.exit, true);
assert.equal(JSON.parse(params[key]).destination.params.initialProgress, 91.25);
storage.set('floatingPiPActive', true);
hosted.hasActivePlayer = true;
hosted.playerState = { bvid: '170001', cid: 22, aid: 170001, epId: 0, seasonId: 0,
  title: 'PiP', playbackRate: 2, isOffline: false };
hosted.videoPlayer = { currentTime: 123456 };
hosted.playbackState = 'playing';
params = {};
assert.equal(a.onContinue(params), constants.OnContinueResult.REJECT);
route = { path: 'pages/', name: 'Index' };
assert.equal(a.onContinue({}), constants.OnContinueResult.REJECT, 'PiP must not enable continuation from the home page');
hosted.playerState.isOffline = true;
assert.equal(a.onContinue({}), constants.OnContinueResult.REJECT);
storage.set('floatingPiPActive', false);
hosted.hasActivePlayer = false;
for (const page of ['Index', 'SearchPage', 'SettingsPage', 'LivePlayerPage', 'VideoPlayerPage']) {
  a.continuationRouteChanged('pages/' + page + '.js');
  assert.equal(calls.at(-1)[1], page.endsWith('PlayerPage') ? 0 : 1);
}
a.continuationRouteChanged('pages/SearchPage');
assert.equal(calls.at(-1)[1], 1, 'leaving playback disables the system continuation entry');
a.continuationRouteChanged('pages/LivePlayerPage');
assert.equal(calls.at(-1)[1], 0, 'live playback keeps continuation available');

async function main() {
  const cold = new ability();
  cold.context = a.context;
  cold.registerGlobalErrorHandler = () => {};
  cold.loadCardSettings = async () => {};
  cold.registerCalleeHandlers = () => {};
  cold.onCreate({ uri: 'bilibili://ignored', parameters: { [key]: JSON.stringify(snapshot) } }, { launchReason: 3 });
  assert.equal(cold.pendingContinuation.destination.params.initialProgress, 91.25);
  assert.equal(cold.pendingLinkWant, null);
  a.onNewWant({ uri: 'bilibili://ignored', parameters: { [key]: JSON.stringify(snapshot) } }, { launchReason: 3 });
  assert.equal(storage.get('continuationMainTab'), 2);
  assert.equal(a.pendingLinkWant, null);
  assert.ok(calls.some(c => c[0] === 'restore'));
  await a.restoreContinuationWindow(stage);
  // 字号/密度下发挪到了 loadContent 之前（多一拍 await），恢复回调晚一拍微任务才清 pendingContinuation。
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(a.pendingContinuation, null);
  assert.ok(calls.findIndex(c => c[0] === 'release') < calls.findIndex(c => c[0] === 'load'));
  const destination = calls.find(c => c[0] === 'push')[1];
  assert.equal(destination.url, video.page);
  assert.equal(destination.params.initialProgress, 91.25);
  const pushes = calls.filter(c => c[0] === 'push').length;
  a.receiveContinuation({ parameters: { [key]: '{bad' } });
  await a.restoreContinuationWindow(stage);
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(calls.filter(c => c[0] === 'push').length, pushes);
  await testWindowNavigation();
  if (process.argv.includes('--compiled')) await testCompiledPages();
  console.log('PASS: continuation payload, privacy filtering, current-content capture, version guard and lifecycle restore');
}

async function testWindowNavigation() {
  // Use the production Navigation service: a push-only mock cannot detect a push
  // into the target's old Index which is then discarded by loadContent.
  const { AppNavigation: nav } = compile(read('entry/src/main/ets/services/AppNavigation.ets'), name => {
    if (name.endsWith('/HomeCardMorph')) return { HomeCardMorph: { peekArmed: () => false } };
    if (name.endsWith('/FloatingVideoTransition')) return { FloatingVideoTransition: { active: () => false } };
    return { logWarn() {} };
  });
  const RestoreAbility = compileAbility(nav);
  function stack() {
    return { rows: [], size() { return this.rows.length; },
      getAllPathName() { return this.rows.map(row => row.name); },
      pushPathByName(name, params) { this.rows.push({ name, params }); } };
  }
  const tick = () => new Promise(resolve => setImmediate(resolve));
  for (const hot of [false, true]) {
    for (const callbackFirst of [false, true]) {
      for (const destination of [video, { page: 'pages/LivePlayerPage', params: { roomId: 876, areaId: 1 } }]) {
        const old = stack(), next = stack(), target = new RestoreAbility();
        nav.bind(old);
        nav.markIndexVisible(hot);
        const callbacks = [];
        const stage = { getMainWindowSync: () => win, loadContent: (_url, callback) => callbacks.push(callback) };
        target.context = { ...a.context, windowStage: stage };
        target.setupImmersiveWindow = async () => {};
        target.applyOrientationLockFromPrefs = async () => {};
        target.loadCardSettings = async () => {};
        target.registerCalleeHandlers = () => {};
        const want = { parameters: { [key]: JSON.stringify(continuation.fromPage(destination)) } };
        if (hot) target.onNewWant(want, { launchReason: constants.LaunchReason.CONTINUATION });
        else target.onCreate(want, { launchReason: constants.LaunchReason.CONTINUATION });
        target.onWindowStageRestore(stage);
        await tick();
        assert.equal(callbacks.length, 1);
        if (callbackFirst) callbacks[0]({ code: 0 }, {});
        nav.bind(next);
        nav.markIndexVisible(true);
        if (!callbackFirst) callbacks[0]({ code: 0 }, {});
        await tick();
        assert.equal(old.rows.length, 0, 'restoration must never push into the old window');
        assert.equal(next.rows.length, 1, `restore ${destination.page}: hot=${hot} callbackFirst=${callbackFirst}`);
        assert.equal(next.rows[0].name, destination.page.replace('pages/', ''));
        assert.equal(JSON.stringify(next.rows[0].params), JSON.stringify(continuation.fromPage(destination).destination.params));
      }
    }
  }
  const target = new RestoreAbility(), callbacks = [], next = stack();
  const stage = { getMainWindowSync: () => win, loadContent: (_url, cb) => callbacks.push(cb) };
  target.context = { ...a.context, windowStage: stage };
  target.setupImmersiveWindow = async () => {};
  target.applyOrientationLockFromPrefs = async () => {};
  target.receiveContinuation({ parameters: { [key]: JSON.stringify(snapshot) } });
  target.onWindowStageRestore(stage);
  await tick();
  const live = continuation.fromPage({ page: 'pages/LivePlayerPage', params: { roomId: 999 } });
  target.receiveContinuation({ parameters: { [key]: JSON.stringify(live) } });
  target.onWindowStageRestore(stage);
  await tick();
  nav.bind(next);
  nav.markIndexVisible(true);
  callbacks[0]({ code: 0 }, {});
  assert.equal(next.rows.length, 0, 'a stale window callback cannot consume the latest continuation');
  assert.equal(target.pendingContinuation.destination.params.roomId, 999);
  callbacks[1]({ code: 0 }, {});
  await tick();
  assert.equal(next.rows.length, 1);
  assert.equal(next.rows[0].params.roomId, 999);
  console.log('PASS: production Navigation cold/hot continuation, both root/load callback orders, video and live destinations');
}

async function testCompiledPages() {
  const base = 'entry/build/default/cache/default/default@CompileArkTS/esmodule/debug/entry/src/main/ets/pages/';
  const definitions = [
    ['VideoPlayerPage', '    async aboutToAppear()', {
      vi: { bvid: '170001', cid: 42, title: 'current video' }, aidFromParams_: 170001,
      epId_: 0, seasonId_: 0, playbackResources_: { video: { currentTime: 65432 } }, ct: 0, initialProgress_: 0,
      play: false, userPaused_: true, rt: 1.5, offlineVideoPath_: ''
    }],
    ['LivePlayerPage', '    aboutToAppear()', { roomId: 876, areaId: 1 }]
  ];
  const provider = {};
  for (const [name, nextMethod, fields] of definitions) {
    const compiled = read(base + name + '.ts').replace(/\r\n/g, '\n');
    const start = compiled.indexOf('    private registerContinuation(): void {');
    const end = compiled.indexOf(nextMethod, start);
    assert.ok(start >= 0 && end > start, `${name}: actual CompileArkTS output must retain the capture method`);
    const { Probe } = compile("import { AppContinuation } from 'service'; export class Probe {" + compiled.slice(start, end) + '}', () => service);
    const page = Object.assign(new Probe(), fields);
    provider[name] = page;
    page.registerContinuation();
    const state = continuation.snapshot('pages/' + name, {});
    assert.ok(state);
    if (name === 'VideoPlayerPage') {
      assert.equal(state.destination.params.initialProgress, 65.432);
      assert.equal(state.destination.params.continuationPaused, true);
      page.initialProgress_ = 91.25;
      page.playbackResources_.video.currentTime = 0;
      assert.equal(continuation.snapshot('pages/' + name, {}).destination.params.initialProgress, 91.25,
        'an allocated player with no clock must preserve the pending restore point');
      page.initialProgress_ = 0;
      page.vi.cid = 99;
      page.playbackResources_.video.currentTime = 3000;
      assert.equal(continuation.snapshot('pages/' + name, {}).destination.params.cid, 99);
      page.offlineVideoPath_ = '/local/video';
      assert.equal(continuation.snapshot('pages/' + name, {}), null);
    }
    if (name === 'LivePlayerPage') {
      page.roomId = 999;
      assert.equal(continuation.snapshot('pages/' + name, {}).destination.params.roomId, 999);
    }
  }
  const compiled = read(base + 'VideoPlayerPage.ts').replace(/\r\n/g, '\n');
  const start = compiled.indexOf('const preparedProgress = PlaybackProgress.resume(this.initialProgress_, this.dur);');
  const end = compiled.indexOf('else if (preparedProgress > 0 && this.dur > 0', start);
  assert.ok(start > 0 && end > start);
  assert.ok(compiled.slice(start, end).includes('if (continuePaused)'), 'must execute the actual pause branch');
  const code = `import { media, PlaybackProgress } from 'mock'; export class Probe { async prepared() { const player = this.playbackResources_.video; ${compiled.slice(start, end)} } }`;
  const { Probe } = compile(code, () => ({ media: { SeekMode: { SEEK_CLOSEST: 2 } },
    PlaybackProgress: { resume: progress => progress } }));
  const seeks = [];
  const page = Object.assign(new Probe(), { initialProgress_: 91.25, dur: 300,
    continuationRestore_: true, continuationPaused_: true, continuationRate_: 1.5,
    setRate: async rate => seeks.push(['rate', rate]),
    playbackResources_: { video: { seek: pos => seeks.push(['video', pos]) }, audio: { seek: pos => seeks.push(['audio', pos]) } }
  });
  await page.prepared();
  assert.equal(page.play, false);
  assert.equal(page.userPaused_, true);
  assert.equal(page.ct, 91.25);
  assert.deepEqual(seeks, [['rate', 1.5], ['video', 91250], ['audio', 91250]]);
  // Execute the compiled resume guard with a conflicting target-device watch history.
  const guardStart = compiled.indexOf('    private applyServerResumePoint(');
  const guardEnd = compiled.indexOf('\n    private ', guardStart + 10);
  const guard = compile("export class Guard {" + compiled.slice(guardStart, guardEnd) + '}').Guard;
  for (const position of [0, 91.25]) {
    const instance = Object.assign(new guard(), { continuationRestore_: true, initialProgress_: position });
    instance.applyServerResumePoint({ lastPlayTimeMs: 200000 });
    assert.equal(instance.initialProgress_, position);
  }
  console.log('PASS: actual CompileArkTS page captures, switched video/live content, paused A/V seek and resume priority');
}
main().catch(error => { console.error(error); process.exitCode = 1; });
