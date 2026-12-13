// Run after a Debug build. Exercise the emitted page builders, not a second implementation of their layout.
const fs = require('node:fs'), vm = require('node:vm'), assert = require('node:assert/strict');
const ts = require('D:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const base = 'entry/build/default/cache/default/default@CompileArkTS/esmodule/debug/entry/src/main/ets/';
const source = name => ts.createSourceFile(name, fs.readFileSync(base + name + '.ts', 'utf8'), ts.ScriptTarget.Latest, true);
const cls = source('pages/FavoritesPage').statements.find(n => ts.isClassDeclaration(n) && n.name.text === 'FavoritesPage');
const isDefault = source('api/FavoritesApi').statements.find(n => ts.isFunctionDeclaration(n) && n.name?.text === 'isDefaultFavoriteFolder');
const names = ['FolderScene', 'ManageButton', 'TabBar', 'folderActionsWidth', 'folderBackWidth', 'FolderCard',
  'folderSelection', 'folderKey', 'enterManagement', 'toggleKey'];
const methods = cls.members.filter(n => ts.isMethodDeclaration(n) && names.includes(n.name.text)).map(n => n.getText());
const nodes = [], controls = [], animations = [];
class Container { constructor(_, props) { props.content(); } }
const ctx = { exports: {}, PageHeader: Container, PageSurface: Container, PageWallpaper: class {}, HeaderBackButton: class {},
  HeaderGlassControl: class { constructor(_, props) { controls.push(props); } }, ViewPU: { create() {} },
  Context: { animation: v => { if (v) animations.push(v); } }, PageMode: { FOLDER_DETAIL: 1 } };
for (const name of ['Alignment', 'SafeAreaType', 'SafeAreaEdge', 'BarPosition', 'Curve', 'FlexAlign', 'TextAlign',
  'FontWeight', 'HitTestMode', 'Color', 'GesturePriority', 'ClickEffectLevel', 'HorizontalAlign', 'TextOverflow']) {
  ctx[name] = new Proxy({}, { get: (_, key) => key });
}
for (const name of ['Stack', 'Row', 'Column', 'Text', 'Image', 'Tabs', 'TabContent', 'If', 'ForEach', 'Gesture', 'LongPressGesture']) {
  ctx[name] = new Proxy({}, { get: (_, key) => value => {
    if (key === 'create') nodes.push({ name, value });
    else if (key !== 'pop') nodes.findLast(n => n.name === name)[key] = value;
  } });
}
vm.runInNewContext(ts.transpileModule(isDefault.getText() + '\nexport class Page {' + methods.join('\n') + '}', {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
}).outputText, ctx);
let opened = 0;
const page = Object.assign(new ctx.exports.Page(), {
  observeComponentCreation2: fn => fn(1, true), ifElseBranchUpdateFunction: (_, fn) => fn(),
  forEachUpdateFunction: (_, values, fn) => values.forEach(fn), getCoverByIndex: () => '', triggerHaptic() {},
  onFolderClick: folder => { opened = folder.id; }, selectedKeys: [], managing: false, loginResolved: true, isLoggedIn: true
});
const reset = () => { nodes.length = controls.length = animations.length = 0; };
for (const width of [280, 320, 340, 360, 400, 720]) {
  let baseline;
  for (const index of [0, 1, 0]) for (const populated of [true, false]) {
    reset();
    Object.assign(page, { pagerWidth: width, tabPosition: index, activeTabIndex: index,
      selectableKeys: () => populated ? ['key'] : [] });
    page.FolderScene(false);
    const rows = nodes.filter(n => n.name === 'Row');
    const slots = rows.filter(n => Number.isFinite(n.width) && !n.translate).map(n => n.width);
    assert.equal(slots.length, 2);
    assert.deepEqual(slots, baseline ??= slots, 'loading, switching or hiding the + button moved the tabs');
    const [left, right] = slots;
    const available = width - rows[0].padding.left - rows[0].padding.right - 2 * rows[0].value.space - left - right;
    if (width >= 320) assert.equal(left, right, 'tabs must center on the window');
    assert.ok(available >= 96 && left >= 40);
    assert.equal(controls.length, Number(index === 0) + Number(populated));
    assert.ok(controls.reduce((sum, c) => sum + (c.controlWidth ?? 40), controls.length === 2 ? 8 : 0) <= right);
    assert.deepEqual(nodes.filter(n => n.name === 'Column' && n.onClick).map(n => n.layoutWeight), [1, 1]);
    assert.deepEqual(nodes.filter(n => n.name === 'Text').map(n => n.textAlign), ['Center', 'Center']);
  }
}
const normal = { id: 2, title: '普通' }, protectedFolder = { id: 1, is_default: true, title: '已改名' };
function card(folder, expectedEnabled) {
  reset();
  page.FolderCard(folder);
  const outer = nodes.find(n => n.id === 'favorites-folder-' + folder.id);
  const check = nodes.find(n => n.id === 'favorites-check-' + folder.id);
  const body = nodes.find(n => n.name === 'Row' && n.translate);
  assert.equal(outer.enabled, expectedEnabled);
  assert.equal(outer.height, 144);
  assert.equal(body.translate.x, page.managing ? 32 : 0);
  assert.equal(check.translate.x, body.translate.x - 32);
  assert.equal(check.opacity, +page.managing);
  assert.deepEqual(animations.map(a => a.duration), page.da ? [0, 0] : [220, 220]);
  assert.equal(body.opacity, expectedEnabled ? 1 : 0.5);
  return outer;
}
card(protectedFolder, true).onClick();
assert.equal(opened, 1, 'the default folder remains usable outside management');
card(normal, true);
nodes.find(n => n.name === 'LongPressGesture').onAction();
assert.deepEqual(Array.from(page.selectedKeys), ['folder:2']);
opened = 0;
card(protectedFolder, false).onClick();
assert.equal(opened, 0);
assert.equal(nodes.find(n => n.id === 'favorites-protected-1').rotate.angle, -45);
assert.ok(!nodes.some(n => n.name === 'Image'));
assert.deepEqual(Array.from(page.selectedKeys), ['folder:2']);
page.da = true;
const selected = card(normal, true);
assert.equal(selected.accessibilitySelected, true);
assert.ok(nodes.some(n => n.name === 'Image' && n.fillColor === 'White'));
selected.onClick();
assert.equal(page.selectedKeys.length, 0);
console.log('PASS favorites: stable tab slots, centered labels, managed translation, protected slash and normal opening.');
