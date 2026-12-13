// Exercises the actual ArkTS service/page logic with no network, SDK process or real cached media.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const ts = require(process.env.ARK_TYPESCRIPT ||
  'D:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const read = file => fs.readFileSync(path.join(__dirname, '../entry/src/main/ets', file), 'utf8');
function compile(source, modules = {}, globals = {}) {
  const exports = {};
  const js = ts.transpileModule(source, {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
  }).outputText;
  vm.runInNewContext(js, { exports, setTimeout, clearTimeout, require: name => modules[name] ?? {}, ...globals });
  return exports;
}
const model = compile(read('model/OfflineCacheItem.ts'));
const quality = compile(read('utils/QualityCatalog.ets'));
const logger = { logWarn() {}, logError() {}, logInfo() {}, errMsg: String };
const imports = { '../model/OfflineCacheItem': model, '../utils/QualityCatalog': quality,
  './QualityCatalog': quality, '../utils/Logger': logger };
const view = compile(read('utils/OfflineCachePresentation.ets'), imports);
const tick = () => new Promise(resolve => setImmediate(resolve));
function deferred() {
  let resolve;
  const promise = new Promise(done => { resolve = done; });
  return { resolve, promise };
}
const context = { filesDir: 'files', abilityInfo: { name: 'EntryAbility', bundleName: 'test' } };
const dir = cid => 'files/offline/BVtest_' + cid;
function item(cid) {
  return { bvid: 'BVtest', cid, videoPath: dir(cid) + '/video.m4s', audioPath: '', title: '第' + cid + '集',
    quality: 80, qualityLabel: '80P', totalBytes: 4, downloadedBytes: 2, createTime: 10, status: 'paused' };
}
function fixture(globals = {}) {
  const files = new Map();
  const list = dir => [...new Set([...files.keys()].filter(s => s.startsWith(dir + '/'))
    .map(s => s.slice(dir.length + 1).split('/')[0]))];
  const fileIo = {
    OpenMode: { CREATE: 1, READ_WRITE: 2, TRUNC: 4 },
    accessSync: p => files.has(p) || !!list(p).length, mkdirSync() {}, rmdirSync() {},
    listFileSync: list, statSync: p => ({ size: files.get(p).length }), readTextSync: p => files.get(p).toString(),
    openSync(p, flags) {
      if ((flags & 4) || !files.has(p)) files.set(p, Buffer.alloc(0));
      return { fd: p };
    },
    writeSync(p, chunk, { offset = 0 } = {}) {
      const bytes = Buffer.from(chunk), old = files.get(p);
      files.set(p, Buffer.concat([old.subarray(0, offset), bytes, old.subarray(offset + bytes.length)]));
      return bytes.length;
    },
    closeSync() {}, unlinkSync: p => files.delete(p),
    renameSync(a, b) { files.set(b, files.get(a)); files.delete(a); },
    truncateSync(p, size) { files.set(p, files.get(p).subarray(0, size)); }
  };
  const timeouts = [], calls = [], responses = [], starts = [], stops = [], notices = [], listeners = new Set();
  const api = { async getVideoPlayUrl() { return { url: 'video', actualQn: 80 }; } };
  const http = {
    RequestMethod: { GET: 'GET' }, HttpDataType: { ARRAY_BUFFER: 'array' }, ResponseCode: { OK: 200 },
    createHttp() {
      const handlers = {};
      return { on(type, fn) { handlers[type] = fn; }, destroy() {},
        async requestInStream(url, options) {
          timeouts.push(options.readTimeout);
          calls.push([url, options.header.Range]);
          const { status, body, range, length, gate, lateHeaders, interrupt } = responses.shift();
          const headers = { 'content-length': String(length ?? body.length) };
          if (range) headers['content-range'] = range;
          if (!lateHeaders) handlers.headersReceive(headers);
          for (let n = 0; n < body.length; n++) {
            handlers.dataReceive(Uint8Array.from(Buffer.from(body[n])).buffer);
            if (lateHeaders && n === 0) handlers.headersReceive(headers);
          }
          if (interrupt) throw new Error('temporary network error');
          if (gate) await gate.promise;
          return status;
        } };
    }
  };
  const manager = {
    ContinuousTaskRequest: class {}, BackgroundTaskMode: { MODE_DATA_TRANSFER: 1, MODE_AUDIO_PLAYBACK: 2 },
    BackgroundTaskSubmode: { SUBMODE_LIVE_VIEW_NOTIFICATION: 3, SUBMODE_NORMAL_NOTIFICATION: 2 },
    ContinuousTaskCancelReason: { USER_CANCEL: 1, USER_CANCEL_REMOVE_NOTIFICATION: 3 },
    on(_, listener) { listeners.add(listener); }, off(_, listener) { listeners.delete(listener); },
    async startBackgroundRunning(_, request) {
      starts.push(request);
      return { continuousTaskId: starts.length + 10, notificationId: starts.length + 20 };
    },
    async stopBackgroundRunning(_, id) { stops.push(id); }
  };
  const wantAgent = { OperationType: {}, WantAgentFlags: {}, async getWantAgent() { return {}; } };
  const notificationManager = { SlotType: { LIVE_VIEW: 1 }, ContentType: { NOTIFICATION_CONTENT_SYSTEM_LIVE_VIEW: 2 },
    async publish(request) { notices.push(request); } };
  const background = compile(read('services/OfflineTransfer.ets'), {
    ...imports, '@kit.AbilityKit': { wantAgent }, '@kit.NotificationKit': { notificationManager },
    '@kit.BackgroundTasksKit': { backgroundTaskManager: manager }
  });
  const { LiveViewHelper } = compile(read('services/LiveViewHelper.ets'), {
    ...imports, '@ohos.resourceschedule.backgroundTaskManager': { default: manager }
  });
  const { OfflineCacheService } = compile(read('services/OfflineCacheService.ets'), {
    ...imports, './OfflineTransfer': background, '../api/BilibiliApi': api,
    '@kit.CoreFileKit': { fileIo }, '@kit.NetworkKit': { http }
  }, globals);
  const svc = new OfflineCacheService();
  svc.init(context);
  const seed = (entry, data = 'AB') => {
    files.set(entry.videoPath, Buffer.from(data));
    files.set(dir(entry.cid) + '/entry.json', Buffer.from(JSON.stringify(entry)));
    return entry;
  };
  return { api, svc, manager, seed, timeouts, calls, files, starts, stops, notices, responses, listeners, LiveViewHelper };
}

