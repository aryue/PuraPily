// Exercise the real view lifecycle: physical Canvas shrinks; geometry is not multiplied twice.
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const assert = require('node:assert/strict');
const ts = require(process.env.ARK_TYPESCRIPT || 'D:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const source = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/components/DanmakuView.ets'), 'utf8');
const parsed = ts.createSourceFile('view.ts', source.replace('export struct DanmakuView', 'export class DanmakuView'), ts.ScriptTarget.Latest, true);
const view = parsed.statements.find(n => ts.isClassDeclaration(n) && n.name.text === 'DanmakuView');
const names = new Set(['syncSurfaceArea', 'surfaceW', 'surfaceH', 'boxHeight', 'onSettingVersionChange', 'onTrackAreaChange', 'applyTrackArea', 'onCanvasReady']);
const methods = view.members.filter(n => ts.isMethodDeclaration(n) && names.has(n.name.getText(parsed))).map(n => n.getText(parsed));
assert.equal(methods.length, names.size);
const compiled = ts.transpileModule(`class Probe { ${methods.join('\n')} }; globalThis.Probe = Probe`, {
  compilerOptions: { target: ts.ScriptTarget.ES2020 }
}).outputText;
const context = { logInfo() {}, logWarn() {}, logError() {}, setTimeout() { throw new Error('Unexpected retry'); } };
vm.runInNewContext(compiled, context);
const calls = [];
const controller = Object.fromEntries(['setSurfaceSize', 'applyDisplaySettings', 'setCanvasSize', 'setTrackAreaHeight', 'setRenderContext', 'startRendering'].map(name => [name, (...args) => calls.push([name, ...args])]));
const p = Object.assign(new context.Probe(), {
  config: { displayArea: .1 }, surfaceArea: 1, canvasWidth: 440, canvasHeight: 387,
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
console.log('PASS: Canvas area, setting changes, paused redraw, track preservation and drag stability');
