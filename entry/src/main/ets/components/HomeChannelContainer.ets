/**
 * HomeChannelContainer.ets — 首页频道容器（挂在首页 Tab 下）
 *
 * 频道体系（对齐官方 B 站首页）：
 *   直播 | 推荐 | 热门 | 分区 | 番剧 | 影视
 *
 * - 原生 Swiper 承载全部 6 个频道，分区参与横滑
 * - 频道切换入口 = 右上角胶囊标题（Index 持有），此处不再渲染频道 Tab 条
 * - 与 Index 胶囊标题双向同步：胶囊选择频道 ↔ 容器滑动切换
 *   通过 AppStorage key `homeChannelIndex`（0-5）联动
 * - 顶部刷新路由：refreshHomeFlag → 转发到当前频道的刷新信号
 */
import { HOME_SEARCH_ROW_HEIGHT } from '../utils/HomeHeaderLayout';
import { HomePage } from '../pages/HomePage';
import { DiscoverPage } from '../pages/DiscoverPage';
import { LivePage } from '../pages/LivePage';
import { PgcChannelPage } from '../pages/PgcChannelPage';
import { RegionChannelPage } from '../pages/RegionChannelPage';
import { HOME_CHANNEL_CURVE, HOME_CHANNEL_DURATION } from '../utils/HomeChannelMotion';
import { FrameCallback } from '@ohos.arkui.UIContext';
import { IReusableInfo } from '@kit.ArkUI';
import { HomeRefreshReusePools } from '../utils/HomeRefreshReusePools';

const HIDDEN_RECOMMEND_CARD_LIMIT: number = 8;
const RECOMMEND_POOL_QUIET_MS: number = 1500;
const RECOMMEND_POOL_BATCH_SIZE: number = 3;
const RECOMMEND_POOL_BATCH_INTERVAL_MS: number = 80;
const RECOMMEND_POOL_IDLE_BUDGET_NS: number = 5_000_000;

class ChannelIdleFrame extends FrameCallback {
  private run: (timeLeftInNano: number) => void;

  constructor(run: (timeLeftInNano: number) => void) {
    super();
    this.run = run;
  }

  onIdle(timeLeftInNano: number): void {
    this.run(timeLeftInNano);
  }
}

/** 频道定义（供 Index 胶囊复用） */
export interface ChannelTabDef {
  index: number;
  name: string;
}

interface ChannelJump {
  from: number;
  to: number;
}

/** 首页频道顺序：0=分类 1=直播 2=首页 3=热门 4=番剧 5=影视 */
export const CHANNEL_TABS: ChannelTabDef[] = [
  { index: 1, name: '直播' },
  { index: 2, name: '推荐' },
  { index: 3, name: '热门' },
  { index: 0, name: '分区' },
  { index: 4, name: '番剧' },
  { index: 5, name: '影视' }
];

export function channelPagerIndex(channel: number): number {
  const index = CHANNEL_TABS.findIndex(item => item.index === channel);
  return index >= 0 ? index : 1;
}

export function channelAtPager(index: number): number {
  return CHANNEL_TABS[index]?.index ?? 2;
}

@Component({ freezeWhenInactive: true })
export struct HomeChannelContainer {
  /** 推荐频道 scroller（由 Index 传入，供 HdsNavigation.bindToScrollable） */
  externalScroller: Scroller = new Scroller();
  /** 热门频道 scroller */
  discoverScroller: Scroller = new Scroller();

  /** 当前频道索引，与 Index 胶囊标题双向同步（默认 2=推荐） */
  @StorageLink('homeChannelIndex') @Watch('onChannelIndexChange') channelIndex: number = 2;
  /** 标题展示进度独立于频道选择，拖动时不会反过来驱动内容跳页。 */
  @StorageLink('homeChannelPosition') channelPosition: number = 2;
  @StorageProp('isLandscape') @Watch('prepareChannelInsets') landscapeHeader: boolean = false;
  @StorageProp('homeBlurHeader') @Watch('prepareChannelInsets') homeBlurHeader: boolean = true;
  @StorageProp('homeSearchRowHeight') @Watch('prepareChannelInsets') searchRowHeight: number = HOME_SEARCH_ROW_HEIGHT;
  @State private compactInsetChannels: number = 0;

