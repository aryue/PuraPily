const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const source = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/utils/HomeHeaderLayout.ets'), 'utf8')
  .replace(/export /g, '').replace(/: number/g, '').replace(/: boolean/g, '');
const f = new Function(source + '; return { homeHeaderContentHeight, homeHeaderTopInset, homeChannelRevealOffset };')();
const reveal = f.homeChannelRevealOffset;
assert.equal(reveal(0, 258, 288, 5, 6), 30, 'a 320vp window reveals the last selected tab');
assert.equal(reveal(30, 258, 288, 0, 6), 0, 'the first tab comes back into view on reverse navigation');
assert.equal(reveal(11, 258, 288, 2, 6), 11, 'a fully visible tab preserves the manual scroll position');
assert.equal(reveal(0, 288, 288, 5, 6), 0, 'wide headers do not scroll');
assert.equal(reveal(0, 0, 288, 5, 6), 0, 'an unmeasured header waits for layout');
const expanded = 84;
assert.equal(f.homeHeaderTopInset(39,false,44),39+expanded);
assert.equal(f.homeHeaderTopInset(39,false,0),39+expanded-44);
assert.equal(f.homeHeaderTopInset(39,false,22),39+expanded-22);
assert.equal(f.homeHeaderTopInset(39,true,0),expanded-44);
assert.equal(f.homeHeaderTopInset(-1,false,44),expanded);
assert.equal(f.homeHeaderContentHeight(-10),expanded-44);
assert.equal(f.homeHeaderContentHeight(70),expanded);
for (const searchHeight of [0, 22, 44]) {
  for (const landscape of [false, true]) {
    for (const hidden of [false, true]) {
      assert.equal(f.homeHeaderTopInset(39, hidden, searchHeight, landscape, true),
        f.homeHeaderTopInset(39, hidden, 0), 'the blur row must match the collapsed original in every channel');
    }
  }
  assert.equal(f.homeHeaderTopInset(39, false, searchHeight, true), 39 + 36 + 4);
  assert.equal(f.homeHeaderTopInset(39, true, searchHeight, true), 36 + 4);
}
const pager = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/components/HomeChannelContainer.ets'), 'utf8');
const prepare = new Function('CHANNEL_TABS', pager.match(/private prepareChannelInsets\(\): void \{([\s\S]*?)\n  \}/)[1]);
const height = new Function('channel', 'HOME_SEARCH_ROW_HEIGHT', pager.match(/private feedSearchHeight\(channel: number\): number \{([\s\S]*?)\n  \}/)[1]);
const tabs = [0, 1, 2, 3, 4, 5];
const state = { activeChannel: 2, compactInsetChannels: 0, searchRowHeight: 0 };
prepare.call(state, tabs);
for (const channel of tabs) assert.equal(height.call(state, channel, 44), channel === 2 ? 44 : 0);
state.activeChannel = 3;
prepare.call(state, tabs);
assert.equal(height.call(state, 2, 44), 0, 'the outgoing feed realigns once the channel transition finishes');
state.searchRowHeight = 44;
prepare.call(state, tabs);
for (const channel of tabs) assert.equal(height.call(state, channel, 44), channel === 3 ? 0 : 44);
state.landscapeHeader = true;
state.searchRowHeight = 0;
prepare.call(state, tabs);
for (const channel of tabs) assert.equal(height.call(state, channel, 44), 44,
  'even the active feed must lose its portrait scroll adjustment on rotation');
state.activeChannel = 2;
state.landscapeHeader = false;
prepare.call(state, tabs);
assert.equal(height.call(state, 2, 44), 0, 'after changing channels in landscape a collapsed portrait header leaves no gap');
state.homeBlurHeader = true;
prepare.call(state, tabs);
for (const channel of tabs) assert.equal(height.call(state, channel, 44), 44, 'switching styles clears cached offsets');
const alignment = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/utils/HomeFeedStart.ets'), 'utf8');
const align = new Function('scroller', 'searchHeight', 'listInset', 'HOME_SEARCH_ROW_HEIGHT', 'firstTop',
  alignment.match(/alignHomeFeedStart[^{}]+\{([\s\S]*?)\n\}/)[1]);
