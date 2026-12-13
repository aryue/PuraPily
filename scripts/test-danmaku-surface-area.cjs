// Exercise the real view lifecycle: physical Canvas shrinks; geometry is not multiplied twice.
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const assert = require('node:assert/strict');
const ts = require(process.env.ARK_TYPESCRIPT || 'D:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const source = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/components/DanmakuView.ets'), 'utf8');
const parsed = ts.createSourceFile('view.ts', source.replace('export struct DanmakuView', 'export class DanmakuView'), ts.ScriptTarget.Latest, true);
const view = parsed.statements.find(n => ts.isClassDeclaration(n) && n.name.text === 'DanmakuView');
const names = new Set(['syncSurfaceArea', 'surfaceW', 'surfaceH', 'boxHeight', 'onSettingVersionChange', 'onFullscreenChange', 'onCanvasSizeChange', 'onTrackAreaChange', 'applyTrackArea', 'onCanvasReady']);
const methods = view.members.filter(n => ts.isMethodDeclaration(n) && names.has(n.name.getText(parsed))).map(n => n.getText(parsed));
assert.equal(methods.length, names.size);
const compiled = ts.transpileModule(`class Probe { ${methods.join('\n')} }; globalThis.Probe = Probe`, {
  compilerOptions: { target: ts.ScriptTarget.ES2020 }
}).outputText;
const context = { logInfo() {}, logWarn() {}, logError() {}, setTimeout() { throw new Error('Unexpected retry'); } };
vm.runInNewContext(compiled, context);
function loadModel(relative, dependencies = {}) {
  const input = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets', relative + '.ets'), 'utf8');
  const output = { exports: {} };
  vm.runInNewContext(ts.transpileModule(input, {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
  }).outputText, {
    exports: output.exports, module: output,
    require(name) { return dependencies[name] || { logInfo() {}, logWarn() {}, logError() {} }; }
  });
  return output.exports;
}
const model = loadModel('model/DanmakuItem');
const { DanmakuTrackManager } = loadModel('services/DanmakuTrackManager', { '../model/DanmakuItem': model });
const calls = [];
const controller = Object.fromEntries(['setSurfaceSize', 'applyDisplaySettings', 'setCanvasSize', 'setViewport', 'setTrackAreaHeight', 'setRenderContext', 'startRendering'].map(name => [name, (...args) => calls.push([name, ...args])]));
const p = Object.assign(new context.Probe(), {
  config: Object.assign(new model.DanmakuConfig(), { displayArea: .1, fontSize: 16 }), surfaceArea: 1, canvasWidth: 440, canvasHeight: 387,
  surfaceWidth: 440, surfaceHeight: 387, trackAreaHeight: 387, controller,
  canvasContext: { width: 440, height: 47 }, canvasReady: true,
  initialized: true, lastCid: 42, cid: 42, isPlaying: false, isFullscreen: false,
  dmSettingVersion: 1, autoInitialize() { throw new Error('Unexpected download'); }
});
const near = (a, b) => assert.ok(Math.abs(a - b) < .00001, `${a} != ${b}`);
p.syncSurfaceArea();
// 16vp × 1.2 → 19vp，最大字号18vp，完整首行高度 ceil(4+15.2+4.5+4)=28vp。
near(p.boxHeight(), 47); // 两行：显示区域38.7vp不足以容下第二行下沿。
p.onCanvasReady();
near(calls.find(c => c[0] === 'setSurfaceSize')[2], 47);
assert.ok(calls.some(c => c[0] === 'applyDisplaySettings' && c[2] === 387), 'Tracks retain the 100% geometry basis');
assert.ok(!calls.some(c => c[0] === 'setCanvasSize'), 'Surface recreation preserves occupied tracks');
calls.length = 0;
p.config.displayArea = .5;
p.onSettingVersionChange();
near(p.boxHeight(), 199);
near(calls.find(c => c[0] === 'setSurfaceSize')[2], 199);
assert.equal(calls.find(c => c[0] === 'applyDisplaySettings')[2], 387);
p.canvasContext.height = 199;
p.onCanvasReady();
assert.ok(!calls.some(c => c[0] === 'setCanvasSize'));
p.trackAreaHeight = 240;
p.onTrackAreaChange();
near(p.boxHeight(), 199, 'Dragging the panel does not recreate the Canvas');
assert.ok(calls.some(c => c[0] === 'setTrackAreaHeight' && c[1] === 240));
p.config.displayArea = 1;
p.onSettingVersionChange();
near(p.boxHeight(), 387);
p.config.displayArea = .1;
p.surfaceHeight = 744;
p.onSettingVersionChange();
near(p.boxHeight(), 74.4);
assert.equal(p.surfaceW(), 440, 'Black bars remain included in the horizontal canvas');
assert.match(source, /\.height\(this\.boxHeight\(\)\)/, 'The physical component uses the reduced height');
assert.match(source, /syncSurfaceArea\(\)[\s\S]*aboutToAppear\(\): void \{\s*this\.syncSurfaceArea\(\)/);

// A guaranteed track must fit even when 10% of the viewport is shorter than its baseline.
// Compare with the real track manager, including variable font sizes and fullscreen scaling.
p.surfaceHeight = 387;
p.config.fontSize = 48; // 170% of the default 28vp
p.onSettingVersionChange();
const tracks = new DanmakuTrackManager(p.config);
function assertRowsFit() {
  const basis = p.trackAreaHeight > 0 ? Math.min(p.canvasHeight, p.trackAreaHeight) : p.canvasHeight;
  tracks.setFullscreen(p.isFullscreen);
  tracks.updateGeometry(p.canvasWidth, basis);
  const item = new model.DanmakuItem();
  item.rawFontSize = 64; // largest normalized source font
  tracks.normalizeFontSize(item);
  for (const type of ['scroll', 'top', 'bottom']) {
    const baseline = tracks.trackBaselineY(type === 'bottom' ? 0 : tracks.trackRows - 1, type);
    const bottom = baseline + item.fontSize * .25 + Math.max(4, p.config.borderWidth / 2);
    const visible = Math.min(basis, p.surfaceH());
    assert.ok(visible >= bottom, `${type}: visible height ${visible} clips text/frame bottom ${bottom}`);
  }
}
assertRowsFit();
assert.ok(p.boxHeight() > 50.4, '38.7vp cannot contain the 50.4vp first baseline');
near(calls.filter(c => c[0] === 'setSurfaceSize').at(-1)[2], p.boxHeight());
for (const fullscreen of [false, true]) {
  p.isFullscreen = fullscreen;
  p.onFullscreenChange();
  assertRowsFit();
  for (const fontSize of [16, 28, 48]) {
    for (const lineHeight of [1.1, 1.2, 1.6]) {
      for (const varyFontSize of [false, true]) {
        Object.assign(p.config, { fontSize, lineHeight, varyFontSize });
        p.onSettingVersionChange();
        assertRowsFit();
      }
    }
  }
}
const beforeDrag = p.surfaceH();
p.trackAreaHeight = 240;
p.onTrackAreaChange();
near(p.surfaceH(), beforeDrag);
p.canvasWidth = 320;
p.onCanvasSizeChange();
assertRowsFit();
// #27：第三行基线54.4vp，旧画布在54vp就截断。补足下沿不应把三行直接砍成两行。
p.isFullscreen = false;
Object.assign(p.config, { displayArea: .25, fontSize: 28 * .55, lineHeight: 1.2, varyFontSize: true });
Object.assign(p, { canvasWidth: 384, canvasHeight: 216, surfaceHeight: 216, trackAreaHeight: 216 });
p.onSettingVersionChange();
assertRowsFit();
assert.equal(tracks.trackRows, 3);
near(tracks.trackBaselineY(2, 'scroll'), 54.4);
near(p.surfaceH(), 63);
p.config.displayArea = .5;
p.onSettingVersionChange();
assertRowsFit();
assert.equal(tracks.trackRows, 6);
near(p.surfaceH(), 117);
p.config.displayArea = 1;
p.onSettingVersionChange();
assertRowsFit();
assert.equal(tracks.trackRows, 11, 'twelve nominal rows would be clipped by the parent');
near(p.surfaceH(), 216);
for (const area of [.1, .25, .5, .75, .9, 1]) {
  for (const fs of [false, true]) {
    p.isFullscreen = fs;
    for (const size of [15.4, 16, 28, 40, 47.6]) {
      Object.assign(p.config, { displayArea: area, fontSize: size });
      p.onSettingVersionChange();
      const stable = p.surfaceH();
      for (const height of [216, 207.9, 202, 170, 145]) {
        p.trackAreaHeight = height;
        p.onTrackAreaChange();
        for (const width of [120, 384]) {
          p.canvasWidth = width;
          p.onCanvasSizeChange();
          assertRowsFit();
          near(p.surfaceH(), stable);
        }
      }
    }
  }
}
console.log('PASS: Canvas area, last-row bounds, paused redraw, track preservation and drag stability');
