const fs = require('node:fs');
const vm = require('node:vm');
const assert = require('node:assert/strict');
const ts = require(process.env.ARK_TYPESCRIPT || 'D:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const source = fs.readFileSync('entry/src/main/ets/pages/VideoPlayerPage.ets', 'utf8');
const from = source.indexOf('  private referenceAreaHeight():');
const to = source.indexOf('  private referenceFullscreenButtonTop(', from);
assert.ok(from >= 0 && to > from);
const context = { exports: {} };
vm.runInNewContext(ts.transpileModule(fs.readFileSync('entry/src/main/ets/utils/PlaybackViewport.ets', 'utf8'), {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
}).outputText, context);
Object.assign(context, context.exports);
vm.runInNewContext(ts.transpileModule(`export class Page { ${source.slice(from, to)} }`, {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
}).outputText, context);
const p = new context.exports.Page();
const close = (a, b, message) => assert.ok(Math.abs(a - b) < 1e-7, `${message}: ${a} != ${b}`);
Object.assign(p, { referenceSafeTop: () => 40, effectiveScaleMode: () => 'auto',
  referenceFeedProgress: 0, referenceFeedComments: false, mp: false });

// Pull real page geometry through the old 110/160vp ceilings, to each contain
// boundary: narrow video reaches available height; wider portrait reaches width.
for (const [cw, ch] of [[440, 744], [400, 850], [600, 960]]) {
  for (const ar of [9 / 20, 9 / 16, 3 / 4, 1, 16 / 9, 2.4]) {
    Object.assign(p, { cw, ch, ar, referencePanelOffset: 0 });
    const base = p.referenceDetailBaseHeight();
    const fittedHeight = Math.min(ch - 40, cw / ar);
    const expansion = Math.max(0, fittedHeight - base);
    let previousWidth = p.referenceMediaWidth();
    for (let drag = 0; drag <= Math.ceil(expansion) + 400; drag++) {
      p.referencePanelOffset = p.referencePanelDragOffset(drag);
      if (expansion > 0 && drag <= expansion) {
        close(p.referencePanelOffset, drag, 'no resistance before maximum visible size');
        close(p.referenceMediaHeight(), base + drag, 'video grows with the finger');
      }
      const width = p.referenceMediaWidth();
      assert.ok(width + 1e-7 >= previousWidth, 'continued pull must not shrink the video');
      assert.ok(width <= cw + 1e-7, 'contain keeps the full video visible');
      close(width / p.referenceMediaHeight(), ar, 'source aspect ratio');
      previousWidth = width;
    }
    close(p.referenceMediaHeight(), fittedHeight, 'maximum visible size is reachable');
    const threshold = Math.max(110, expansion);
    close(p.referencePanelDragOffset(threshold), threshold, 'continuous resistance boundary');
    close(p.referencePanelDragOffset(threshold + 20), threshold + 5, 'resistance after reaching the boundary');
    close(p.referencePanelDragOffset(threshold + 1000), threshold + 50, 'bounded over-pull');
    p.referencePanelOffset = p.referencePanelDragOffset(-10000);
    close(p.referenceDetailAreaHeight(), cw * 9 / 16, 'upward minimum remains screen-wide 16:9');
    p.referencePanelOffset = p.referencePanelDragOffset(0);
    close(p.referenceDetailAreaHeight(), base, 'return to resting geometry');
  }
}

// Existing settings/comment viewport and the feed endpoint keep their geometry.
Object.assign(p, { cw: 440, ch: 744, ar: 9 / 16, referencePanelOffset: 300, mp: true });
close(p.referenceAreaTop(), 40, 'settings top');
close(p.referenceAreaHeight(), 744 * 0.39 - 40, 'settings height');
p.mp = false; p.referenceFeedComments = true;
close(p.referenceAreaTop(), 40, 'comments top');
close(p.referenceAreaHeight(), 744 * 0.34, 'comments height');
p.referenceFeedComments = false; p.referencePanelOffset = 0; p.referenceFeedProgress = 1;
close(p.referenceAreaHeight(), 744, 'feed height');
close(p.referenceAreaTop(), context.feedMediaTop(440, 744, 9 / 16, true), 'feed position');
console.log('PASS: portrait pull reaches maximum visible video size before resistance, remains monotonic, and preserves viewport boundaries.');
