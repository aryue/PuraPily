const fs = require('node:fs');
const vm = require('node:vm');
const assert = require('node:assert/strict');
const ts = require('D:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const src = fs.readFileSync('entry/src/main/ets/services/FollowPlayback.ets', 'utf8').replace(/^import .*;\r?\n/gm, '');
let progress, records = [], pages = [], calls = [];
const env = {exports: {}, AppStorage: {get: () => 'account'},
  getFeed: async () => ({ responseCode: 200, result: JSON.stringify({code: 0, result: {progress}}) }),
  getFavFolderResources: async (_, page) => { calls.push(page); return pages[page - 1]; },
  WatchHistoryHelper: {getInstance: () => ({setCookie() {}, queryAllHistory: async () => records})}};
vm.runInNewContext(ts.transpileModule(src, {compilerOptions: {module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020}}).outputText, env);
(async () => {
  const {followedShowTarget, followedCollectionTarget} = env.exports;
  const show = {season_id: 11, title: 'show'};
  progress = {last_ep_id: 47, last_time: 48};
  let target = await followedShowTarget(show, 'account');
  assert.equal(target.epId, 47); assert.equal(target.initialProgress, 48);
  progress = undefined;
  records = [{isPgc: true, seasonId: 11, epId: 23, playProgress: 651}];
  target = await followedShowTarget(show, 'account');
  assert.equal(target.epId, 23); assert.equal(target.initialProgress, 651);
  records = [{aid: 77, cid: 770, playProgress: 29}, {aid: 5, cid: 50, playProgress: 4}];
  pages = [{medias: [{id: 5, bvid: 'BV5'}], has_more: true},
    {medias: [{id: 77, bvid: 'BV77'}], has_more: false}];
  target = await followedCollectionTarget({id: 11}, 'account');
  assert.deepEqual(calls, [1, 2]);
  assert.equal(target.bvid, 'BV77'); assert.equal(target.cid, 770); assert.equal(target.initialProgress, 29);
  records = []; calls = [];
  target = await followedCollectionTarget({id: 11}, 'account');
  assert.equal(target.bvid, 'BV5'); assert.equal(target.initialProgress, 0); assert.deepEqual(calls, [1]);
  console.log('PASS follow playback: episode identity and seconds, history fallback, later collection page, unwatched entry');
})().catch(e => { console.error(e); process.exitCode = 1; });
