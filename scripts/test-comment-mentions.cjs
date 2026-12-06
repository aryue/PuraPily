const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const ts = require('D:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const base = 'entry/build/default/cache/default/default@CompileArkTS/esmodule/debug/entry/src/main/ets/';
const src = file => fs.readFileSync(base + file, 'utf8');
const ctx = { exports: {} };
const run = code => vm.runInNewContext(ts.transpileModule(code,
  { compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 } }).outputText, ctx);
const timestamp = { exports: {} };
vm.runInNewContext(ts.transpileModule(src('utils/VideoTimestamp.ts'),
  { compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 } }).outputText, timestamp);
ctx.require = name => {
  assert.ok(name.includes('VideoTimestamp'), name);
  return timestamp.exports;
};
run(src('utils/CommentText.ts'));
const parse = ctx.exports.commentTextSegments;
const msg = '@小明同学[笑]，@小明 @a.b @a.b foo@example.com @未知';
const segments = parse({ message: msg, emote: { '[笑]': { url: 'smile' } },
  members: [{ uname: '小明', mid: '100' }, { uname: '小明同学', mid: '200' }], at_name_to_mid: { 'a.b': 300 } });
assert.equal(segments.map(s => s.text).join(''), msg);
assert.deepEqual(Array.from(segments.filter(s => s.mention), s => [s.text, s.mid]),
  [['@小明同学', 200], ['@小明', 100], ['@a.b', 300], ['@a.b', 300], ['@未知', undefined]]);
assert.ok(segments.some(s => s.emoteUrl === 'smile'));
const prefixed = parse({ message: '回复 @old name :谢谢 @旁人' }).filter(s => s.mention);
assert.deepEqual(Array.from(prefixed, s => [s.text, s.replyPrefix]), [['@old name', true], ['@旁人', false]]);

const ast = ts.createSourceFile('renderer.ts', src('components/CommentContentRenderer.ts'), ts.ScriptTarget.Latest, true);
const cls = ast.statements.find(n => ts.isClassDeclaration(n) && n.name?.text === 'CommentContentRenderer');
const method = cls.members.find(n => ts.isMethodDeclaration(n) && n.name.getText(ast) === 'openMention');
run('export class Renderer {' + method.getText(ast) + '}');
const urls = [], names = [], notices = [];
ctx.AppNavigation = { async pushUrl(p) { urls.push([p.url, p.params.mid, p.params.upName]); } };
ctx.searchByType = async name => {
  names.push(name);
  return [{ ownerName: '相似用户', ownerMid: '8' }, { ownerName: '<em>旁人</em>', ownerMid: '42' }];
};
const renderer = Object.assign(new ctx.exports.Renderer(), {
  mentionRequest: 0, async resolveReplyParent() { return { uname: '新昵称', mid: '52' }; },
  getUIContext() { return { getPromptAction: () => ({ showToast: o => notices.push(o.message) }) }; },
});
(async () => {
  await renderer.openMention(segments[0]);
  await renderer.openMention(prefixed[0]);
  await renderer.openMention(prefixed[1]);
  await renderer.openMention({ text: '@查无此人' });
  assert.deepEqual(urls, [
    ['pages/UpSpacePage', 200, '小明同学'], ['pages/UpSpacePage', 52, '新昵称'], ['pages/UpSpacePage', 42, '旁人'],
  ]);
  assert.deepEqual(names, ['旁人', '查无此人']);
  assert.equal(notices.length, 1);
  let finish;
  ctx.searchByType = () => new Promise(resolve => { finish = resolve; });
  const pending = renderer.openMention({ text: '@旧请求' });
  await renderer.openMention(segments[0]);
  finish([{ ownerName: '旧请求', ownerMid: '88' }]);
  await pending;
  assert.equal(urls.length, 4, 'late responses cannot navigate twice');
  console.log('PASS comment mention parsing, emotes, identity, renamed parents and stale lookups');
})().catch(e => { console.error(e); process.exitCode = 1; });
