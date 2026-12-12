const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const ts = require(process.env.ARK_TYPESCRIPT ||
  'D:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');

const source = fs.readFileSync('entry/src/main/ets/pages/VideoPlayerPage.ets', 'utf8');
function between(start, end) {
  const from = source.indexOf(start);
  const to = source.indexOf(end, from);
  assert.ok(from >= 0 && to > from);
  return source.slice(from, to);
}

const context = { exports: {}, logInfo() {}, logWarn() {}, logError() {} };
function load(code) {
  vm.runInNewContext(ts.transpileModule(code, {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
  }).outputText, context);
}
load('export class Page {' + between('  private applyCommentPage(', '  // ⭐ 切换评论排序') + '}');
const { Page } = context.exports;
const windows = [];
context.ObservableComment = { from: value => value };
context.require = () => ({ getCommentThreadWindow(...args) { const pending = deferred(); windows.push({ args, ...pending }); return pending.promise; } });
load(fs.readFileSync('entry/src/main/ets/services/PlaybackComments.ets', 'utf8'));
const { PlaybackComments } = context.exports;

function deferred() {
  let resolve;
  const promise = new Promise(done => { resolve = done; });
  return { promise, resolve };
}

async function main() {
  const page = new Page();
  const requests = [];
  const data = [];
  const threads = [], hints = [];
  const service = new PlaybackComments();
  service.fetch = (aid, cursor, sort) => {
    const pending = deferred();
    requests.push({ aid, cursor, sort, ...pending });
    return pending.promise;
  };
  Object.assign(page, {
    playbackComments_: service, referenceAlive: true, referenceSwitchGeneration: 1, vd: { aid: 33 },
    commentCursor: 12, commentSort: 2, hm: true, ldc: false, isLoadingMore: false, commentRootId_: 4,
    commentDataSource: {
      setComments: rows => { data.splice(0, data.length, ...rows); },
      appendComments: rows => data.push(...rows)
    },
    openCommentThread(...args) { threads.push(args); },
    getUIContext() { return { getPromptAction() { return { showToast({ message }) { hints.push(message); } }; } }; }
  });
  const previous = page.loadMC();
  assert.equal(page.isLoadingMore, true);
  page.commentSort = 1;
  page.commentCursor = 0;
  const reload = page.loadC(33);
  assert.equal(page.isLoadingMore, false, 'reload supersedes the pagination spinner');
  assert.deepEqual(requests.map(({ aid, cursor, sort }) => [aid, cursor, sort]), [[33, 12, 2], [33, 0, 1]]);
  requests[1].resolve({ comments: [101], nextCursor: 22, isEnd: false });
  await reload;
  assert.equal(windows.length, 0, 'ordinary reloading must not search a notification');
  assert.deepEqual(data, [101]);
  requests[0].resolve({ comments: [55], nextCursor: 40, isEnd: true });
  await previous;
  assert.deepEqual(data, [101], 'late pagination cannot append rows from the preceding sort');
  assert.equal(page.commentCursor, 22);
  assert.equal(page.hm, true);

  const next = page.loadMC();
  requests[2].resolve({ comments: [102], nextCursor: 30, isEnd: true });
  await next;
  assert.deepEqual(data, [101, 102]);
  assert.equal(page.commentCursor, 30);
  assert.equal(page.hm, false);
  assert.equal(page.isLoadingMore, false);

  const tabHandler = /\.onChange\(\(index: number\) => \{\s*(this\.at = index;[\s\S]*?)\n\s*\}\)/.exec(source);
  assert.ok(tabHandler, 'player detail tab change handler');
  const changeTab = new Function('index', 'logInfo', tabHandler[1]);
  for (const minimalMode of [true, false]) {
    for (const comments of [[103], []]) {
      const before = requests.length;
      data.length = 0;
      Object.assign(page, { minimalMode, at: 0, commentRootId_: 0, referenceFeedComments: false,
        pendingCommentAid: 0, commentCursor: 0, hm: true });
      page.commentDataSource.totalCount = () => data.length;
      const preload = page.loadC(33);
      assert.equal(requests.length, before + 1, 'first page starts on the introduction tab');
      changeTab.call(page, 1, context.logInfo);
      assert.equal(requests.length, before + 1, 'switching during preload reuses the request');
      requests[before].resolve({ comments, nextCursor: 0, isEnd: true });
      await preload;
      changeTab.call(page, 0, context.logInfo);
      changeTab.call(page, 1, context.logInfo);
      assert.equal(requests.length, before + 1, 'a completed first page, including an empty one, is reused');
      assert.deepEqual(data, comments);
    }
  }
  const tick = () => new Promise(resolve => setImmediate(resolve));
  const beginNotice = (target, generation = 1) => {
    Object.assign(page, { at: 1, commentSort: 2, commentRootId_: 401, commentSecondaryId_: target,
      commentCursor: 0, commentEntryGeneration_: generation, referenceSwitchGeneration: generation });
    data.length = 0;
    return page.loadC(33);
  };
  const normal = () => requests.at(-1).resolve({ comments: [{ rpid: 902 }], nextCursor: 7, isEnd: false });
  const windowData = { root: { rpid: 401, oid: 33, type: 1, replies: [{ root: 401, rpid: 999 }] },
    cursor: { next: 11, is_end: false } };
  const child = beginNotice(999);
  assert.deepEqual(windows.at(-1).args, ['33', 1, 401, 'rpid', 999]);
  windows.at(-1).resolve(windowData); await tick();
  assert.deepEqual(threads, [[windowData.root, 999, windowData]], 'exact child, reuse the window before first page arrives');
  normal(); await child;
  assert.deepEqual(data.map(row => row.rpid), [401, 902]);
  assert.equal(page.commentSort, 2); assert.equal(page.commentCursor, 7);
  assert.equal(page.noticeRoot_, 401);
  const root = beginNotice(0);
  windows.at(-1).resolve(windowData); await tick(); normal(); await root;
  assert.equal(threads.length, 1, 'root-only notification stays in the main list');
  assert.equal(data[0].rpid, 401);
  page.commentCursor = 0;
  const reloadNotice = page.loadC(33); normal(); await reloadNotice;
  assert.equal(windows.length, 2, 'entry target consumed once, not after a refresh');
  assert.equal(page.noticeRoot_, 0);
  for (const wrong of [null, { root: { rpid: 401, oid: 44 } }, { root: { rpid: 402, oid: 33 } }]) {
    const missing = beginNotice(999);
    windows.at(-1).resolve(wrong); await tick(); normal(); await missing;
    assert.equal(threads.length, 1); assert.equal(data[0].rpid, 902);
    assert.equal(hints.at(-1), '暂时无法定位这条评论');
  }
  const fallback = beginNotice(999);
  windows.at(-1).resolve(null); await tick();
  requests.at(-1).resolve({ comments: [windowData.root], nextCursor: 9, isEnd: false });
  await fallback;
  assert.equal(threads.length, 2); assert.equal(threads.at(-1)[1], 999);
  const stale = beginNotice(999);
  page.referenceSwitchGeneration++;
  windows.at(-1).resolve(windowData); await stale;
  assert.equal(threads.length, 2); assert.equal(data.length, 0, 'late notification window cannot overwrite the new video');
  console.log('PASS: intro-tab preload and reuse in both modes, stale pagination isolation, target lookup and cursor commits');
}

main().catch(error => { console.error(error); process.exitCode = 1; });
