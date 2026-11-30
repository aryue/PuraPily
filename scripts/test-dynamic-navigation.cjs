const fs = require('node:fs');
const vm = require('node:vm');
const assert = require('node:assert/strict');
const ts = require('D:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const compiled = 'entry/build/default/cache/default/default@CompileArkTS/esmodule/debug/entry/src/main/ets/';
const read = file => fs.readFileSync(compiled + file, 'utf8');
const source = read('pages/DynamicsPage.ts');
const methods = ['playDynVideo', 'openDynDetail', 'openDynComments'].map(name => {
  const start = source.indexOf('    private ' + name + '(');
  assert.ok(start >= 0);
  let end = source.indexOf('{', start), depth = 1;
  while (depth) { end++; if (source[end] === '{') depth++; if (source[end] === '}') depth--; }
  return source.slice(start, end + 1);
}).join('\n');
const context = { exports: {}, prefetchVideoPlayback() {}, AppStorage: { get() { return 116; } }, promptAction: { showToast() {} },
  AppNavigation: { target: [], pushUrl(route) { this.target.push(route); return Promise.resolve(); } } };
vm.runInNewContext(ts.transpileModule('export class Page {' + methods + '}', {
  compilerOptions: { module: ts.ModuleKind.CommonJS }
}).outputText, context);
for (const videoId of ['BV1test123456', '12345678']) {
  for (const type of ['DYNAMIC_TYPE_AV', 'DYNAMIC_TYPE_WORD', 'DYNAMIC_TYPE_DRAW', 'DYNAMIC_TYPE_FORWARD']) {
    const routes = [];
    const page = new context.exports.Page();
    context.AppNavigation.target = routes;
    const video = { bvid: videoId, title: 'video', cover: 'cover' };
    const item = { type, idStr: 'dynamic-1', video: type === 'DYNAMIC_TYPE_AV' ? video : null,
      orig: type === 'DYNAMIC_TYPE_FORWARD' ? { type: 'DYNAMIC_TYPE_AV', video } : null };
    page.openDynDetail(item);
    assert.equal(routes.length, 1);
    assert.equal(routes[0].url, type === 'DYNAMIC_TYPE_AV' ? 'pages/VideoPlayerPage' : 'pages/DynamicDetailPage');
    if (type === 'DYNAMIC_TYPE_AV') assert.equal(routes[0].params.bvid, videoId);
    else assert.equal(routes[0].params.preload, item);
  }
}
const api = read('api/BilibiliApi.ts');
const parseStart = api.indexOf('function buildDynText(');
const parseEnd = api.indexOf('export async function getUpSpaceDynamics(', parseStart);
assert.ok(parseStart >= 0 && parseEnd > parseStart);
const publication = read('utils/DynamicPublication.ts');
const dateFunctions = read('utils/TimeFormat.ts') + publication.slice(publication.indexOf('export function dynamicPublicationText('));
context.logInfo = () => {};
vm.runInNewContext(ts.transpileModule(api.slice(parseStart, parseEnd) + dateFunctions, {
  compilerOptions: { module: ts.ModuleKind.CommonJS }
}).outputText, context);

const now = new Date(2026, 10, 30, 12).getTime() / 1000;
const season = { aid: 774623127, title: '更新的一集', cover: 'cover.jpg', duration_text: '09:12',
  stat: { play: '3.3万', danmaku: '109' }, jump_url: '//www.bilibili.com/video/av774623127' };
const raw = { id_str: '722805290583457809', type: 'DYNAMIC_TYPE_UGC_SEASON',
  basic: { comment_type: 1, comment_id_str: '774623127' },
  modules: { module_author: { mid: 774623127, name: '合集名', pub_action: '作者更新了合集', pub_ts: now - 12 * 86400 }, module_dynamic: {
    major: { type: 'MAJOR_TYPE_UGC_SEASON', ugc_season: season }
  } } };
const item = context.parseSpaceDynItem(raw);
assert.equal(item.video.title, season.title);
assert.equal(item.video.cover, season.cover);
assert.equal(item.video.durationText, season.duration_text);
assert.equal(item.video.play, 33000);
assert.equal(item.video.danmaku, 109);
assert.equal(item.commentIdStr, '774623127');
assert.equal(item.authorMid, 0, 'the author module carries the episode aid, not an uploader mid');
context.exports.openDynamicAuthor(item);
assert.equal(context.AppNavigation.target.at(-1).params.bvid, '774623127');
context.exports.openDynamicAuthor({ type: 'DYNAMIC_TYPE_AV', authorMid: 123, authorName: '作者' });
assert.equal(context.AppNavigation.target.at(-1).params.mid, 123);
const page = new context.exports.Page();
for (const [link, aid, expected] of [
  [season.jump_url, season.aid, '774623127'],
  ['', season.aid, '774623127'],
  [season.jump_url, undefined, '774623127'],
  ['//www.bilibili.com/video/BV1op8g6AEPu/?p=1', undefined, 'BV1op8g6AEPu']
]) {
  raw.modules.module_dynamic.major.ugc_season = { ...season, jump_url: link, aid };
  const update = context.parseSpaceDynItem(raw);
  context.AppNavigation.target = [];
  page.openDynDetail(update);
  page.openDynComments(update);
  assert.deepEqual(context.AppNavigation.target.map(route => [route.url, route.params.bvid, route.params.openComments]),
    [['pages/VideoPlayerPage', expected, false], ['pages/VideoPlayerPage', expected, true]]);
}
const forward = context.parseSpaceDynItem({ id_str: '42', type: 'DYNAMIC_TYPE_FORWARD', orig: raw });
assert.ok(forward.orig.video);
assert.equal(forward.video, null);
page.openDynDetail(forward);
assert.equal(context.AppNavigation.target.at(-1).url, 'pages/DynamicDetailPage');

const subtitle = context.exports.dynamicPublicationText;
assert.equal(subtitle(item, now), '11月18日 · 作者更新了合集');
assert.equal(subtitle({ ...item, pubAction: '' }, now), '11月18日 · 合集更新');
const plain = { type: 'DYNAMIC_TYPE_WORD', video: null };
for (const [age, expected] of [[59, '刚刚'], [60, '1分钟前'], [3600, '1小时前'],
  [86400, '1天前'], [3 * 86400, '3天前'], [3 * 86400 + 1, '11月27日']]) {
  assert.equal(subtitle({ ...plain, pubTs: now - age }, now), expected);
}
assert.equal(subtitle({ ...plain, pubTs: new Date(2025, 11, 31).getTime() / 1000 }, now), '2025年12月31日');
assert.equal(subtitle({ ...plain, pubTs: 0 }, now), '');
console.log('PASS: dynamic parsing, collection episode/comment routes, forwards and three-day publication dates.');
