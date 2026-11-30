const fs = require('node:fs');
const assert = require('node:assert/strict');

const read = (file) => fs.readFileSync(file, 'utf8').replace(/\r\n/g, '\n');
const codeOnly = (source) => source.replace(/\/\*[\s\S]*?\*\//g, '').replace(/\/\/.*$/gm, '');

const nav = codeOnly(read('entry/src/main/ets/services/AppNavigation.ets'));
const pip = codeOnly(read('entry/src/main/ets/services/FloatingPiP.ets'));
const page = codeOnly(read('entry/src/main/ets/pages/VideoPlayerPage.ets'));
const index = codeOnly(read('entry/src/main/ets/pages/Index.ets'));
const surface = codeOnly(read('entry/src/main/ets/services/FloatingVideoSurface.ets'));

assert.match(pip, /navigationId: 'main-navigation'/,
  'PiP restore must target the root Navigation so the system restores the cached page');
assert.match(pip, /setAutoStartEnabled\(true\)/,
  'system restore requires auto-start to be enabled');
assert.match(nav, /armSystemRestorePush\(\): void/,
  'AppNavigation must expose a synchronous restore-push arm');
assert.match(nav, /restorePushDeadline_[\s\S]{0,500}?proxy\.finishTransition\(\)/,
  'a held system-restore push must force-finish after a bounded deadline');

const restoreArm = pip.slice(pip.indexOf("PiPState.ABOUT_TO_RESTORE"),
  pip.indexOf("PiPState.STOPPED"));
assert.match(restoreArm, /FloatingVideoTransition\.begin\('restore'\)/,
  'restore state must be set synchronously before the system push starts');
assert.match(restoreArm, /armSystemRestorePush\(\)/,
  'the system push must be intercepted before any async frame/layout work');
assert.match(restoreArm, /FloatingVideoSurface\.prepare\(/,
  'the source anchor must stay prepared while the system locates the restore target');
assert.match(restoreArm, /clearPausedFrame\(\)[\s\S]{0,300}?FloatingVideoSurface\.prepare\(/,
  'restore must drop the stale pre-minimize frame before preparing the target');

assert.match(nav, /to\.name === AppRoutes\.VIDEO_PLAYER &&[\s\S]{0,120}?FloatingVideoTransition\.active\(\)/,
  'a floating restore push must be caught even if the arm timer already expired');
assert.match(nav, /pushProxy = proxy/,
  'the restore push must stay held instead of falling back to the platform slide');

assert.match(pip, /waitForRestoredPlayerPage\(\)/,
  'restore must wait for the system page before considering a fallback push');
assert.match(nav, /setBeforeVideoPush\(handler: BeforeVideoPush \| null\)/,
  'video pushes must be able to stop PiP before navigation starts');
assert.match(nav, /if \(name === AppRoutes\.VIDEO_PLAYER && !floating && this\.beforeVideoPush_\)[\s\S]{0,180}?await this\.beforeVideoPush_\(\)[\s\S]{0,200}?this\.pushPath\(/,
  'the before-push hook must run and be awaited before pushing the player');
assert.match(index, /setBeforeVideoPush\(async[\s\S]{0,220}?FloatingPiP\.getInstance\(\)\.detach\(\)/,
  'Index must detach the system PiP before opening another video');
assert.match(pip, /detach begin[\s\S]{0,700}?controller\.stopPiP\(\)/,
  'detach must always stop the controller, not depend on the STARTED flag');
assert.ok(!/if \(this\.active_\) \{\s*try \{ await controller\.stopPiP\(\)/.test(pip),
  'detach must not skip stopPiP when a stale window is visible before STARTED');
assert.match(pip, /STOPPED[\s\S]{0,900}?panelActionDelete[\s\S]{0,260}?FloatingVideoSurface\.release\(\)/,
  'closing the PiP must remove the OverlayManager wrapper instead of parking it');
assert.match(pip, /if \(this\.restoring_\) \{[\s\S]{0,700}?FloatingVideoSurface\.release\(\)[\s\S]{0,400}?finishPushHold\(\)/,
  'a completed restore must release the overlay and navigation hold even if the page hook never runs');
assert.match(page, /finishFloatingRestore\(\): void[\s\S]{0,2600}?armRestoreBlackout\(\)/,
  'restore must keep the black cover until the page Surface reports its first frame');
assert.match(page, /finishRestoreBlackout\(\): void[\s\S]{0,400}?FloatingVideoSurface\.release\(\)/,
  'the black cover release must remove the source overlay wrapper');
assert.match(page, /floatingRestoreWaitSince_[\s\S]{0,500}?Date\.now\(\) - this\.floatingRestoreWaitSince_ < 700/,
  'a missing PiP STOPPED event must not lock the page forever');
assert.match(page, /floatingRestoreFallbackTimer_[\s\S]{0,900}?FloatingVideoSurface\.release\(\)/,
  'restore must have a hard fallback that removes the overlay and navigation hold');
assert.match(page, /@StorageLink\('floatingPiPActive'\) @Watch\('onFloatingPiPActiveChanged'\)/,
  'the page must observe the system PiP stop event');
assert.match(page, /if \(this\.referenceLayout && !this\.fs\) \{ this\.ReferenceTopBar\(\) \}/,
  'the info-layer top bar must stay mounted until the player page actually hides');
assert.ok(!/chromeHiddenForMenu|pipMinimizePending_|minimizingToFloating/.test(page),
  'minimize must not toggle a separate chrome-visibility state');
assert.match(page, /onPageShow\(\): void \{[\s\S]{0,260}?beginExistingPageFloatingRestore\(\)/,
  'system-restored pages that reuse the old instance must be handled from onPageShow');
assert.ok(!/takeoverFloatingPlayerEarly/.test(page),
  'restore must keep the PiP window live and the page video area black until it lands');
assert.match(page, /if \(!this\.floatingRestoring \|\| !AppStorage\.get<boolean>\('floatingPiPActive'\)\)/,
  'the page Surface must not be rebound while the PiP window is still active');
assert.ok(!/beginExistingPageFloatingRestore\(\): void \{[\s\S]{0,800}?floatingPausedFrame = FloatingVideoTransition\.pausedFrame/.test(page),
  'restore must not replay the pre-minimize snapshot');
assert.match(page, /floatingPausedFrame[\s\S]{0,240}?syncLoad\(true\)/,
  'the frozen cover frame must render synchronously before the surface is moved away');
assert.match(page, /adoptFloatingPlayerOrRelease\(\)[\s\S]{0,2200}?FloatingVideoSurface\.release\(\)[\s\S]{0,400}?FloatingVideoTransition\.finish\(\)/,
  'the reused-page restore path must release the overlay and finish the navigation hold');
assert.match(page, /const player = ps\.videoPlayer;[\s\S]{0,1000}?restoreFromFloating\(ps\)[\s\S]{0,1000}?currentMs/,
  'restoreFromFloating clears PlayerService; capture player/currentTime before it');
assert.ok(!/restoreFromFloating\(ps\)[\s\S]{0,500}?ps\.videoPlayer\.currentTime/.test(page),
  'must not read ps.videoPlayer.currentTime after restoreFromFloating clears it');
assert.match(page, /detach\(\);[\s\S]{0,160}?FloatingVideoSurface\.release\(\)/,
  'opening a full player over an active PiP must release the parked overlay wrapper');
assert.match(surface, /release\(\): void[\s\S]{0,900}?hideComponentContent\(content\)[\s\S]{0,400}?removeComponentContent\(content\)/,
  'release must hide and then remove the overlay entry');

assert.ok(!/this\.floatingMorph = true;[\s\S]{0,200}?this\.floatingCompact = FloatingVideoTransition\.restoreExpanded/.test(page),
  'the restored page must not add an app-side morph on top of the system PiP expansion');

console.log('PASS system PiP restore: cached Navigation page, no platform push, overlay wrapper fully released');