  private prepareChannelInsets(): void {
    if (this.homeBlurHeader) {
      this.compactInsetChannels = 0;
      return;
    }
    // Keep the current feed anchored. Offscreen feeds can align before a tap or drag reveals them.
    // 横屏不应用竖屏的滚动补偿，所有频道都可提前准备转回竖屏的偏移。
    const current = this.landscapeHeader ? 0 : 1 << this.activeChannel;
    const channels = (1 << CHANNEL_TABS.length) - 1;
    this.compactInsetChannels = (this.compactInsetChannels & current) |
      (this.searchRowHeight === 0 ? channels & ~current : 0);
  }

  private feedSearchHeight(channel: number): number {
    if (this.landscapeHeader) return HOME_SEARCH_ROW_HEIGHT;
    return (this.compactInsetChannels & (1 << channel)) !== 0 ? 0 : HOME_SEARCH_ROW_HEIGHT;
  }

  private pagerWidth: number = 0;
  @State private requestedChannels: number = 0;
  @State private settledChannels: number = 0;
  private syncingChannel: boolean = false;
  /** 顶部刷新信号：按当前频道路由 */
  @StorageLink('refreshHomeFlag') @Watch('onRefreshHomeFlag') refreshHomeFlag: number = 0;

  /**
   * ⭐ 「首页点击切换分类」开关（默认关闭）
   * - 关闭（默认）：允许左右横滑切频道（原有手感）
   * - 打开：禁用横滑，只能用顶部胶囊/分类按钮点击切频道
   */
  @StorageLink('homeFilterTapOnly') homeFilterTapOnly: boolean = false;

  private pagerController: SwiperController = new SwiperController();
  @State private jump: ChannelJump | undefined = undefined;
  @State activeChannel: number = 2;
  private channelInitDone: boolean = false;
  private artworkTransition: boolean = false;
  private artworkReleaseTimer: number = -1;
  private recommendReusePool?: IReusableInfo;
  private recommendReuseCapacity: number = 0;
  private recommendTrimTimer: number = -1;
  private recommendTrimRevision: number = 0;
  private channelTouching: boolean = false;
  private scrollingChannels: number = 0;
  private refreshingChannels: number = 0;
  private refreshReusePools: HomeRefreshReusePools = new HomeRefreshReusePools(
    () => this.getUIContext(), () => this.canTrimRefreshPools());
  @StorageProp('homeFeedActive') @Watch('onPoolActivityChange') poolHomeActive: boolean = false;
  @StorageProp('homeNavCovered') @Watch('onPoolActivityChange') poolNavCovered: boolean = false;

  private canTrimRefreshPools(): boolean {
    if (AppStorage.get<boolean>('appInBackground') || AppStorage.get<boolean>('homeNavigationTransitioning') ||
      this.refreshingChannels !== 0) return false;
    // Covered home cards are safe to retire once the foreground navigation has settled.
    if (AppStorage.get<boolean>('homeNavCovered') || AppStorage.get<boolean>('homeFeedActive') !== true) return true;
    return this.activeChannel === this.channelIndex && !this.artworkTransition && !this.channelTouching &&
      this.scrollingChannels === 0;
  }

  private onPoolActivityChange(): void {
    this.cancelRecommendPoolTrim();
    if (!this.poolHomeActive || this.poolNavCovered) this.scrollingChannels = 0;
    this.scheduleRecommendPoolTrim();
  }

  private setChannelReusePool(channel: number, pool?: IReusableInfo): void {
    this.cancelRecommendPoolTrim();
    this.refreshReusePools.register(channel, pool);
    if (!pool) {
      this.scrollingChannels &= ~(1 << channel);
      this.refreshingChannels &= ~(1 << channel);
    }
    this.scheduleRecommendPoolTrim();
  }

