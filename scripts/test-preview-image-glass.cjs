
const assert = require('node:assert/strict');
const { component } = require('./image-preview-fixture.cjs');
const calls = [];
const globals = {
  HitTestMode: { None: 'none' }, Color: { Transparent: 'transparent' },
  SheetType: { BOTTOM: 'bottom' }, SheetSize: { FIT_CONTENT: 'fit' },
  NativeComposerSurface: class { constructor() { calls.push(['ComposerSurface']); } },
  ViewPU: { create() {} }
};
globals.Column = new Proxy({}, { get: (_, key) => (...args) => calls.push(['Column', key, ...args]) });
const view = Object.assign(component('PreviewImageActions', globals), { visible: true });
view.initialRender();
const sheet = calls.find(row => row[1] === 'bindSheet').at(-1);
assert.equal(sheet.height, 'fit');
assert.equal(sheet.preferType, 'bottom');
assert.equal(sheet.dragBar, true);
assert.equal(sheet.showClose, false);
assert.equal(sheet.backgroundColor, 'transparent');
assert.equal('systemMaterial' in sheet, false, 'the sheet backdrop must not replace the composer material');
view.actions();
assert.ok(calls.some(row => row[0] === 'ComposerSurface'));
let cancelled = 0;
let closed = 0;
let dismissed = 0;
view.onClose = () => closed++;
view.transfer = { cancel: () => cancelled++ };
sheet.onWillDismiss({ dismiss: () => dismissed++ });
assert.equal(cancelled, 1);
assert.equal(dismissed, 1);
sheet.onDisappear();
assert.equal(cancelled, 1);
assert.equal(closed, 1);
view.dismiss();
assert.equal(view.visible, false);
console.log('PASS: original bottom sheet, native composer material and existing dismissal flow.');

