const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const ts = require(process.env.ARK_TYPESCRIPT ||
  'D:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');

const source = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/services/AppNavigation.ets'), 'utf8');
const js = ts.transpileModule(source, {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
}).outputText;

async function openPair() {
  const morph = { generation: 1, peekArmed: () => true };
  const ctx = {
    exports: {}, NavigationOperation: { POP: 0, PUSH: 1 }, AppStorage: { setOrCreate() {} },
    setTimeout: (fn, delay) => { if (delay === 0) queueMicrotask(fn); return 1; }, clearTimeout() {},
    require: () => ({ HomeCardMorph: morph, FloatingVideoTransition: { active: () => false } })
  };
  vm.runInNewContext(js, ctx);
  const nav = ctx.exports.AppNavigation;
  const home = { name: 'Index' };
  const player = { name: 'VideoPlayerPage' };
  const events = [];
  nav.bind({ size: () => 0, pushPathByName: () => events.push('push') });
  nav.markIndexVisible(true);
  nav.requestPopHold(4, () => events.push('release A resources'));
  const pop = nav.navTransition(player, home, 0);
  pop.transition({ finishTransition: () => { events.push('destroy A'); pop.onTransitionEnd(true); } });
  await nav.pushUrl({ url: 'pages/VideoPlayerPage', params: { homeCoverGeneration: 1 } });
  assert.deepEqual(events, ['release A resources', 'push']);
  morph.peekArmed = () => false;
  const push = nav.navTransition(home, player, 1);
  push.transition({ finishTransition: () => push.onTransitionEnd(true) });
  return { nav, push, pop, events };
}

(async () => {
  for (const navigationFirst of [true, false]) {
    const { nav, push, events } = await openPair();
    const complete = () => nav.cardEntryEnded(1);
    const end = () => push.onTransitionEnd(true);
    (navigationFirst ? end : complete)();
    nav.cardEntryEnded(0);
    assert.equal(events.includes('destroy A'), false);
    (navigationFirst ? complete : end)();
    complete();
    end();
    await Promise.resolve();
    assert.equal(events.filter(e => e === 'destroy A').length, 1);
  }
  for (const interrupt of ['back', 'notifyAppBackground']) {
    const { nav, push, events } = await openPair();
    await nav[interrupt]();
    nav.cardEntryEnded(1);
    push.onTransitionEnd(true);
    assert.equal(events.filter(e => e === 'destroy A').length, 1);
  }
  const { nav, push, pop, events } = await openPair();
  push.onTransitionEnd(false);
  await Promise.resolve();
  assert.equal(events.includes('destroy A'), false, 'a native timeout can precede the video cover fade');
  pop.onTransitionEnd(false); // The framework already ended the outgoing transition.
  nav.cardEntryEnded(1);
  await Promise.resolve();
  assert.equal(events.includes('destroy A'), false, 'a late fade must not finish an expired proxy');
  console.log('PASS quick card handoff: resource ownership, both completion orders and interrupted entry');
})().catch(error => { console.error(error); process.exitCode = 1; });
