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
  canvasContext: { width: 440, height: 38.7 }, canvasReady: true,
  initialized: true, lastCid: 42, cid: 42, isPlaying: false, isFullscreen: false,
  dmSettingVersion: 1, autoInitialize() { throw new Error('Unexpected download'); }
});
const near = (a, b) => assert.ok(Math.abs(a - b) < .00001, `${a} != ${b}`);
p.syncSurfaceArea();
near(p.boxHeight(), 38.7);
p.onCanvasReady();
near(calls.find(c => c[0] === 'setSurfaceSize')[2], 38.7);
assert.ok(calls.some(c => c[0] === 'applyDisplaySettings' && c[2] === 387), 'Tracks retain the 100% geometry basis');
assert.ok(!calls.some(c => c[0] === 'setCanvasSize'), 'Surface recreation preserves occupied tracks');
calls.length = 0;
p.config.displayArea = .5;
p.onSettingVersionChange();
near(p.boxHeight(), 193.5);
near(calls.find(c => c[0] === 'setSurfaceSize')[2], 193.5);
assert.equal(calls.find(c => c[0] === 'applyDisplaySettings')[2], 387);
p.canvasContext.height = 193.5;
p.onCanvasReady();
assert.ok(!calls.some(c => c[0] === 'setCanvasSize'));
p.trackAreaHeight = 240;
p.onTrackAreaChange();
near(p.boxHeight(), 193.5, 'Dragging the panel does not recreate the Canvas');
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
function assertFirstRowFits() {
  const basis = p.trackAreaHeight > 0 ? Math.min(p.canvasHeight, p.trackAreaHeight) : p.canvasHeight;
  tracks.setFullscreen(p.isFullscreen);
  tracks.updateGeometry(p.canvasWidth, basis);
  const item = new model.DanmakuItem();
  item.rawFontSize = 64; // largest normalized source font
  tracks.normalizeFontSize(item);
  for (const type of ['scroll', 'top', 'bottom']) {
    const baseline = tracks.trackBaselineY(0, type);
    const bottom = baseline + item.fontSize * .25 + Math.max(4, p.config.borderWidth / 2);
    assert.ok(p.surfaceH() >= bottom, `${type}: Canvas ${p.surfaceH()} clips text/frame bottom ${bottom}`);
  }
}
assertFirstRowFits();
assert.ok(p.boxHeight() > 50.4, '38.7vp cannot contain the 50.4vp first baseline');
near(calls.filter(c => c[0] === 'setSurfaceSize').at(-1)[2], p.boxHeight());
for (const fullscreen of [false, true]) {
  p.isFullscreen = fullscreen;
  p.onFullscreenChange();
  assertFirstRowFits();
  for (const fontSize of [16, 28, 48]) {
    for (const lineHeight of [1.1, 1.2, 1.6]) {
      for (const varyFontSize of [false, true]) {
        Object.assign(p.config, { fontSize, lineHeight, varyFontSize });
        p.onSettingVersionChange();
        assertFirstRowFits();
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
assertFirstRowFits();
console.log('PASS: Canvas area, setting changes, paused redraw, track preservation and drag stability');
