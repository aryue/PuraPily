const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const ts = require(process.env.ARK_TYPESCRIPT || 'D:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const root = path.resolve('entry/build/default/cache/default/default@CompileArkTS/esmodule/debug/entry/src/main/ets');
const cache = new Map();
let getDetail;
function load(file) {
  if (cache.has(file)) return cache.get(file);
  const context = { exports: {}, require: name => name.includes('BilibiliApi')
    ? { getVideoDetail: (...args) => getDetail(...args) }
    : load(path.resolve(path.dirname(file), name + '.ts')) };
  vm.runInNewContext(ts.transpileModule(fs.readFileSync(file, 'utf8'), {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
  }).outputText, context, { filename: file });
  cache.set(file, context.exports);
  return context.exports;
}
const { RecommendItem } = load(path.join(root, 'model/RecommendItem.ts'));
const { recommendCoverRatio: ratio, recommendCoverUrl: cover, recommendWaterfallTop: top } =
  load(path.join(root, 'utils/RecommendLayout.ts'));
const raw = { param: '123', cover: '//i0.hdslb.com/land.jpg', ff_cover: '//i0.hdslb.com/portrait.jpg',
  player_args: { aid: 123, duration: 42, dimension: { width: 1080, height: 1920 } } };
const portrait = RecommendItem.fromAppApi(raw);
assert.equal(portrait.videoWidth, 1080);
assert.equal(portrait.videoHeight, 1920);
assert.equal(portrait.portraitConfirmed, true);
assert.equal(cover(portrait, true), 'https://i0.hdslb.com/portrait.jpg');
assert.equal(cover(portrait, false), 'https://i0.hdslb.com/land.jpg');
assert.equal(ratio(portrait, true), 9 / 16);
assert.equal(ratio(portrait, false), 16 / 9);
const missing = RecommendItem.fromAppApi({ ...raw, ff_cover: '' });
assert.equal(cover(missing, true), missing.coverUrl, 'missing ff_cover keeps the original image');
assert.equal(ratio(missing, true), 9 / 16, 'known portrait keeps its height without ff_cover');
const landscape = RecommendItem.fromAppApi({ ...raw, dimension: { width: 1920, height: 1080 } });
assert.equal(cover(landscape, true), landscape.coverUrl, 'top-level dimensions take precedence');
assert.equal(ratio(landscape, true), 16 / 9);
const rotated = RecommendItem.fromAppApi({ ...raw, dimension: { width: 1920, height: 1080, rotate: 90 } });
assert.equal(ratio(rotated, true), 9 / 16, 'rotation changes the displayed orientation');
const uri = RecommendItem.fromAppApi({ cover: raw.cover, ff_cover: raw.ff_cover,
  uri: 'bilibili://video/123?player_width=1920&player_height=1080&player_rotate=270' });
assert.equal(ratio(uri, true), 9 / 16, 'App feed dimensions can live on the navigation URI');
const web = RecommendItem.fromPopularApi({ pic: raw.cover, ff_cover: raw.ff_cover,
  dimension: { width: 900, height: 1200 } });
assert.equal(ratio(web, true), 3 / 4);
assert.equal(cover(web, true), portrait.ffCoverUrl);
const unknown = RecommendItem.fromAppApi({ ...raw, player_args: {} });
assert.equal(ratio(unknown, true), 16 / 9);
assert.equal(cover(unknown, true), unknown.coverUrl, 'ff_cover alone does not identify a portrait');
const stablePortrait = Object.assign(new RecommendItem(), portrait, { videoWidth: 0, videoHeight: 0 });
assert.equal(ratio(stablePortrait, true), 9 / 16, 'confirmed portrait survives a transient metadata gap');
assert.equal(cover(stablePortrait, true), portrait.ffCoverUrl);
assert.equal(ratio({ videoWidth: 1, videoHeight: 10000 }, true), 9 / 16, 'extremely tall metadata is bounded');

const items = [portrait, landscape, landscape, portrait, landscape];
const tops = items.map((_, index) => top(items, index, 2, 180, 12, 88, 'separator'));
assert.deepEqual(tops, [0, 0, 201.25, 402.5, 420], 'short cards fill the shortest column without row gaps');
assert.equal(top(items, 2, 1, 180, 12, 88, 'separator'), 621.25, 'pinch can switch to one column');
assert.equal(top([{ id: 'separator' }, landscape, portrait], 2, 2, 180, 12, 88, 'separator'), 128);

const read = file => fs.readFileSync(path.join('entry/src/main/ets', file), 'utf8');
const home = read('pages/HomePage.ets');
assert.match(home, /WaterFlow\(\{\s*scroller: this\.externalScroller!,\s*layoutMode: WaterFlowLayoutMode\.SLIDING_WINDOW,\s*sections: this\.feedSections\s*\}\)/,
  'one direct WaterFlow viewport serves grid and waterfall while preserving lazy viewport ownership');
assert.equal((home.match(/\.id\('home-recommend-flow'\)/g) || []).length, 1,
  'the shared WaterFlow has one stable frame-node identity');
assert.doesNotMatch(home, /home-recommend-scroll/,
  'a second look-up id cannot shadow the flow node used by rotation and cover-return geometry');
assert.match(home, /LazyForEach\(this\.dataSource,[\s\S]*?FlowItem\(\)\s*\{\s*this\.RecommendationItem\(item, index\)/);
assert.match(home, /waterfall: this\.recommendLayout === 'waterfall'/);
assert.match(home, /scrollToIndex\(this\.homeAnchorIndex, false, ScrollAlign\.START\)/,
  'rotation restores the card index instead of a column-dependent lazy offset');
assert.match(home, /\$\{item\.id\}_\$\{index\}_\$\{item\.videoWidth\}x\$\{item\.videoHeight\}_\$\{item\.ffCoverUrl\}/,
  'metadata updates invalidate a stale lazy item, while rotation leaves its key unchanged');
assert.match(home, /resizeImageUrl\(recommendCoverUrl\(item, this\.recommendLayout === 'waterfall'\)/,
  'the morph uses the same portrait image as the card');
assert.match(read('components/RecommendCardEntrance.ets'), /waterfall: this\.waterfall/);
assert.match(read('pages/ProfilePage.ets'), /setting-recommend-layout/);
for (const file of ['entryability/EntryAbility.ets', 'utils/ReferenceAppearance.ets']) {
  assert.match(read(file), /setOrCreate\('recommendLayout',.*'waterfall'.*'grid'/, 'cold start restores the setting');
}
const cardFile = path.join(root, 'components/VideoCardComponent.ts');
const card = ts.createSourceFile(cardFile, fs.readFileSync(cardFile, 'utf8'), ts.ScriptTarget.Latest, true);
const component = card.statements.find(n => ts.isClassDeclaration(n) && n.name.text === 'VideoCardComponent');
const lifecycle = ['aboutToAppear', 'aboutToReuse', 'bindCoverArtwork', 'usesWaterfall', 'coverArtwork', 'coverMorphId',
  'aboutToRecycle'].map(name =>
  component.members.find(n => ts.isMethodDeclaration(n) && n.name.getText(card) === name).getText(card));
const ctx = { exports: {}, recommendCoverUrl: cover, recommendCoverRatio: ratio,
  HomeCardMorph: { cardCoverId: id => 'home-card-cover-' + id },
  ...load(path.join(root, 'utils/ImageUrl.ts')) };
vm.runInNewContext(ts.transpileModule(`export class Subject {${lifecycle.join('\n')}}`, {
  compilerOptions: { module: ts.ModuleKind.CommonJS }
}).outputText, ctx);
const reused = new ctx.exports.Subject();
reused.recommendLayout = 'waterfall';
reused.aboutToReuse({ item: portrait, coverWidth: 640, waterfall: true });
reused.durationLabel = () => '0:42';
reused.aboutToAppear();
const mountedArtwork = reused.coverArtwork().url;
reused.coverWidth = 960;
assert.equal(reused.coverArtwork().url, mountedArtwork, 'rotation keeps the decoded thumbnail and live cover node');
reused.aboutToReuse({ item: portrait, coverWidth: 960, waterfall: true });
reused.aboutToAppear();
assert.equal(reused.coverArtwork().url, mountedArtwork, 'reattaching the same video during reflow preserves its artwork');
assert.equal(reused.waterfall, true);
reused.aboutToReuse({ item: landscape, coverWidth: 480 });
assert.equal(reused.waterfall, false, 'recycling does not leak a previous portrait style');
assert.match(reused.coverArtwork().url, /@480w$/, 'binding another video applies its current column width');
// The reusable body owns artwork, while each lazy item owns its own glass.
const entranceFile = path.join(root, 'components/RecommendCardEntrance.ts');
const entrance = ts.createSourceFile(entranceFile, fs.readFileSync(entranceFile, 'utf8'), ts.ScriptTarget.Latest, true);
const host = entrance.statements.find(n => ts.isClassDeclaration(n) && n.name.text === 'RecommendCardEntrance');
const geometry = ['updateCardSize', 'materialWidth', 'materialCoverHeight', 'materialHeight',
  'opaqueCoverHeight', 'materialGeometryKey'].map(name =>
  host.members.find(n => ts.isMethodDeclaration(n) && n.name.getText(entrance) === name).getText(entrance));
vm.runInNewContext(ts.transpileModule(`export class Plate {${geometry.join('\n')}}`, {
  compilerOptions: { module: ts.ModuleKind.CommonJS }
}).outputText, ctx);
const plate = Object.assign(new ctx.exports.Plate(), { item: portrait, waterfall: true, recommendLayout: 'waterfall',
  layoutWidth: 211, measuredWidth: 0, measuredHeight: 0 });
assert.equal(plate.materialHeight(), 211 * 16 / 9 + 88, 'estimate before the first layout');
plate.layoutWidth = 300;
assert.equal(plate.materialHeight(), 300 * 16 / 9 + 88, 'a new estimate applies before layout');
for (const [item, width, detail] of [[portrait, 211, 88], [landscape, 211, 68],
  [portrait, 178, 68], [landscape, 178, 88], [portrait, 211, 88]]) {
  reused.aboutToReuse({ item, coverWidth: 640, waterfall: true });
  plate.item = item;
  const height = width / ratio(item, true) + detail;
  plate.updateCardSize({ width, height });
  assert.equal(plate.materialCoverHeight(), width / ratio(item, true));
  assert.equal(plate.materialHeight(), height, 'both cover orientations include the entire metadata block');
}
const beforeRotation = reused.coverArtwork().url;
plate.updateCardSize({ width: 300, height: 300 * 16 / 9 + 88 });
assert.equal(reused.coverArtwork().url, beforeRotation, 'material resize preserves the decoded artwork');
plate.item = landscape;
plate.layoutWidth = 178.5;
plate.updateCardSize({ width: 178.5, height: 178.5 * 9 / 16 + 88 });
const narrowKey = plate.materialGeometryKey();
plate.updateCardSize({ width: 211, height: 207 });
assert.equal(plate.materialWidth(), 211, 'portrait return ignores a stale four-column estimate');
assert.equal(plate.materialHeight(), 207);
assert.notEqual(plate.materialGeometryKey(), narrowKey);
const portraitKey = plate.materialGeometryKey();
plate.updateCardSize({ width: 0, height: 0 });
assert.equal(plate.materialGeometryKey(), portraitKey, 'hidden layout cannot undo a valid measurement');
plate.updateCardSize({ width: 440, height: 315.5 });
plate.updateCardSize({ width: 240, height: 223 });
assert.equal(plate.materialWidth(), 240);
assert.equal(plate.opaqueCoverHeight(), 135, 'a temporary window-wide layout cannot push glass below the actual card');
assert.equal(plate.materialHeight(), 223);
const twoLines = plate.materialGeometryKey();
plate.updateCardSize({ width: 240, height: 203 });
assert.notEqual(plate.materialGeometryKey(), twoLines, 'a title reflow alone can resize glass');
plate.flyingCard = ctx.HomeCardMorph.cardCoverId(plate.item.id);
assert.equal(plate.opaqueCoverHeight(), 0, 'the flying cover exposes the whole plate');
assert.match(home, /layoutWidth: this\.cardWidthVp\(\)/);
const surface = read('components/RecommendCardEntrance.ets');
assert.doesNotMatch(read('components/VideoCardComponent.ets'), /NativeCardGlass/, 'glass cannot enter the reuse pool');
assert.match(surface, /ForEach\(\[this\.materialGeometryKey\(\)\]/);
assert.match(surface, /NativeCardGlass\(\{ surfaceWidth: this\.materialWidth\(\), surfaceHeight: this\.materialHeight\(\)/);
assert.match(surface, /\}\.width\('100%'\)\.height\(0\)\.clip\(false\)\.hitTestBehavior\(HitTestMode.None\)/,
  'the native material has zero layout height and cannot resize the waterfall item');
assert.match(surface, /\.onSizeChange\(.*this\.updateCardSize\(size\)/);
async function metadata() {
  const { prepareRecommendWaterfall: prepare } = load(path.join(root, 'services/RecommendWaterfall.ts'));
  const input = Array.from({ length: 10 }, (_, i) => Object.assign(new RecommendItem(), { id: String(i + 1), cid: 100 + i }));
  let running = 0, maximum = 0, requests = 0;
  getDetail = async id => {
    running++; requests++; maximum = Math.max(maximum, running);
    await new Promise(resolve => setTimeout(resolve, 1));
    running--;
    if (id === '2') throw Error('offline');
    return { aid: Number(id), bvid: 'BV' + id, cid: 99 + Number(id),
      dimension: { width: 1920, height: 1080 },
      pages: [{ cid: 99 + Number(id), cover: '//i0.hdslb.com/first.jpg',
        dimension: { width: 1080, height: 1920 } }] };
  };
  const result = await prepare(input, () => true);
  assert.equal(requests, 10);
  assert.equal(maximum, 4, 'detail requests are bounded, including cold start');
  assert.equal(result[0].ffCoverUrl, 'https://i0.hdslb.com/first.jpg');
  assert.equal(result[0].portraitConfirmed, true, 'detail preparation persists portrait confirmation');
  assert.equal(ratio(result[0], true), 9 / 16, 'the selected page supplies its own dimension');
  assert.equal(input[0].ffCoverUrl, '', 'async metadata does not mutate a published list');
  assert.equal(result[1].ffCoverUrl, '', 'failed metadata keeps the original card');
  const mismatch = await prepare([Object.assign(new RecommendItem(), { id: '1', cid: 999 })], () => true);
  assert.equal(mismatch[0].ffCoverUrl, '', 'another part must not supply its first frame');
  const wrongIdentity = await prepare([Object.assign(new RecommendItem(), { id: 'BVother' })], () => true);
  assert.equal(wrongIdentity[0].ffCoverUrl, '', 'another archive must not supply the image');
  let active = true;
  requests = 0;
  const pending = [];
  getDetail = id => { requests++; return new Promise(resolve => pending.push(() => resolve({ aid: Number(id), dimension: { width: 1080, height: 1920 } }))); };
  const cancelled = prepare(input, () => active);
  assert.equal(requests, 4);
  active = false;
  pending.forEach(resolve => resolve());
  await cancelled;
  assert.equal(requests, 4, 'switching back or refreshing stops queued metadata');
  console.log('PASS recommend waterfall: compiled model, cover selection, shortest-column geometry, reuse and bounded metadata');
}
metadata().catch(error => { console.error(error); process.exitCode = 1; });
