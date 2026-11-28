const fs = require('node:fs');
const path = require('node:path');
const assert = require('node:assert/strict');

const root = path.resolve(__dirname, '..');
const read = (file) => fs.readFileSync(path.join(root, file), 'utf8').replace(/\r\n/g, '\n');
const codeOnly = (source) => source.replace(/\/\*[\s\S]*?\*\//g, '').replace(/\/\/.*$/gm, '');

const surface = read('entry/src/main/ets/services/PlayerSurfaceNode.ets');
const surfaceCode = codeOnly(surface);
const page = read('entry/src/main/ets/pages/VideoPlayerPage.ets');
const pageCode = codeOnly(page);

assert.match(surfaceCode, /export class PlayerSurface \{[\s\S]*?readonly controller: XComponentController = new XComponentController\(\);/,
  'each player page must own a PlayerSurface with its own XComponentController');
assert.match(surfaceCode, /private surface_: typeNode\.XComponent \| null = null;/,
  'the Surface node must live on the per-page instance, not a process-wide static');
assert.match(surfaceCode, /class PlayerSurfaceHost extends NodeController \{[\s\S]*?private node: PlayerSurface;/,
  'each PlayerSurfaceHost must be bound to its page-owned PlayerSurface');
assert.match(surfaceCode,
  /makeNode\(ui: UIContext\): FrameNode \| null \{[\s\S]*?this\.node\.ensure\(ui, 640, 360\);[\s\S]*?this\.node\.moveToPageHost\(\);[\s\S]*?return this\.node\.root\(\);/,
  'makeNode must mount this page\'s own surface root');
assert.match(surfaceCode,
  /aboutToDisappear\(\): void \{\s*this\.node\.detachIfOwnedBy\(this\.node\.root\(\)\);/,
  'a closing player page must detach only its own surface before NodeContainer destroys it');
assert.match(surfaceCode,
  /aboutToResize\(size: Size\): void \{\s*this\.node\.resize\(Number\(size\.width\) \|\| 1, Number\(size\.height\) \|\| 1\);/,
  'the NodeContainer size must be applied on first mount, before onAreaChange can fire');
assert.ok(!/private static surface_: typeNode\.XComponent/.test(surfaceCode),
  'PlayerSurfaceNode must not keep a shared Surface: two AVPlayers would fight over one producer');

const arm = pageCode.indexOf('private armVideoSurfaceReady(): void');
assert.ok(arm >= 0, 'armVideoSurfaceReady must exist');
const armBody = pageCode.slice(arm, pageCode.indexOf('onXC = () =>', arm));
const move = armBody.indexOf('this.surfaceNode.moveToPageHost(pageRoot)');
const armed = armBody.indexOf('if (this.videoSurfaceArmed_) return;');
assert.ok(move >= 0 && armed > move,
  'armVideoSurfaceReady must idempotently reattach this page surface before the armed guard');
assert.match(armBody, /if \(this\.floatingRestoring\) return;/,
  'floating restore must keep its own finishNodeRestore attachment path');
assert.match(armBody, /this\.surfaceNode\.waitSurface\(4000\)/,
  'surface readiness must be observed on this page\'s own Surface instance');

assert.match(pageCode, /private surfaceNode: PlayerSurface = new PlayerSurface\(\)/,
  'VideoPlayerPage must own a PlayerSurface instance');
assert.match(pageCode, /private videoSurfaceHost: PlayerSurfaceHost = new PlayerSurfaceHost\(this\.surfaceNode\)/,
  'VideoPlayerPage must bind its NodeController to its own PlayerSurface');
assert.match(pageCode,
  /aboutToAppear\(\) \{[\s\S]{0,200}PlayerSurfaceNode\.setActive\(this\.surfaceNode\)/,
  'a newly opened player page must register its own Surface as the PiP migration target');
assert.match(pageCode,
  /onPageShow\(\): void \{[\s\S]{0,120}PlayerSurfaceNode\.setActive\(this\.surfaceNode\)/,
  'returning to a lower player page must restore it as the active Surface');
assert.match(pageCode,
  /aboutToDisappear\(\) \{[\s\S]{0,300}this\.surfaceNode\.detachIfOwnedBy\(this\.videoSurfaceHost\.root\(\)\)/,
  'the page must detach only its own Surface on destruction');

const show = pageCode.indexOf('onPageShow(): void');
assert.ok(show >= 0, 'onPageShow must exist');
const showBody = pageCode.slice(show, pageCode.indexOf('aboutToDisappear()', show));
assert.match(showBody, /this\.armVideoSurfaceReady\(\);/,
  'onPageShow must re-arm the page-owned Surface after returning from another player page');

console.log('PASS player surface page isolation: related-video pages use separate Surfaces and AVPlayer bindings');
