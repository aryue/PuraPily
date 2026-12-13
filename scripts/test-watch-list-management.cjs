// Offline: run the actual ETS methods against a stub HTTP transport, never a user session.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const ts = require('D:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const source = name => fs.readFileSync(path.join(__dirname, '../entry/src/main/ets', name + '.ets'), 'utf8')
  .replace(/\r\n/g, '\n');

const calls = [], messages = [];
const cookie = 'SESSDATA=mock_session; bili_jct=1234abcd';
let session = cookie, destroyed = 0, answer = 1, dialogCount = 0;
let respond = async () => ({ responseCode: 200, result: '{"code":0}' });
const context = {
  Set, Array, logInfo() {}, logError() {}, logWarn() {},
  AppStorage: { get: () => session }, VibrateUtils: { vibrateTime() {} },
  VideoCardFeedback: { isDismissed: () => false },
  http: { RequestMethod: { POST: 'POST' }, createHttp: () => ({
    request(url, options) {
      calls.push({ url, ...options });
      return respond(options.extraData);
    },
    destroy() { destroyed++; }
  }) }
};
function evaluate(src) {
  const scope = { ...context, exports: {} };
  vm.runInNewContext(ts.transpileModule(src.replace(/^import .*;$/gm, ''), {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
  }).outputText, scope);
  Object.assign(context, scope.exports);
}
function methods(file, names) {
  const src = source(file).replace(/export struct /, 'export class ').replace('  @Builder\n  emptyFooter() {}', '').split('  @Builder\n')[0] + '\n}';
  const tree = ts.createSourceFile(file + '.ts', src, ts.ScriptTarget.Latest, true);
  const cls = tree.statements.find(c => ts.isClassDeclaration(c) && c.name.text === file.split('/').pop());
  const body = names.map(name => cls.members.find(m => ts.isMethodDeclaration(m) && m.name.text === name).getText(tree));
  evaluate('export class Subject {\n' + body.join('\n') + '\n}');
  return new context.Subject();
}

evaluate(source('api/FeedbackService').match(/export function extractCsrfFromCookie\([^]*?\n\}/)[0]);
for (const name of ['model/WatchHistoryItem', 'api/BilibiliHistoryApi', 'model/WatchHistoryHelper',
  'services/WatchListRemoval']) evaluate(source(name));

const video = (aid, title) => context.WatchHistoryItem.fromBilibiliHistory({ aid, title, business: 'archive' });
const a = video(42, '猫'), b = video(43, '狗');
const series = context.WatchHistoryItem.fromBilibiliHistory({
  aid: 42, kid: 91, business: 'pgc', title: '猫与狗', bangumi: { ep_id: 81, season: { season_id: 91 } }
});
const prompt = {
  async showDialog() { dialogCount++; return { index: answer }; },
  showToast({ message }) { messages.push(message); }
};
const ui = { getPromptAction: () => prompt, getFocusController: () => ({ clearFocus() {} }) };
const api = context.BilibiliHistoryApi.getInstance();
const helper = context.WatchHistoryHelper.getInstance();
const scroller = { closeAllSwipeActions() {} };
const ok = { responseCode: 200, result: '{"code":0}' };
const failed = { responseCode: 200, result: '{"code":-111}' };

