// Run after assembleHap: exercise the ArkUI compiler's actual card/menu/footer callbacks.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const ts = require(process.env.ARK_TYPESCRIPT ||
  'D:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const base = 'entry/build/default/cache/default/default@CompileArkTS/esmodule/debug/entry/src/main/ets/';
const source = fs.readFileSync(base + 'pages/OfflineCachePage.ts', 'utf8').replace(/^import .*;\r?\n/gm, '');
let calls = [];
class ViewPU {
  observeComponentCreation2(callback) { callback(1, true); }
  ifElseBranchUpdateFunction(_index, callback) { callback(); }
  static create(instance) { instance.content?.(); }
}
class Surface {
  constructor(_view, params) { this.content = params.content; }
}
const c = {
  exports: {}, ViewPU, ChannelCardSurface: Surface, PageWallpaper: Surface,
  NativeComposerSurface: class extends Surface {
    constructor(parent, options) { super(parent, options); calls.push(['Panel', 'create', options]); }
  },
  Alignment: {}, HitTestMode: { None: 0, Block: 1, BLOCK_HIERARCHY: 2 }, GesturePriority: {}, GestureMode: {},
  ButtonType: {}, FontWeight: {}, TextOverflow: {}, TextAlign: {}, HorizontalAlign: {}, ProgressType: {},
  SafeAreaType: {}, SafeAreaEdge: {}, BarState: {}, EdgeEffect: {}, FlexAlign: {}, Placement: {}, Curve: {},
  TransitionEffect: { opacity: () => ({ animation: opts => opts }) }, LengthMetrics: { vp: n => n },
  CacheStatus: { COMPLETED: 'completed', DOWNLOADING: 'downloading', PAUSED: 'paused' },
  offlineSize: String, offlineTime: String, offlineQuality: () => '4K', offlineAction: () => '暂停',
  offlineResume: n => n, ordinaryCardColor: () => 0, pageBackgroundColor: () => 0
};
for (const name of ['Context', 'Stack', 'Row', 'Column', 'If', 'Menu', 'MenuItem', 'Button', 'List',
    'ListItemGroup', 'Image', 'Blank', 'Gesture', 'GestureGroup', 'TapGesture', 'LongPressGesture', 'Progress', 'Text']) {
  c[name] = new Proxy({}, { get: (_, key) => (...args) => { calls.push([name, key, ...args]); } });
}
require('./glass-material-test-stub.cjs')(c);
vm.runInNewContext(ts.transpileModule(source + '\nexport { OfflineRowCard };', {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
}).outputText, c);
const { OfflineRowCard, OfflineCachePage } = c.exports;
function render(Type, props) {
  calls = [];
  const view = Object.create(Type.prototype);
  const state = { dark: false, glass: false, disableAnimation: false, selected: false, wallpaper: false,
    columns: 1, mediaBytes: 0, current: null, ...props };
  for (const [key, value] of Object.entries(state)) Object.defineProperty(view, key, { value, writable: true });
  view.initialRender();
  return view;
}
const all = (type, key) => calls.filter(([n, k]) => n === type && k === key);
const first = (type, key) => all(type, key)[0]?.[2];
const row = status => ({ key: status, item: { status, title: '缓存视频', downloadedBytes: 12, totalBytes: 40 },
  position: 33, duration: 41 });

for (const width of [240, 296, 336, 354, 416, 640]) {
  for (const status of ['completed', 'downloading', 'paused']) {
    let normal;
    for (const editing of [false, true]) {
      render(OfflineRowCard, { row: row(status), editing, widthVp: width, selected: editing });
      const cover = all('Stack', 'width').find(x => Number.isFinite(x[2]))[2];
      const {left, right} = first('Row', 'padding');
      const text = width - left - right - cover - first('Row', 'create').space;
      const shift = first('Row', 'translate').x;
      assert.equal(first('Context', 'animation').expectedFrameRateRange.expected, 120);
      const height = Math.max(first('Row', 'constraintSize').minHeight, cover / first('Stack', 'aspectRatio') + 16);
      if (!editing) normal = { cover, text, height };
      else assert.deepEqual({ cover, text, height }, normal, 'selection must not reflow text or resize the cover');
      assert(text > 64 && right - shift >= 8);
      assert.equal(shift, editing ? 32 : 0);
      assert.equal(all('Button', 'bindMenu').length, editing ? 0 : 1);
      assert.equal(first('Stack', 'hitTestBehavior'), c.HitTestMode.None, 'decorative check must not steal taps');
    }
  }
}
for (const dark of [true, false]) {
  for (const immersive of [true, false]) {
    c.uiMaterial.isImmersiveMaterialSupported = () => immersive;
    const actions = [];
    render(OfflineRowCard, { row: row('completed'), dark, editing: false, widthVp: 416,
      activate: restart => actions.push(restart), selectItem: () => actions.push('selection'),
      remove: () => actions.push('confirmation') });
    const [, , contents, options] = all('Button', 'bindMenu')[0];
    contents.builder();
    assert.equal(options.borderRadius, first('Menu', 'radius'));
    if (immersive) assert.equal(options.systemMaterial.options.style, c.uiMaterial.ImmersiveStyle.REGULAR);
    else assert.equal(options.backgroundBlurStyle, c.BlurStyle.COMPONENT_THICK);
    for (const [, , click] of all('MenuItem', 'onClick')) click();
    assert.deepEqual(actions, [false, true, 'selection', 'confirmation']);
    first('TapGesture', 'onAction')();
    first('LongPressGesture', 'onAction')();
    assert.deepEqual(actions.slice(-2), [false, 'selection']);
    for (const bottomInset of [0, 28, 40]) {
      let endOffset;
      for (const editing of [false, true]) {
        const pending = [row('paused'), row('downloading')];
        render(OfflineCachePage, { dark, editing, pending, completed: [], bottomInset, topInset: 32,
          immersiveBar: immersive, selected: new Set(pending.map(r => r.key)), header() {}, itemRows() {} });
        const height = first('Row', 'height');
        assert.equal(first('Panel', 'create').rounding, height / 2);
        assert.equal(first('Panel', 'create').active, immersive);
        assert.equal(first('Row', 'backgroundBlurStyle'), immersive ? c.BlurStyle.NONE : c.BlurStyle.COMPONENT_REGULAR);
        const barBottom = first('Column', 'margin').bottom;
        assert(barBottom > bottomInset && first('List', 'contentEndOffset') >= height + barBottom + 8);
        if (!editing) endOffset = first('List', 'contentEndOffset');
        else {
          assert.equal(first('List', 'contentEndOffset'), endOffset, 'keep scroll extent when switching modes');
          const outer = first('Column', 'padding'), inner = first('Row', 'padding');
          const buttons = all('Text', 'width').reduce((sum, call) => sum + call[2], 0);
          const between = 4 * first('Row', 'create').space;
          assert(320 - outer.left - outer.right - inner.left - inner.right - buttons - between >= 20 + 6 + 4 * 14 * 1.2,
            'all actions and the longest select label must fit a 320vp window at 120%');
          assert.deepEqual(all('Text', 'id').map(x => x[2]), ['offline-pause', 'offline-resume', 'offline-delete']);
        }
      }
    }
  }
}
console.log('Offline glass, menu actions, cover/row invariants and footer clearance: OK');
