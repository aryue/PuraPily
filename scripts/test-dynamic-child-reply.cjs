const fs = require('node:fs'), vm = require('node:vm'), assert = require('node:assert/strict');
const ts = require('D:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const root = 'entry/build/default/cache/default/default@CompileArkTS/esmodule/debug/entry/src/main/ets/';
const ast = ts.createSourceFile('comment.ts', fs.readFileSync(root+'components/CommentItemComponent.ts', 'utf8'), ts.ScriptTarget.Latest, true);
const cls = ast.statements.find(n => ts.isClassDeclaration(n) && n.name.text === 'CommentItemComponent');
const methods = ['tapPreviewReply', 'openReplyPreview'].map(name => cls.members.find(n => ts.isMethodDeclaration(n) && n.name.getText(ast) === name).getText(ast)).join('\n');
const page = ts.createSourceFile('page.ts', fs.readFileSync(root+'pages/DynamicDetailPage.ts', 'utf8'), ts.ScriptTarget.Latest, true);
const pageClass = page.statements.find(n => ts.isClassDeclaration(n) && n.name.text === 'DynamicDetailPage');
const loadDetail = pageClass.members.find(n => ts.isMethodDeclaration(n) && n.name.getText(page) === 'loadDetail').getText(page);
const callbacks = {};
function visit(node) {
  if (ts.isPropertyAssignment(node)) callbacks[node.name.getText(page)] = node.initializer;
  ts.forEachChild(node, visit);
}
visit(page);
const ctx = { exports: {} };
vm.runInNewContext(ts.transpileModule(`export class Comment {${methods}}
export class Page {
  ${loadDetail}
  open(root, targetRpid) ${callbacks.onOpenThread.body.getText(page)}
  reply(root, parent, name) ${callbacks.onReplyTap.body.getText(page)}
}`, { compilerOptions: { module: ts.ModuleKind.CommonJS } }).outputText, ctx);
const target = new ctx.exports.Page(), comment = new ctx.exports.Comment();
const rootComment = { rpid: 100, loadingReplies: false };
let expands = 0;
Object.assign(comment, { comment: rootComment, onOpenThread: (...args) => target.open(...args),
  onExpandComment() { expands++; } });
for (const id of [201, 202]) {
  rootComment.loadingReplies = id === 202;
  comment.tapPreviewReply({ rpid: id });
  assert.equal(target.commentThread, rootComment);
  assert.equal(target.commentTargetRpid, id);
  assert.ok(!target.entrySheetOn);
}
assert.equal(expands, 0);
rootComment.loadingReplies = false;
comment.openReplyPreview();
assert.equal(expands, 1, 'the reply count still expands inline in a dynamic');
target.reply(100, 202, 'child');
assert.deepEqual([target.replyRoot, target.replyParent, target.replyTargetName, target.entrySheetOn], [100, 202, 'child', true]);
(async () => {
  const owner = { commentType: 11, commentIdStr: '1132371074000879619' };
  ctx.getDynamicDetail = async () => owner;
  const requests = [];
  Object.assign(target, { item: null, layoutActive: true, commentRequests: new Map(), commentCaches: new Map(),
    commentFailures: new Set(), applyItem(it) { this.item = it; }, loadFollowStatus() {},
    loadComments() { requests.push([this.item.commentType, this.item.commentIdStr]); } });
  await target.loadDetail();
  await target.loadDetail();
  assert.deepEqual(requests, [[11, owner.commentIdStr]], 'cold link uses the resolved owner once');
  console.log('PASS dynamic child anchor, inline expansion, reply editor and cold-link comment owner.');
})().catch(error => { console.error(error); process.exitCode = 1; });