async function media() {
  for (const [status, body, range, ok, lateHeaders] of [
    [206, 'CD', 'bytes 2-3/4', true], [200, 'ABCD', undefined, true],
    [206, 'CD', 'bytes 2-3/4', true, true], [200, 'ABCD', undefined, true, true],
    [206, 'CD', undefined, false], [206, 'CD', 'bytes 1-2/3', false],
    [206, 'C', 'bytes 2-2/4', false], [403, 'Forbidden', undefined, false], [416, 'error', 'bytes */4', false]
  ]) {
    const f = fixture(), entry = f.seed(item(1));
    f.responses.push({ status, body, range, lateHeaders });
    assert.equal(await f.svc.download(entry, () => {}), ok, String(status) + ' ' + range);
    assert.deepEqual(f.calls, [['video', 'bytes=2-']]);
    assert.deepEqual(f.timeouts, [0], 'NetworkKit readTimeout is global, not an idle timeout');
    assert.equal(f.files.get(entry.videoPath).toString(), ok ? 'ABCD' : 'AB');
    assert(!f.files.has(entry.videoPath + '.partial'));
    await tick();
    assert.deepEqual(f.stops, [11]);
  }
  const paused = fixture(), prefix = paused.seed(item(1));
  paused.responses.push({ status: 206, body: 'C', range: 'bytes 2-3/4', length: 2, interrupt: true });
  assert.equal(await paused.svc.download(prefix, () => {}), false);
  assert.equal(paused.files.get(prefix.videoPath).toString(), 'ABC', 'keep trusted media after interruption');
  const fresh = fixture(), initial = fresh.seed({ ...item(1), downloadedBytes: 0 }, '');
  const lateTotals = [];
  fresh.responses.push({ status: 200, body: 'ABCD', lateHeaders: true });
  assert(await fresh.svc.download(initial, (_, total) => lateTotals.push(total)));
  assert.equal(fresh.files.get(initial.videoPath).toString(), 'ABCD');
  assert.equal(lateTotals[1], 4);
  const f = fixture(), entry = f.seed(item(1));
  f.api.getVideoPlayUrl = async () => ({ url: 'video', audioUrl: 'audio', actualQn: 80 });
  f.responses.push({ status: 206, body: 'CD', range: 'bytes 2-3/4' }, { status: 200, body: 'xyz' });
  const totals = [];
  assert(await f.svc.download(entry, (_, total) => totals.push(total)));
  assert.equal(entry.totalBytes, 7);
  assert.equal(Math.max(...totals), 7);
  assert.equal(entry.qualityLabel, '1080P');
  assert(f.svc.playable(entry));
  f.files.delete(entry.audioPath);
  assert(!f.svc.playable(entry));
  await tick();
  assert.equal(f.starts.length, 1, 'same background task across video/audio');
  assert.deepEqual(f.stops, [11]);
}

