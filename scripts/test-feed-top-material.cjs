const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const assert = require('node:assert/strict');
const ts = require(process.env.ARK_TYPESCRIPT ||
  'D:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');

const root = path.resolve(__dirname, '../entry/src/main/ets');
const read = file => fs.readFileSync(path.join(root, file), 'utf8').replace(/\r\n/g, '\n');

const page = read('pages/VideoPlayerPage.ets');
const topBar = read('components/PlayerTopBar.ets');
const glass = read('components/HeaderGlassControl.ets');
const back = read('components/HeaderBackButton.ets');
const settings = read('components/ReferencePortraitSettings.ets');

// 1) 默认关闭（去掉材质底板）、可持久化、开关事件落地。
assert.match(page, /@State\s+referenceFeedTopControlMaterial: boolean = false/,
  'material must default to off');
assert.match(page, /pf\.get\('feedTopControlMaterial', false\)/,
  'cold start must read the saved material toggle, defaulting to off');
assert.match(page, /pf\.put\('feedTopControlMaterial', this\.referenceFeedTopControlMaterial\)/,
  'toggling must persist the material preference');
assert.match(page, /key === 'feedTopMaterial'[\s\S]*?this\.referenceFeedTopControlMaterial = enabled[\s\S]*?saveFeedTopControlMaterial\(\)/,
  'the feedTopMaterial toggle must update state and save it');
assert.match(page, /topMaterial:\s*this\.referenceFeedTopControlMaterial/,
  'the page must feed the toggle into PlayerTopBar');

// 2) PlayerTopBar：只有「连刷竖屏」受开关控制，其他形态恒为材质。
function extractMethod(source, name) {
  const start = source.indexOf('  private ' + name + '(');
  assert.ok(start >= 0, name);
  let depth = 1;
  const open = source.indexOf('{', start);
  for (let i = open + 1; i < source.length; i++) {
    if (source[i] === '{') depth++;
    else if (source[i] === '}') depth--;
    if (depth === 0) return source.slice(start, i + 1);
  }
  throw new Error('unterminated ' + name);
}
const context = { exports: {} };
vm.runInNewContext(ts.transpileModule(`export class Bar { ${extractMethod(topBar, 'materialEnabled')} }`, {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
}).outputText, context);
const bar = new context.exports.Bar();
for (const [feed, landscape, topMaterial, expected] of [
  [true, false, false, false],   // 连刷竖屏 + 关材质 → 无底板（默认）
  [true, false, true, true],     // 连刷竖屏 + 开材质 → 保持现状
  [false, false, false, true],   // 普通竖屏不受影响
  [true, true, false, true],     // 横屏不受影响
  [false, true, false, true]
]) {
  Object.assign(bar, { feed, landscape, topMaterial });
  assert.equal(bar.materialEnabled(), expected, `feed=${feed} landscape=${landscape} topMaterial=${topMaterial}`);
}
// 返回按钮与所有图标控件都必须拿到 material 标志。
assert.match(topBar, /HeaderBackButton\(\{[^}]*material: this\.materialEnabled\(\)/,
  'the back button must honor the material toggle');
assert.ok((topBar.match(/material: this\.materialEnabled\(\)/g) || []).length >= 2,
  'every top-bar action control must honor the material toggle');

// 3) 两个控件默认材质 true（不破坏其它调用点），且真的有「无材质」渲染分支。
assert.match(glass, /@Prop material: boolean = true/);
assert.match(glass, /if \(!this\.material\) \{\s*this\.plainButton\(\)/,
  'HeaderGlassControl must skip the glass surface when material is off');
assert.match(back, /@Prop material: boolean = true/);
assert.match(back, /if \(!this\.material\) \{\s*this\.plainButton\(\)/,
  'HeaderBackButton must skip the glass surface when material is off');

// 4) 设置面板：仅连刷模式展示，走统一 onToggle 通道。
assert.match(settings, /@Link feedTopControlMaterial: boolean/);
assert.match(settings, /if \(this\.feedMode\) \{[\s\S]*?顶部控件材质[\s\S]*?feedTopMaterial/,
  'the material switch is a feed-only settings row');

// 5) 弹幕输入胶囊接入同一开关：关闭态 = 无模糊的极淡半透明底。
const input = read('components/NativeGlassInput.ets');
const preview = read('components/FeedPreviewChrome.ets');
assert.match(input, /@Prop clearGlass: boolean = false/);
const clearBranch = input.slice(input.indexOf('if (this.clearGlass)'), input.indexOf('} else if (!this.refractive)'));
assert.ok(clearBranch.includes("backgroundColor('#1F000000')"), '关闭态用极淡半透明底');
assert.ok(!/backgroundBlurStyle|systemMaterial|NativeGlassCapsule/.test(clearBranch),
  '关闭态不得挂模糊/玻璃材质');
// 连刷当前页与预览页两处弹幕输入胶囊都要跟随开关。
assert.match(page, /NativeGlassInput\(\{[^}]*clearGlass: !this\.referenceFeedTopControlMaterial/,
  'the active feed danmaku input must follow the material toggle');
assert.match(page, /clearDanmakuGlass: !this\.referenceFeedTopControlMaterial/,
  'the preview chrome must receive the same toggle');
assert.match(preview, /@Prop clearDanmakuGlass: boolean = false/);
assert.match(preview, /clearGlass: this\.clearDanmakuGlass/,
  'the preview danmaku input must follow the material toggle');

console.log('PASS: 连刷顶部控件材质开关默认关闭、仅连刷竖屏生效、持久化并透传到顶栏按钮；弹幕输入胶囊接入同一开关（关=无模糊极淡半透明底）。');