  private onCardRefreshState(channel: number, refreshing: boolean): void {
    if (refreshing) {
      this.refreshingChannels |= 1 << channel;
      this.cancelRecommendPoolTrim();
    } else {
      this.refreshingChannels &= ~(1 << channel);
      this.refreshReusePools.request(channel);
      this.scheduleRecommendPoolTrim();
    }
  }

  private onCardScrolling(channel: number, scrolling: boolean): void {
    if (scrolling) {
      this.scrollingChannels |= 1 << channel;
      this.cancelRecommendPoolTrim();
    } else {
      this.scrollingChannels &= ~(1 << channel);
      this.scheduleRecommendPoolTrim();
    }
  }

  private setRecommendReusePool(pool?: IReusableInfo): void {
    this.cancelRecommendPoolTrim();
    this.recommendReusePool = pool;
    this.recommendReuseCapacity = pool?.maxCount ?? 0;
    this.refreshReusePools.register(2, pool);
    if (!pool) {
      this.scrollingChannels &= ~(1 << 2);
      this.refreshingChannels &= ~(1 << 2);
    }
    this.scheduleRecommendPoolTrim();
  }

  private cancelRecommendPoolTrim(): void {
    this.refreshReusePools.interrupt();
    this.recommendTrimRevision++;
    if (this.recommendTrimTimer !== -1) {
      clearTimeout(this.recommendTrimTimer);
      this.recommendTrimTimer = -1;
    }
  }

  private canTrimRecommendPool(): boolean {
    return this.activeChannel !== 2 && this.activeChannel === this.channelIndex &&
      this.scrollingChannels === 0 && this.refreshingChannels === 0 && !this.refreshReusePools.hasPending(2) &&
      !this.artworkTransition && !this.channelTouching && AppStorage.get<boolean>('homeFeedActive') === true &&
      !AppStorage.get<boolean>('homeNavCovered') &&
      !AppStorage.get<boolean>('homeNavigationTransitioning') && !AppStorage.get<boolean>('appInBackground') &&
      (this.recommendReusePool?.maxCount ?? 0) > HIDDEN_RECOMMEND_CARD_LIMIT;
  }

  private scheduleRecommendPoolTrim(): void {
    this.refreshReusePools.schedule();
    if (this.recommendTrimTimer !== -1 || !this.canTrimRecommendPool()) return;
    this.queueRecommendPoolTrim(++this.recommendTrimRevision, RECOMMEND_POOL_QUIET_MS);
  }

  private queueRecommendPoolTrim(revision: number, delay: number): void {
    this.recommendTrimTimer = setTimeout(() => {
      this.recommendTrimTimer = -1;
      if (!this.canTrimRecommendPool()) return;
      this.getUIContext().postFrameCallback(new ChannelIdleFrame((timeLeftInNano: number) => {
        if (revision !== this.recommendTrimRevision || !this.canTrimRecommendPool()) return;
        const pool = this.recommendReusePool!;
        if (pool.count <= HIDDEN_RECOMMEND_CARD_LIMIT) return;
        if (timeLeftInNano >= RECOMMEND_POOL_IDLE_BUDGET_NS) {
          // 缩池会同步销毁组件。分批处理离屏节点，避免阻塞下一帧。
          pool.maxCount = Math.max(HIDDEN_RECOMMEND_CARD_LIMIT, pool.count - RECOMMEND_POOL_BATCH_SIZE);
        }
        if (pool.count > HIDDEN_RECOMMEND_CARD_LIMIT && this.canTrimRecommendPool()) {
          this.queueRecommendPoolTrim(revision, RECOMMEND_POOL_BATCH_INTERVAL_MS);
        }
      }));
    }, delay);
  }

