const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const ts = require(process.env.ARK_TYPESCRIPT ||
  'D:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');

const file = path.join(__dirname, '../entry/src/main/ets/api/FeedHttp.ets');
const source = fs.readFileSync(file, 'utf8');
assert.match(source, /@Concurrent\s+async function readFeed\(/);
const js = ts.transpileModule(source, {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
}).outputText;

async function check(outcome, readTimeout) {
  let workerStarted = false;
  let closed = 0;
  const headers = { Cookie: 'test-session', Referer: 'test-origin' };
  const taskpool = { async execute(fn, ...args) {
    await Promise.resolve();
    workerStarted = true;
    return fn(...args);
  } };
  const http = { RequestMethod: { GET: 'GET' }, createHttp() {
    assert.equal(workerStarted, true, 'the caller must not create or submit the request during layout');
    return {
      request(url, options) {
        assert.equal(url, 'test-url');
        assert.deepEqual(options.header, headers);
        assert.equal(options.method, 'GET');
        assert.equal(options.connectTimeout, 10000);
        assert.equal(options.readTimeout, readTimeout ?? 10000);
        if (outcome === 'throw') throw new Error('submit failed');
        if (outcome === 'reject') return Promise.reject(new Error('read failed'));
        return Promise.resolve({ responseCode: outcome, result: 'body' });
      },
      destroy() { closed++; }
    };
  } };
  const context = { exports: {}, require: name => ({ '@kit.ArkTS': { taskpool }, '@kit.NetworkKit': { http } })[name] };
  vm.runInNewContext(js, context);
  const response = context.exports.getFeed('test-url', headers, readTimeout);
  assert.equal(workerStarted, false);
  if (typeof outcome === 'number') {
    const { responseCode, result } = await response;
    assert.equal(responseCode, outcome);
    assert.equal(result, 'body');
  } else {
    await assert.rejects(response, outcome === 'throw' ? /submit failed/ : /read failed/);
  }
  assert.equal(closed, 1);
}

(async () => {
  await check(200);
  await check(503, 15000);
  await check('throw');
  await check('reject');
  console.log('PASS feed HTTP dispatch, response and cleanup');
})().catch(error => { console.error(error); process.exitCode = 1; });
