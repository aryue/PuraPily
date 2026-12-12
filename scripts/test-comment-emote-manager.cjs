// Run against the ArkTS output of assembleHap, with no account or network access.
const fs = require('node:fs');
const vm = require('node:vm');
const assert = require('node:assert/strict');
const ts = require('D:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const base = 'entry/build/default/cache/default/default@CompileArkTS/esmodule/debug/entry/src/main/ets/';
let revision = 0, csrf = 'abc', requests = [], replies = [], destroyed = 0;
const env = {
  Edge:{Top:0},
  ViewPU: class {}, logWarn() {}, loginCredentialRevision: () => revision, loginCredentialsReady: () => null,
  AppStorage: {get: () => 'SESSDATA=fake'}, extractCsrfFromCookie: () => csrf,
  http: { RequestMethod: {GET:'GET', POST:'POST'}, createHttp: () => ({
    async request(url, options) {
      requests.push({url, ...options});
      const data = await replies.shift();
      return {responseCode:200, result:JSON.stringify(data)};
    },
    destroy() { destroyed++; }
  }) }
};
function load(file) {
  const source = fs.readFileSync(base+file+'.ts','utf8').replace(/^import .*;\r?\n/gm, '');
  const code = ts.transpileModule(source, {compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2020}}).outputText;
  const mod = {};
  vm.runInNewContext(code, {...env, exports:mod});
  Object.assign(env, mod);
}
load('api/EmoteApi');
load('utils/ChatEmote');
load('utils/TabIndicatorGeometry');
const pagerEvents = {}, tabs = [], offsets = [];
const noop = new Proxy({}, {get:()=>()=>{}});
function ui(callbacks) {
  return new Proxy(callbacks, {get:(target,key)=>target[key] || (()=>{})});
}
Object.assign(env, {
  Button:noop, Text:noop, TextInput:noop, Stack:noop, Blank:noop, Color:{}, Alignment:{}, FontWeight:{},
  CancelButtonStyle:{}, EnterKeyType:{}, FlexAlign:{}, HitTestMode:{}, EdgeEffect:{Spring:'spring'},
  HOME_CHANNEL_DURATION:380, HOME_CHANNEL_CURVE:'home', HOME_CHANNEL_ROW_HEIGHT:36,
  playbackControlMaterial:()=>{}, primaryTextColor:()=>{},
  Swiper:new Proxy({}, {get:(_,key)=>value=>{pagerEvents[key]=value;}}),
  Column:ui({onClick:fn=>tabs.push(fn)}), Row:ui({translate:offset=>offsets.push(offset.x)})
});
load('components/EmoteManager');
load('components/CommentInputBar');
const {ChatEmote, EmoteManager, getEmoteCatalog, setReplyEmoteAdded, previewEmotes} = env;
const ok = data => ({code:0, data});
const pack = (id, text) => ({id, text, emote:[{text:'['+text+']',url:'//example.org/'+id}]});
const original = pack(1,'小黄脸'), extra = pack(53,'热词系列一');
const panel = (...packages) => ok({packages});
const ids = a => Array.from(a, p=>p.id);

