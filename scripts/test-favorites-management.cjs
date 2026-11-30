const fs = require('node:fs');
const vm = require('node:vm');
const assert = require('node:assert/strict');
const ts = require('D:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const path = 'entry/build/default/cache/default/default@CompileArkTS/esmodule/debug/entry/src/main/ets/pages/FavoritesPage.ts';
const ast = ts.createSourceFile(path, fs.readFileSync(path, 'utf8'), ts.ScriptTarget.Latest, true);
const cls = ast.statements.find(n => ts.isClassDeclaration(n) && n.name.text === 'FavoritesPage');
const names = ['selectAll', 'toggleKey', 'confirmRemoval', 'endManagement', 'folderKey', 'resourceKey'];
const methods = cls.members.filter(n => names.includes(n.name?.getText(ast))).map(n => n.getText(ast)).join('\n');
const calls = [];
const ctx = {exports: {}, PageMode: { FOLDER_DETAIL: 1 }, AppStorage: { get: () => 'account' },
  setSeasonFollowed: async id => calls.push(['show', id]),
  setCollectionFavorited: async id => { calls.push(['collection', id]); throw Error('offline'); },
  batchDealFavResource: async (...args) => { calls.push(args); return true; }};
vm.runInNewContext(ts.transpileModule('export class Page {' + methods + '}', {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
}).outputText, ctx);
(async () => {
  let answer = 0;
  const page = Object.assign(new ctx.exports.Page(), { pageMode: 0, activeTabIndex: 1, sessionCookie: 'account',
    followKeys: ['show:42', 'collection:42'], selectedKeys: [], resourceList: [], currentFolderId: 12,
    loadFolders: async () => {}, loadFolderResources: async () => {},
    getUIContext: () => ({ getPromptAction: () => ({showDialog: async () => ({index: answer}), showToast() {}}) }) });
  page.toggleKey('show:42');
  page.selectAll();
  await page.confirmRemoval();
  assert.equal(calls.length, 0);
  answer = 1;
  await page.confirmRemoval();
  assert.deepEqual(calls, [['show', 42], ['collection', 42]]);
  assert.deepEqual(Array.from(page.selectedKeys), ['collection:42']);
  page.endManagement();
  page.pageMode = 1;
  page.resourceList = [{id: 42, type: 12}];
  page.selectAll();
  await page.confirmRemoval();
  assert.deepEqual(calls.at(-1), [42, 12, undefined, '12']);
  assert.equal(page.resourceList.length, 0);
  assert.equal(page.managing, false);
  assert.equal(page.folderKey({id: 1, title: '默认收藏夹'}), '');
  console.log('PASS favorites management: cancel, scoped selection, partial failure and resource removal.');
})().catch(e => { console.error(e); process.exitCode = 1; });
