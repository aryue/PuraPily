const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const ts = require('D:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const root = path.resolve(__dirname, '../entry/src/main/ets');
const read = file => fs.readFileSync(path.join(root, file + '.ets'), 'utf8');
const storage = new Map();
const imports = {};
const globals = { AppStorage: { get: key => storage.get(key), set: (key, value) => storage.set(key, value) } };
function compile(code, bindings = {}) {
  const exports = {};
  const js = ts.transpileModule(code, { compilerOptions: {
    target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS
  } }).outputText;
  vm.runInNewContext(js, { exports, require: name => imports[name] || {}, ...globals, ...bindings });
  return exports;
}
function method(file, start, end) {
  const source = read(file);
  const from = source.indexOf(start);
  const to = source.indexOf(end, from + start.length);
  assert.ok(from >= 0 && to > from);
  return source.slice(from, to);
}

async function main() {
  let requested = false;
  let timeout;
  const { WarmSurfaceHost: host, WarmSurfaceController } = compile(read('services/WarmSurfaceHost'), {
    XComponentController: class {},
    AppStorage: { setOrCreate(key, value) { assert.equal(key, 'warmSurfaceRequested'); requested = value; } },
    setTimeout(callback) { timeout = callback; return 1; }, clearTimeout() { timeout = undefined; }
  });
  const controller = new WarmSurfaceController();
  const first = host.request();
  assert.equal(host.request(), first, 'concurrent requests share the first mount');
  assert.equal(requested, true);
  controller.onSurfaceCreated('surface-a');
  assert.equal(await first, 'surface-a');
  assert.equal(timeout, undefined);
  controller.onSurfaceCreated('surface-b');
  controller.onSurfaceDestroyed('surface-a');
  assert.equal(host.get(), 'surface-b', 'a late destroy must not clear its replacement');
  controller.onSurfaceDestroyed('surface-b');
  assert.equal(host.ready(), false);
  const cancelled = host.request();
  host.resetRequest();
  assert.equal(await cancelled, '');
  assert.equal(requested, false);
  const expired = host.request();
  timeout();
  assert.equal(await expired, '');
  assert.equal(requested, false);

  const { PlaybackProgress: p } = compile(read('utils/PlaybackProgress'));
  const entry = (key, position, completed = false) => ({ key, position, completed, duration: 90 });
  const rows = [
    entry('7:BVother:21', 40), entry('guest:BVfinished:34', 90, true),
    entry('guest:123:34', 55), entry('guest:BVnearEnd:5', 89.5),
    entry('guest:ep42:33', 22), entry('guest:BVolder:22', 10)
  ];
  const data = JSON.stringify(rows);
  assert.equal(p.latestUnfinished(data).epId, 42);
  assert.equal(p.latestUnfinished(data).cid, 33);
  storage.set('biliCookie', 'DedeUserID=7; SESSDATA=x');
  assert.equal(p.latestUnfinished(data).bvid, 'BVother');
  storage.set('biliCookie', '');
  assert.equal(p.latestUnfinished('broken'), null);
  p.saveConfirmed({ cid: 29, bvid: 'BVtest', state: 'playing', epId: 0, position: 36, duration: 100,
    completed: false, preview: { title: '本机续播', cover: 'poster' } });
  const local = p.latestUnfinished(storage.get('playbackProgressV1'));
  assert.equal(local.title, '本机续播');
  assert.equal(local.cover, 'poster');
  assert.equal(local.position, 36);
  p.saveConfirmed({ cid: 29, bvid: 'BVtest', state: 'completed', epId: 0, position: 100, duration: 100, completed: true });
  assert.equal(p.latestUnfinished(storage.get('playbackProgressV1')), null);

  imports['@kit.PerformanceAnalysisKit'] = { hilog: { info() {}, error() {} } };
  const { BiliLinkParser: parser } = compile(read('utils/BiliLinkParser'));
  assert.equal(parser.searchVideo(' bv17x411w7KC ').params.bvid, 'BV17x411w7KC');
  assert.equal(parser.searchVideo('分享 https://www.bilibili.com/video/BV17x411w7KC?p=2。').params.page, 2);
  assert.equal(parser.searchVideo('https://www.bilibili.com/bangumi/play/ep123').params.epId, 123);
  assert.equal(parser.searchVideo('https://b23.tv/Abc').page, '__shortlink__');
  assert.equal(parser.searchVideo('BV 号是怎么来的'), null);
  assert.equal(parser.searchVideo('https://example.org/?v=BV17x411w7KC'), null);

  globals.BiliLinkParser = parser;
  const navigations = [];
  globals.AppNavigation = { pushUrl: async route => navigations.push(route) };
  const Search = compile('export class Search {' + method('pages/SearchPage', '  private async submitSearch()', '  async performSearch(') + '}').Search;
  const search = Object.assign(new Search(), { submitGeneration: 0, minimalMode: true, searchText: 'BV17x411w7KC',
    addToSearchHistory() {}, performSearch() { this.keywords = (this.keywords || 0) + 1; } });
  await search.submitSearch();
  assert.equal(navigations[0].params.bvid, 'BV17x411w7KC');
  search.searchText = '音乐';
  await search.submitSearch();
  search.minimalMode = false;
  search.searchText = 'BV17x411w7KC';
  await search.submitSearch();
  assert.equal(search.keywords, 2);
  search.minimalMode = true;
  search.searchText = 'https://b23.tv/Abc';
  let finish;
  globals.BiliLinkParser = { searchVideo: text => parser.searchVideo(text),
    resolveShortLinks: () => new Promise(resolve => { finish = resolve; }) };
  const DelayedSearch = compile('export class Search {' + method('pages/SearchPage', '  private async submitSearch()', '  async performSearch(') + '}').Search;
  const delayed = Object.assign(new DelayedSearch(), search);
  const pending = delayed.submitSearch();
  delayed.submitGeneration++;
  finish(navigations[0]);
  await pending;
  assert.equal(navigations.length, 1);

  globals.BiliLinkParser = parser;
  Object.assign(globals, compile(read('utils/SearchHistory')));
  globals.clearTimeout = clearTimeout;
  globals.Curve = { EaseInOut: 'EaseInOut' };
  const homeSource = read('components/MinimalHome');
  assert.match(homeSource, /if \(this\.editing \|\| this\.panelsChanging\) \{\s*Scroll\(\) \{/,
    'the search subtree must leave the component tree after the latest fade-out');
  assert.match(homeSource, /TextInput\(\{ text: this\.query/);
  assert.match(homeSource, /\.onEditChange\(\(editing: boolean\) => this\.editSearch\(editing\)\)/);
  assert.match(homeSource, /NativeGlassInput\([\s\S]*?TextInput\(\{ text: this\.query/, 'use the shared input surface');
  assert.match(homeSource, /HeaderGlassControl\(\{[^}]*controlId: 'minimal-home-submit'/, 'use the header search action');
  assert.match(homeSource, /VideoListItem\(\{[\s\S]*?onActivate: \(\) => this\.resume\(\)/, 'resume follows video-card preferences');
  for (const surface of [homeSource, read('pages/SearchPage')]) {
    assert.match(surface, /SearchHistoryPanel\(\{ words: \$(?:history|searchHistory)/);
    assert.match(surface, /SearchSuggestions\(\{/);
  }
  const homeMethods = method('components/MinimalHome', '  private editSearch(', '  private async refresh(');
  const Home = compile('export class Home {' + homeMethods + '}').Home;
  const panelCompletions = [];
  const home = Object.assign(new Home(), { searchGeneration: 0, suggestTimer: -1, visible: true, query: '',
    editing: false, panelsChanging: false, panelRevision: 0,
    getUIContext: () => ({ animateTo: (options, apply) => { apply(); panelCompletions.push(options.onFinish); } }),
    input: { stopEditing() {} }, settings: () => ({
      getSync: (key, fallback) => storage.get(key) ?? fallback,
      putSync: (key, value) => storage.set(key, value), flushSync() {}
    }) });
  storage.set('searchHistory', '["旧词"]');
  home.editSearch(true);
  assert.deepEqual(Array.from(home.history), ['旧词']);
  assert.equal(navigations.length, 1, 'focusing the home input must not navigate');
  home.editSearch(false);
  assert.equal(home.editing, false);
  assert.deepEqual(Array.from(home.history), ['旧词'], 'history must remain available while the panel fades out');
  home.editSearch(true);
  panelCompletions[0]();
  panelCompletions[1]();
  assert.equal(home.panelsChanging, true, 'interrupting a fade must keep both panels mounted for the latest animation');
  panelCompletions[2]();
  assert.equal(home.panelsChanging, false);
  await home.submit('音乐');
  assert.equal(navigations.at(-1).url, 'pages/SearchPage');
  assert.equal(navigations.at(-1).params.keyword, '音乐');
  await home.submit('BV17x411w7KC');
  assert.equal(navigations.at(-1).url, 'pages/VideoPlayerPage');
  assert.deepEqual(JSON.parse(storage.get('searchHistory')), ['BV17x411w7KC', '旧词']);

  globals.playbackCompletionAction = compile(read('utils/PlaybackEpisodeQueue')).playbackCompletionAction;
  const Player = compile('export class Player {' + method('pages/VideoPlayerPage', '  private async referenceOnCompleted()', '  /**') + '}').Player;
  const player = Object.assign(new Player(), { minimalMode: true, referencePlaybackMode: 'loop',
    pagesForCurrentVideo: () => [{}], seasonTotalEpisodeCount: () => 0, referencePortraitFeedActive: () => true,
    async referencePlayNextEpisode(wrap) { this.next = wrap; } });
  await player.referenceOnCompleted(); // single videos stop even when the normal mode is loop
  player.referencePlaybackMode = 'auto';
  player.pagesForCurrentVideo = () => [{}, {}];
  await player.referenceOnCompleted();
  assert.equal(player.next, false);
  player.isPgc_ = true;
  player.referencePlaybackMode = 'listLoop';
  await player.referenceOnCompleted();
  assert.equal(player.next, true);

  imports['../model/WatchHistoryItem'] = compile(read('model/WatchHistoryItem'));
  let body = { code: 0, data: { list: [{ aid: 123, bvid: 'BVtest', cid: 91, title: '列表项', pic: 'cover',
    duration: 90, progress: 20, owner: { name: 'UP', mid: 7 } }] } };
  let closed = 0;
  imports['@kit.NetworkKit'] = { http: { RequestMethod: { GET: 'GET' }, createHttp: () => ({
    async request(url, options) {
      assert.equal(url, 'https://api.bilibili.com/x/v2/history/toview');
      assert.equal(options.header.Cookie, 'session');
      return { responseCode: 200, result: JSON.stringify(body) };
    }, destroy() { closed++; }
  }) } };
  const api = compile(read('api/BilibiliHistoryApi')).BilibiliHistoryApi.getInstance();
  const items = await api.getWatchLater('session');
  assert.equal(items[0].title, '列表项');
  assert.equal(items[0].cid, 91);
  assert.equal(items[0].playProgress, 20);
  body = { code: 0, data: { list: null } };
  assert.equal((await api.getWatchLater('session')).length, 0);
  body = { code: -101, message: '未登录' };
  await assert.rejects(api.getWatchLater('session'));
  assert.equal(closed, 3);
  console.log('PASS minimal mode: account-scoped resume, links, search, playback completion and watch later');
}
main().catch(error => { console.error(error); process.exitCode = 1; });
