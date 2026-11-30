const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const ts = require(process.env.ARK_TYPESCRIPT ||
  'D:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');

const source = fs.readFileSync('entry/src/main/ets/pages/LivePlayerPage.ets', 'utf8');
const methods = source.slice(source.indexOf('  private showMorphCard('), source.indexOf('  private goBack('));
const js = ts.transpileModule('class Page {' + methods + '} Page', {
  compilerOptions: { target: ts.ScriptTarget.ES2020 }
}).outputText;
assert.match(source, /\.translate\(\{ x: this\.morphScrollX, y: this\.morphScrollY \}\)/);

function setup({ interrupt = false, disabled = false } = {}) {
  const start = { x: 12, y: 300, width: 160, height: 90, radius: 8 };
  const run = { target: start, frames: [], pops: 0, settlements: 0 };
  const frames = run.frames;
  const ui = {
    postFrameCallback(frame) { frames.push(frame); },
    animateTo(options, update) { update(); if (options.onFinish) run.finish = options.onFinish; }
  };
  const Page = vm.runInNewContext(js, {
    readHomeCoverRect: () => run.target, logInfo() {},
    PlaybackViewportFrameCallback: class { constructor(fn) { this.tick = fn; } },
    AppStorage: { get: k => k === 'da' ? disabled : 'card', setOrCreate() {} },
    curves: { cubicBezierCurve() {} },
    HomeCardMorph: { RETURN_DURATION: 300, CLOSE_CENTER_CURVE: {}, CLOSE_SIZE_CURVE: {} },
    AppNavigation: { requestPopHold() {}, back() { run.pops++; }, finishPushHold() {},
      settlePopCover() { run.settlements++; return false; } }
  });
  run.page = Object.assign(new Page(), { getUIContext: () => ui, morphCard: start, morphCardId: 'card',
    roomId: 1, morphRoomId: 1, morphPageWidth: 440, morphPageHeight: 744, morphMoving: interrupt });
  run.tick = () => frames.splice(0).forEach(frame => frame.tick());
  return run;
}

for (const interrupt of [false, true]) {
  const run = setup({ interrupt });
  assert.ok(run.page.returnCoverMorph());
  run.target = { ...run.target, x: 18, y: 180 };
  run.tick();
  assert.equal(run.page.morphScrollX, 6);
  assert.equal(run.page.morphScrollY, -120);
  assert.equal(run.page.morphCard.y, 300, 'native animation keeps its original trajectory');
  run.target = { ...run.target, y: 230 };
  run.tick();
  assert.equal(run.page.morphScrollY, -70);
  run.target = undefined; // Offscreen or recycled during the shrink.
  run.tick();
  run.finish();
  assert.equal(run.page.morphReturnSettled, true);
  assert.equal(run.settlements, 1);
  assert.equal(run.frames.length, 0);
  assert.equal(run.pops, 1);
}
const absent = setup();
absent.target = undefined;
assert.equal(absent.page.returnCoverMorph(), false, 'use the normal pop if the card is already gone');
assert.equal(absent.pops, 0);
const completed = setup();
completed.page.returnCoverMorph();
completed.tick();
completed.finish();
completed.tick();
assert.equal(completed.frames.length, 0);
assert.equal(completed.settlements, 1);
const disabled = setup({ disabled: true });
disabled.page.returnCoverMorph();
disabled.tick();
assert.equal(disabled.frames.length, 0, 'zero-duration return does not poll the list');
console.log('PASS live cover follows scrolling, handles loss before and after pop, and stops on settlement');
