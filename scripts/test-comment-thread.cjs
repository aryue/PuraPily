const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const panel = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/components/CommentThreadPanel.ets'), 'utf8').replace(/\r\n/g, '\n');
const player = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/pages/VideoPlayerPage.ets'), 'utf8').replace(/\r\n/g, '\n');
const AsyncFunction = Object.getPrototypeOf(async function () {}).constructor;
const ts = require('D:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const vm = require('node:vm');
const sortModule = { exports: {} };
vm.runInNewContext(ts.transpileModule(fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/utils/CommentReplySort.ets'), 'utf8'),
  { compilerOptions: { module: ts.ModuleKind.CommonJS } }).outputText, sortModule);
const { sortCommentReplies } = sortModule.exports;
const body = panel.match(/private async loadReplies\([^\n]+\{([\s\S]*?)\n  \}\n\n  build/)[1]
  .replace(/: ObservableComment\[\]/g, '')
  .replace(/: ObservableComment/g, '')
  .replace(/new Set<number>/g, 'new Set');

function state(fetch) {
  const load = new AsyncFunction('getCommentThreadWindow', 'ObservableComment', 'sortCommentReplies', 'logWarn', 'direction', body);
  return {
    alive: true, requestVersion: 0, ready: false, replies: [], total: 0,
    loading: false, failed: false, nextFloor: 0, previousFloor: 0, sortByHeat: false, targetRpid: 0, initialIndex: 0,
    comment: { rpid: 1, oid: 2, rcount: 41 }, videoDetail: null,
    loadReplies(direction) { return load.call(this, fetch, { from: value => value }, sortCommentReplies, () => {}, direction); },
  };
}
const rows = (start, length, total = 41) => ({
  totalCount: total, replies: Array.from({ length }, (_, i) => ({ rpid: start + i, root: 1 })),
});
const replyWindow = (page, prev = 0, next = 0) => ({
  root: { rpid: 1, rcount: page.totalCount, replies: page.replies },
  cursor: { prev, next, is_begin: !prev, is_end: !next },
});
const deferred = () => {
  let resolve;
  const promise = new Promise(done => { resolve = done; });
  return { promise, resolve };
};

(async () => {
  const queue = [replyWindow(rows(20, 20), 18, 42), { replies: rows(40, 2).replies,
    cursor: { prev: 39, next: 0, is_end: true } }, replyWindow(rows(1, 20), 0, 21)];
  const anchor = state(async () => assert.fail('the initial target must not fetch twice'));
  anchor.targetRpid = 25;
  anchor.initialWindow = queue[0];
  await anchor.loadReplies('rpid');
  assert.equal(anchor.replies[anchor.initialIndex - 3].rpid, 25, 'target index includes header rows');
  const pages = [];
  const thread = state(async (...args) => { pages.push(args); return queue.shift(); });
  thread.oidStr = '1002003004005006123';
  thread.comment.type = 17;
  thread.targetRpid = 35;
  await thread.loadReplies('rpid');
  assert.equal(thread.initialIndex, 3 + 15);
  await thread.loadReplies('next');
  await thread.loadReplies('prev');
  await thread.loadReplies('next');
  assert.deepEqual(pages, [
    ['1002003004005006123', 17, 1, 'rpid', 35], ['1002003004005006123', 17, 1, 'next', 42],
    ['1002003004005006123', 17, 1, 'prev', 18],
  ]);
  assert.equal(thread.replies.length, 41);
  assert.equal(thread.previousFloor, 0);
  assert.equal(thread.nextFloor, 0);
  const mismatched = state(async () => ({ replies: [{ rpid: 8, root: 999 }], cursor: { next: 0, is_end: true } }));
  await mismatched.loadReplies('rpid');
  assert.equal(mismatched.failed, true);
  assert.equal(mismatched.replies.length, 0);

  const pendingOldVideo = deferred();
  const changing = state(() => pendingOldVideo.promise);
  const oldVideoLoad = changing.loadReplies('rpid');
  changing.comment = { rpid: 1, oid: 999, rcount: 0 };
  pendingOldVideo.resolve(replyWindow(rows(50, 2, 2)));
  await oldVideoLoad;
  assert.equal(changing.loading, false);
  assert.equal(changing.replies.length, 0, 'a late page must match both aid and root comment');

  const inlinePending = deferred();
  const inlineCalls = [];
  const inlineModule = { exports: {}, require: name => name === '../api/BilibiliApi' ? {
    async getCommentReplies(aid, root, page, size) {
      inlineCalls.push([aid, root, page, size]);
      if (page === 1) return rows(1, 20).replies;
      if (page === 2) return rows(20, 20).replies;
      return inlinePending.promise;
    }
  } : {} };
  const service = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/services/PlaybackComments.ets'), 'utf8');
  vm.runInNewContext(ts.transpileModule(service, {
    compilerOptions: { module: ts.ModuleKind.CommonJS }
  }).outputText, inlineModule);
  const comments = new inlineModule.exports.PlaybackComments();
  const row = {
    rpid: 6, rcount: 50, replies: [],
    updateReplies(replies) { this.replies = Array.from(replies, reply => ({ rpid: reply.rpid, toCommentItem: () => reply })); }
  };
  assert.equal(await comments.loadInlineReplies(7, row, true, () => true), true);
  assert.equal(await comments.loadInlineReplies(7, row, false, () => true), true);
  assert.equal(row.replies.length, 39, 'overlapping pages do not duplicate a reply');
  let current = true;
  const inlineLoad = comments.loadInlineReplies(7, row, false, () => current);
  assert.equal(await comments.loadInlineReplies(7, row, false, () => true), false, 'the same row cannot paginate twice');
  current = false;
  inlinePending.resolve(rows(40, 10).replies);
  assert.equal(await inlineLoad, false);
  assert.equal(row.replies.length, 39);
  assert.equal(row.replyPage, 2);
  assert.equal(row.loadingReplies, false);
  assert.deepEqual(inlineCalls, [[7, 6, 1, 20], [7, 6, 2, 20], [7, 6, 3, 20]]);

  const retries = [null, replyWindow(rows(1, 2, 2))];
  const retry = state(async () => retries.shift());
  await retry.loadReplies('rpid');
  assert.equal(retry.failed, true);
  assert.equal(retry.ready, false);
  await retry.loadReplies('rpid');
  assert.equal(retry.failed, false);
  assert.equal(retry.replies.length, 2);

  const sortingResponse = deferred();
  const sorting = state(() => sortingResponse.promise);
  const loadingSort = sorting.loadReplies('rpid');
  sorting.sortByHeat = true; // User switches while the chronological page is pending.
  sortingResponse.resolve(replyWindow({ totalCount: 4, replies: [
    { rpid: 1, root: 1, ctime: 10, like: 1 }, { rpid: 2, root: 1, ctime: 20, like: 50 }, { rpid: 3, root: 1, ctime: 30, like: 10 },
  ] }, 0, 5));
  await loadingSort;
  assert.deepEqual(sorting.replies.map(reply => reply.rpid), [2, 3, 1]);
  sorting.replies = sortCommentReplies(sorting.replies, false);
  assert.deepEqual(sorting.replies.map(reply => reply.rpid), [1, 2, 3]);
  assert.equal(sorting.nextFloor, 5, 'local sort must not reset the API floor cursor');

  const oldRequest = deferred();
  let requests = 0;
  const refreshed = state(() => ++requests === 1 ? oldRequest.promise : Promise.resolve(replyWindow(rows(100, 1, 1))));
  const old = refreshed.loadReplies('rpid');
  await refreshed.loadReplies('next'); // Loading guard must not start a second page.
  assert.equal(requests, 1);
  await refreshed.loadReplies('rpid');
  oldRequest.resolve(replyWindow(rows(1, 20)));
  await old;
  assert.deepEqual(refreshed.replies.map(reply => reply.rpid), [100]);

  const pending = deferred();
  const closed = state(() => pending.promise);
  const work = closed.loadReplies('rpid');
  closed.alive = false;
  closed.requestVersion++;
  pending.resolve(replyWindow(rows(1, 20)));
  await work;
  assert.equal(closed.replies.length, 0);

  const closeBody = player.match(/private closeCommentThread\(\): void \{([\s\S]*?)\n  \}/)[1];
  const closeThread = new Function('Curve', closeBody);
  for (const signature of ['onBackPress\\(\\): boolean', 'goBack\\(\\)', 'private onOverlayBack_\\(\\): void']) {
    const method = player.match(new RegExp(`${signature} \\{([\\s\\S]*?)\\n  \\}`))[1]
      .replace(/const now: number/g, 'const now');
    const context = {
      commentThread: { rpid: 1 }, referenceFeedComments: true, fs: true,
      closePlaybackOptionPanel() { return false; },
      closeCommentThread() { closeThread.call(this, { EaseOut: 'easeOut' }); },
      getUIContext() { return { animateTo(options, update) { assert.equal(options.duration, 280); update(); } }; },
      release() { throw new Error('Must keep video playing'); },
      toggleFS() { throw new Error('Must keep player layout'); },
      goBack() { throw new Error('Must keep current page'); },
    };
    new Function(method).call(context);
    assert.equal(context.commentThread, null);
    assert.equal(context.referenceFeedComments, true);
    assert.equal(context.fs, true);
  }
  console.log('Comment thread: paging, deduplication, retry, refresh races, dismissal and three back paths passed.');
})().catch(error => { console.error(error); process.exitCode = 1; });
