const fs = require('node:fs');
const path = require('node:path');
const assert = require('node:assert/strict');

const root = path.join(__dirname, '..');
const read = (p) => fs.readFileSync(path.join(root, p), 'utf8');

const morph = read('entry/src/main/ets/services/HomeCardMorph.ets');
const source = read('entry/src/main/ets/services/HomeCardMorphSource.ets');
const home = read('entry/src/main/ets/pages/HomePage.ets');
const card = read('entry/src/main/ets/components/VideoCardComponent.ets');
const index = read('entry/src/main/ets/pages/Index.ets');
const page = read('entry/src/main/ets/pages/VideoPlayerPage.ets');
const ability = read('entry/src/main/ets/entryability/EntryAbility.ets');

// ── 1) 不用 sharedTransition，封面矩形必须在布局后自行插值 ─────────────────────
assert.match(morph, /static readonly ID_PREFIX: string = 'home-cover-morph-';/,
  'id 前缀必须固定，两端引用同一个常量');
assert.match(morph, /static cardCoverId\(itemId: string\): string \{\s*\n\s*return 'home-card-cover-' \+ itemId;/,
  '卡片封面节点 id 必须由服务层统一生成');
assert.match(card, /private coverMorphId\(\): string \{\s*\n\s*return HomeCardMorph\.cardCoverId\(this\.item\.id\);/,
  '卡片封面必须带可查询的 id');
assert.match(card, /\.id\(this\.coverMorphId\(\)\)/, '封面节点必须挂上该 id');
assert.match(card, /private coverMorphImageId\(\): string \{\s*\n\s*return `home-card-cover-image-\$\{this\.item\.id\}`;/,
  '封面 Image 必须有独立 id 供同步快照');
assert.match(card, /\.id\(this\.coverMorphImageId\(\)\)/, 'Image 节点必须挂封面图 id');
assert.ok(!/\.sharedTransition\(/.test(card), '卡片封面不得用 sharedTransition（目标矩形会取到 1x1）');
assert.ok(!/\.sharedTransition\(/.test(page), '播放页不得用 sharedTransition');

// ── 2) 跨页交接：只交封面、矩形与角标，不再交截图底板 ──────────────────────────
const flightDuration = Number(morph.match(/static readonly DURATION: number = ([\d.]+);/)[1]);
const returnDuration = Number(morph.match(/static readonly RETURN_DURATION: number = ([\d.]+);/)[1]);
const returnHold = Number(morph.match(/static readonly RETURN_HOLD_MS: number = ([\d.]+);/)[1]);
assert.ok(flightDuration >= 250, '飞行路径时长不得低于平台下限');
assert.ok(returnDuration >= 250, '同方向返回可见收缩不得低于平台下限');
assert.ok(returnHold >= returnDuration, '退出转场必须覆盖完整返回收缩');
assert.match(morph, /static readonly ROTATED_RETURN_MIN_MS: number = 250;/, '换方向返回不得低于平台 250ms 下限');
assert.match(morph, /static readonly ROTATED_RETURN_FALLBACK_MS: number = 250;/, '推拉兜底也必须满足 250ms 下限');
assert.match(morph, /static readonly ASPECT_PROGRESS: number = 0\.42;/,
  '卡片裁切画幅必须在飞行前 42% 内变成视频真实画幅');
assert.match(morph, /static readonly HANDOFF_SCALE: number = 0\.88;/,
  '路径终点必须存在（只决定飞向哪里，不决定切换时刻）');
assert.match(morph, /static readonly LIVE_BACKDROP_MS: number = 2500;/,
  '首页 Exit 必须保留足够长的 live 下层，覆盖封面解码等待');
assert.match(morph, /static enabled\(\): boolean \{\s*\n\s*return AppStorage\.get<boolean>\(HomeCardMorph\.SWITCH_KEY\) === true;/,
  '开关必须从 AppStorage 实时读取');
assert.match(morph, /static primeExitInstant\(\): boolean \{\s*\n\s*HomeCardMorph\.exitInstant = HomeCardMorph\.enabled\(\);/,
  '首页转场快照必须在字段初始化时落定');
assert.match(morph, /HomeCardMorph\.armed = true;\s*\n\s*HomeCardMorph\.id = id;/,
  'arm 必须同时置 armed / id');
assert.ok(!/static enterInstant/.test(morph), '不得保留进程级 enterInstant（会被相关推荐页继承）');
assert.match(morph, /playCount: number, durationSec: number, coverPixel\?: image\.PixelMap, sourceChannel: number = -1,\s*flight\?: CoverFlight\): boolean \{/,
  'arm 必须接收点击时同步截下的封面快照');
assert.match(morph, /static coverPixel: image\.PixelMap \| undefined = undefined;/,
  '服务层必须跨页携带封面 PixelMap');
assert.match(morph, /static takeCoverPixel\(\): image\.PixelMap \| undefined/,
  '播放页必须能取走 PixelMap 所有权');
assert.ok(!/takeBase|dropBase|static base/.test(morph), '服务层不得保留截图底板交接');
assert.match(morph, /HomeCardMorph\.playCount = playCount;\s*\n\s*HomeCardMorph\.durationSec = durationSec;/,
  '角标数据必须跨页交接');
assert.match(morph, /static windowW: number = 0;/, '必须记录首页可视区宽度');
assert.match(morph, /static armedAt: number = 0;/, 'arm 必须记录时刻，才能作废残留');

// ── 3) 首页：同步取矩形 + 直接跳转，不再等待截图 ─────────────────────────────
assert.match(index, /\.id\('home-morph-root'\)/, '首页根节点必须挂可视区测量 id');
assert.match(source, /getRectangleById\('home-morph-root'\)/, '首页尺寸必须读取真实根节点矩形');
assert.match(home, /getComponentSnapshot\(\)\s*\n?\s*\.getSync\(`home-card-cover-image-\$\{item\.id\}`\)/,
  '首页点击必须同步快照已渲染的封面图');
assert.match(card, /ForEach\(\[this\.coverArtwork\(\)\][\s\S]{0,190}?NodeContainer\(this\.hostFor\(art\)\)[\s\S]{0,120}?JSON\.stringify\(art\)/,
  '列表复用到另一条视频时必须更换封面宿主');
assert.match(home, /= !flight && rect !== undefined/, '已解码的同节点转场跳过快照');
assert.match(page, /@State private coverMorphStarted: boolean = false;/,
  '启动飞行必须触发 ArkUI 重建封面宿主分支');
assert.match(page, /NodeContainer\(this\.liveCover\)/, '播放页挂载卡片提供的控制器');
assert.match(page, /this\.coverMorphReturnEarlyHide = true;\s*this\.liveCover\?\.restore\(\);\s*this\.showHomeCover\(true\);/, '返回落位时立即归还封面');
assert.ok(!/captureMorphBase|home-morph-snapshot/.test(home), '首页不得再维护整页截图底板');
assert.match(source, /const info = utils\.getRectangleById\(elementId\);/, '按传入的封面节点取矩形');
assert.match(home, /readHomeCoverRect\(this\.getUIContext\(\), HomeCardMorph\.cardCoverId\(item\.id\), true\)/,
  '点击时必须取封面窗口矩形');
assert.match(source, /if \(x > winW - margin \|\| y > winH - margin \|\| x \+ w < margin \|\| y \+ h < margin\) \{/,
  '卡片矩形必须校验与可视区有交集');
assert.match(home, /const rect: HomeCardMorphRect \| undefined =\s*\n\s*HomeCardMorph\.enabled\(\) \? this\.readCardCoverRect\(item\) : undefined;/,
  '矩形必须在点击同步段取');
assert.match(home, /this\.armHomeCardMorph\(item, rect, coverPixel, flight\);/,
  '取到矩形和快照后必须同步登记');
assert.match(home, /this\.openVideoPage\(item, armed \? HomeCardMorph\.generation : 0\);/, '跳转只携带本次登记的代次');
assert.ok(!/const timer = setTimeout|const use = \(base/.test(home), '不得保留截图竞态逻辑');
assert.match(home, /private openVideoPage\(item: RecommendItem, homeCoverGeneration: number\)/);

// Each channel must measure the same node that its card renders. Region keeps two
// simultaneously mounted panes, and a PGC title can appear in both channel grids.
for (const [name, key, channel] of [
  ['DiscoverPage', 'popular-cover-', '3'],
  ['RegionChannelPage', 'region-cover-', '0'],
  ['PgcChannelPage', 'pgc-cover-', 'this.channelIndex'],
  ['LivePage', 'live-cover-', '1']
]) {
  const channelPage = read('entry/src/main/ets/pages/' + name + '.ets');
  assert.ok(channelPage.includes(key));
  assert.ok(channelPage.includes('armChannelCover(this.getUIContext(), ' + channel + ', this.coverElementId('));
  assert.match(channelPage, /(?:coverElementId: |\.id\()this\.coverElementId\(/);
}
assert.match(source, /if \(!HomeCardMorph\.enabled\(\) \|\| !HomeCardMorph\.exitInstant \|\| !url\) return 0;\s*const rect = readHomeCoverRect/,
  'disabled switch skips measurement and snapshot');
const pgcCards = read('entry/src/main/ets/pages/PgcChannelPage.ets');
const pgcCell = read('entry/src/main/ets/components/PgcSeasonCard.ets');
assert.match(pgcCards, /poolAccepts: \[PgcSeasonCard\]/);
assert.match(pgcCell, /@Reusable\s+@Component/);
assert.match(pgcCell, /this\.onActivate\?\.\(this\.item, this\.liveHost\?\.flight\(this\.coverElementId\)\)/);
const restoreCoverBody = page.match(/private restoreSettledCover\(\): void \{([\s\S]*?)\r?\n  \}/)[1];
const restoreCover = new Function('AppNavigation', restoreCoverBody);
for (const held of [false, true]) {
  const calls = [];
  const player = {
    liveCover: { restore: () => calls.push('restore') },
    showHomeCover: visible => calls.push(visible),
    stopCoverMorphReturnFollow: () => calls.push('stop following'),
    navHost: { notifyHidden: () => calls.push('hide') },
    release: async () => { calls.push('release'); }
  };
  restoreCover.call(player, { settlePopCover: () => held });
  assert.equal(player.coverMorphReturnEarlyHide, true);
  assert.deepEqual(calls, held ? ['restore', true, 'stop following', 'hide', 'release']
    : ['restore', true, 'stop following']);
}
assert.match(source, /if \(!resolveFlight\) \{\s*try \{\s*pixel = ui\.getComponentSnapshot\(\)\.getSync/);
assert.match(pgcCards, /coverUrl: item\.episodeCover \|\| item\.cover/);
assert.match(page, /Image\(this\.pgcEpisodeCover\)[^\n]*objectFit\(ImageFit\.Contain\)/);
assert.match(source, /getSync\(elementId\)/, 'snapshot includes the actual channel badges');
assert.match(page, /if \(!this\.liveCover && this\.coverMorphPlayCount >= 0\)/,
  'channel snapshots must not get a second set of recommendation badges');
const livePage = read('entry/src/main/ets/pages/LivePlayerPage.ets');
assert.match(livePage, /HomeCardMorph\.consume\(Number\(params\['homeCoverGeneration'\]\)\)/);
assert.match(page, /HomeCardMorph\.consume\(Number\(this\.navParams\?\.\['homeCoverGeneration'\]\)\)/);
assert.match(livePage, /this\.roomId !== this\.morphRoomId \|\| this\.liveFullscreen/);
assert.match(livePage, /AppNavigation\.requestPopHold\(1, this\.leaveForNextPlayer\);\s*AppNavigation\.back\(\)/);

// ── 4) 播放页：布局后插值，首帧直接由 live 叠层/飞行封面承接 ────────────────────
assert.ok(!/coverMorphBase|morphBaseScale|HomeCardMorph\.takeBase\(\)/.test(page),
  '播放页不得再维护截图底板');
assert.match(page, /private startCoverMorph\(\): void \{[\s\S]{0,2200}?this\.coverMorphTo = this\.coverMorphHandoffRect\(\);/,
  '飞行路径终点必须在布局完成后取');
assert.ok(!/coverMorphEnterDone/.test(page),
  '切换不得再等飞行 onFinish（固定飞满 380ms 才切就是用户反馈的「飞那么远」）');
assert.match(page, /private trySwitchCoverMorph\(\): void \{[\s\S]{0,400}?if \(!this\.coverMorphCoverReady \|\| !this\.coverMorphStarted\) return;[\s\S]{0,120}?this\.switchCoverMorphToPlayer\(\);/,
  '封面就绪后切换：不等首帧、不等飞行跑完');
assert.match(page, /this\.trySwitchCoverMorph\(\);[\s\S]{0,700}?this\.coverMorphProgress = 1;/,
  '必须先切再起 progress，避免主线程延迟时切换帧取到手递矩形');
assert.match(page, /private switchCoverMorphToPlayer\(\): void \{[\s\S]{0,600}?this\.coverMorphSwitchRect = \{ x: q\.x, y: q\.y, width: q\.width, height: q\.height, radius: q\.radius \};/,
  '切换帧必须冻结当前封面矩形，播放页几何从这一帧接过');
assert.match(page, /private coverMorphFlyRect\([^)]*\): HomeCardMorphRect \{[\s\S]{0,900}?const aspect = Math\.max\(0\.05, cardAspect \+ \(mediaAspect - cardAspect\) \* a\);/,
  '封面飞行矩形必须按 ASPECT_DURATION 变成视频真实画幅');
assert.match(page, /private coverMorphLayerRect\(\): HomeCardMorphRect \{[\s\S]{0,900}?if \(!this\.coverMorphSwitching\) return this\.coverMorphFlyRect\(\);/,
  '切换前封面层必须用飞行矩形');
assert.match(page, /private morphWinFrom: HomeCardMorphRect[\s\S]{0,240}?private morphWinTo: HomeCardMorphRect/,
  '窗口必须有起止矩形');
assert.match(page, /private coverMorphEnterWindowRect\([^)]*\): HomeCardMorphRect \{[\s\S]{0,900}?card\.width \+ \(pageW - card\.width\) \* fw/,
  '进入段窗口宽度必须按尺寸通道从卡片宽展开到整页宽');
assert.match(page, /private coverMorphEnterWindowRect\([^)]*\): HomeCardMorphRect \{[\s\S]{0,900}?card\.height \/ Math\.max\(1, card\.width\)[\s\S]{0,300}?pageH \/ pageW[\s\S]{0,200}?w \* aspect/,
  '进入段窗口高度必须由宽度 × 卡片→整页的宽高比形变推出');
assert.match(page, /private coverMorphEnterWindowRect\([^)]*\): HomeCardMorphRect \{[\s\S]*?const s = 1 - u;[\s\S]*?cardCx - pageW \/ 2\) \* s/,
  '进入段窗口中心必须由独立中心通道从卡片中心滑到整页中心');
assert.match(page, /private coverMorphEnterWindowRect\([^)]*\): HomeCardMorphRect \{[\s\S]*?radius: Math\.max\(0, card\.radius \* \(1 - fw\)\)/,
  '进入段圆角必须从卡片圆角收到整页 0');
assert.match(page, /const s0 = this\.morphHandoffScale\(\);[\s\S]{0,160}?return s0 \+ \(1 - s0\) \* Math\.max\(0, Math\.min\(1, size\)\);/,
  '进入段页面缩放必须从切换帧的动态 s0 放大到 1');
assert.match(page, /private morphHandoffScale\(\): number \{[\s\S]{0,300}?Math\.max\(1, q\.width\) \/ Math\.max\(1, this\.morphPageW\)/,
  '切换帧页面缩放必须让整页宽度与卡片同宽');
assert.match(page, /private morphContentPosX\([^)]*\): number \{[\s\S]{0,400}?this\.morphHandoffWinX\(\) - this\.coverMorphSwitchRect\.x/,
  '内容水平偏移必须按切换帧视频居中量收拢到 0');
assert.match(page, /private morphContentPosY\([^)]*\): number \{[\s\S]{0,400}?this\.morphHandoffWinY\(\) - this\.coverMorphSwitchRect\.y/,
  '内容纵向偏移必须按切换帧视频居中量收拢到 0');
assert.match(page, /private coverMorphHandoffRect\(\): HomeCardMorphRect \{/,
  '必须有手递矩形计算');
assert.match(page, /x: winX \+ media\.x \* s,/, '手递矩形 x 必须按页面缩放后的画面位置');
assert.match(page, /width: Math\.max\(1, media\.width \* s\),/, '手递矩形宽必须 = 最终画面宽 × s0');
assert.match(page, /height: Math\.max\(1, media\.height \* s\),/, '手递矩形高必须 = 最终画面高 × s0');
assert.match(page, /private morphPageW: number = 0;\s*\n\s*private morphPageH: number = 0;/,
  '内容必须先按整页尺寸排版');
assert.match(page, /if \(this\.cw > 1 && this\.ch > 1 &&\s*\n\s*\(Math\.abs\(this\.cw - this\.morphPageW\) > 1 \|\| Math\.abs\(this\.ch - this\.morphPageH\) > 1\)\) \{/,
  '布局后必须用 cw/ch 修正整页尺寸');
assert.match(page, /private snapMorphToFullPage\(\): void \{[\s\S]{0,300}?this\.coverMorphProgress = 1;/,
  '必须有几何归位方法');
assert.match(page, /\.width\(this\.coverMorphActive \? this\.morphWinW\(\) : '100%'\)/,
  '窗口宽度必须可补间');
assert.match(page, /\.width\(this\.coverMorphActive \? this\.morphPageW : '100%'\)/,
  '内容宽度必须固定为整页');
assert.match(page, /\.opacity\(this\.morphContentOpacity\(\)\)/, '内容层必须由统一 opacity 控制');
assert.match(page, /private morphContentOpacity\(\): number \{[\s\S]{0,400}?if \(!this\.coverMorphCoverReady\) return 0;[\s\S]{0,200}?return this\.coverMorphSwitching \? 1 : 0;/,
  '封面未解码/首帧未切前播放页内容必须隐藏；切换帧一次性不透明');
assert.match(page, /@State coverMorphPosterOpacity: number = 0;/,
  '首帧未到时视频区必须有封面替身，不能露黑板/加载页');
assert.match(page, /this\.coverMorphPosterOpacity = !this\.coverMorphDirectFrame && this\.waitingForFirstFrame \? 1 : 0;/,
  '快照直出首帧时不得再铺页内 poster');
assert.match(page, /private coverMorphPixel: image\.PixelMap \| undefined = undefined;/,
  '播放页必须持有点击时快照');
assert.match(page, /this\.coverMorphPixel = HomeCardMorph\.takeCoverPixel\(\);/,
  '播放页必须取走快照 PixelMap');
assert.match(page, /Image\(this\.coverMorphPixel\)/, '封面层必须优先渲染 PixelMap 快照');
assert.match(page, /if \(this\.coverFramePending\) \{[\s\S]{0,240}?snapshot holds until first frame/,
  '首帧未到必须保持快照，不能退回页内封面');
assert.match(page, /if \(this\.coverMorphSwitching && \(this\.coverMorphDirectFrame \|\| this\.coverMorphRevealDone\)\) \{[\s\S]{0,160}?scheduleCoverMorphFirstFrameFade\(\)/,
  '首帧提前就绪时必须调度快照提前淡出');
assert.match(page, /private scheduleCoverMorphFirstFrameFade\(\): void \{[\s\S]{0,700}?this\.fadeCoverMorphOverlay\(\);/,
  '首帧可以在窗口移动途中交接，不能等 reveal 完全结束才淡');
assert.ok(!/coverMorphReveal >= 0\.75/.test(page),
  '不得再用 coverMorphReveal >= 0.75 判断展开进度（状态值在动画开始时就是 1）');
assert.match(page, /private finishCoverMorphEnter\(\): void \{[\s\S]{0,500}?if \(!this\.coverMorphRevealDone\)[\s\S]{0,180}?return;[\s\S]{0,500}?this\.coverMorphActive = false;/,
  '封面可提前淡，但窗口 active 必须等 reveal 真实 onFinish 后才收口');
assert.match(page, /if \(this\.coverMorphPosterOpacity > 0 && this\.coverMorphCover\.length > 0\) \{[\s\S]{0,400}?Image\(this\.pgcEpisodeCoverReady \? this\.pgcEpisodeCover : this\.coverMorphCover\)/,
  '播放页视频区必须渲染与飞行封面同源的替身图');
assert.match(page, /this\.coverMorphPosterOpacity <= 0\.01 && !\(this\.coverMorphDirectFrame && this\.coverMorphActive\) &&[\s\S]{0,80}?!this\.err/,
  '封面替身在场时必须收起加载页');
const waitingLoading = page.slice(page.indexOf('if (this.referenceLayout && (this.waitingForFirstFrame'),
  page.indexOf('if (this.referenceLayout && this.err'));
assert.match(waitingLoading, /LoadingProgress\(\)\.width\(28\)\.height\(28\)\.color\('#FFFFFF'\)[\s\S]{0,120}?\.accessibilityText\('视频加载中'\)/,
  '推拉进入的加载页必须使用纯白 28vp 转圈');
assert.doesNotMatch(waitingLoading, /\bText\(/,
  '推拉进入的加载页不得再显示加载文案');
assert.match(page, /Image\(this\.coverMorphCover\)[\s\S]{0,180}?\.syncLoad\(true\)/,
  '封面必须同步加载，避免首帧空白');
assert.match(page, /if \(!this\.coverMorphCoverReady\) \{\s*\n\s*this\.coverMorphCoverReady = true;\s*\n\s*logInfo\('\[HomeCardMorph\] cover ready, start flight'\);/,
  '封面解码完成必须触发飞行');
assert.match(page, /this\.coverMorphCoverPaintable = true;[\s\S]{0,180}?if \(!this\.coverMorphCoverReady\)/,
  '封面解码完成必须在同一拍打开图片上屏门控');
assert.match(page, /\.onComplete\(\(\) => \{[\s\S]{0,500}?setTimeout\(\(\) => this\.tryStartCoverMorph\(\), 16\);/,
  '封面必须先上屏一帧，下一帧再切不透明，避免角标先丢失再出现');
assert.match(page, /\.opacity\(this\.coverMorphCoverPaintable \? 1 : 0\.01\)/,
  '封面 Image 必须与角标共用上屏门控，不能先于角标自己绘制');
assert.match(page, /private tryStartCoverMorph\(\): void \{[\s\S]{0,400}?if \(!this\.coverMorphCoverReady\) return;[\s\S]{0,200}?this\.startCoverMorph\(\);/,
  '飞行必须等封面就绪再启动');
assert.match(page, /this\.coverMorphStartFallbackTimer = setTimeout\([\s\S]{0,500}?if \(this\.coverMorphCoverReady\) \{[\s\S]{0,200}?this\.tryStartCoverMorph\(\)[\s\S]{0,500}?logWarn\('\[HomeCardMorph\] cover decode timeout, abort morph'\);/,
  '封面超时必须放弃转场，不能假装 ready 飞一块透明区域');
assert.match(page, /private coverMorphBadgeOpacity\(\): number \{\s*\n\s*return Math\.max\(0, Math\.min\(1, 1 - this\.coverMorphProgress \/ 0\.35\)\);/,
  '角标必须只保留一次随 progress 的淡出，不能靠整层显隐拖到收尾');
assert.match(page, /\.opacity\(this\.coverMorphCoverPaintable \? this\.coverMorphBadgeOpacity\(\) : 0\)/,
  '角标必须与封面 Image 同一帧上屏');
assert.match(page, /Image\(\$r\('app\.media\.ref_play'\)\)\.width\(14\)\.height\(14\)\.fillColor\('#FFFFFF'\)/,
  '封面层必须复刻播放量图标');
assert.match(page, /colors: \[\['#00000000', 0\], \['#99000000', 1\]\]/,
  '封面层必须复刻底部渐变');
const coverLayer = page.slice(page.indexOf('HomeCoverMorphLayer()'), page.indexOf('@State isBiliLoggedIn'));
assert.match(coverLayer, /coverMorphLayerRect\(\)\.x - this\.morphWinX\(\)/,
  '封面层位置必须换算成相对裁剪窗口的局部坐标');
assert.match(page, /if \(this\.coverMorphActive\) \{ this\.HomeCoverMorphLayer\(\) \}\s*\n\s*\}[\s\S]{0,900}?\.id\('home-morph-window'\)/,
  '封面和播放页必须在同一裁剪容器内');
assert.match(card, /\.visibility\(this\.flyingCard === this\.coverMorphId\(\) \? Visibility.Hidden : Visibility.Visible\)/,
  '按卡片身份隐藏原封面，包括刚重建的卡片');
// ── 5) 返回：先 back 让首页 live 激活，再由非零 Exit 撑住收缩 ─────────────────
assert.match(page, /if \(this\.fs \|\| \(this\.referenceFeed && !this\.referenceFeedDirectEntry\)\) return false;/,
  '直进连刷必须允许收回首页卡片；全屏和详情手势进入的连刷不接管返回');
assert.ok(!/if \(this\.fs \|\| this\.isLs \|\| this\.referenceFeed\) return false;/.test(page),
  '横屏不得被静态排除');
assert.match(page, /const rotatedReturn = this\.morphWindowRotated \|\| !this\.coverMorphOrientationStable\(\);/,
  '返回前必须区分同方向与中途换方向');
assert.match(page, /const next = this\.readCoverMorphCardRect\(\);\s*if \(this\.checkRotatedTarget\?\.\(this\.cw, this\.ch, next\) && next\) \{\s*this\.stopCoverMorphRotatedWait\(\);\s*this\.applyCoverMorphReturnTarget\(next\);/,
  '换方向返回必须先等首页完成新方向布局，再读取同一张卡片的真实落点');
assert.match(page, /private readCoverMorphCardRect\(\): HomeCardMorphRect \| undefined \{[\s\S]{0,500}?this\.morphCardId/,
  '返回落点必须按首页卡片节点 id 实时读取');
const followBlock = page.slice(page.indexOf('  private startCoverMorphReturnFollow()'),
  page.indexOf('  private beginReturnCoverMorph('));
assert.match(followBlock, /const next = this\.readCoverMorphCardRect\(\);/,
  '首页滑动时返回落点必须逐帧读取卡片');
assert.match(followBlock, /this\.applyCoverMorphReturnTarget\(next\);/,
  '首页滑动时返回落点必须写回同一个目标状态');
assert.match(home, /HomeCardMorph\.checkRotatedTarget = this\.rotatedCardTargetCheck\(item\.id\)/,
  '每次转场必须绑定所点卡片的网格');
assert.match(page, /const to = rotatedReturn \? this\.coverMorphFrom : this\.coverMorphReturnRect\(\)/,
  '新方向落点不得被旧方向的边界校验拦下');
assert.match(page, /const dur = this\.da \? 0 : HomeCardMorph\.RETURN_DURATION;/,
  '返回收缩时长口径必须保留');
const returnBlock = page.slice(page.indexOf('  private beginReturnCoverMorph('),
  page.indexOf('  private disposeCoverMorph('));
// A layout query can report full screen throughout a running native opening animation.
// Interrupt on the current render nodes without consulting or publishing that geometry.
const reverseOpening = new Function('target', 'backUrl', 'AppNavigation', 'HomeCardMorph', 'Curve', 'logInfo',
  page.match(/private reverseOpeningCover\([^)]*\): void \{([\s\S]*?)\n  \}/)[1]);
{
  const target = { x: 12, y: 120, width: 140, height: 80 };
  const events = [];
  let finish;
  const player = {
    coverMorphFallbackTimer: -1, coverMorphReturning: false, referenceAlive: true,
    morphSourceChannel: 3, coverMorphVideoRect: () => ({ width: 440, height: 248 }),
    getUIContext: () => ({
      animateToImmediately(options, retarget) {
        assert.equal(player.coverMorphReturning, false);
        retarget();
        assert.equal(player.coverMorphReturning, true);
        assert.equal(player.coverMorphProgress, 0);
        assert.deepEqual(player.coverMorphReturnTarget, target);
        finish = options.onFinish;
      }
    }),
    startCoverMorphReturnFollow() { events.push('follow'); },
    restoreSettledCover() { events.push('land'); }
  };
  const nav = { finishPushHold() { events.push('end push'); },
    requestPopHold(channel) { assert.equal(channel, 3); events.push('hold'); },
    back({ url }) { assert.equal(url, 'pages/Index'); events.push('pop'); } };
  reverseOpening.call(player, target, 'pages/Index', nav, { RETURN_DURATION: 300 }, { Linear: 0 }, () => {});
  assert.deepEqual(events, ['end push', 'hold', 'pop', 'follow']);
  finish();
  assert.equal(events.at(-1), 'land');
}
assert.ok(returnBlock.indexOf('this.reverseOpeningCover(') >= 0 &&
  returnBlock.indexOf('this.reverseOpeningCover(') < returnBlock.indexOf("getRectangleById('home-morph-window')"));
// Interrupt a PGC push while the cover is ready but episode geometry is still pending.
const pendingReturn = new Function('AppNavigation', 'backUrl', 'clearTimeout', 'logInfo',
  returnBlock.slice(returnBlock.indexOf('): boolean {') + '): boolean {'.length,
    returnBlock.indexOf('    // 跨方向时')));
const tryStart = new Function(page.match(/private tryStartCoverMorph\(\): void \{([\s\S]*?)\n  \}/)[1]);
for (const backUrl of ['', 'pages/Index']) {
  const events = [];
  const pending = {
    coverMorphOwned: true, coverMorphFrom: { width: 119, height: 178 },
    coverMorphActive: true, coverMorphStarted: false, coverMorphCoverReady: true,
    morphAspectReady: false, morphAspectWaitTimer: 3, coverMorphStartFallbackTimer: 4,
    coverMorphFramePollTimer: -1, coverMorphOrientationStable: () => true,
    startCoverMorph() { events.push('late flight'); }
  };
  const nav = {
    finishPushHold() { events.push('end push'); },
    back(options) {
      assert.equal(pending.coverMorphReturnEarlyHide, true);
      assert.deepEqual(options, { url: backUrl, animated: false });
      events.push('pop');
    }
  };
  const interrupt = () => pendingReturn.call(pending, nav, backUrl, () => {}, () => {});
  assert.equal(interrupt(), true);
  pending.morphAspectReady = true;
  tryStart.call(pending);
  assert.equal(interrupt(), true, 'repeated Back must not pop the underlying page');
  assert.equal(pending.morphAspectWaitTimer, -1);
  assert.equal(pending.coverMorphStartFallbackTimer, -1);
  assert.deepEqual(events, ['end push', 'pop']);
}
assert.match(returnBlock, /AppNavigation\.requestPopHold\(this\.morphSourceChannel, this\.leaveForNextPlayer\);[\s\S]{0,240}?AppNavigation\.back\([\s\S]{0,180}?this\.startCoverMorphReturnFollow\(\);[\s\S]{0,160}?this\.animateCoverMorphReturn\(/,
  '撤回打断后必须恢复先 back、再收缩的路径');
assert.match(returnBlock, /const quickReturn = this\.coverMorphActive && measuredP < 0\.999;/,
  '进入中途返回必须识别为 quick return');
assert.match(returnBlock, /const startP = quickReturn \? Math\.max\(0\.0001, measuredP\) : 1;/,
  'quick return 必须从实测窗口进度反缩，不能重置到整页');
assert.match(returnBlock, /const firstFrameMissing = this\.coverFramePending \|\| this\.waitingForFirstFrame \|\| this\.coverMorphPosterOpacity > 0\.01;/,
  '返回必须先判断首帧是否未就绪');
assert.match(returnBlock, /this\.coverMorphReturnCoverInstant = firstFrameMissing \|\|/,
  '首帧未就绪时返回必须让外层封面第一帧就接管');
assert.match(returnBlock, /if \(!firstFrameMissing\) this\.coverMorphPosterOpacity = 0;/,
  '首帧未就绪时不能提前清掉 poster，否则返回会缩一块空加载页');
assert.match(returnBlock, /this\.coverMorphProgress = startP;/,
  '返回首帧 progress 必须接当前进入进度');
assert.match(page, /private coverMorphReturnCoverRect\([^)]*\): HomeCardMorphRect \{[\s\S]{0,500}?const from = this\.coverMorphQuickReturn \? this\.coverMorphQuickCoverRect : this\.coverMorphTo;[\s\S]{0,400}?const size = this\.coverMorphCloseSize\(q\);[\s\S]{0,200}?const slide = this\.coverMorphCloseCenter\(q\);/,
  '返回封面必须从当前矩形/视频画面按关闭模型的尺寸、中心双通道收到卡片');
assert.match(returnBlock, /getRectangleById\('home-morph-window'\)/,
  'quick return 必须读当前窗口实际渲染宽度反算起始进度');
assert.match(returnBlock, /\(actualWinW - to\.width\) \/ spanW/,
  '起始进度必须由实际窗口宽在卡片宽与整页宽之间线性反算');
assert.match(page, /\.id\('home-morph-cover'\)/, '封面层必须有稳定 id 供 quick return 取实际矩形');
assert.ok(!/setTimeout\(leave|settleAndLeave|this\.release\(\)\s*;\s*\n\s*if \(backUrl/.test(returnBlock),
  '返回不得再二次 pop 或提前 release');
assert.match(returnBlock, /if \(!this\.coverMorphOwned\) return false;/,
  '返回必须只认本页消费过的转场，不能读全局 enterInstant');
assert.match(page, /private disposeCoverMorph\(\): void \{[\s\S]{0,1400}?HomeCardMorph\.dispose\(\);/,
  '页面销毁必须清理服务状态');
assert.match(page, /private disposeCoverMorph\(\): void \{[\s\S]{0,2400}?if \(this\.coverMorphOwned && this\.morphGeneration === HomeCardMorph\.generation\) \{[\s\S]{0,120}?HomeCardMorph\.dispose\(\);/,
  '只有持有本次转场的页面才能清理服务状态');
assert.ok(!/pageTransition\(\)/.test(page), '导航目的地不得再声明 PageTransition');
assert.match(page, /AppNavigation\.requestPopHold\(this\.morphSourceChannel, this\.leaveForNextPlayer\);/, '返回前必须向导航层申请退出持有');
assert.match(page, /AppNavigation\.finishPopHold\(\);/, '收缩结束必须释放导航退出持有');
assert.match(page, /@State private coverMorphReturning: boolean = false;/,
  '返回标志必须是 @State，改变返回分支时才会重建窗口几何');
assert.match(page, /@State private coverMorphQuickReturn: boolean = false;/,
  'quick return 标志必须是 @State');

// ── 6) Navigation 接管转场：首页卡片 push 瞬时、播放页返回持有到收缩结束 ─────────
const navigation = read('entry/src/main/ets/services/AppNavigation.ets');
assert.ok(!/pageTransition\(\)/.test(index), '根页不得再声明 PageTransition');
assert.match(index, /Navigation\(this\.pageStack\)/, 'Index 必须持有唯一 NavPathStack');
assert.match(index, /\.navDestination\(this\.PageMap\)/, 'Index 必须注册路由表');
assert.match(index, /\.customNavContentTransition\(/, 'Index 必须接管导航转场');
assert.match(navigation, /HomeCardMorph\.peekArmed\(generation\)/, '首页共享元素必须按本次代次 arm push');
assert.match(navigation, /FloatingVideoTransition\.active\(\)/, '浮窗恢复必须瞬时 push');
assert.match(navigation, /pushHoldArmed/, '共享元素 push 必须持有到封面落位，首页保持 live');
assert.match(navigation, /finishPushHold\(\)/, '封面落位后必须释放 push 持有');
assert.match(page, /AppNavigation\.finishPushHold\(\)/, '播放页必须在对齐完成时释放 push 持有');
assert.match(navigation, /NavigationOperation\.POP/, '播放页返回必须在 POP 阶段持有退出页');
assert.match(navigation, /finishTransition\(\)/, '收缩结束必须显式结束导航转场');

// ── 7) 开关持久化（设置页 + EntryAbility 恢复 + --ps 联调）──────────────────────
assert.match(ability, /pref\.getSync\('homeCardMorph', false\)/, 'EntryAbility 必须恢复开关');
assert.match(ability, /\$ps|homeCardMorph/, '开关必须支持 --ps 联调');
assert.match(read('entry/src/main/ets/pages/ProfilePage.ets'), /setting-home-card-morph/,
  '设置页必须有开关入口');

// ── 8) 帧率门禁：新加补间必须声明高刷 ─────────────────────────────────────────
const startBlock = page.slice(page.indexOf('private startCoverMorph'), page.indexOf('private finishCoverMorph'));
assert.match(startBlock, /expectedFrameRateRange: \{ min: 60, max: 120, expected: 120 \}/,
  '撤回后 progress/reveal 动画必须继续声明 120Hz');
assert.match(startBlock, /this\.da \? 0 : HomeCardMorph\.DURATION/, '录屏降级(dt)时必须 0ms');
assert.ok(!/coverMorphAspectP(?!rogress)/.test(page), 
  '不得再有独立的画幅 @State 补间（ArkUI 会把同帧多个 animateTo 合并成同一时长）');
const switchBlock = page.slice(page.indexOf('private switchCoverMorphToPlayer'),
  page.indexOf('private finishCoverMorph'));
const revealBlock = page.slice(page.indexOf('private animateCoverMorphReveal'),
  page.indexOf('private switchCoverMorphToPlayer'));
assert.equal((revealBlock.match(/animateTo\(\{/g) || []).length, 2,
  '进入展开必须分别用尺寸/中心两条 animateTo');
assert.match(revealBlock, /duration: HomeCardMorph\.OPEN_DURATION[\s\S]{0,400}?HomeCardMorph\.OPEN_SIZE_CURVE[\s\S]{0,800}?this\.coverMorphReveal = 1;/,
  '尺寸通道必须用打开动画的 ease 补间到整页');
assert.match(revealBlock, /duration: HomeCardMorph\.OPEN_DURATION[\s\S]{0,400}?HomeCardMorph\.OPEN_CENTER_CURVE[\s\S]{0,800}?this\.coverMorphRevealCenter = 1;/,
  '中心通道必须用打开动画的另一条 ease 归中');
assert.match(switchBlock, /duration: this\.da \? 0 : \(this\.coverMorphDirectFrame \? 160 : 220\),[\s\S]{0,1600}?this\.coverMorphOverlayOpacity = 0;/,
  '快照直出时首帧淡入必须提前到 160ms');
assert.match(page, /private coverMorphEnterCoverRect\([^)]*\): HomeCardMorphRect \{[\s\S]{0,400}?const f = Math\.max\(0, Math\.min\(1, size \/ 0\.5\)\);/,
  '快照矩形必须在前 50% reveal 贴到视频区，不能拖到完全展开');
const returnAlpha = new Function('HomeCardMorph', page.match(/private coverMorphLayerOpacity\(\): number \{\r?\n([\s\S]*?)\r?\n  \}/)[1]);
assert.match(page, /private fadeCoverMorphOverlay\(\): void \{[\s\S]{0,700}?duration: this\.da \? 0 : \(this\.coverMorphDirectFrame \? 160 : 220\)[\s\S]{0,500}?this\.coverMorphOverlayOpacity = 0;/,
  '快照路径必须 160ms 淡到首帧；URL 回退才用 220ms');
assert.match(page, /\.opacity\(this\.coverMorphLayerOpacity\(\)\)/,
  '封面层显隐必须由交叉淡入/淡出方法控制');
assert.match(page, /private animateCoverMorphReturn\([\s\S]{0,1600}?expectedFrameRateRange: \{ min: 60, max: 120, expected: 120 \}/,
  '返回收缩必须声明 120Hz 帧率范围');
assert.equal((page.match(/this\.animateCoverMorphReturn\(dur,/g) || []).length, 2,
  '同方向和换方向返回都采用相同的收缩阶段');
assert.doesNotMatch(page, /keyframeAnimateTo\(/, '播放页布局必须走常规属性补间');
assert.match(page, /\.borderRadius\(this\.coverMorphActive \? this\.morphWinRadius\(\) : 0\)\s*\.clip\(this\.coverMorphActive\)/,
  '播放页的裁剪尺寸和圆角必须走同一套补间');
assert.match(card, /\.borderRadius\(HomeCardMorph\.CARD_RADIUS\)/);
assert.match(source, /radius: HomeCardMorph\.CARD_RADIUS/);

const joinTravel = Number(morph.match(/RETURN_JOIN_PROGRESS: number = ([\d.]+)/)[1]);
const joinProgress = 1 - joinTravel;
const animateReturnBody = page.match(/private animateCoverMorphReturn\(duration: number, onFinish: \(\) => void\): void \{\r?\n([\s\S]*?)\r?\n  \}/)[1];
assert.equal((animateReturnBody.match(/animateTo\(\{/g) || []).length, 1,
  '返回进度本身只跑一条线性补间，关闭曲线在几何里求值');
assert.match(animateReturnBody, /curve: Curve\.Linear/,
  '返回进度必须线性，否则会与关闭曲线组成二次缓动');
assert.doesNotMatch(page, /splitCubicBezierAtProgress|HomeCardMorph\.RETURN_CURVE/,
  '返回不得再保留旧的 RETURN_CURVE 分段逻辑');
assert.doesNotMatch(page, /private coverMorphReturnAnimator/, '返回动画不得依赖 JS 每帧状态回调');
const opacityBody = page.match(/private morphContentOpacity\(\): number \{\r?\n([\s\S]*?)\r?\n  \}/)[1];
const opacity = new Function(opacityBody);
for (const start of [1, 0.54]) {
  const layer = { coverMorphActive: true, coverMorphReturning: true, coverMorphQuickReturn: start < 1,
    coverMorphQuickStartP: start };
  for (const p of [start, start * 0.7, start * joinProgress, start * 0.12, 0]) {
    layer.coverMorphProgress = p;
    assert.equal(opacity.call(layer), 1, '返回时整页保持不透明，详情随窗口裁剪退出');
  }
}
for (const p of [1, 0.6, joinProgress, joinProgress / 2, 0]) {
  const alpha = returnAlpha.call({coverMorphActive: true, coverMorphReturning: true, coverMorphProgress: p},
    {CLIP_JOIN_PROGRESS: joinProgress});
  assert.equal(alpha, p >= joinProgress ? 0 : 1 - p / joinProgress);
}
const radius = Number(morph.match(/CARD_RADIUS: number = ([\d.]+)/)[1]);
const cardRect = { x: 224, y: 340, width: 210, height: 118.125, radius };
const fullWindow = { x: 0, y: 0, width: 440, height: 744, radius: 0 };
const closeSizeCurve = morph.match(
  /CLOSE_SIZE_CURVE: BezierCurve = \{ x1: ([\d.]+), y1: ([\d.]+), x2: ([\d.]+), y2: ([\d.]+) \}/);
const closeCenterCurve = morph.match(
  /CLOSE_CENTER_CURVE: BezierCurve = \{ x1: ([\d.]+), y1: ([\d.]+), x2: ([\d.]+), y2: ([\d.]+) \}/);
assert.ok(closeSizeCurve && closeCenterCurve, '必须保留桌面关闭模型的两条曲线');
const closeConstants = {
  CLIP_JOIN_PROGRESS: joinProgress,
  ASPECT_PROGRESS: 0.42,
  CLOSE_SIZE_CURVE: {
    x1: Number(closeSizeCurve[1]), y1: Number(closeSizeCurve[2]),
    x2: Number(closeSizeCurve[3]), y2: Number(closeSizeCurve[4])
  },
  CLOSE_CENTER_CURVE: {
    x1: Number(closeCenterCurve[1]), y1: Number(closeCenterCurve[2]),
    x2: Number(closeCenterCurve[3]), y2: Number(closeCenterCurve[4])
  }
};
const geometry = {
  coverMorphActive: true, morphWinTo: fullWindow, coverMorphReturning: true,
  coverMorphReturnTarget: cardRect, coverMorphQuickReturn: false,
  coverMorphQuickStartP: 1, coverMorphQuickCoverRect: cardRect
};
const extractMethod = (name, needsConstants) => {
  const match = page.match(new RegExp(
    `private ${name}\\(([^)]*)\\): (?:number|HomeCardMorphRect) \\{\\r?\\n([\\s\\S]*?)\\r?\\n  \\}`));
  assert.ok(match, `缺少 ${name}`);
  const args = match[1].split(',').map((arg) => arg.split(':')[0].trim()).filter((arg) => arg.length > 0);
  const body = match[2].replace(/: HomeCardMorphRect/g, '');
  const fn = needsConstants
    ? new Function('HomeCardMorph', ...args, body).bind(geometry, closeConstants)
    : new Function(...args, body).bind(geometry);
  geometry[name] = fn;
};
extractMethod('coverMorphBezierAxis', false);
extractMethod('coverMorphBezier', false);
const openingSample = new Function('HomeCardMorph', 'Date', 'actualWindow', 'measuredP', 'measuredCenter',
  returnBlock.slice(returnBlock.indexOf('    const useOpeningCurve'), returnBlock.indexOf('    const quickReturn')) +
  '\nreturn [measuredP, measuredCenter];');
const opening = { OPEN_DURATION: 300, OPEN_SIZE_CURVE: { x1: 0.16, y1: 0.39, x2: 0.21, y2: 0.98 },
  OPEN_CENTER_CURVE: { x1: 0.16, y1: 0.11, x2: 0.01, y2: 0.90 } };
const interruptState = { coverMorphActive: true, coverMorphRevealStartedAt: 1000,
  coverMorphBezier: geometry.coverMorphBezier };
const sample = (elapsed, widthProgress) => openingSample.call(interruptState, opening,
  { now: () => 1000 + elapsed }, fullWindow, widthProgress, 0.25);
assert.deepEqual(sample(0, 1), [0, 0], '首帧查询提前报整屏时应从卡片接手');
const [sizeAt67, centerAt67] = sample(67, 1);
assert.ok(sizeAt67 > 0 && sizeAt67 < 1 && centerAt67 > 0 && centerAt67 < sizeAt67,
  '实机 67ms 内读到整屏时，尺寸与位移应分别沿展开曲线接手');
assert.deepEqual(sample(67, 0.4), [0.4, 0.25], '可靠的中间矩形优先于时间估算');
assert.deepEqual(sample(300, 1), [1, 1]);
extractMethod('coverMorphCloseSize', true);
extractMethod('coverMorphCloseCenter', true);
extractMethod('coverMorphCloseAspectEase', false);
extractMethod('coverMorphContainRect', false);
extractMethod('coverMorphAspectProgress', true);
extractMethod('coverMorphFlyRect', true);
extractMethod('coverMorphReturnCoverRect', false);
extractMethod('coverMorphReturnWindowRect', true);
for (const name of ['morphPageScale', 'morphContentPosX', 'morphContentPosY']) {
  const body = page.match(new RegExp('private ' + name + '\\([^)]*\\): number \\{([\\s\\S]*?)\\n  \\}'))[1];
  geometry[name] = new Function(body).bind(geometry);
}
geometry.morphWinX = () => geometry.coverMorphReturnWindowRect().x;
geometry.morphWinY = () => geometry.coverMorphReturnWindowRect().y;
for (const aspect of [16 / 9, 9 / 16, 21 / 9]) {
  const width = Math.min(400, 360 * aspect);
  geometry.coverMorphTo = { x: (440 - width) / 2, y: 42, width, height: width / aspect, radius: 0 };
  geometry.coverMorphMediaAspect = () => aspect;
  geometry.coverMorphAspectEqual = aspect === 16 / 9;
  for (const progress of [1, 0.7, joinProgress, 0.17, 0]) {
    geometry.coverMorphProgress = progress;
    const media = geometry.coverMorphTo;
    const cover = geometry.coverMorphReturnCoverRect(progress);
    const win = geometry.coverMorphReturnWindowRect();
    assert.ok(cover.x >= win.x - 1e-6 && cover.y >= win.y - 1e-6 &&
      cover.x + cover.width <= win.x + win.width + 1e-6 &&
      cover.y + cover.height <= win.y + win.height + 1e-6,
      '裁剪窗口必须始终包住返回封面，不能把画面顶部裁掉');
    const scale = geometry.morphPageScale();
    for (const [axis, dim, win, offset] of [
      ['x', 'width', geometry.morphWinX(), geometry.morphContentPosX()],
      ['y', 'height', geometry.morphWinY(), geometry.morphContentPosY()]
    ]) {
      const edge = win + offset + media[axis] * scale;
      assert.ok(edge <= cover[axis] + 1e-6 && edge + media[dim] * scale >= cover[axis] + cover[dim] - 1e-6,
        '交叉切换时真实视频必须覆盖封面，两端不能露出黑边或详情');
    }
  }
  let prevWindow = null;
  let prevCover = null;
  for (let step = 0; step <= 50; step++) {
    const progress = step / 50;
    geometry.coverMorphProgress = progress;
    const cover = geometry.coverMorphReturnCoverRect(progress);
    const win = geometry.coverMorphReturnWindowRect();
    if (prevWindow) {
      for (const key of ['x', 'y', 'width', 'height', 'radius']) {
        assert.ok(Math.abs(win[key] - prevWindow[key]) < 40,
          `返回窗口 ${key} 在相邻 2% 进度间不得跳变`);
        assert.ok(Math.abs(cover[key] - prevCover[key]) < 40,
          `返回封面 ${key} 在相邻 2% 进度间不得跳变`);
      }
    }
    prevWindow = win;
    prevCover = cover;
    assert.ok(cover.x >= win.x - 1e-6 && cover.y >= win.y - 1e-6 &&
      cover.x + cover.width <= win.x + win.width + 1e-6 &&
      cover.y + cover.height <= win.y + win.height + 1e-6,
      '任意返回进度下裁剪窗口都必须包住封面');
    assert.ok(win.x >= -1e-6 && win.y >= -1e-6 &&
      win.x + win.width <= 440 + 1e-6 && win.y + win.height <= 744 + 1e-6,
      '返回裁剪窗口不得超出播放页');
  }
  geometry.coverMorphProgress = 1;
  assert.deepEqual(geometry.coverMorphReturnWindowRect(), fullWindow);
  geometry.coverMorphProgress = (1 + joinProgress) / 2;
  assert.ok(geometry.coverMorphReturnWindowRect().height > geometry.coverMorphReturnCoverRect(0.5).height,
    '正常返回前段保留可见的播放页内容');
  for (const progress of [joinProgress, joinProgress / 2, 0]) {
    geometry.coverMorphProgress = progress;
    assert.deepEqual(geometry.coverMorphReturnWindowRect(), geometry.coverMorphReturnCoverRect(progress),
      '返回后段的窗口、封面四边和圆角须一致');
  }
  assert.deepEqual(geometry.coverMorphReturnWindowRect(), cardRect);
}
assert.match(returnBlock, /this\.startCoverMorphRotatedReturn\(\);/,
  '换方向返回必须走主路径而不是直接兜底');
assert.match(page, /elapsed >= HomeCardMorph\.ROTATED_RETURN_WAIT_MS[\s\S]{0,500}?rotated target unavailable/,
  '只有在等待新落点超时后才允许退化为推拉');
assert.match(page, /Math\.max\(HomeCardMorph\.ROTATED_RETURN_MIN_MS,[\s\S]{0,120}?Math\.min\(HomeCardMorph\.ROTATED_RETURN_MAX_MS,/,
  '换方向收缩必须先满足 250ms 下限');
assert.match(page, /this\.coverMorphReturnEarlyHide = true;[\s\S]{0,200}?hide shrink early/,
  '卡片滑出视口时必须提前隐藏退出窗口');

// ── 9) 画幅晚到：起飞前等待、飞行中补间、返回重算画幅 ───────────────────────
assert.match(page, /private readonly MORPH_ASPECT_WAIT_MS: number = 300;/,
  '首次进入缺少画幅时必须在卡片位等待真实 ar，不能先按 16:9 展开');
for (const [pgc, coverReady, expected] of [
  [true, true, 'start'], [false, true, 'wait'], [true, false, '']
]) {
  let action = '';
  tryStart.call({
    isPgc_: pgc, coverMorphActive: true, coverMorphCoverReady: coverReady, morphAspectReady: false,
    startCoverMorph() { action = 'start'; }, holdMorphForAspect() { action = 'wait'; }
  });
  assert.equal(action, expected, '海报就绪即可展开番剧，普通视频保留画幅等待');
}
const pgcEntry = page.slice(page.indexOf('const seasonIdParam ='), page.indexOf('const pgcInfo: PgcSeasonInfo | null = await'));
assert.match(pgcEntry, /if \(this\.isPgc_ && this\.coverMorphDirectFrame && this\.cw > 1 && this\.ch > 1\) \{\s*this\.pgcContentDeferred = !this\.da;\s*this\.tryStartCoverMorph\(\);/,
  '快照与播放区域就绪时，必须在等待分集请求前启动转场');
assert.match(page, /postFrameCallback\(new PlaybackViewportFrameCallback\(\(\) => \{\s*if \(this\.referenceAlive && !this\.coverMorphReturning\) this\.pgcContentDeferred = false;/,
  '展开后下一帧挂载播放器，快速返回后不可补建');
assert.match(page, /private applyMorphSafeAspect\([^)]*\): boolean \{[\s\S]{0,1200}?expectedFrameRateRange: \{ min: 60, max: 120, expected: 120 \}/,
  '飞行中收到迟到画幅必须用 120Hz 补间，不能一帧改 target');
assert.match(page, /if \(this\.applyMorphSafeAspect\(aspect, cid, true\)\) return;/,
  '详情画幅必须经过 morph 安全入口');
assert.match(page, /if \(this\.applyMorphSafeAspect\(aspect, this\.vi\.cid, false\)\) \{[\s\S]{0,140}?player\.videoScaleType = this\.getVideoScaleType\(\)/,
  '解码画幅必须经过 morph 安全入口并保留 feed 缩放类型');
assert.match(returnBlock, /this\.coverMorphAspectEqual = Math\.abs\(\s*\n\s*to\.width \/ Math\.max\(1, to\.height\) - this\.coverMorphMediaAspect\(\)\) < 0\.02;/,
  '返回必须按当前视频画幅重算 aspectEqual，不能沿用进入时的 16:9 快照');
assert.match(page, /if \(p <= 0\.0001\) \{\s*\n\s*return \{ x: from\.x, y: from\.y, width: from\.width, height: from\.height, radius: from\.radius \};/,
  '返回末帧封面矩形必须严格等于卡片矩形，不能留下 mediaAspect 的高裁切层');

assert.match(page, /this\.snapMorphToFullPage\(\);\s*this\.coverMorphRevealDone = true;\s*if \(this\.coverFramePending && !this\.err\) return;\s*this\.liveCover\?\.restore\(\);/,
  '4 秒只收口布局，首帧未到保留封面');
assert.match(page, /if \(source === 'native-render'\) this\.coverFrameRendered\(\);/, '播放时钟不能解除画面等待');
assert.match(page, /this\.coverFramePending && this\.coverMorphRevealDone && !this\.coverMorphReturning && !this\.err[\s\S]{0,300}?home-cover-loading/,
  '等待首帧时在已展开的封面中央显示加载圈');
const coverLoadingStart = page.indexOf('if (this.coverFramePending && this.coverMorphRevealDone');
const coverLoadingEnd = page.indexOf(".accessibilityText('视频加载中')", coverLoadingStart);
const coverLoading = page.slice(coverLoadingStart,
  coverLoadingEnd < 0 ? coverLoadingStart + 900 : coverLoadingEnd + 40);
assert.match(coverLoading, /LoadingProgress\(\)\.width\(28\)\.height\(28\)\.color\('#FFFFFF'\)/,
  '一镜到底加载圈必须与推拉进入的加载页同尺寸同色（纯白 28vp）');
assert.doesNotMatch(coverLoading, /backgroundColor|borderRadius|padding\(\d|\bText\(/,
  '一镜到底加载圈不得再加黑底、内边距或加载文案');

// ── 10) 进入段采用桌面 App「打开」模型：尺寸/中心双通道 + 宽高比形变 ──────────
assert.match(morph, /OPEN_DURATION: number = 300;/, '进入展开时长必须是桌面打开动画的 300ms');
assert.match(morph, /OPEN_SIZE_CURVE: BezierCurve = \{ x1: 0\.16, y1: 0\.39, x2: 0\.21, y2: 0\.98 \};/,
  '尺寸通道必须使用打开动画拟合的 ease-out');
assert.match(morph, /OPEN_CENTER_CURVE: BezierCurve = \{ x1: 0\.16, y1: 0\.11, x2: 0\.01, y2: 0\.90 \};/,
  '中心通道必须使用打开动画拟合的第二条 ease-out');
assert.match(page, /this\.coverMorphRevealCenter = 0;[\s\S]{0,200}?this\.coverMorphPosterOpacity = 0;/,
  '切换帧必须同时把尺寸/中心两个通道清零');
assert.match(page, /private coverMorphOpenAspectEase\(fw: number\): number \{[\s\S]*?0\.025 \/ 0\.743[\s\S]*?0\.718 \/ 0\.743/,
  '宽高比形变必须归一化桌面打开模型的 A_open，端点换成当前卡片/整页比例');

const aspectBody = page.match(/private coverMorphOpenAspectEase\(fw: number\): number \{([\s\S]*?)\n  \}/)[1];
const aspectEase = new Function('fw', aspectBody);
const enterSig = page.match(/private coverMorphEnterWindowRect\(([\s\S]*?)\): HomeCardMorphRect \{([\s\S]*?)\n  \}/);
assert.ok(enterSig, '缺少 coverMorphEnterWindowRect');
const enterWindow = new Function('size', 'center', enterSig[2]).bind({
  coverMorphSwitchRect: cardRect,
  morphPageW: 440,
  morphPageH: 744,
  coverMorphOpenAspectEase: aspectEase
});
const near = (a, b) => Math.abs(a - b) < 1e-6;
const startRect = enterWindow(0, 0);
assert.ok(near(startRect.x, cardRect.x) && near(startRect.y, cardRect.y), 'fw=u=0 必须严格等于切换帧卡片矩形');
assert.ok(near(startRect.width, cardRect.width) && near(startRect.height, cardRect.height),
  'fw=u=0 的宽高必须严格等于卡片宽高');
assert.ok(near(startRect.radius, cardRect.radius), 'fw=0 圆角必须等于卡片圆角');
const endRect = enterWindow(1, 1);
assert.ok(near(endRect.x, 0) && near(endRect.y, 0), 'fw=u=1 必须严格落到整页原点');
assert.ok(near(endRect.width, 440) && near(endRect.height, 744), 'fw=u=1 的宽高必须严格等于整页');
assert.ok(near(endRect.radius, 0), '整页圆角必须收到 0');
let prevW = 0;
let prevH = 0;
let prevCx = 1e9;
for (const f of [0, 0.1, 0.25, 0.5, 0.75, 0.9, 1]) {
  const r = enterWindow(f, f);
  const aspect = r.height / r.width;
  const expected = cardRect.height / cardRect.width +
    (744 / 440 - cardRect.height / cardRect.width) * aspectEase(f);
  assert.ok(near(aspect, expected), '窗口宽高比必须按 A(fw) 从卡片比例形变到整页比例');
  assert.ok(r.width >= prevW - 1e-6 && r.height >= prevH - 1e-6, '尺寸必须单调放大');
  const cx = r.x + r.width / 2;
  const cy = r.y + r.height / 2;
  assert.ok(cx <= prevCx + 1e-6, '中心 x 必须单调滑向屏幕中心');
  prevW = r.width;
  prevH = r.height;
  prevCx = cx;
  assert.ok(r.height <= 744 + 1e-6, '形变高度不得超过整页高度');
  assert.ok(cy >= 0 && cy <= 744, '中心 y 必须落在整页范围内');
}
const sizeOnly = enterWindow(0.5, 0);
const centerOnly = enterWindow(0, 0.5);
assert.ok(near(sizeOnly.width, 325) && near(sizeOnly.x + sizeOnly.width / 2, cardRect.x + cardRect.width / 2),
  '尺寸通道只改宽高，不移动中心');
const centerOnlyCx = centerOnly.x + centerOnly.width / 2;
assert.ok(near(centerOnly.width, cardRect.width) && centerOnlyCx > 220 + 1e-6 && centerOnlyCx < 329 - 1e-6,
  '中心通道只移动中心，不改变卡片起始尺寸');
const centerBody = page.match(/private coverMorphCenterFromWindow\(win: HomeCardMorphRect\): number \{([\s\S]*?)\n  \}/)[1];
const centerFromWindow = new Function('win', centerBody).bind({
  coverMorphSwitchRect: cardRect,
  morphPageW: 440,
  morphPageH: 744,
  coverMorphRevealCenter: 0.42
});
for (const u of [0, 0.25, 0.6, 1]) {
  const win = enterWindow(0.5, u);
  assert.ok(near(centerFromWindow(win), u),
    '进入中途返回必须能从实际窗口中心反推回中心通道 u');
}

// ── 11) 返回段采用桌面 App「关闭」模型：尺寸/中心双通道 + 宽高比形变 ──────────
assert.match(morph, /CLOSE_SIZE_CURVE: BezierCurve = \{ x1: 0\.45, y1: 0\.40, x2: 0\.59, y2: 0\.87 \};/,
  '返回尺寸通道必须使用桌面关闭动画拟合的曲线');
assert.match(morph, /CLOSE_CENTER_CURVE: BezierCurve = \{ x1: 0\.54, y1: 0\.00, x2: 0\.41, y2: 0\.58 \};/,
  '返回中心通道必须使用 ease-in 的俯冲曲线');
assert.equal(returnDuration, 300, '返回收缩时长必须与桌面关闭模型一致（300ms）');
assert.match(page, /private coverMorphCloseAspectEase\(fw: number\): number \{[\s\S]*?-0\.630 \/ 0\.659[\s\S]*?1\.289 \/ 0\.659/,
  '返回宽高比必须归一化 A_close，端点换成视频/卡片比例');
assert.match(page, /private coverMorphReturnWindowRect\(\): HomeCardMorphRect \{[\s\S]*?return this\.coverMorphContainRect\(blended, cover\);/,
  '返回裁剪窗口必须始终包住封面');

// 关闭模型的核心手感：前半段尺寸已缩大半，中心几乎不动；后半段才俯冲。
assert.ok(closeConstants.CLOSE_SIZE_CURVE && closeConstants.CLOSE_CENTER_CURVE, '关闭曲线常量必须可读');
const closeSize = geometry.coverMorphCloseSize;
const closeCenter = geometry.coverMorphCloseCenter;
assert.ok(closeSize(0.5) > 0.5, '返回前半段尺寸必须已经缩掉大半');
assert.ok(closeCenter(0.25) < 0.1 && closeCenter(0.75) > 0.7, '返回中心必须前段几乎不动、后段俯冲');
for (const q of [0, 0.25, 0.5, 0.75, 1]) {
  assert.ok(closeSize(q) >= 0 && closeSize(q) <= 1 && closeCenter(q) >= 0 && closeCenter(q) <= 1,
    '关闭曲线输出必须归一化在 0..1');
}

// 正常返回：p=1 严格等于视频画面，p=0 严格等于卡片；宽/中心分别跟两条曲线。
const returnMedia = { x: 24.5, y: 0, width: 391, height: 220, radius: 0 };
geometry.coverMorphTo = returnMedia;
geometry.coverMorphQuickReturn = false;
const atStart = geometry.coverMorphReturnCoverRect(1);
assert.ok(near(atStart.x, returnMedia.x) && near(atStart.y, returnMedia.y) &&
  near(atStart.width, returnMedia.width) && near(atStart.height, returnMedia.height),
  '返回起点必须严格等于视频画面');
const atEnd = geometry.coverMorphReturnCoverRect(0);
assert.ok(near(atEnd.x, cardRect.x) && near(atEnd.y, cardRect.y) &&
  near(atEnd.width, cardRect.width) && near(atEnd.height, cardRect.height) && near(atEnd.radius, cardRect.radius),
  '返回终点必须严格等于首页卡片');
for (const progress of [0.25, 0.5, 0.75]) {
  const q = 1 - progress;
  const cover = geometry.coverMorphReturnCoverRect(progress);
  const size = closeSize(q);
  const slide = closeCenter(q);
  assert.ok(near(cover.width, returnMedia.width + (cardRect.width - returnMedia.width) * size),
    '返回封面宽度必须只跟尺寸通道');
  const cx = cover.x + cover.width / 2;
  assert.ok(near(cx, returnMedia.x + returnMedia.width / 2 +
    (cardRect.x + cardRect.width / 2 - (returnMedia.x + returnMedia.width / 2)) * slide),
    '返回封面中心必须只跟中心通道');
}

// 中途返回：从当前封面矩形出发，而不是回到视频画面。
const quickCover = { x: 288, y: 292, width: 250, height: 140, radius: 4 };
geometry.coverMorphQuickReturn = true;
geometry.coverMorphQuickStartP = 0.6;
geometry.coverMorphQuickCoverRect = quickCover;
const quickStart = geometry.coverMorphReturnCoverRect(0.6);
assert.ok(near(quickStart.x, quickCover.x) && near(quickStart.y, quickCover.y) &&
  near(quickStart.width, quickCover.width) && near(quickStart.height, quickCover.height),
  '中途返回起点必须严格等于当前封面矩形');
const quickEnd = geometry.coverMorphReturnCoverRect(0);
assert.ok(near(quickEnd.x, cardRect.x) && near(quickEnd.width, cardRect.width),
  '中途返回终点必须严格等于卡片');
geometry.coverMorphQuickReturn = false;
console.log('PASS: cover morph transition (live home under non-zero page exits, no snapshot base).');
