const fs = require('node:fs');
const vm = require('node:vm');
const assert = require('node:assert/strict');
const ts = require('D:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const base = 'entry/build/default/cache/default/default@CompileArkTS/esmodule/debug/entry/src/main/ets/';
const context = { exports: {}, LengthMetrics: { vp: x => x },
  Color: { Transparent: 0 }, ScrollEffectType: { GRADIENT_BLUR: 2 } };
function evaluate(source) {
  vm.runInNewContext(ts.transpileModule(source, {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
  }).outputText, context);
}
evaluate(fs.readFileSync(base + 'utils/HeaderStyle.ts', 'utf8').replace(/^import .*;\r?\n/gm, ''));
const { gradientTitleBarStyle } = context.exports;
let calls = [];
const component = name => new Proxy({}, { get: (_, key) => (...args) => calls.push([name, key, ...args]) });
for (const name of ['Column', 'List', 'ListItem', 'WaterFlow', 'If', 'ForEach', 'FlowItem', 'Text', 'Refresh']) context[name] = component(name);
context.LazyForEach = {
  create: (_id, _owner, items, build) => items.forEach(build),
  pop() {}
};
Object.assign(context, { ClickEffectLevel: { LIGHT: 0 }, BarState: { Off: 0 }, EdgeEffect: { Spring: 0 } });
const source = fs.readFileSync(base + 'pages/FavoritesPage.ts', 'utf8');
const ast = ts.createSourceFile('FavoritesPage.ts', source, ts.ScriptTarget.Latest, true);
const page = ast.statements.find(n => ts.isClassDeclaration(n) && n.name.text === 'FavoritesPage');
const names = ['FolderContent', 'FolderDetailView', 'refreshIndicator', 'swipeDelete', 'resourceKey'];
const methods = page.members.filter(n => ts.isMethodDeclaration(n) && names.includes(n.name.getText(ast)))
  .map(n => n.getText(ast)).join('\n');
Object.assign(context, {
  PageMode: { FOLDER_LIST: 0, FOLDER_DETAIL: 1 }, RefreshStatus: { OverDrag: 2, Done: 4 },
  HomeRefreshIndicator: class { constructor(_owner, options) { calls.push(['indicator', 'create', options]); } },
  SwipeDelete: class { constructor(_owner, options) { calls.push(['swipe', 'create', options]); } },
  ViewPU: { create() {} }
});
evaluate('export class Subject { ' + methods + ' }');
const arg = (name, method) => calls.find(c => c[0] === name && c[1] === method)[2];
function checkIndicator(status, columns, detail, editing) {
  calls = [];
  let target = '';
  const subject = Object.assign(new context.exports.Subject(), {
    globalStatusBarHeight: status, bottomInset: 20, columnCount: columns, pageMode: detail ? 1 : 0,
    isRefreshing: false, refreshReady: false, managing: editing, removing: false,
    folderPages: [{ refreshing: false }], folderSources: [[{id: 1}]], folderScroller() {}, FolderCard() {},
    resourceList: [{id: 11, type: 12}], resourceDataSource: [{id: 11, type: 12}], resourceHasMore: false,
    observeComponentCreation2: fn => fn(1, true), ifElseBranchUpdateFunction: (_, fn) => fn(),
    VideoCard() {}, confirmRemoval(key) { target = key; }
  });
  if (detail) subject.FolderDetailView(); else subject.FolderContent(0);
  assert.equal(arg('Refresh', 'pullToRefresh'), !editing);
  const options = arg('Refresh', 'create');
  const onState = arg('Refresh', 'onStateChange');
  if (detail) {
    const swipe = arg('ListItem', 'swipeAction').end;
    if (editing) assert.equal(swipe, undefined, 'swiping is disabled while selecting');
    else {
      swipe();
      const action = arg('swipe', 'create');
      action.onConfirm();
      assert.equal(target, 'resource:11:12', 'swipe calls confirmation for the exact row');
    }
  }
  if (editing) return;
  for (const phase of ['ready', 'refreshing', 'idle']) {
    calls = [];
    onState(phase === 'ready' ? context.RefreshStatus.OverDrag : context.RefreshStatus.Done);
    options.refreshing.changeEvent(phase === 'refreshing');
    options.builder();
    const props = arg('indicator', 'create');
    assert.ok(props.topInset >= status + 56, 'pull indicator clears the header');
    assert.equal(props.ready, phase === 'ready');
    assert.equal(props.refreshing, phase === 'refreshing');
  }
}
for (const status of [0, 24, 40, 48]) {
  const mask = gradientTitleBarStyle(true).originalStyle.backgroundStyle;
  const nativeBottom = status + 56 + mask.maskExtraHeight;
  for (const columns of [1, 2]) {
    for (const detail of [false, true]) {
      for (const editing of [false, true]) checkIndicator(status, columns, detail, editing);
    }
    for (const state of ['loading', 'loaded', 'empty']) {
      calls = [];
      const subject = new context.exports.Subject();
      Object.assign(subject, { globalStatusBarHeight: status, columnCount: columns,
        isLoadingResources: state === 'loading', resourceList: state === 'empty' ? [] : [{ id: 1 }],
        resourceDataSource: state === 'empty' ? [] : [{ id: 1 }],
        resourceHasMore: false, isDarkMode: true, bottomInset: 20,
        observeComponentCreation2: fn => fn(1, true),
        ifElseBranchUpdateFunction: (_, fn) => fn(),
        forEachUpdateFunction: (_, items, fn) => items.forEach(fn),
        SkeletonVideoCard() {}, VideoCard() {} });
      subject.FolderDetailView();
      const offset = state === 'empty'
        ? calls.find(c => c[0] === 'Text' && c[1] === 'margin')[2].top
        : calls.find(c => c[0] === 'List' && c[1] === 'contentStartOffset')[2] +
          calls.find(c => c[0] === 'List' && c[1] === 'padding')[2].top;
      assert.ok(offset >= nativeBottom, `${state}, ${columns} columns, status=${status}: content overlaps native mask`);
      if (state !== 'empty') {
        assert.ok(!calls.some(c => c[0] === 'Column' && c[1] === 'padding'),
          'the scrolling viewport must remain full height for native header underlap');
      }
    }
  }

}
assert.equal(gradientTitleBarStyle(true).originalStyle.backgroundStyle.maskExtraHeight, 0);
console.log('PASS: compiled favorites refresh and swipe builders, loading/content/empty states, one/two columns, visible/hidden status bar, and native gradient clearance.');
