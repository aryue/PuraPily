const fs = require('node:fs');
const vm = require('node:vm');
const assert = require('node:assert/strict');
const ts = require('D:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const path = 'entry/build/default/cache/default/default@CompileArkTS/esmodule/debug/entry/src/main/ets/components/DynamicDetailDock.ts';
const source = fs.readFileSync(path, 'utf8').replace(/^import .*;\r?\n/gm, '');
const nativeForeground = 125830982; // SDK 26 sys.color.font_primary, not a resolved RGB value.
const pink = '#D34E7E';
const capsules = [];
let supported;
class Box {
  constructor(value) { this.value = value; }
  get() { return this.value; }
  set(value) { this.value = value; }
}
class ViewPU {
  createStorageLink(key, value) { return new Box(value); }
  observeComponentCreation2(render) { render(1, true); }
  static create(capsule) {
    assert.equal(capsule.colorInvert ?? true, true);
    assert.equal(capsule.overlayContent ?? false, false);
    capsules.push({ icons: [], labels: [] });
    capsule.content();
  }
}
const control = methods => new Proxy(methods, { get: (obj, key) => obj[key] ?? (() => {}) });
const color = value => typeof value === 'string' ? value : value.id;
const context = {
  exports: {}, ViewPU, SynchedPropertySimpleOneWayPU: Box, SynchedPropertyNesedObjectPU: Box, ObservedPropertySimplePU: Box,
  NativeGlassCapsule: class { constructor(parent, params) { Object.assign(this, params); } },
  GlassMaterial: { supported: () => supported }, FlexAlign: { Center: 0 }, fmtCount: String,
  Row: control({}), Column: control({}),
  Image: control({ fillColor(value) { capsules.at(-1).icons.push(color(value)); } }),
  Text: control({ fontColor(value) { capsules.at(-1).labels.push(color(value)); } })
};
vm.runInNewContext(ts.transpileModule(source, { compilerOptions: {
  module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020
} }).outputText, context);

for (supported of [false, true]) for (const dark of [false, true]) for (const splitLayout of [false, true]) {
  const like = { liked: false, count: 0 };
  const dock = new context.exports.DynamicDetailDock(null, { splitLayout, like, forwardCount: 2 });
  dock.dark = dark;
  dock.aboutToAppear?.();
  const primary = supported ? nativeForeground : dark ? '#F2F4F8' : '#333333';
  const label = supported ? nativeForeground : dark ? '#C9CDD3' : '#606773';
  for (const liked of [false, true, false]) {
    like.liked = liked;
    like.count = liked ? 1 : 0;
    capsules.length = 0;
    dock.initialRender();
    assert.deepEqual(capsules, [
      { icons: [primary], labels: [primary] },
      { icons: [liked ? pink : primary, primary, primary], labels: [liked && !supported ? pink : label, label, label] }
    ], JSON.stringify({ supported, dark, splitLayout, liked }));
  }
}
console.log('PASS: both dynamic detail capsules, native foreground, selected icon and theme fallbacks');
