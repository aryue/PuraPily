const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const ts = require('D:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');

const prefix = 'entry/src/main/';
const pushes = [], messages = [], requests = [];
const modules = {
  '@kit.RemoteCommunicationKit': {},
  '@kit.ArkTS': { url: { URL } },
  '@kit.AbilityKit': { UIAbility: class {}, AbilityConstant: { LaunchReason: { CONTINUATION: 3 } } },
  '@kit.PerformanceAnalysisKit': { hilog: { info() {}, warn() {}, error() {} } },
  '@kit.ShareKit': { systemShare: { getSharedData: async want => ({ getRecords: () => want.records }) } },
  '../services/AppScaleService': { AppScaleService: { applyFromPrefsAtStartup: async () => {} } },
  '../services/AppNavigation': { AppNavigation: { pushUrl: async options => pushes.push(options) } }
};
function load(path) {
  const code = ts.transpileModule(fs.readFileSync(prefix + 'ets/' + path, 'utf8'), {
    compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS }
  }).outputText;
  const scope = { exports: {}, require: name => modules[name] || {}, AppStorage: { setOrCreate() {} } };
  vm.runInNewContext(code, scope);
  return scope.exports;
}
modules['../utils/BiliLinkParser'] = load('utils/BiliLinkParser.ets');
modules['../utils/LoginCookie'] = load('utils/LoginCookie.ets');
const EntryAbility = load('entryability/EntryAbility.ets').default;
const ability = new EntryAbility();
ability.applyOrientationLockFromPrefs = () => {};
ability.continuationToast = message => messages.push(message);
const action = 'ohos.want.action.sendData';
const video = 'https://www.bilibili.com/video/BV17x411w7KC';
const tick = () => new Promise(resolve => setImmediate(resolve));
const send = records => ability.onNewWant({ action, records }, {});

async function main() {
  const manifest = JSON.parse(fs.readFileSync(prefix + 'module.json5', 'utf8'));
  const skill = manifest.module.abilities[0].skills.find(skill => skill.actions.includes(action));
  assert.deepEqual(skill.uris.map(item => item.utd).sort(), ['general.hyperlink', 'general.plain-text']);
  assert.ok(skill.uris.every(item => item.maxFileSupported === 1));

  ability.receiveLinkWant({ action, records: [{ content: '【标题】 ' + video + '。' }] });
  assert.equal(pushes.length, 0);
  await ability.loadContentWithScale({ loadContent: (_, callback) => callback({ code: 0 }, {}) });
  await tick();
  assert.equal(pushes[0].params.bvid, 'BV17x411w7KC');

  send([{ content: 'https://other.example/?q=' + video }, { uri: 'https://live.bilibili.com/123' }]);
  await tick();
  assert.equal(pushes.at(-1).url, 'pages/LivePlayerPage');
  assert.equal(pushes.at(-1).params.roomId, 123);
  send([{ content: 'https://www.bilibili.com.evil.example/video/BV123' }]);
  await tick();
  assert.equal(messages.length, 1);
  assert.equal(pushes.length, 2);

  let destroyed = 0, finishRequest;
  modules['@kit.RemoteCommunicationKit'].rcp = { createSession: options => ({
    get: url => {
      assert.equal(options.requestConfiguration.transfer.autoRedirect, false);
      requests.push(url);
      return new Promise(resolve => { finishRequest = resolve; });
    },
    close: () => { destroyed++; }
  }) };
  const short = 'https://b23.tv/AbC123';
  send([{ content: '推荐：' + short + '！' }]);
  await tick();
  assert.equal(requests[0], short);
  finishRequest({ statusCode: 302, headers: { Location: ['//www.bilibili.com/bangumi/play/ep123'] } });
  await tick();
  assert.equal(pushes.at(-1).params.epId, 123);
  send([{ content: short }]);
  await tick();
  send([{ content: 'https://t.bilibili.com/987654321098765432' }]);
  await tick();
  finishRequest({ statusCode: 302, headers: { location: video } });
  await tick();
  assert.equal(destroyed, 2);
  assert.equal(pushes.length, 4);
  assert.equal(pushes.at(-1).params.dynIdStr, '987654321098765432');
  console.log('PASS system share receiver');
}
main().catch(error => { console.error(error); process.exitCode = 1; });