for (const grouped of [true, false]) {
  let offset = 0;
  const scroller = { currentOffset: () => ({ yOffset: offset }), getItemRect: () => ({ width: 300, y: 84 - offset }),
    scrollBy: (_, delta) => { offset += delta; } };
  assert.equal(align(scroller, 0, grouped ? 84 : undefined, 44), false, 'verify the requested offset after layout');
  assert.equal(offset, 44);
  assert.equal(align(scroller, 0, grouped ? 84 : undefined, 44), true);
  offset = 180;
  align(scroller, 44, grouped ? 84 : undefined, 44);
  assert.equal(offset, 180);
}
for (const page of ['HomePage', 'DiscoverPage', 'LivePage', 'PgcChannelPage', 'RegionChannelPage']) {
  const feed = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/pages', page + '.ets'), 'utf8');
  for (const call of feed.match(/homeHeader(?:TopInset|ContentHeight)\([^)]*\)/g)) {
    assert.match(call, /this\.homeBlurHeader\)$/, page + ' must apply the same header style to all feed offsets');
  }
  assert.doesNotMatch(feed, /homeSearchRowHeight/, page + ' must keep list geometry independent of the header animation');
  assert.match(feed, /new HomeFeedBarScrollTracker\(HOME_SEARCH_ROW_HEIGHT\)/,
    page + ' must use the search row travel as its scroll threshold');
  assert.match(feed, /this\.barScrollTracker\.onTouch\(event\)/);
}
const ts = require('D:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
let regionOffset = 0;
const regionScroller = {
  currentOffset: () => ({ yOffset: regionOffset }),
  getItemRect: index => index === 0 ? { width: 0, y: 0 } : { width: 300, y: 84 - regionOffset },
  scrollBy: (_, delta) => { regionOffset += delta; }
};
assert.equal(align(regionScroller, 0, 84, 44, 84 - regionOffset), false);
assert.equal(regionOffset, 44, 'an absent conditional loading item must allow the first region card to align');
assert.equal(align(regionScroller, 0, 84, 44, 84 - regionOffset), true);
const scroll = { DRAG: 1, FLING: 2, SCROLL_BAR_FLING: 3, SCROLLER: 4, SPRING: 5 };
const touch = { Down: 0, Up: 1, Cancel: 2 };
const modules = {};
for (const name of ['HomeBarScrollTracker', 'HomeFeedBarScrollTracker']) {
  const file = path.join(__dirname, '../entry/src/main/ets/utils', name + '.ets');
  const js = ts.transpileModule(fs.readFileSync(file, 'utf8'), {
    compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS }
  }).outputText;
  new Function('exports', 'require', 'ScrollSource', 'TouchType', js)(modules, () => modules, scroll, touch);
}
const tracker = new modules.HomeFeedBarScrollTracker(44);
for (const sign of [1, -1]) {
  for (const end of [touch.Up, touch.Cancel]) {
    tracker.onTouch({ type: touch.Down, touches: [{ windowX: 0, windowY: 0 }] });
    assert.equal(tracker.update(43 * sign, scroll.DRAG), undefined);
    tracker.onTouch({ type: end, touches: [] });
    assert.equal(tracker.update(sign, scroll.FLING), end === touch.Up ? sign > 0 : undefined);
    if (end === touch.Cancel) assert.equal(tracker.update(50 * sign, scroll.FLING), undefined);
    assert.equal(tracker.update(50 * sign, scroll.DRAG), undefined);
    tracker.onTouch({ type: touch.Down, touches: [{ windowX: 0, windowY: 0 }] });
    assert.equal(tracker.update(sign, scroll.DRAG), undefined);
    assert.equal(tracker.update(43 * sign, scroll.DRAG), sign > 0);
    tracker.onTouch({ type: touch.Up, touches: [] });
  }
  const down = () => tracker.onTouch({ type: touch.Down, touches: [{ windowX: 0, windowY: 0 }] });
  const up = () => tracker.onTouch({ type: touch.Up, touches: [] });
  down();
  assert.equal(tracker.update(12 * sign, scroll.DRAG), undefined);
  up();
  assert.equal(tracker.update(31 * sign, scroll.FLING), undefined);
  assert.equal(tracker.update(sign, scroll.FLING), sign > 0);
  tracker.onScrollStop();
  assert.equal(tracker.update(100 * sign, scroll.FLING), undefined);
  down();
  tracker.update(30 * sign, scroll.DRAG);
  up();
  assert.equal(tracker.update(-14 * sign, scroll.FLING), undefined);
  assert.equal(tracker.update(-30 * sign, scroll.FLING), sign < 0);
  down();
  tracker.update(40 * sign, scroll.DRAG);
  up();
  down();
  assert.equal(tracker.update(100 * sign, scroll.FLING), undefined);
  assert.equal(tracker.update(4 * sign, scroll.DRAG), undefined);
  up();
  for (const source of [scroll.SPRING, scroll.SCROLLER, scroll.SCROLL_BAR_FLING]) {
    assert.equal(tracker.update(100 * sign, source), undefined);
  }
}
console.log('Shared home header: expanded, collapsed, animation midpoint, hidden status bar and bounded heights passed.');

tracker.onTouch({ type: touch.Down, touches: [{ windowX: 0, windowY: 0 }] });
assert.equal(tracker.onTouch({ type: 3, touches: [{ windowX: 0, windowY: 43 }] }), undefined);
assert.equal(tracker.onTouch({ type: 3, touches: [{ windowX: 0, windowY: 44 }] }), false);
tracker.onTouch({ type: touch.Up, touches: [] });
tracker.onTouch({ type: touch.Down, touches: [{ windowX: 0, windowY: 44 }] });
assert.equal(tracker.onTouch({ type: 3, touches: [{ windowX: 0, windowY: 45 }] }), undefined);
assert.equal(tracker.onTouch({ type: 3, touches: [{ windowX: 200, windowY: 90 }] }), undefined);
