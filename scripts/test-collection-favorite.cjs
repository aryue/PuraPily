const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const ts = require(process.env.ARK_TYPESCRIPT || 'D:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const read = file => fs.readFileSync('entry/src/main/ets/' + file, 'utf8');
function compile(source, bindings) {
  const context = { exports: {}, ...bindings };
  const options = { compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 } };
  vm.runInNewContext(ts.transpileModule(source, options).outputText, context);
  return context.exports;
}

async function main() {
  const cookie = 'SESSDATA=test; DedeUserID=42; bili_jct=abcd';
  const storage = new Map([['biliCookie', cookie]]);
  const first = Array.from({ length: 20 }, (_, id) => ({ type: 11, id: id + 1 }));
  let pages = [first, [{ type: 21, id: 7 }]];
  const calls = [];
  let destroyed = 0;
  let postResponse = () => ({ code: 0 });
  const http = { RequestMethod: { GET: 'GET', POST: 'POST' }, createHttp: () => ({
    async request(url, params) {
      calls.push({ url, params });
      assert.equal(params.header.Cookie, cookie);
      if (params.method === 'POST') return { responseCode: 200, result: JSON.stringify(postResponse()) };
      const query = new URL(url).searchParams;
      assert.equal(query.get('up_mid'), '42');
      assert.equal(params.usingCache, false);
      const list = pages[Number(query.get('pn')) - 1];
      if (!list) throw new Error('offline');
      return { responseCode: 200, result: JSON.stringify({ code: 0, data: { list } }) };
    },
    destroy() { destroyed++; }
  }) };
  const api = compile(read('api/FavoritesApi.ets'), {
    AppStorage: { get: key => storage.get(key), setOrCreate: (key, val) => storage.set(key, val) },
    require: name => {
      if (name === '@kit.NetworkKit') return { http };
      if (name.endsWith('FeedbackService')) return {
        extractMidFromCookie: c => c.match(/DedeUserID=(\d+)/)?.[1] || '0',
        extractCsrfFromCookie: c => c.match(/bili_jct=([a-f0-9]+)/)?.[1] || ''
      };
      return { logError() {}, logWarn() {} };
    }
  });
  const component = read('components/SeasonFollowButton.ets');
  const methods = component.slice(component.indexOf('  aboutToAppear()'), component.indexOf('  build()'));
  const { Button } = compile('export class Button {' + methods + '}', api);
  const messages = [];
  const button = Object.assign(new Button(), { collection: true, seasonId: 7, version: 0, active: true, cookie,
    getUIContext: () => ({ getPromptAction: () => ({ showToast: ({ message }) => messages.push(message) }) }) });

  await button.load();
  assert.equal(button.label(), '已收藏');
  assert.equal(calls.length, 2, 'a folder with the same number must not match the collection');
  await button.toggle();
  assert.equal(button.label(), '收藏');
  await Promise.all([button.toggle(), button.toggle()]);
  assert.equal(button.label(), '已收藏');
  const posts = calls.filter(call => call.params.method === 'POST');
  assert.deepEqual(posts.map(call => new URL(call.url).pathname), ['/x/v3/fav/season/unfav', '/x/v3/fav/season/fav']);
  for (const { params } of posts) {
    assert.deepEqual(Object.fromEntries(new URLSearchParams(params.extraData)), { platform: 'web', season_id: '7', csrf: 'abcd' });
  }
  assert.equal(storage.get('collectionFavoriteRevision'), 2);

  pages = [first];
  await button.load();
  assert.equal(button.label(), '重试');
  pages = [first, first];
  await assert.rejects(api.getCollectionFavorited(7, cookie), /未加载完整/);
  pages = [first, []];
  await button.toggle();
  assert.equal(button.label(), '收藏');
  postResponse = () => ({ code: -111, message: '请求校验失败' });
  await button.toggle();
  assert.equal(button.label(), '收藏');
  assert.ok(messages.includes('请求校验失败'));
  assert.equal(storage.get('collectionFavoriteRevision'), 2);

  postResponse = () => { storage.set('biliCookie', 'other account'); return { code: 0 }; };
  await api.setCollectionFavorited(7, true, cookie);
  assert.equal(storage.get('collectionFavoriteRevision'), 2, 'late success must not refresh a different account');
  const count = calls.length;
  await assert.rejects(api.setCollectionFavorited(7, true, cookie), /账号/);
  await assert.rejects(api.setCollectionFavorited(7, true, ''), /登录/);
  assert.equal(calls.length, count);
  assert.equal(destroyed, calls.length);
  const player = read('pages/VideoPlayerPage.ets');
  assert.match(player, /seasonSheetContent\(\)\s*\{\s*PlayerEpisodeSheet\(\{[^}]*collectionId: this\.vd\?\.ugc_season\?\.id/);
  assert.doesNotMatch(player.slice(player.indexOf('  episodeSheetContent() {'), player.indexOf('  private seasonSheetRows()')), /collectionId:/);
  assert.match(read('components/FavoriteFollowPane.ets'), /@StorageProp\('collectionFavoriteRevision'\) @Watch\('load'\)/);
  console.log('PASS: collection identity, account-aware paging, favorite/unfavorite, retry, and list refresh');
}
main().catch(error => { console.error(error); process.exitCode = 1; });
