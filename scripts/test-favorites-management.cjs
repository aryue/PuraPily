const fs = require('node:fs');
const vm = require('node:vm');
const assert = require('node:assert/strict');
const ts = require('D:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const path = 'entry/build/default/cache/default/default@CompileArkTS/esmodule/debug/entry/src/main/ets/pages/FavoritesPage.ts';
const ast = ts.createSourceFile(path, fs.readFileSync(path, 'utf8'), ts.ScriptTarget.Latest, true);
const cls = ast.statements.find(n => ts.isClassDeclaration(n) && n.name.text === 'FavoritesPage');
const names = ['enterManagement', 'selectableKeys', 'reconcileSelection', 'folderCreated', 'selectAll', 'toggleKey', 'confirmRemoval', 'endManagement', 'folderKey', 'resourceKey'];
const methods = cls.members.filter(n => names.includes(n.name?.getText(ast))).map(n => n.getText(ast)).join('\n');
const calls = [];
const ctx = {exports: {}, PageMode: { FOLDER_DETAIL: 1 }, AppStorage: { get: () => 'account' },
  VideoCardFeedback: {isDismissed: bvid => bvid === 'hidden'},
  isDefaultFavoriteFolder: item => item.is_default || item.title === '默认收藏夹',
  deleteFavoriteFolder: async (id, cookie) => { calls.push(['folder', id, cookie]); return true; },
  setSeasonFollowed: async id => calls.push(['show', id]),
  setCollectionFavorited: async id => { calls.push(['collection', id]); throw Error('offline'); },
  batchDealFavResource: async (...args) => { calls.push(args); return true; }};
vm.runInNewContext(ts.transpileModule('export class Page {' + methods + '}', {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
}).outputText, ctx);
(async () => {
  let answer = 0;
  const page = Object.assign(new ctx.exports.Page(), { pageMode: 0, activeTabIndex: 1, isLoggedIn: true, sessionCookie: 'account',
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
  page.resourceList = [{id: 42, type: 12}, {id: 43, type: 2, bvid: 'hidden'}];
  page.selectAll();
  assert.deepEqual(Array.from(page.selectedKeys), ['resource:42:12'], 'select-all must not remove invisible feedback rows');
  page.selectedKeys = [];
  page.resourceList = [{id: 42, type: 12}];
  page.selectAll();
  await page.confirmRemoval();
  assert.deepEqual(calls.at(-1), [42, 12, undefined, '12', 'account']);
  assert.equal(page.resourceList.length, 0);
  assert.equal(page.managing, false);
  assert.equal(page.folderKey({id: 1, title: '默认收藏夹'}), '');
  page.resourceList = [{id: 7, type: 2}, {id: 7, type: 12}, {id: 8, type: 2}];
  page.resourceHasMore = true;
  page.resourcePage = 1;
  const beforeSwipe = calls.length;
  answer = 0;
  await page.confirmRemoval('resource:7:12');
  assert.equal(calls.length, beforeSwipe, 'cancelled swipe must not mutate');
  answer = 1;
  await page.confirmRemoval('resource:7:12');
  assert.deepEqual(calls.at(-1), [7, 12, undefined, '12', 'account']);
  assert.deepEqual(page.resourceList.map(item => item.type), [2, 2], 'swipe targets one type in one folder');
  assert.equal(page.resourcePage, 0, 'partially emptied first page re-reads the boundary');
  assert.equal(page.managing, false);
  await page.confirmRemoval('resource:7:12');
  assert.equal(calls.length, beforeSwipe + 1, 'stale swipe key cannot be submitted twice');
  page.pageMode = 0;
  page.activeTabIndex = 0;
  page.folderPages = [{ folders: [{id: 1, title: 'renamed', is_default: true}] }];
  page.creating = true;
  page.folderCreated({id: 2, title: 'new'});
  assert.equal(page.creating, false);
  assert.equal(page.folderPages[0].folders[1].id, 2);
  page.enterManagement();
  page.selectAll();
  assert.deepEqual(Array.from(page.selectedKeys), ['folder:2']);
  page.selectedKeys.push('folder:1');
  await page.confirmRemoval();
  assert.deepEqual(calls.at(-1), ['folder', 2, 'account']);
  assert.equal(page.folderPages[0].folders.length, 1, 'default folder survives even a stale selection');
  page.folderPages[0].folders.push({id: 3, title: 'next'});
  page.enterManagement();
  page.selectAll();
  page.getUIContext = () => ({getPromptAction: () => ({showDialog: async () => {
    page.sessionCookie = 'changed';
    return {index: 1};
  }})});
  const beforeChanged = calls.length;
  await page.confirmRemoval();
  assert.equal(calls.length, beforeChanged, 'a confirmation from an expired session cannot delete');
  console.log('PASS favorites management: create, default protection, cancel, scoped swipe, session changes and partial failure.');
})().catch(e => { console.error(e); process.exitCode = 1; });
