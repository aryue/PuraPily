const fs = require('node:fs');
const vm = require('node:vm');
const assert = require('node:assert/strict');
const ts = require(process.env.ARK_TYPESCRIPT || 'D:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const source = fs.readFileSync('entry/src/main/ets/pages/VideoPlayerPage.ets', 'utf8').replace(/\r\n/g, '\n');
function between(start, end) {
  const a = source.indexOf(start), b = source.indexOf(end, a + start.length);
  assert.ok(a >= 0 && b > a, start);
  return source.slice(a, b);
}
const context = { exports: {}, Curve: { EaseInOut: 'ease-in-out' }, logInfo() {},
  // Preview retries are unrelated to mode geometry and must not keep this test alive.
  setTimeout() {} };
vm.runInNewContext(ts.transpileModule(fs.readFileSync('entry/src/main/ets/utils/PlaybackViewport.ets', 'utf8'), {
  compilerOptions: { module: ts.ModuleKind.CommonJS }
}).outputText, context);
Object.assign(context, context.exports);
vm.runInNewContext(ts.transpileModule(`export class Page {
  ${between('  private portraitPlateByArea():', '  /**\n   * ⭐ 全屏相关的圆角')}
  ${between('  private effectiveScaleMode(', '  private onPlaybackViewportChanged(')}
  ${between('  private referenceAreaHeight():', '  private referenceFullscreenButtonTop(')}
  ${between('  private referenceSetFeed(value:', '  private referenceStopFeedMotion()')}
}`, { compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 } }).outputText, context);
const close = (a, b) => assert.ok(Math.abs(a - b) < 1e-7, `${a} != ${b}`);
const p = new context.exports.Page();
Object.assign(p, { referenceLayout: true, referenceSafeTop: () => 40, referenceFeedComments: false,
  referenceFeedPortraitScaleScope: 'all', referencePanelOffset: 0 });
const box = () => [p.ovRectX() + (p.ovRectW() - p.ovVideoW()) / 2,
  p.ovRectY() + (p.ovRectH() - p.ovVideoH()) / 2, p.ovVideoW(), p.ovVideoH()];
// Check both buffer paths and the old 0.999 branch, with both possible cover axes.
for (const [cw, ch] of [[440, 744], [400, 850]]) {
  for (const ar of [9 / 16, 3 / 4, 16 / 9, 2.4]) {
    for (const mode of ['auto', 'fill']) {
      Object.assign(p, { cw, ch, ar, referenceFeedPortraitScaleMode: mode,
        referenceFeed: false, referenceFeedProgress: 0, referenceModeAnimating: false });
      const detail = box(), base = [p.portraitBaseW(), p.portraitBaseH()];
      p.referenceFeed = true; p.referenceModeAnimating = true;
      box().forEach((v, i) => close(v, detail[i]));
      let previous = box();
      const frames = [];
      for (const progress of [0, 0.25, 0.5, 0.75, 0.9989, 0.999, 0.9991, 1]) {
        p.referenceFeedProgress = progress;
        assert.equal(p.portraitScaleByTransform(), true, `${mode} must retain its buffer`);
        close(p.portraitBaseW(), base[0]); close(p.portraitBaseH(), base[1]);
        close(p.ovVideoW() / p.ovVideoH(), ar);
        close(base[0] * p.portraitScaleFactor(), p.ovVideoW());
        close(base[1] * p.portraitScaleFactor(), p.ovVideoH());
        const frame = box();
        if (progress >= 0.999 && progress <= 0.9991) {
          frame.forEach((v, i) => assert.ok(Math.abs(v - previous[i]) < 0.1, 'cover handoff jumped'));
        }
        previous = frame; frames.push([progress, frame]);
      }
      p.referenceModeAnimating = false;
      box().forEach((v, i) => close(v, previous[i]));
      p.referenceModeAnimating = true;
      for (const [progress, frame] of frames.reverse()) {
        p.referenceFeedProgress = progress;
        box().forEach((v, i) => close(v, frame[i]));
      }
      p.referenceFeed = false; p.referenceModeAnimating = false;
      assert.equal(p.portraitScaleByTransform(), true);
      box().forEach((v, i) => close(v, detail[i]));
    }
  }
}
// Render-side animation updates the model to its target immediately. A second
// Back before onFinish must not take the zero-distance shortcut and settle early.
const animations = [];
let releases = 0;
Object.assign(p, { referenceFeed: true, referenceFeedProgress: 1, referenceModeAnimating: false,
  referenceModeGen: 0, referenceFeedCommentGen: 0, referenceAlive: true,
  referenceCancelFeedPlayerTouch() {}, resetFullscreenVideo() {}, loadReferenceIntroExtras() {},
  referenceFeedNeighbor: () => ({ id: 'next' }), requestReferenceFeedPreview() {},
  releaseReferenceFeedPreview: () => { releases++; }, manageSB() {},
  getUIContext: () => ({ animateTo: (options, apply) => { animations.push(options); apply(); } }) });
p.referenceSetFeed(false);
assert.equal(p.referenceFeedProgress, 0);
assert.equal(p.referenceFeed, true);
assert.equal(p.referenceModeAnimating, true);
const generation = p.referenceModeGen;
p.referenceSetFeed(false);
assert.equal(p.referenceModeGen, generation, 'duplicate exit restarted or settled the animation');
assert.equal(p.referenceModeAnimating, true);
assert.equal(releases, 0);
p.referenceSetFeed(true);
animations[0].onFinish();
assert.equal(p.referenceModeAnimating, true, 'stale exit callback settled a reversed transition');
assert.equal(p.referenceFeed, true);
animations[1].onFinish();
assert.equal(p.referenceModeAnimating, false);
p.referenceSetFeed(false);
animations[2].onFinish();
assert.equal(p.referenceFeed, false);
assert.equal(p.referenceModeAnimating, false);
assert.equal(releases, 1);
for (const params of animations) {
  assert.equal(params.duration, 320);
  assert.equal(params.curve, 'ease-in-out');
  assert.equal(params.expectedFrameRateRange.expected, 120);
}
// Width/height, scale/position and overlay geometry all override animateTo when
// they have .animation(undefined). Verify every scope in both Surface branches.
const overlay = between('  buildPlayerOverlay() {', '      // ⭐ 切换早于首帧时');
const primary = overlay.slice(0, overlay.indexOf("      XComponent({ id: 'reference_feed_video_xc'"));
const spare = overlay.slice(primary.length);
for (const branch of [primary, spare]) {
  assert.equal((branch.match(/this\.referenceModeAnimating \? this\.referenceModeAnim\(\)/g) || []).length, 2);
}
assert.match(source, /\.position\(\{ x: this\.ovRectX\(\), y: this\.ovRectY\(\) \}\)[\s\S]{0,850}\.animation\(this\.referenceModeAnimating \? this\.referenceModeAnim\(\)/);
console.log('PASS: feed mode keeps a stable buffer, continuous cover geometry, shared motion in both slots, duplicate exit and reversal guards');