(async () => {
  assert.equal(a.historyKey, 'archive_42');
  assert.equal(series.historyKey, 'pgc_91');
  assert.equal(context.WatchHistoryItem.fromBilibiliHistory({ aid: 42, business: 'pgc' }).historyKey, '',
    'never replace a missing season id with the aid');
  assert.equal(await api.deleteHistoryItem('archive_42,pgc_91', cookie), false);
  assert.equal(await api.removeWatchLater(-1, cookie), false);
  assert.equal(await api.deleteHistoryItem(a.historyKey, 'SESSDATA=no_csrf'), false);
  assert.equal(calls.length, 0);

  const history = methods('pages/WatchHistoryPage', ['filterHistory', 'onFilteredItemsChanged', 'finishEdit',
    'selectableKeys', 'selectAll', 'allSelected', 'enterEdit', 'confirmDelete', 'consumeBack', 'getHistoryContentTop',
    'getSearchBarTopOffset']);
  let visible = [];
  Object.assign(history, {
    historyPageActive: true, historyRequestVersion: 1, loadedHistoryCookie: cookie, helper, historyScroller: scroller,
    historyList: [a, b, series], selectedIds: new Set(), searchText: '猫', showSearchBar: true,
    searchInputController: { stopEditing() {} }, searchDebounceTimer: -1, globalStatusBarHeight: 32,
    getUIContext: () => ui, historyDataSource: { replaceForViewport(rows) { visible = rows; }, getRawItems: () => visible }
  });
  Object.defineProperty(history, 'filteredItems', {
    get: () => visible, set(rows) { visible = rows; history.onFilteredItemsChanged(); }
  });
  helper.setCookie(cookie);
  helper.cachedHistory = history.historyList.slice();
  history.filterHistory();
  history.enterEdit();
  history.selectAll();
  assert.deepEqual([...history.selectedIds], ['archive_42', 'pgc_91'], 'all means only the filtered list');
  assert.equal(history.getHistoryContentTop(), 144);
  assert.equal(history.consumeBack(), true);
  assert.equal(history.selectedIds.size, 0);
  history.enterEdit();
  history.selectAll();
  answer = 0;
  await history.confirmDelete(visible);
  assert.equal(calls.length, 0);
  assert.equal(history.selectedIds.size, 2);
  answer = 1;
  respond = async form => form.includes('pgc_91') ? failed : ok;
  await Promise.all([history.confirmDelete(visible), history.confirmDelete(visible)]);
  assert.equal(dialogCount, 2, 'second simultaneous tap is ignored');
  assert.deepEqual(calls.map(c => c.extraData), ['kid=archive_42&csrf=1234abcd', 'kid=pgc_91&csrf=1234abcd']);
  assert.ok(calls.every(c => c.url.endsWith('/x/v2/history/delete') && c.method === 'POST' && c.header.Cookie === cookie));
  assert.deepEqual(history.historyList, [b, series]);
  assert.deepEqual(helper.cachedHistory, [b, series]);
  assert.deepEqual([...history.selectedIds], ['pgc_91']);
  assert.equal(history.isEditMode, true);
  respond = async () => ok;
  await history.confirmDelete(visible);
  assert.equal(history.isEditMode, false);
  assert.deepEqual(helper.cachedHistory, [b]);

  const later = methods('pages/WatchLaterPage', ['confirmRemove', 'consumeBack', 'finishEdit', 'enterEdit',
    'toggle', 'selectAll', 'allSelected', 'selectableKeys', 'open']);
  let rows = [a, b];
  Object.assign(later, { state: 'ready', revision: 1, cookie, scroller, selected: new Set(), getUIContext: () => ui,
    items: { getRawItems: () => rows, reloadItems(items) { rows = items; } } });
  later.toggle(a);
  later.open(b);
  assert.equal(later.allSelected(), true);
  const pending = later.confirmRemove(rows);
  session = 'changed-before-confirmation';
  await pending;
  assert.equal(calls.length, 3);
  session = cookie;
  respond = async form => form.startsWith('aid=43&') ? { responseCode: 403, result: '' } : ok;
  await later.confirmRemove(rows);
  assert.ok(calls.slice(3).every(c => c.url.endsWith('/x/v2/history/toview/del')));
  assert.deepEqual(calls.slice(3).map(c => c.extraData), ['aid=42&csrf=1234abcd', 'aid=43&csrf=1234abcd']);
  assert.deepEqual(rows, [b]);
  assert.deepEqual([...later.selected], ['43']);
  assert.equal(later.consumeBack(), true);
  respond = async () => { throw Error('offline'); };
  await later.confirmRemove(rows);
  assert.deepEqual(rows, [b]);
  respond = async () => ok;
  await later.confirmRemove(rows);
  assert.equal(later.state, 'empty');
  assert.equal(destroyed, calls.length);
  let count = 0;
  await context.removeWatchEntries(ui, [a, b], false, () => session === cookie,
    async () => { count++; session = 'changed-after-first'; return true; });
  assert.equal(count, 1, 'replaced session stops the rest of the batch');

  const card = methods('components/VideoListItem', ['rowHeight', 'coverWidth']);
  for (const width of [248, 320, 440, 650]) {
    Object.assign(card, { managed: true, availableWidth: width, selectable: false });
    const size = [card.coverWidth(), card.rowHeight()];
    card.selectable = true;
    assert.deepEqual([card.coverWidth(), card.rowHeight()], size);
  }
  // Swipe actions occupy a whole ListItem, but the card only occupies its padded centre.
  const swipe = source('components/SelectionDock').split('export struct SwipeDelete')[1];
  assert.match(swipe, /@StorageProp\('cardListMargin'\)/);
  assert.match(swipe, /\.layoutWeight\(1\)\.backgroundColor\(DANGER\)/);
  const padding = src => src.match(/\.padding\((\{ top: this\.cardListMargin[^}]*\})\)/)[1];
  for (const cardListMargin of [0, 6, 12, 19]) {
    const insets = src => vm.runInNewContext('(' + padding(src) + ')', { cardListMargin, showDivider: false });
    const actionInsets = insets(swipe), cardInsets = insets(source('components/VideoListItem'));
    assert.equal(actionInsets.top, cardInsets.top);
    assert.equal(actionInsets.bottom, cardInsets.bottom);
  }
  const page = source('pages/WatchHistoryPage');
  assert.doesNotMatch(page, /longPull|释放打开搜索/);
  assert.match(page, /HomeRefreshIndicator\(\{ topInset: this.getHistoryContentTop\(\)/);
  for (const name of ['WatchHistoryPage', 'WatchLaterPage']) {
    const text = source('pages/' + name);
    assert.match(text, /\.swipeAction\(\{ end:/);
    assert.match(text, /SelectionDock\(\{/);
    assert.match(text, /managed: true/);
  }
  console.log('PASS watch-list-management: filtered selection, geometry, cancel, duplicate taps, partial failures, CSRF and session changes');
})().catch(err => { console.error(err); process.exitCode = 1; });
