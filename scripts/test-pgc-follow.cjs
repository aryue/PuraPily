const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const ts = require(process.env.ARK_TYPESCRIPT || 'D:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const read = file => fs.readFileSync('entry/src/main/ets/' + file, 'utf8').replace(/\r\n/g, '\n');
const options = { compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 } };
function compile(source, globals) {
  const context = { exports: {}, ...globals };
  vm.runInNewContext(ts.transpileModule(source, options).outputText, context);
  return context.exports;
}

async function main() {
  const cookie = 'SESSDATA=test-session; bili_jct=csrf-value';
  const storage = new Map([['biliCookie', cookie]]);
  const posts = [];
  let readStatus = { login: 1, follow: 1, follow_status: 2 };
  let response = { code: 0 };
  let destroyed = 0;
  const http = { RequestMethod: { POST: 'POST' }, createHttp: () => ({
    async request(url, params) {
      posts.push({ url, params });
      return { responseCode: 200, result: JSON.stringify(response) };
    },
    destroy() { destroyed++; }
  }) };
  const api = compile(read('api/DynamicFollowApi.ets'), {
    AppStorage: { get: key => storage.get(key), setOrCreate: (key, val) => storage.set(key, val) },
    require: name => {
      if (name === '@kit.NetworkKit') return { http };
      if (name.endsWith('FeedHttp')) return { getFeed: async (url, headers) => {
        assert.ok(url.endsWith('season/user/status?season_id=91'));
        assert.equal(headers.Cookie, cookie);
        return { responseCode: 200, result: JSON.stringify({ code: 0, result: readStatus }) };
      } };
      if (name.endsWith('FeedbackService')) return { extractCsrfFromCookie: c => /bili_jct=([^;]+)/.exec(c)?.[1] || '' };
      return {};
    }
  });
  assert.equal(await api.getSeasonFollowed(91, cookie), true);
  readStatus.follow = 0;
  assert.equal(await api.getSeasonFollowed(91, cookie), false, 'follow_status is a watch category');
  readStatus.login = 0;
  await assert.rejects(api.getSeasonFollowed(91, cookie), /登录/);
  for (const follow of [true, false]) {
    await api.setSeasonFollowed(91, follow, cookie);
    const { url, params } = posts.at(-1);
    assert.ok(url.endsWith(follow ? 'follow/add' : 'follow/del'));
    assert.equal(params.method, 'POST');
    assert.equal(params.header.Cookie, cookie);
    assert.equal(params.extraData, 'season_id=91&csrf=csrf-value');
  }
  await assert.rejects(api.setSeasonFollowed(91, true, ''), /登录/);
  await assert.rejects(api.setSeasonFollowed(0, true, cookie), /作品/);
  assert.equal(posts.length, 2);
  response = { code: -111, message: '请求校验失败' };
  await assert.rejects(api.setSeasonFollowed(91, true, cookie), /校验/);
  assert.equal(storage.get('pgcFollowRevision'), 2, 'the list refreshes only on success');
  assert.equal(destroyed, 3);

  const component = read('components/SeasonFollowButton.ets');
  const methods = component.slice(component.indexOf('  aboutToAppear()'), component.indexOf('  build()'));
  let serverFollowing = false;
  let resolveWrite;
  let writes = 0;
  const { Button } = compile('export class Button {\n' + methods + '\n}', {
    getSeasonFollowed: async () => serverFollowing,
    setSeasonFollowed: () => { writes++; return new Promise(resolve => { resolveWrite = resolve; }); }
  });
  const button = Object.assign(new Button(), { active: true, version: 0, type: 4, seasonId: 91, cookie,
    getUIContext: () => ({ getPromptAction: () => ({ showToast() {} }) }) });
  await button.load();
  assert.equal(button.label(), '追番');
  const adding = button.toggle();
  await button.toggle();
  assert.equal(writes, 1);
  assert.equal(button.followed, false, 'wait for server acknowledgement');
  resolveWrite();
  await adding;
  assert.equal(button.label(), '已追番');
  const removing = button.toggle();
  button.seasonId = 92;
  button.type = 2;
  serverFollowing = true;
  await button.load();
  resolveWrite();
  await removing;
  assert.equal(button.label(), '已追剧', 'the old season cannot overwrite the new one');
  button.cookie = '';
  await button.load();
  await button.toggle();
  assert.equal(writes, 2, 'guest taps never send a mutation');
  console.log('PASS: authenticated season follow/unfollow, server failures, duplicate taps and identity changes');
}
main().catch(error => { console.error(error); process.exitCode = 1; });