  private onChannelTouch(event: TouchEvent): void {
    if (event.type === TouchType.Down || event.type === TouchType.Move) {
      if (!this.channelTouching) this.cancelRecommendPoolTrim();
      this.channelTouching = true;
    } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
      this.channelTouching = false;
      this.scheduleRecommendPoolTrim();
    }
  }

  private cancelArtworkRelease(): void {
    if (this.artworkReleaseTimer !== -1) {
      clearTimeout(this.artworkReleaseTimer);
      this.artworkReleaseTimer = -1;
    }
  }

  aboutToDisappear(): void {
    AppStorage.setOrCreate('homeChannelTitleAnimating', false);
    this.cancelArtworkRelease();
    this.cancelRecommendPoolTrim();
    this.refreshReusePools.dispose();
  }

  private showArtwork(from: number, to: number = from): void {
    const pool = this.recommendReusePool;
    if ((from === 2 || to === 2) && pool && pool.maxCount !== this.recommendReuseCapacity) {
      pool.maxCount = this.recommendReuseCapacity;
    }
    const mask = (1 << from) | (1 << to);
    // Keep the feed and its reading position after the first selection or drag preview.
    if ((this.requestedChannels & mask) !== mask) this.requestedChannels |= mask;
    // 连续横拖的相邻页通常不变，只有可见频道集合变化时才通知封面。
    if (AppStorage.get('homeArtworkMask') !== mask) {
      AppStorage.setOrCreate('homeArtworkMask', mask);
    }
  }

  private channelRequested(channel: number): boolean {
    return (this.requestedChannels & (1 << channel)) !== 0;
  }

  private channelHasSettled(channel: number): boolean {
    return (this.settledChannels & (1 << channel)) !== 0;
  }

  private markChannelSettled(channel: number): void {
    if (!this.channelHasSettled(channel)) this.settledChannels |= 1 << channel;
  }

  private slotVisibility(index: number): Visibility {
    const jump = this.jump;
    return jump && index > Math.min(jump.from, jump.to) && index < Math.max(jump.from, jump.to)
      ? Visibility.None : Visibility.Visible;
  }

  private finishChannelJump(): void {
    const jump = this.jump;
    if (!jump) return;
    this.pagerController.finishAnimation();
    this.jump = undefined;
    this.pagerController.changeIndex(jump.to, false);
  }

  aboutToAppear() {
    // 从 AppStorage 恢复上次频道（胶囊可能已在其它入口设置）；默认 2=推荐
    const saved: number = AppStorage.get<number>('homeChannelIndex') ?? 2;
    this.activeChannel = saved >= 0 && saved < CHANNEL_TABS.length ? saved : 2;
    this.channelPosition = channelPagerIndex(this.activeChannel) + 1;
    this.compactInsetChannels = this.searchRowHeight === 0 ? (1 << CHANNEL_TABS.length) - 1 : 0;
    this.showArtwork(this.activeChannel);
    this.markChannelSettled(this.activeChannel);
    this.channelInitDone = true;
  }

  /** 点击标题只发出切页指令，标题位置由分页进度更新。 */
  private onChannelIndexChange(): void {
    if (!this.channelInitDone || this.syncingChannel) return;
    const target = this.channelIndex;
    if (target < 0 || target >= CHANNEL_TABS.length) return;
    this.cancelRecommendPoolTrim();
    this.cancelArtworkRelease();
    this.showArtwork(this.activeChannel, target);
    const from = channelPagerIndex(this.activeChannel);
    const to = channelPagerIndex(target);
    this.jump = Math.abs(to - from) > 1 ? { from, to } : undefined;
    this.pagerController.changeIndex(to, true);
    if (target === this.activeChannel) this.channelPosition = channelPagerIndex(target) + 1;
  }

  /** 顶部刷新：路由到当前频道的刷新信号 */
  private onRefreshHomeFlag(): void {
    if (this.channelIndex === 0) return;
    // 推荐/番剧/影视/分类都监听 refreshHomeFlag，无需转发；
    // 热门/直播各有独立信号，需转发
    if (this.activeChannel === 3) {
      const flag = AppStorage.get<number>('refreshDiscoverFlag') ?? 0;
      AppStorage.set('refreshDiscoverFlag', flag + 1);
    } else if (this.activeChannel === 1) {
      const flag = AppStorage.get<number>('refreshLiveFlag') ?? 0;
      AppStorage.set('refreshLiveFlag', flag + 1);
    }
  }

  /** 完成、回弹或中断时，以实际内容页校准频道和标题。 */
  private onTabsChange(index: number): void {
    const changed = this.activeChannel !== index;
    this.activeChannel = index;
    this.scrollingChannels &= 1 << index;
    this.markChannelSettled(index);
    if (!this.artworkTransition) this.showArtwork(index);
    this.channelPosition = channelPagerIndex(index) + 1;
    if (this.channelIndex !== index) {
      this.syncingChannel = true;
      AppStorage.set('homeChannelIndex', index);
      this.syncingChannel = false;
    }
    if (changed && index !== 1) {
      const signal: number = (AppStorage.get('livePanelCollapseSignal') as number) || 0;
      AppStorage.set('livePanelCollapseSignal', signal + 1);
    }
    this.scheduleRecommendPoolTrim();
  }

  private onTabsGestureSwipe(index: number, event: SwiperAnimationEvent): void {
    if (this.pagerWidth <= 0) return;
    if (this.artworkTransition) AppStorage.setOrCreate('homeChannelTitleAnimating', false);
    this.cancelRecommendPoolTrim();
    const neighbor = index - Math.sign(event.currentOffset);
    if (neighbor >= 0 && neighbor < CHANNEL_TABS.length) {
      this.showArtwork(channelAtPager(index), channelAtPager(neighbor));
    }
    this.channelPosition = Math.max(1, Math.min(CHANNEL_TABS.length, index + 1 - event.currentOffset / this.pagerWidth));
  }

  private onTabsAnimationStart(fromIndex: number, toIndex: number): void {
    this.artworkTransition = true;
    this.cancelRecommendPoolTrim();
    this.cancelArtworkRelease();
    const destination = channelAtPager(toIndex - 1);
    this.showArtwork(channelAtPager(fromIndex), destination);
    // At the tail of the native curve the old page has almost left the viewport.
    // Drop its images while the outgoing subtree can still process a render update.
    this.artworkReleaseTimer = setTimeout(() => {
      this.artworkReleaseTimer = -1;
      this.showArtwork(destination);
    }, HOME_CHANNEL_DURATION - 48);
    // Animate the header properties locally. animateTo here also flushes pending feed updates inside the Swiper callback.
    AppStorage.setOrCreate('homeChannelTitleAnimating', true);
    this.channelPosition = toIndex;
  }

  build() {
    Stack() {
      Swiper(this.pagerController) {
        Stack() {
          if (this.channelRequested(1)) {
            LivePage({ feedSearchHeight: this.feedSearchHeight(1),
              onCardRefreshState: (refreshing: boolean) => this.onCardRefreshState(1, refreshing),
              onCardScrolling: (scrolling: boolean) => this.onCardScrolling(1, scrolling) })
          }
        }.width('100%').height('100%').visibility(this.slotVisibility(0))
        Stack() {
          if (this.channelRequested(2)) {
            HomePage({ feedSearchHeight: this.feedSearchHeight(2), externalScroller: this.externalScroller,
              onCardReusePool: (pool?: IReusableInfo) => this.setRecommendReusePool(pool),
              onCardRefreshState: (refreshing: boolean) => this.onCardRefreshState(2, refreshing),
              onCardScrolling: (scrolling: boolean) => this.onCardScrolling(2, scrolling) })
          }
        }.width('100%').height('100%').visibility(this.slotVisibility(1))
        Stack() {
          if (this.channelRequested(3)) {
            DiscoverPage({ feedSearchHeight: this.feedSearchHeight(3), externalScroller: this.discoverScroller, prepareOffscreenRows: this.channelHasSettled(3),
              onCardRefreshState: (refreshing: boolean) => this.onCardRefreshState(3, refreshing),
              onCardScrolling: (scrolling: boolean) => this.onCardScrolling(3, scrolling) })
          }
        }.width('100%').height('100%').visibility(this.slotVisibility(2))
        Stack() {
          if (this.channelRequested(0)) {
            RegionChannelPage({ feedSearchHeight: this.feedSearchHeight(0), prepareOffscreenRows: this.channelHasSettled(0),
              onCardRefreshState: (refreshing: boolean) => this.onCardRefreshState(0, refreshing),
              onCardScrolling: (scrolling: boolean) => this.onCardScrolling(0, scrolling) })
          }
        }.width('100%').height('100%').visibility(this.slotVisibility(3))
        Stack() {
          if (this.channelRequested(4)) {
            PgcChannelPage({ feedSearchHeight: this.feedSearchHeight(4), seasonType: 1, channelIndex: 4, prepareOffscreenRows: this.channelHasSettled(4),
              onCardRefreshState: (refreshing: boolean) => this.onCardRefreshState(4, refreshing),
              onCardScrolling: (scrolling: boolean) => this.onCardScrolling(4, scrolling),
              onCardReusePool: (pool?: IReusableInfo) => this.setChannelReusePool(4, pool) })
          }
        }.width('100%').height('100%').visibility(this.slotVisibility(4))
        Stack() {
          if (this.channelRequested(5)) {
            PgcChannelPage({ feedSearchHeight: this.feedSearchHeight(5), seasonType: 2, channelIndex: 5, prepareOffscreenRows: this.channelHasSettled(5),
              onCardRefreshState: (refreshing: boolean) => this.onCardRefreshState(5, refreshing),
              onCardScrolling: (scrolling: boolean) => this.onCardScrolling(5, scrolling),
              onCardReusePool: (pool?: IReusableInfo) => this.setChannelReusePool(5, pool) })
          }
        }.width('100%').height('100%').visibility(this.slotVisibility(5))
      }
      .index(channelPagerIndex(this.activeChannel))
      .indicator(false)
      .loop(false)
      // 全宽页按实际宽度排列。远跳期间，中间频道保留组件树，只退出布局。
      .displayCount('auto')
      .vertical(false)
      // ⚠️ 「首页点击切换分类」开关（默认关闭）：
      //    关闭（默认）= 允许左右横滑切频道（原手感）；
      //    打开 = 禁用横滑，只能点顶部胶囊/分类按钮切频道
      .disableSwipe(this.homeFilterTapOnly)
      .duration(HOME_CHANNEL_DURATION)
      .curve(HOME_CHANNEL_CURVE)
      // 各频道自己预留状态栏空间。
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
      .onAreaChange((_oldArea: Area, newArea: Area) => {
        this.pagerWidth = Number(newArea.width);
      })
      .onGestureSwipe((index: number, event: SwiperAnimationEvent) => this.onTabsGestureSwipe(index, event))
      .onAnimationStart((fromIndex: number, toIndex: number) => this.onTabsAnimationStart(fromIndex, toIndex + 1))
      .onAnimationEnd((index: number) => {
        AppStorage.setOrCreate('homeChannelTitleAnimating', false);
        this.cancelArtworkRelease();
        this.jump = undefined;
        this.artworkTransition = false;
        this.onTabsChange(channelAtPager(index));
        this.prepareChannelInsets();
      })
      .onChange((index: number) => this.onTabsChange(channelAtPager(index)))
      .width('100%')
      .height('100%')
    }
    .width('100%')
    .height('100%')
    .onTouchIntercept((event: TouchEvent) => {
      // 在原生手势命中前恢复六页顺序，第一笔反向拖动就能接管相邻频道。
      if (event.type === TouchType.Down) this.finishChannelJump();
      return HitTestMode.Default;
    })
    .onTouch((event: TouchEvent) => this.onChannelTouch(event))
  }
}
