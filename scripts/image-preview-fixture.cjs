// Run after assembleHap: exercise the generated handlers, not a JS copy of their geometry.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const ts = require(path.join(process.env.DEVECO_SDK_HOME || 'D:/Program Files/Huawei/DevEco Studio/sdk',
  'default/openharmony/ets/build-tools/ets-loader/node_modules/typescript'));
const root = path.join(__dirname, '..');
const compiled = path.join(root, 'entry/build/default/cache/default/default@CompileArkTS/esmodule/debug/entry/src/main/ets');
const read = file => fs.readFileSync(path.join(compiled, file + '.ts'), 'utf8');
const compile = code => ts.transpileModule(code, {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
}).outputText;
const urls = { exports: {} };
vm.runInNewContext(compile(read('utils/ImageUrl')), urls);
const effects = { opacity: () => effects, scale: () => effects, combine: () => effects, animation: () => effects,
  asymmetric: () => effects };
const runtime = {
  observeComponentCreation2(fn) { fn(1, true); },
  ifElseBranchUpdateFunction(_, fn) { fn(); },
  forEachUpdateFunction(_, values, fn) { values.forEach(fn); }
};
function component(name, extra = {}) {
  const src = read('components/' + name);
  const ast = ts.createSourceFile(name + '.ts', src, ts.ScriptTarget.Latest, true);
  const cls = ast.statements.find(n => ts.isClassDeclaration(n) && n.name.text === name);
  const methods = cls.members.filter(ts.isMethodDeclaration).map(m => m.getText(ast));
  const scope = { exports: {}, ...urls.exports, ...extra };
  vm.runInNewContext(compile('export class Driver { ' + methods.join('\n') + '\n}'), scope);
  return Object.assign(new scope.exports.Driver(), runtime);
}

function gallery(previewUrls, thumbnailUrls, initialIndex = 0) {
  const calls = [];
  const scope = {
    setTimeout(fn) { fn(); }, Context: { animateTo(_, fn) { fn(); } }, curves: { interpolatingSpring() {} },
    TransitionEffect: effects, Curve: {}, Color: {}, Alignment: {}, HitTestMode: {}, ImageFit: {},
    GesturePriority: {}, GestureMode: {}, FlexAlign: {}, Visibility: { Visible: 1, Hidden: 0 },
    PreviewImageActions: class { constructor(_, params) { calls.push(['Menu', 'params', params]); } },
    ViewPU: { create() {} }
  };
  for (const node of ['Stack','Row','Column','Image','Text','LoadingProgress','Swiper','ForEach','If',
    'Gesture','GestureGroup','PanGesture','TapGesture','LongPressGesture','PinchGesture']) {
    scope[node] = new Proxy({}, { get: (_, attr) => (...args) => { calls.push([node, attr, ...args]); } });
  }
  const view = Object.assign(component('FullImagePreview', scope), {
    isShow: true, previewUrls, thumbnailUrls, imageAspects: new Map(), thumbIds: [],
    gallerySession: 0, initialIndex, viewWidth: 400, viewHeight: 800, flyScale: 1, flyOffsetX: 0, flyOffsetY: 0,
    setSystemBarsVisible() {}, swiperController: { changeIndex(i) { assert.equal(i, view.initialIndex); } }
  });
  view.onShowChange('isShow');
  function render() { calls.length = 0; view.previewBuilder(); }
  const get = (node, key, index = 0) => calls.filter(c => c[0] === node && c[1] === key).at(index)?.[2];
  const pose = () => [view.offsetX, view.offsetY, view.zoomScale, view.previewIndex];
  function image(id) {
    const nodes = calls.filter(c => c[0] === 'Image');
    const i = nodes.findIndex(c => c[1] === 'id' && c[2] === 'preview-' + id);
    if (i < 0) return;
    const next = nodes.findIndex((c, n) => n > i && c[1] === 'create');
    return Object.fromEntries(nodes.slice(i - 1, next < 0 ? undefined : next).map(c => c.slice(1)));
  }
  function decode(id, width, height, loadingStatus = 1) {
    const img = image(id);
    assert.ok(img, 'Missing image: ' + id);
    img.onComplete({ loadingStatus, width, height });
    render();
  }
  function pinch(factor, x = view.viewWidth/2, y = view.viewHeight/2) {
    const index = view.zoomScale > 1 ? -1 : view.previewIndex;
    const center = { pinchCenterX: x, pinchCenterY: y };
    get('PinchGesture','onActionStart',index)({ ...center, scale: 1 });
    get('PinchGesture','onActionUpdate',index)({ ...center, scale: factor });
    get('PinchGesture','onActionEnd',index)?.();
    render();
  }
  function pan(offsetX, offsetY, cancel = false) {
    get('PanGesture','onActionStart')({});
    get('PanGesture','onActionUpdate')({ offsetX, offsetY });
    get('PanGesture', cancel ? 'onActionCancel' : 'onActionEnd')?.();
    render();
  }
  render();
  return { view, render, get, pose, image, decode, pinch, pan };
}
module.exports = { component, gallery, root, read, ...urls.exports };