async function background() {
  const f = fixture(), urls = [deferred(), deferred(), deferred()];
  let i = 0;
  f.api.getVideoPlayUrl = () => urls[i++].promise;
  const first = f.svc.download(f.seed(item(1)), () => {});
  const second = f.svc.download(f.seed(item(2)), () => {});
  await tick();
  assert.equal(f.starts.length, 1);
  assert.equal(f.starts[0].backgroundTaskModes[0], 1);
  assert.equal(f.starts[0].backgroundTaskSubmodes[0], 3);
  assert.equal(f.notices[0].id, 21);
  assert.equal(f.notices[0].template.data.progressValue, 50);
  f.LiveViewHelper.context_ = context;
  await f.LiveViewHelper.startBackgroundTask_({});
  assert.equal(f.starts[1].backgroundTaskModes[0], 2);
  f.LiveViewHelper.end();
  assert.deepEqual(f.stops, [12], 'stop playback only');
  f.svc.removeCache('BVtest', 1);
  const third = f.svc.download(f.seed(item(1)), () => {});
  urls[0].resolve({ url: 'stale' });
  assert.equal(await first, false);
  assert(f.svc.isDownloading('BVtest', 1));
  assert.equal(f.calls.length, 0);
  for (const notify of f.listeners) notify({ id: 12, reason: 1 });
  assert(f.svc.isDownloading('BVtest', 2));
  f.svc.pause('BVtest', 1);
  assert.deepEqual(f.stops, [12], 'another part is still active');
  f.svc.removeCache('BVtest', 2);
  await tick();
  assert.deepEqual(f.stops, [12, 11]);
  urls.slice(1).forEach(u => u.resolve({ url: 'stale' }));
  await Promise.all([second, third]);
  assert.equal(f.svc.getCachedItem('BVtest', 1).status, 'paused');
  assert.equal(f.svc.getCachedItem('BVtest', 2), null);
  assert.equal(f.listeners.size, 0);
}

