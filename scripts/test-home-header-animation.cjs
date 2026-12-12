const fs = require('node:fs');
const vm = require('node:vm');
const assert = require('node:assert/strict');
const ts = require('D:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const file = 'entry/build/default/cache/default/default@CompileArkTS/esmodule/debug/entry/src/main/ets/pages/Index.ts';
const ast = ts.createSourceFile(file, fs.readFileSync(file, 'utf8'), ts.ScriptTarget.Latest, true);
const subject = ast.statements.find(n => ts.isClassDeclaration(n) && n.name.text === 'Index');
const title = subject.members.find(n => ts.isMethodDeclaration(n) && n.name.getText(ast) === 'HomeTitle');
assert.match(title.getText(ast), /Stack\.hitTestBehavior\(HitTestMode\.Default\);\s*Stack\.id\('home-title-viewport'\)/,
  'profile, search and messages must stop hit testing the feed in both header layouts');
assert.match(title.getText(ast), /Stack\.visibility\(this\.titleContentHeight > HOME_CHANNEL_ROW_HEIGHT \? Visibility\.Visible : Visibility\.Hidden\)/,
  'the clipped search controls stop drawing only after the current exit finishes');
assert.match(title.getText(ast), /Stack\.clip\(this\.searchAnimationRunning\)/,
  'the portrait slide mask must not cut the upper rim of a pressed control at rest');
assert.equal(title.getText(ast).match(/Stack\.clip\(true\)/g)?.length, 2,
  'the outer viewport and moving group keep clipping at the visible header edges');
const methods = ['updateSearchVisibility', 'headerSurfaceHeight', 'headerTopInset', 'headerControlSize', 'showSearchPrompt'].map(name =>
  subject.members.find(n => ts.isMethodDeclaration(n) && n.name.getText(ast) === name).getText(ast));
const context = { exports: {}, HOME_SEARCH_ROW_HEIGHT: 44, HOME_CHANNEL_ROW_HEIGHT: 36, Curve: { FastOutSlowIn: 1 } };
vm.runInNewContext(ts.transpileModule(`export class Subject { ${methods.join('\n')} }`, {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
}).outputText, context);
const page = new context.exports.Subject();
const finishes = [];
Object.assign(page, { floatingBottomBar: true, activeTab: 0, bottomBarHidden: false,
  searchRowHeight: 44, titleContentHeight: 80, searchAnimationGeneration: 0, searchAnimationRunning: false,
  getUIContext: () => ({ animateTo: (options, update) => { finishes.push(options.onFinish); update(); } }) });
page.bottomBarHidden = true;
page.updateSearchVisibility();
assert.equal(page.titleContentHeight, 80, 'exit retains enough title space');
assert.equal(page.searchRowHeight, 0);
page.updateSearchVisibility();
assert.equal(page.titleContentHeight, 80, 'duplicate target must not cut an in-flight exit short');
assert.equal(finishes.length, 1);
page.bottomBarHidden = false;
page.updateSearchVisibility();
finishes[0]();
assert.equal(page.searchAnimationRunning, true, 'stale exit callback cannot finish the reverse animation');
assert.equal(page.titleContentHeight, 80);
finishes[1]();
assert.equal(page.searchAnimationRunning, false);
assert.equal(page.titleContentHeight, 80);
page.bottomBarHidden = true;
page.updateSearchVisibility();
page.updateSearchVisibility();
assert.equal(page.titleContentHeight, 80);
finishes[2]();
assert.equal(page.titleContentHeight, 36, 'only the completed current exit can reduce title space');
assert.equal(page.searchAnimationRunning, false);
page.bottomBarHidden = false;
page.updateSearchVisibility();
page.bottomBarHidden = true;
page.updateSearchVisibility();
finishes[3]();
assert.equal(page.searchAnimationRunning, true);
assert.equal(page.titleContentHeight, 80);
finishes[4]();
assert.equal(page.titleContentHeight, 36);
assert.equal(page.searchAnimationRunning, false);
page.statusBarHeight = 39;
assert.equal(page.headerSurfaceHeight(), 39 + 80);
assert.equal(page.headerControlSize(), 40);
page.bottomBarHidden = false;
page.updateSearchVisibility();
page.bottomBarHidden = true;
page.updateSearchVisibility();
page.landscapeHeader = true;
page.updateSearchVisibility();
finishes[5]();
finishes[6]();
assert.equal(page.headerSurfaceHeight(), 39 + 36, 'the controls must fit within the tab row');
assert.equal(page.headerControlSize(), 28);
page.homeHeaderSearchWidth = 48;
assert.equal(page.showSearchPrompt(), false);
page.homeHeaderSearchWidth = 160;
assert.equal(page.showSearchPrompt(), true);
const landscape = title.getText(ast).split('if (this.landscapeHeader)')[1].split('else {')[0];
assert.match(landscape, /Row\.constraintSize\(\{ minWidth: 152, maxWidth: 264 \}\)/);
assert.doesNotMatch(landscape, /Row\.height\(HOME_SEARCH_ROW_HEIGHT\)/);
assert.match(landscape, /Row\.create\(\)[\s\S]+this\.HomeChannelTabs\.bind[\s\S]+this\.HomeSearchRow\.bind/,
  'landscape places the channel strip to the left of the search controls');
assert.equal(page.searchRowHeight, 0, 'remember the collapsed portrait state without moving the landscape row');
assert.match(title.getText(ast), /Stack\.translate\(\{ y: this\.landscapeHeader \? 0 : this\.searchRowHeight - HOME_SEARCH_ROW_HEIGHT/);
assert.equal(page.searchAnimationRunning, false);
assert.equal(finishes.length, 7, 'rotation must not animate a second search row');
page.landscapeHeader = false;
page.updateSearchVisibility();
assert.equal(finishes.length, 7, 'returning to portrait must not replay an exit');
assert.equal(page.titleContentHeight, 36, 'returning to portrait restores the collapsed title');
const controlCode = fs.readFileSync(file.replace('pages/Index.ts', 'components/HeaderGlassControl.ts'), 'utf8');
const controlAst = ts.createSourceFile('HeaderGlassControl.ts', controlCode, ts.ScriptTarget.Latest, true);
const control = controlAst.statements.find(n => ts.isClassDeclaration(n) && n.name.text === 'HeaderGlassControl');
const native = control.members.find(n => ts.isMethodDeclaration(n) && n.name.getText(controlAst) === 'nativeButton');
const glass = control.members.find(n => ts.isMethodDeclaration(n) && n.name.getText(controlAst) === 'glassButton');
const row = subject.members.find(n => ts.isMethodDeclaration(n) && n.name.getText(ast) === 'HomeSearchRow');
assert.doesNotMatch(row.getText(ast), /scrollingChannel|scrolling:/, 'feed motion must not restyle the three controls');
assert.doesNotMatch(controlCode, /useHeaderBackdrop|this\.scrolling|this\.held/);
assert.match(native.getText(controlAst), /this\.glassButton\.bind\(this\)\(true\)/);
assert.doesNotMatch(native.getText(controlAst), /Stack\.opacity|Row\.create|If\.create/,
  'keep the native glass mounted and visible without a substitute backdrop');
assert.match(glass.getText(controlAst), /new NativeGlassSurface/);
assert.match(glass.getText(controlAst), /attachPress: true/);
assert.match(glass.getText(controlAst), /this\.content\.bind\(this\)/, 'foreground follows the native press');
const hostPosition = ast.text.match(/XComponent\.position\(\{ x: ([^,]+), y: 0 \}\)/)[1];
const hostX = new Function(`return ${hostPosition}`);
for (const channel of [0, 1, 2, 3, 4, 5]) {
  for (const activeTab of [0, 1, 4]) {
    for (const navStackDepth of [0, 1, 3]) {
      const x = hostX.call({ channel, activeTab, navStackDepth });
      assert.ok(x + 2 <= 0,
        `2vp prefetch surface must not overlap visible video: channel=${channel}, tab=${activeTab}, depth=${navStackDepth}`);
    }
  }
}
console.log('PASS: header animation, stable native glass during scroll and press, and prefetch surface placement.');