(async () => {
  replies.push(ok({
    user_panel_packages:[{id:99999999,type:13}, original],
    all_packages:[original, {id:10,text:'限定', flags:{no_access:true}},extra,{id:2,text:'TV',flags:{added:true}}]
  }));
  const catalog = await getEmoteCatalog(0);
  assert.deepEqual(ids(catalog.entries),[1,53,2,10]);
  assert.deepEqual(Array.from(catalog.added),[1,2]);
  assert.equal(catalog.entries.at(-1).locked,true);
  const messages = [];
  let confirm = 0, rows, all, preferred;
  const manager = {
    filterRows:EmoteManager.prototype.filterRows, toggle:EmoteManager.prototype.toggle,
    updateAddedRows:EmoteManager.prototype.updateAddedRows,
    revision:0, active:true, busyId:0, query:' tv ', added:[1], entries:catalog.entries,
    rows:{reloadItems:r=>all=r,getRawItems:()=>all}, addedRows:{reloadItems:r=>rows=r},
    scroller:{scrollEdge(){}}, addedScroller:{scrollEdge(){}}, loading:true,
    onUpdated:id=>preferred=id, getUIContext:()=>({getPromptAction:()=>({
      showToast:o=>messages.push(o.message),showDialog:async()=>({index:confirm})
    })})
  };
  manager.filterRows();
  assert.deepEqual(ids(all),[2]);
  assert.deepEqual(ids(rows),[]);
  manager.query=''; manager.filterRows();
  assert.deepEqual(ids(rows),[1]);
  await manager.toggle(catalog.entries.at(-1));
  await manager.toggle(original); // cancellation
  await assert.rejects(setReplyEmoteAdded(99999999,false,0));
  csrf='';
  await assert.rejects(setReplyEmoteAdded(53,true,0));
  csrf='abc';
  assert.equal(requests.length,1);
  replies.push(panel(original, extra));
  assert.deepEqual(Array.from(await previewEmotes(53,0),i=>i.text),['[热词系列一]']);
  replies.push(panel({id:4,type:4,emote:[{text:'^_^',url:'^_^'}]}));
  assert.equal((await previewEmotes(4,0))[0].url,'');
  replies.push(ok(null), panel(extra,original));
  await Promise.all([manager.toggle(extra),manager.toggle(extra)]);
  assert.equal(requests.at(-2).method,'POST');
  assert.ok(requests.at(-2).url.endsWith('/package/add'));
  assert.equal(requests.at(-2).extraData,'business=reply&package_id=53&csrf=abc');
  assert.equal(requests.at(-1).usingCache,false);
  assert.equal(preferred,53);
  assert.deepEqual(ids(ChatEmote.getPackages()),[53,1]);
  assert.deepEqual(ids(rows),[1,53]);
  assert.deepEqual(ids(all),[1,53,2,10]);
  assert.equal(ChatEmote.getUrlByText('[热词系列一]'),'https://example.org/53');
  confirm=1;
  replies.push({code:-403});
  await manager.toggle(extra);
  assert.match(messages.at(-1),/权限/);
  assert.deepEqual(ids(rows),[1,53]);
  assert.equal(manager.busyId,0);
  replies.push(ok(null),panel(original));
  await manager.toggle(extra);
  assert.ok(requests.at(-2).url.endsWith('/package/remove'));
  assert.equal(preferred,0);
  assert.deepEqual(ids(rows),[1]);
  assert.equal(ChatEmote.getUrlByText('[热词系列一]'),'');
  assert.equal(ChatEmote.getTextByUrl('https://example.org/53'),'[热词系列一]','draft survives removal');
  let release;
  replies.push(new Promise(resolve=>release=resolve),panel());
  const old = ChatEmote.refresh();
  await ChatEmote.refresh();
  release(panel(original));
  assert.equal(await old,false);
  assert.deepEqual(ids(ChatEmote.getPackages()),[]);
  revision++;
  assert.equal(ChatEmote.getTextByUrl('https://example.org/53'),'');
  await assert.rejects(setReplyEmoteAdded(53,true,0),/账号已切换/);
  assert.equal(requests.length,destroyed);
  assert.equal(replies.length,0);
  const pages=[], jumps=[];
  Object.assign(manager, {
    stripWidth:360,progress:0,observeComponentCreation2:fn=>fn(1,true),
    pager:{changeIndex:(...args)=>jumps.push(args)},listPage:(...args)=>pages.push(args),
    tabs:EmoteManager.prototype.tabs,tab:EmoteManager.prototype.tab
  });
  EmoteManager.prototype.catalog.call(manager);
  assert.equal(pages.length,2);
  assert.notEqual(pages[0][1],pages[1][1]);
  assert.notEqual(pages[0][2],pages[1][2]);
  assert.equal(pagerEvents.effectMode,'spring');
  assert.equal(pagerEvents.loop,false);
  assert.equal(pagerEvents.curve,'home');
  assert.equal(pagerEvents.duration,380);
  tabs[1](); tabs[0]();
  assert.deepEqual(jumps,[[1,true],[0,true]]);
  for (const [index,position] of [[0,-0.5],[1,0.5],[1,-0.2],[0,0.2]]) {
    pagerEvents.onContentDidScroll(0,index,position,360);
    manager.tabs();
  }
  assert.deepEqual(offsets,[82,172,172,262,82]);
  pagerEvents.onAnimationEnd(1);
  assert.equal(manager.progress,1);
  const bar = env.CommentInputBar.prototype;
  let back;
  const editor = {
    ctrl:{bindImpl:fn=>back=fn}, reloadPackages(){}, syncPackages(){}, viewportHeight:484,editorHeight:484,
    showEmote:true, emoteBusyId:0, emoteManagerOpen:true, emotePreviewId:53,
    closeManager:bar.closeManager, getUIContext:()=>({getFocusController:()=>({clearFocus(){}})})
  };
  bar.aboutToAppear.call(editor);
  assert.equal(bar.managerHeight.call(editor),484);
  editor.viewportHeight=388;
  assert.equal(bar.managerHeight.call(editor),388,'use the visible frame, without subtracting keyboard twice');
  editor.viewportHeight=0;
  assert.equal(bar.managerHeight.call(editor),484,'fit-content sheet uses measured editor height');
  assert.equal(back(),true);
  assert.equal(editor.emotePreviewId,0);
  assert.equal(editor.emoteManagerOpen,true);
  assert.equal(back(),true);
  assert.equal(editor.emoteManagerOpen,false);
  assert.equal(editor.showEmote,true);
  console.log('PASS: catalog, search, preview, CSRF, confirmation, refresh, drafts, sessions, pager, viewport and back');
})().catch(error=>{console.error(error);process.exitCode=1;});