async function lateGrant() {
  const f = fixture(), grant = deferred(), url = deferred();
  f.manager.startBackgroundRunning = () => grant.promise;
  f.api.getVideoPlayUrl = () => url.promise;
  const playing = f.svc.download(f.seed(item(1)), () => {});
  await tick();
  f.svc.onAbilityDestroy();
  grant.resolve({ continuousTaskId: 53, notificationId: 61 });
  await tick();
  assert.deepEqual(f.stops, [53]);
  assert.equal(f.notices.length, 0);
  url.resolve(null);
  await playing;
  const g = fixture();
  g.manager.startBackgroundRunning = async () => { throw Error('denied'); };
  g.responses.push({ status: 200, body: 'full' });
  assert(await g.svc.download(g.seed(item(3)), () => {}), 'denial must not break foreground downloads');
}

async function idleWatchdog() {
  let now = 10000, timer, scheduled;
  const f = fixture({
    Date: { now: () => now },
    setTimeout(fn, duration) { timer = fn; scheduled = duration; return 1; }, clearTimeout() { timer = null; }
  });
  const gate = deferred();
  f.responses.push({ status: 206, body: 'C', range: 'bytes 2-3/4', length: 2, gate });
  const entry = f.seed(item(1));
  const job = f.svc.download(entry, () => {});
  await tick();
  assert.equal(scheduled, 60000);
  now += 60000;
  timer();
  assert.equal(await job, false);
  await tick();
  assert.equal(timer, null);
  assert.equal(f.svc.isDownloading('BVtest', 1), false);
  assert.equal(f.files.get(entry.videoPath).toString(), 'ABC');
  assert.deepEqual(f.stops, [11]);
  gate.resolve();
  await tick();
  assert.equal(f.svc.getCachedItem('BVtest', 1).status, 'failed');
}

async function page() {
  const source = read('pages/OfflineCachePage.ets').replace(/\r\n/g, '\n');
  const row = source.slice(source.indexOf('class OfflineRow {'), source.indexOf('@Component'));
  const methods = source.slice(source.indexOf('  private refresh():'), source.indexOf('  @Builder\n  swipeDelete('));
  const { Page } = compile(row + '\nexport class Page {\n' + methods + '\n}', {}, { ...model, ...view, ...logger });
  const f = fixture(), screen = new Page(), dialog = deferred();
  const a = f.seed({ ...item(1), status: 'completed', downloadedBytes: 4 }, 'abcd');
  const b = f.seed(item(2));
  assert.equal(view.offlineQuality(a), '1080P');
  assert.equal(view.offlineResume(77, 80), 0);
  assert.equal(view.offlineResume(12, 80), 12);
  Object.assign(screen, { svc: f.svc, all: [], selected: new Set(), query: '', alive: true, display: new Map(),
    toast() {}, getUIContext() { return { getPromptAction() { return { showDialog: () => dialog.promise }; } }; } });
  screen.refresh();
  const completed = screen.completed[0];
  screen.savePosition(completed, 13, 80);
  assert.equal(screen.display.get('BVtest_1').position, 13);
  screen.activate(completed, false);
  assert.equal(screen.resumeAt, 13);
  screen.current = null;
  screen.activate(completed, true);
  assert.equal(screen.resumeAt, 0);
  screen.current = null;
  screen.editing = true;
  screen.selectAll();
  assert.equal(screen.selected.size, 2);
  screen.query = b.title;
  screen.filter();
  assert.deepEqual([...screen.selected], ['BVtest_2']);
  screen.activate(screen.pending[0], false);
  assert.equal(screen.selected.size, 0);
  assert.equal(screen.current, null);
  screen.selectAll();
  const deleting = screen.confirmDelete(screen.chosen());
  screen.selected = new Set(['BVtest_1']);
  f.seed({ ...b, createTime: 15 });
  dialog.resolve({ index: 1 });
  await deleting;
  assert(f.svc.getCachedItem(a.bvid, 1));
  assert.equal(f.svc.getCachedItem(b.bvid, 2).createTime, 15, 'same-key replacement must survive');
}

(async () => {
  await media();
  await background();
  await lateGrant();
  await idleWatchdog();
  await page();
  console.log('offline tracks, range validation, management and isolated background ownership: OK');
})().catch(error => { console.error(error); process.exitCode = 1; });
