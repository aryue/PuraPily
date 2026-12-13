// Open both the single- and multiple-picture paths and drive the shared preview
// from their emitted parameters. No network or real account data.
const assert = require('node:assert/strict');
const { gallery, component, read } = require('./image-preview-fixture.cjs');
const flags = [];
let params;
const renderer = component('CommentContentRenderer', {
  AppStorage: { setOrCreate(k, v) { flags.push([k, v]); } },
  FullImagePreview: class { constructor(_, args) { params = args; } },
  ViewPU: { create() {} }, HorizontalAlign: {},
  Column: new Proxy({}, { get: () => () => {} }),
  If: new Proxy({}, { get: () => () => {} })
});
const output = read('components/CommentContentRenderer');
assert.match(output, /this\.openPicture\(0\)/);
assert.match(output, /this\.openPicture\(index\)/);
assert.doesNotMatch(output, /comment-preview-save|imagePreviewBuilder/);
const pictures = ['one', 'two', 'three', 'four'].map(s => ({ img_src: '//i0.hdslb.com/' + s + '.png@880w.webp' }));
Object.assign(renderer, { showPictures: true, thumbIdPrefix: 'test', renderPictures() {} });
function open(pics, index) {
  renderer.content = { pictures: pics };
  renderer.openPicture(index);
  renderer.initialRender();
  assert.equal(renderer.showPreview, true);
  assert.equal(params.initialIndex, index);
  assert.equal(params.previewUrls.length, pics.length);
  assert.equal(params.thumbIds[index], 'comment_thumb_test_' + index);
  assert.deepEqual(flags.at(-1), ['commentImagePreviewVisible', true]);
  return gallery(params.previewUrls, params.thumbnailUrls, params.initialIndex);
}
function close() {
  renderer.showPreview = false;
  params.onPreviewDisappear();
  assert.deepEqual(flags.at(-1), ['commentImagePreviewVisible', false]);
}
const single = open(pictures.slice(0, 1), 0);
assert.equal(single.image('thumb-0').create, 'https://i0.hdslb.com/one.png@512w');
assert.equal(single.image('original-0').create, 'https://i0.hdslb.com/one.png');
single.decode('thumb-0', 1000, 1000);
single.pinch(3);
single.pan(90, 80);
single.decode('original-0', 2000, 2000);
assert.deepEqual(single.pose(), [90, 80, 3, 0]);
single.pan(20, -30);
assert.deepEqual(single.pose(), [110, 50, 3, 0]);
single.pan(10000, -10000);
assert.deepEqual(single.pose(), [352, -152, 3, 0]);
single.get('Stack', 'onAreaChange')({}, { width: 800, height: 400 });
assert.equal(single.view.offsetX, 152);
single.pinch(1/3);
assert.deepEqual(single.pose(), [0, 0, 1, 0]);
close();
const group = open(pictures, 1);
assert.equal(group.get('Swiper', 'loop'), false);
assert.equal(group.image('thumb-1').create, 'https://i0.hdslb.com/two.png@512w');
group.decode('original-1', 1600, 400);
group.pinch(2);
group.pan(100, 100);
assert.deepEqual(group.pose(), [100, 0, 2, 1]);
group.get('Swiper', 'onChange')(2);
assert.deepEqual(group.pose(), [100, 0, 2, 1]);
group.pinch(0.5);
group.get('Swiper', 'onChange')(3);
group.render();
group.decode('thumb-3', 400, 1600);
group.pinch(2);
group.pan(100, 100);
assert.deepEqual(group.pose(), [0, 100, 2, 3]);
group.get('LongPressGesture', 'onAction', -1)();
group.render();
assert.equal(group.get('Menu', 'params').url, 'https://i0.hdslb.com/four.png');
group.get('Menu', 'params').onClose();
assert.equal(flags.at(-1)[1], true, 'closing actions must not clear playback visibility');
close();
assert.equal(flags.length, 4);
console.log('PASS comment preview entries, original URLs, sustained pan, shared long-press and playback ownership.');
