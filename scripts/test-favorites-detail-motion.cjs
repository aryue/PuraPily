const fs = require('node:fs'), vm = require('node:vm'), assert = require('node:assert/strict');
const ts = require('D:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const path = 'entry/build/default/cache/default/default@CompileArkTS/esmodule/debug/entry/src/main/ets/pages/FavoritesPage.ts';
const ast = ts.createSourceFile(path, fs.readFileSync(path, 'utf8'), ts.ScriptTarget.Latest, true);
const cls = ast.statements.find(n => ts.isClassDeclaration(n) && n.name.text === 'FavoritesPage');
const shell = fs.readFileSync('entry/src/main/ets/components/NavRouteShell.ets', 'utf8');
assert.match(shell, /this\.routeName === 'FavoriteFolderPage'[\s\S]{1,120}navParams: this\.routeParam/);
assert.doesNotMatch(ast.text, /Swiper\.create|detailPager/, 'detail cannot be a horizontal pager');
const names = ['onFolderClick', 'onPageShown', 'onBackPress', 'endManagement', 'loadFolderResources',
  'onLoadMore', 'resourceKey', 'aboutToDisappear', 'checkLoginState'];
const methods = cls.members.filter(n => ts.isMethodDeclaration(n) && names.includes(n.name.getText(ast))).map(n => n.getText(ast)).join('\n');
const pending = [], moves = [], writes = [];
let revision = 0;
const cookie = 'SESSDATA=session';
const ctx = { exports: {}, AppStorage: { get: k => k === 'biliCookie' ? cookie : revision },
  AppNavigation: { pushUrl: async route => moves.push(route) }, extractMidFromCookie: () => '42',
  FavoritesDataService: { getInstance: () => ({ peekResources: () => undefined,
    rememberResources: (...args) => writes.push(args) }) },
  PageMode: { FOLDER_LIST: 0, FOLDER_DETAIL: 1 }, logError() {},
  getFavFolderResources: (id, page) => new Promise(resolve => pending.push({ id, page, resolve })) };
vm.runInNewContext(ts.transpileModule(`export class Subject { ${methods} }`, { compilerOptions: {module: ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2020} }).outputText,ctx);
const make = overrides => Object.assign(new ctx.exports.Subject(), {
  sessionCookie: cookie, isLoggedIn: true, loginResolved: true, userMid: 42, lastRevision: revision,
  pageMode: 0, currentFolderId: 0, folderRequestVersion: 0, folderPages: [{ generation: 0 }], resourceList: [],
  activeTabIndex: 0, folderScrollers: [{ y: 417 }]
}, overrides);
(async () => {
  const list = make();
  await Promise.all([list.onFolderClick({id: 1, title: 'one'}), list.onFolderClick({id: 2, title: 'two'})]);
  assert.equal(moves.length, 1, 'a double tap must push a single detail destination');
  assert.deepEqual(JSON.parse(JSON.stringify(moves[0])),
    { url: 'pages/FavoriteFolderPage', params: {folderId: 1, folderTitle: 'one', ownerMid: 42} });
  assert.equal(list.pageMode, 0);
  assert.equal(pending.length, 0, 'the parent list never loads the detail');
  const detail = make({pageMode: 1, currentFolderId: 1, navParams: moves[0].params});
  const first = detail.checkLoginState();
  assert.equal(detail.isLoadingResources, true);
  detail.managing = true;
  assert.equal(detail.onBackPress(), true, 'first back exits editing');
  assert.equal(detail.onBackPress(), false, 'normal system back is delegated to the route stack');
  detail.aboutToDisappear();
  pending.shift().resolve({medias: [{id: 1}], has_more: true}); await first;
  assert.equal(detail.resourceList.length, 0, 'response after pop cannot alter the outgoing page');
  assert.equal(writes.length, 0, 'or poison cached resources');

  list.onPageShown();
  assert.equal(list.folderScrollers[0].y, 417);
  await list.onFolderClick({id: 2, title: 'two'});
  assert.equal(moves.length, 2);
  const current = make({pageMode: 1, currentFolderId: 2, navParams: moves[1].params});
  const second = current.checkLoginState();
  const refresh = current.loadFolderResources(true);
  const stale = pending.shift(), fresh = pending.shift();
  fresh.resolve({medias: [{id: 2}], has_more: true}); await refresh;
  stale.resolve({medias: [{id: 1}], has_more: false}); await second;
  assert.equal(current.resourceList[0].id, 2);
  const retained = current.resourceList;
  const failed = current.loadFolderResources(true);
  pending.shift().resolve(null); await failed;
  assert.equal(current.resourceList, retained, 'failed refresh preserves cached resources');
  const append = current.onLoadMore(); const failedPage = pending.shift();
  failedPage.resolve(null); await append;
  const retry = current.onLoadMore(); const retryPage = pending.shift();
  assert.equal(failedPage.page, 2); assert.equal(retryPage.page, 2, 'failed append cannot skip a page');
  retryPage.resolve({medias: [{id: 2}, {id: 2, type: 12}], has_more: false}); await retry;
  assert.equal(current.resourceList.length, 2, 're-read boundary pages deduplicate by type and ID');
  const invalid = make({pageMode: 1, currentFolderId: 2, navParams: {ownerMid: 77}});
  await invalid.checkLoginState();
  assert.equal(pending.length, 0, 'a detail for the wrong owner cannot be loaded');
  let refreshes = 0;
  list.loadFolders = () => { refreshes++; };
  revision++;
  list.onPageShown();
  list.onPageShown();
  assert.equal(refreshes, 1, 'return after an actual mutation refreshes the retained list exactly once');
  console.log('PASS compiled favorites: independent destinations, back, request races, retained list, mutation refresh, owner and pagination.');
})().catch(e => { console.error(e); process.exitCode = 1; });
