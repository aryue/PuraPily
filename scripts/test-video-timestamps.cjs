const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const ts = require('D:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const root = path.resolve(__dirname, '../entry/src/main/ets');
const modules = new Map();
function load(name) {
  if (modules.has(name)) return modules.get(name);
  const context = { exports: {}, console, require: relative => load(path.posix.normalize(path.posix.join(path.posix.dirname(name), relative))) };
  vm.runInNewContext(ts.transpileModule(fs.readFileSync(path.join(root, name + '.ets'), 'utf8'), {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
  }).outputText, context);
  modules.set(name, context.exports);
  return context.exports;
}
const time = load('utils/VideoTimestamp');
const values = message => Array.from(time.videoTimestampSegments(message).filter(p => p.seconds !== undefined), p => [p.text, p.seconds]);
assert.deepEqual(values('开头0:00，重点1:23，片尾01:23:45 / １２：３４ / 01：02：03'),
  [['0:00', 0], ['1:23', 83], ['01:23:45', 5025], ['01：02：03', 3723]]);
assert.deepEqual(values('67:01 1:23-2:34 1:23\n2:34'), [['67:01', 4021], ['1:23', 83], ['2:34', 154], ['1:23', 83], ['2:34', 154]]);
for (const message of ['16:9', '1:2', '1:60', '1:99:23', '1:00:00:12', '1:234', 'v1:23', '1:23.45',
  'https://example.com/1:23', 'www.example.com/1:23', '192.168.1:23', '999999999999999999999:01']) {
  assert.deepEqual(values(message), [], message);
}
for (const message of ['', '普通文本', '看这里1:23[笑] 1:99和01:02:03！', 'https://example.com/1:23 2:34']) {
  const parts = time.videoTimestampSegments(message);
  assert.equal(parts.map(p => p.text).join(''), message, 'text must remain lossless');
  for (const part of parts) assert.equal(message.slice(part.start, part.start + part.text.length), part.text);
}
for (const [seconds, duration, valid] of [[0, 60, true], [59, 60, true], [60, 60, false], [61, 60, false],
  [-1, 60, false], [NaN, 60, false], [Infinity, 60, false], [0, 0, false], [1, NaN, false]]) {
  assert.equal(time.videoTimestampInRange(seconds, duration), valid);
}
const parse = load('utils/CommentText').commentTextSegments;
const message = '@用户1:23 [1:23] 看1:23和01:02:03';
const content = { message, at_name_to_mid: { '用户1:23': 42 }, emote: { '[1:23]': { url: 'emote' } } };
const rich = parse(content, true);
assert.equal(rich.map(p => p.text).join(''), message);
assert.deepEqual(Array.from(rich.filter(p => p.seconds !== undefined), p => p.seconds), [83, 3723]);
assert.equal(rich.find(p => p.mention).mid, 42);
assert.equal(rich.find(p => p.emoteUrl).text, '[1:23]');
assert.equal(parse(content).filter(p => p.seconds !== undefined).length, 0, 'non-player comments stay ordinary text');

const { DanmakuRenderer } = load('services/DanmakuRenderer');
const { DanmakuItem, DanmakuConfig, DanmakuType } = load('model/DanmakuItem');
const config = new DanmakuConfig();
config.enable = true; config.opacity = 1; config.borderWidth = 0; config.shadowBlur = 0;
const renderer = new DanmakuRenderer(config);
// 模拟密度 3 的设备：字体 px 与画布 vp 的换算应与绘制一致。
const paints = [];
const canvas = { font: '60px sans-serif', clearRect() {}, fillText(text, x, y) {
  paints.push({ text, x, y, color: this.fillStyle, alpha: this.globalAlpha });
}, strokeText() {}, measureText(text) {
  return { width: text.length * Number(/([0-9.]+)px/.exec(this.font)[1]) / 3 };
} };
renderer.setContext(canvas); renderer.setSize(400, 240);
function item(text, x = 20, y = 80) {
  const value = new DanmakuItem({ content: text, fontSize: 20, time: 0, type: DanmakuType.TOP });
  Object.assign(value, { x, y, visible: true, duration: 4000, centerAligned: false });
  return value;
}
const a = item('看1:23和2:34');
renderer.render([a], 1000, 0);
assert.equal(renderer.hitTestTimestamp(80, 70, 200), 83);
assert.equal(renderer.hitTestTimestamp(180, 70, 200), 154);
assert.equal(renderer.hitTestTimestamp(25, 70, 200), -1, 'non-time text must not seek');
assert.equal(renderer.hitTestTimestamp(80, 25, 200), -1, 'wrong row must not seek');
assert.equal(renderer.hitTestTimestamp(180, 70, 100), -1, 'out of duration must not seek');
a.x = -40;
assert.equal(renderer.hitTestTimestamp(20, 70, 200), 83, 'moving/partly clipped text uses current position');
renderer.render([a, item('普通文字', -40)], 1000, 0);
assert.equal(renderer.hitTestTimestamp(20, 70, 200), -1, 'do not click through upper text');
renderer.render([item('1:23')], 1000, 0);
renderer.clear();
assert.equal(renderer.hitTestTimestamp(40, 70, 200), -1, 'cleared canvas has no targets');
renderer.render([item('1:23')], 1000, 0);
renderer.render([], 1000, 0);
assert.equal(renderer.hitTestTimestamp(40, 70, 200), -1, 'expired text has no targets');

for (const color of [0xFFFFFF, 0xFF0000, 0x00FF00]) {
  for (const type of [DanmakuType.TOP, DanmakuType.ROLL]) {
    const value = item('前1:23后2:34尾');
    Object.assign(value, { color, type });
    paints.length = 0;
    renderer.render([value], 1000, 0, 200);
    assert.deepEqual(paints.map(p => [p.text, p.color]), [
      ['前', value.getColorString()], ['1:23', '#4FA9DD'], ['后', value.getColorString()],
      ['2:34', '#4FA9DD'], ['尾', value.getColorString()],
    ], 'valid timestamps override original color in static and scrolling danmaku');
    assert.deepEqual(paints.map(p => p.x - value.x), [0, 20, 100, 120, 200]);
    assert.equal(renderer.hitTestTimestamp(value.x + 60, 70, 200), 83, 'paint and click positions agree');
  }
}
const short = item('前1:23后2:34尾'); short.color = 0xFF0000;
paints.length = 0;
renderer.render([short], 1000, 0, 100);
assert.deepEqual(paints.map(p => p.color), [short.getColorString(), '#4FA9DD', short.getColorString(),
  short.getColorString(), short.getColorString()], 'out-of-duration timestamps retain original color');
paints.length = 0;
renderer.render([item('16:9 1:99')], 1000, 0, 200);
assert.equal(paints.length, 1, 'invalid formats keep the single-draw path');
assert.notEqual(paints[0].color, '#4FA9DD');
const faded = item('1:23'); config.opacity = .6;
paints.length = 0; renderer.render([faded], 100, 0, 200);
assert.equal(paints[0].color, '#4FA9DD');
assert.equal(paints[0].alpha, .3, 'link color keeps static danmaku fade and configured opacity');
config.opacity = 1;
const widthCalls = { count: 0 };
const measure = canvas.measureText;
canvas.measureText = function (text) { widthCalls.count++; return measure.call(this, text); };
renderer.render([short], 1000, 0, 200); widthCalls.count = 0;
renderer.render([short], 1000, 0, 200);
assert.equal(widthCalls.count, 0, 'repeated frames reuse measured text offsets');
const next = item('普通绿字'); next.color = 0x00FF00;
paints.length = 0; renderer.render([short, next], 1000, 0, 200);
assert.equal(paints[paints.length - 1].color, next.getColorString(), 'timestamp color does not leak into following danmaku');
const controllerSource = fs.readFileSync(path.join(root, 'services/DanmakuController.ets'), 'utf8');
const renderCalls = controllerSource.match(/this\.renderer\.render\([^\n]+/g);
assert.equal(renderCalls.length, 8, 'includes the immediate redraw after sending a danmaku while paused');
assert.ok(renderCalls.every(call => call.includes('this.videoDuration / 1000')),
  'regular frames and paused redraws use the same duration for link coloring');

const target = new time.DanmakuTimestampTarget();
const old = () => 1, current = () => 2;
target.attach(old); target.attach(current); target.detach(old);
assert.equal(target.find(0, 0), 2, 'old cid unmount must not detach new canvas');
target.detach(current); assert.equal(target.find(0, 0), -1);
console.log('PASS timestamp formats, invalid tokens, lossless rich text, duration, canvas hit testing and canvas lifecycle');
