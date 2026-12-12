const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const ts = require('D:/Program Files/Huawei/DevEco Studio/tools/hvigor/hvigor/node_modules/typescript');
const read = file => fs.readFileSync(path.join(__dirname, '../entry/src/main/ets', file), 'utf8').replace(/\r\n/g, '\n');
const compile = s => ts.transpileModule(s, {
  compilerOptions: { target: ts.ScriptTarget.ES2021, module: ts.ModuleKind.CommonJS },
}).outputText;
const service = compile(read('services/UpdateChecker.ets'));
const about = read('pages/AboutPage.ets');
const profile = read('pages/ProfilePage.ets');
const settle = () => new Promise(resolve => setImmediate(resolve));

function harness(installed = '2.7.0', cache = new Map()) {
  const app = new Map();
  const requests = [];
  const pref = {
    getSync: (key, fallback) => cache.get(key) ?? fallback,
    putSync: (key, value) => cache.set(key, value),
    flush: async () => {},
  };
  let destroyed = 0;
  const kit = {
    '@kit.ArkData': { preferences: { getPreferences: async () => pref } },
    '@kit.AbilityKit': { bundleManager: { BundleFlag: {}, getBundleInfoForSelf: async () => ({ versionName: installed }) } },
    '@kit.PerformanceAnalysisKit': { hilog: { info() {}, warn() {} } },
    '@kit.NetworkKit': { http: { RequestMethod: { GET: 'GET' }, createHttp: () => ({
      request: (url, options) => new Promise((resolve, reject) => {
        requests.push({ url, options, release: tag => resolve({
          responseCode: 200,
          result: JSON.stringify({ tag_name: tag, html_url: 'https://github.com/aryue/PuraPily/releases/tag/' + tag }),
        }), offline: () => reject(new Error('offline')) });
      }),
      destroy: () => destroyed++,
    }) } },
  };
  const api = {};
  new Function('exports', 'require', 'AppStorage', service)(api, name => kit[name], {
    setOrCreate: (k, v) => app.set(k, v),
  });
  return { api, app, cache, requests, check: (force = false) => api.checkForUpdate({}, force),
    dot: () => app.get('hasNewVersion'), destroyed: () => destroyed };
}

async function run() {
  const h = harness();
  const { UP_TO_DATE, UPDATE_AVAILABLE, ERROR } = h.api.UpdateCheckStatus;
  assert.equal(h.api.compareVersions('v2.7.10', '2.7.9'), 1);
  assert.equal(h.api.compareVersions('2.7', '2.7.0'), 0);

  // Execute the production AboutPage event handlers with a fake external browser.
  const enumCode = about.slice(about.indexOf('enum UpdateUiState'), about.indexOf('@Component'));
  const methods = about.slice(about.indexOf('  aboutToAppear()'), about.indexOf('  private async loadAppVersion()'));
  const Page = new Function('checkForUpdate', 'UpdateCheckStatus',
    compile(enumCode + '\nclass Page {\n' + methods + '\n}') + '\nreturn Page;')(h.api.checkForUpdate, h.api.UpdateCheckStatus);
  const page = Object.assign(new Page(), {
    loadAppVersion() {}, hostContext: () => ({}), openExternalUrl(url) { this.opened = url; },
  });
  const startup = h.check();
  page.aboutToAppear();
  await settle();
  assert.equal(h.requests.length, 1, 'startup and About share one silent check');
  assert.equal(h.requests[0].url, 'https://api.github.com/repos/aryue/PuraPily/releases/latest');
  assert.equal(h.requests[0].options.method, 'GET');
  h.requests[0].release('v2.7.1');
  assert.equal((await startup).status, UPDATE_AVAILABLE);
  await settle();
  assert.equal(h.dot(), true);
  assert.match(page.updateSubtitle(), /发现新版本 v2\.7\.1/);
  page.handleUpdateRowTap();
  assert.equal(page.opened, 'https://github.com/aryue/PuraPily/releases/tag/v2.7.1');
  page.aboutToAppear();
  assert.equal(h.dot(), true, 'opening About does not dismiss an available update');
  await settle();
  assert.equal(h.requests.length, 1);
  const upgraded = harness('2.7.1', h.cache);
  assert.equal((await upgraded.check()).status, UP_TO_DATE);
  assert.equal(upgraded.dot(), false, 'compare against the installed version even on cache hit');
  assert.equal(upgraded.requests.length, 0);

  for (const tag of ['', 'not-a-version', 'vv2.7.0', '2..7', '2.7.x']) {
    const bad = h.check(true);
    await settle();
    h.requests.at(-1).release(tag);
    assert.equal((await bad).status, ERROR);
    assert.equal(h.cache.get('updateLatestVersion'), '2.7.1');
    assert.equal(h.dot(), true);
  }
  h.cache.set('updateLastCheckTime', Date.now() - 12 * 3600000);
  const offline = harness('2.7.0', h.cache);
  const expired = offline.check();
  await settle();
  offline.requests[0].offline();
  assert.equal((await expired).status, ERROR);
  assert.equal(offline.dot(), true, 'offline cold startup keeps a known upgrade');
  const stale = h.check();
  await settle();
  const obsolete = h.requests.at(-1);
  const latest = h.check(true);
  await settle();
  assert.notEqual(h.requests.at(-1), obsolete, 'force always performs a network request');
  h.requests.at(-1).release('v2.8.0');
  assert.equal((await latest).status, UPDATE_AVAILABLE);
  obsolete.release('v2.7.0');
  assert.equal((await stale).latestVersion, '2.8.0', 'stale UI must also get the winning response');
  assert.equal(h.cache.get('updateLatestVersion'), '2.8.0');
  assert.equal(h.dot(), true);

  const recheck = page.runUpdateCheck(true);
  await settle();
  h.requests.at(-1).release('v2.7.0');
  await recheck;
  assert.equal(h.dot(), false);
  assert.equal(page.updateSubtitle(), '当前已是最新版本');
  assert.equal(h.destroyed(), h.requests.length);
  assert.equal(offline.destroyed(), 1);

  assert.match(profile, /if \(this\.hasNewVersion\) \{\s*StatusDot\('profile-settings-dot', 4\)/);
  assert.match(profile, /if \(aboutEntry && this\.hasNewVersion\) \{\s*StatusDot\('settings-about-dot'\)/);
  assert.match(profile, /this\.MenuRowPlain\('关于PuraPily', \(\) => this\.goToAbout\(\), true\)/);
  assert.match(about, /if \(this\.hasNewVersion\) \{\s*StatusDot\('about-update-dot'\)/);
  assert.doesNotMatch(about, /setOrCreate\('hasNewVersion'/);
  assert.match(read('components/StatusDot.ets'), /hitTestBehavior\(HitTestMode\.None\)/);
  console.log('Update checks: startup/About, cache, forced checks, races, invalid tags, offline fallback and badges passed.');
}
run().catch(error => { console.error(error); process.exitCode = 1; });
