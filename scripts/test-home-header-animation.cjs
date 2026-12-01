const fs = require('node:fs');
const vm = require('node:vm');
const assert = require('node:assert/strict');
const ts = require('D:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const file = 'entry/build/default/cache/default/default@CompileArkTS/esmodule/debug/entry/src/main/ets/pages/Index.ts';
const ast = ts.createSourceFile(file, fs.readFileSync(file, 'utf8'), ts.ScriptTarget.Latest, true);
const subject = ast.statements.find(n => ts.isClassDeclaration(n) && n.name.text === 'Index');
const title = subject.members.find(n => ts.isMethodDeclaration(n) && n.name.getText(ast) === 'HomeTitle');
assert.match(title.getText(ast), /Stack\.visibility\(this\.titleContentHeight > HOME_CHANNEL_ROW_HEIGHT \? Visibility\.Visible : Visibility\.Hidden\)/,
  'the clipped search controls stop drawing only after the current exit finishes');
const method = subject.members.find(n => ts.isMethodDeclaration(n) && n.name.getText(ast) === 'updateSearchVisibility');
const context = { exports: {}, HOME_SEARCH_ROW_HEIGHT: 44, HOME_CHANNEL_ROW_HEIGHT: 36, Curve: { FastOutSlowIn: 1 } };
vm.runInNewContext(ts.transpileModule(`export class Subject { ${method.getText(ast)} }`, {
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
const controlCode = fs.readFileSync(file.replace('pages/Index.ts', 'components/HeaderGlassControl.ts'), 'utf8');
const controlAst = ts.createSourceFile('HeaderGlassControl.ts', controlCode, ts.ScriptTarget.Latest, true);
const control = controlAst.statements.find(n => ts.isClassDeclaration(n) && n.name.text === 'HeaderGlassControl');
const backdrop = control.members.find(n => ts.isMethodDeclaration(n) && n.name.getText(controlAst) === 'useHeaderBackdrop');
const useBackdrop = new Function(backdrop.body.statements.map(s => s.getText(controlAst)).join('\n'));
for (const [scrolling, held, expected] of [[false, false, false], [true, false, true], [true, true, false], [false, true, false]]) {
  assert.equal(useBackdrop.call({ scrolling, held }), expected, 'a held button always draws its own interactive glass');
}
const hostPosition = ast.text.match(/XComponent\.position\(\{ x: ([^,]+), y: 0 \}\)/)[1];
const hostX = new Function(`return ${hostPosition}`);
for (const channel of [0, 1, 2, 3, 4, 5]) {
  const x = hostX.call({ channel, activeTab: 0, navStackDepth: 0 });
  if (channel === 2 || channel === 3) assert.equal(x, 0);
  else assert.ok(x + 2 <= 0, 'inactive 2vp prefetch surface lies outside the viewport');
  assert.equal(hostX.call({ channel, activeTab: 1, navStackDepth: 0 }), 0);
  assert.equal(hostX.call({ channel, activeTab: 0, navStackDepth: 1 }), 0);
}
console.log('PASS: header animation, shared backdrop during scroll, native glass on press, and prefetch surface placement.');
