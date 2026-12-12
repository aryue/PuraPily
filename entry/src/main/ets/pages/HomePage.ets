import { alignHomeFeedStart } from '../utils/HomeFeedStart';
import { recommendCoverRatio, recommendCoverUrl, recommendWaterfallTop } from '../utils/RecommendLayout';
import { prepareRecommendWaterfall } from '../services/RecommendWaterfall';
import { scrollHomeFeedToTop } from '../utils/HomeScrollOffset';
import { readHomeCoverRect } from '../services/HomeCardMorphSource';
import { HomeEntranceRows } from '../utils/HomeEntranceRows';
import { CoverFlight } from '../components/HomeCoverNode';
import { AppNavigation } from '../services/AppNavigation';
import { HomeInitialLoading } from '../components/HomeInitialLoading';
import { GlassMaterial } from '../utils/GlassMaterial';
import { PageSurface } from '../components/PageSurface';
import { pageBackgroundColor } from '../utils/SurfaceColors';
import { homeHeaderContentHeight, HOME_SEARCH_ROW_HEIGHT, homeHeaderTopInset } from '../utils/HomeHeaderLayout';
import { VideoCardMenu } from '../services/VideoCardMenu';
import { VideoCardFeedback } from '../services/VideoCardFeedback';
import { HomeFeedBarScrollTracker } from '../utils/HomeFeedBarScrollTracker';
import { FrameCallback } from '@ohos.arkui.UIContext';
import { HomeRefreshIndicator } from '../components/HomeRefreshIndicator';
import { common } from '@kit.AbilityKit';
import { logInfo, logWarn, logError, errMsg } from '../utils/Logger';
import { window, curves, mediaquery, display, LazyColumnLayout, LazyColumnLayoutAttribute,
  LazyVWaterFlowLayout, LazyVWaterFlowLayoutAttribute, LengthMetrics, UIUtils, IReusableInfo } from '@kit.ArkUI';
import { hdsMaterial } from '@kit.UIDesignKit';
import { getRecommendVideos, blacklistUploader, prefetchVideoPlayback } from '../api/BilibiliApi';
import { getRecommendVideosOptimized } from '../api/RecommendApiOptimized';
import { PlaybackListPrefetch } from '../services/PlaybackListPrefetch';
import { RecommendItem } from '../model/RecommendItem';
import { FirstScreenDataSource } from '../model/FirstScreenDataSource';
import { preferences } from '@kit.ArkData';
import { deviceInfo } from '@kit.BasicServicesKit';
import { VibrateUtils } from '../utils/VibrateUtils';
import { WatchHistoryHelper } from '../model/WatchHistoryHelper';
import { sendDislikeFeedback, sendDislikeUpFeedback } from '../api/FeedbackService';
import { UserBehaviorService } from '../services/UserBehaviorService';  // ⭐ 用于本地屏蔽过滤
import { RecommendCardEntrance } from '../components/RecommendCardEntrance';
import { VideoCardComponent } from '../components/VideoCardComponent';
import { HomeCardMorph, HomeCardMorphRect, HomeCardTargetCheck } from '../services/HomeCardMorph';
import { resizeImageUrl } from '../utils/ImageUrl';
import { formatPlayCountText, getPlayCountDisplayColor } from '../utils/PlayCountStyle';
import { HdsMiniBarButton } from '../components/infra/HdsMiniBarButton';
import { image } from '@kit.ImageKit';
import { PlaybackViewportFrameCallback } from '../utils/PlaybackViewportFrameCallback';

// ⭐ 已看视频缓存接口（带时间戳，支持7天有效期）
interface WatchedVideoCache {
  id: string;
  timestamp: number;  // 看到的时间
}

class HomeLayoutFrameCallback extends FrameCallback {
  onFrame(_frameTimeInNano: number): void {}
  onIdle(_timeLeftInNano: number): void {}
}

// ⭐ 封面图片并发解码跟踪（限制同时解码数量，避免 JPEG HW 解码器过载）
let gActiveImageDecodes: number = 0;
const gMaxConcurrentDecodes: number = 5;

function acquireDecodeSlot(): boolean {
  if (gActiveImageDecodes < gMaxConcurrentDecodes) {
    gActiveImageDecodes++;
    logInfo(`[图片解码] 获取解码槽: ${gActiveImageDecodes}/${gMaxConcurrentDecodes}`);
    return true;
  }
  return false;
}

// TODO(解码槽只增不减: releaseDecodeSlot 当前无调用方，gActiveImageDecodes 只增不减可能耗尽解码槽，需找到图片解码完成后的释放点)
function releaseDecodeSlot(): void {
  gActiveImageDecodes = Math.max(0, gActiveImageDecodes - 1);
  logInfo(`[图片解码] 释放解码槽: ${gActiveImageDecodes}/${gMaxConcurrentDecodes}`);
}

class VideoDataSource extends FirstScreenDataSource<RecommendItem> {
  addItems(newItems: RecommendItem[]): void {
    const items = this.getRawItems();
    this.setRawItems(items.concat(newItems));
    this.notifyDataAdd(items.length, newItems.length);
  }

  notifyDataAdd(index: number, count: number = 1): void {
    this.listeners.forEach(listener => listener.onDatasetChange([
      { type: DataOperationType.ADD, index: index, count: count }
    ]));
  }

  notifyDataReload(): void {
    this.listeners.forEach(listener => listener.onDatasetChange([{ type: DataOperationType.RELOAD }]));
  }
}

@Component({ freezeWhenInactive: true, reusePool: 'perInstance', poolAccepts: [VideoCardComponent] })
export struct HomePage {
  onCardReusePool?: (info?: IReusableInfo) => void;
  onCardRefreshState?: (refreshing: boolean) => void;
  onCardScrolling?: (scrolling: boolean) => void;
  @StorageLink('pageWallpaperEnabled') pageWallpaperEnabled: boolean = false;
  // ★ 由父组件传入，供 Scroll 组件和 HdsNavigation.bindToScrollable 使用
  externalScroller?: Scroller = undefined;
  @StorageProp('otherCardGlassEnabled') otherCardGlassEnabled: boolean = true;
  @StorageLink('isDarkMode') isDarkMode: boolean = false;
  @StorageLink('navIndicatorHeight') navIndicatorHeight: number = 0;
  @StorageLink('floatingBottomBar') floatingBottomBar: boolean = true;
  @StorageLink('refreshHomeFlag') @Watch('onRefreshFlagChange') refreshFlag: number = 0;
  @StorageProp('reselectHomeChannel2') @Watch('onReselectHome') reselectHomeFlag: number = 0;
  @StorageLink('hideStatusBar') hideStatusBar: boolean = false;
  @StorageLink('pageShowCounter') @Watch('onPageShowReset') pageShowCounter: number = 0;
  @StorageLink('homeTabLeaving') @Watch('onHomeTabLeaving') homeTabLeaving: number = 0;
  @StorageLink('homeScrollOffset') homeScrollOffset: number = 0;
  @StorageLink('customThemeColor') customThemeColor: string = '#007DFF';
  @StorageLink('showRefreshSeparator') showRefreshSeparator: boolean = true;
  @StorageLink('showHomeCarouselPortrait') showHomeCarouselPortrait: boolean = true;
  @StorageLink('showHomeCarouselLandscape') showHomeCarouselLandscape: boolean = true;
  @StorageLink('showCarouselBgPortrait') showCarouselBgPortrait: boolean = true;
  @StorageLink('showCarouselBgLandscape') showCarouselBgLandscape: boolean = true;
  // ⭐ 轮播背景圆角（0-40vp，默认 30）：仅作用于背景层顶部两角（bottomLeft/bottomRight 恒为 0）
  @StorageLink('carouselBgRadius') carouselBgRadius: number = 30;
  // ⭐ 轮播图标题胶囊自定义：字体大小/粗细/胶囊宽高（宽为百分比 20-100，默认 85）
  @StorageLink('carouselTitleFontSize') carouselTitleFontSize: number = 15;
  @StorageLink('carouselTitleFontWeight') carouselTitleFontWeight: string = 'medium';
  @StorageLink('carouselTitleCapsuleWidth') carouselTitleCapsuleWidth: number = 85;
  @StorageLink('carouselTitleCapsuleHeight') carouselTitleCapsuleHeight: number = 36;
  @StorageLink('carouselTitleLetterSpacing') carouselTitleLetterSpacing: number = 1;
  @StorageLink('cardTransparentStyle') cardTransparentStyle: boolean = false;
  @StorageLink('cardBorderFollowTheme') cardBorderFollowTheme: boolean = false;
  @StorageLink('cardBorderOpacity') cardBorderOpacity: number = 40;
  @StorageLink('cardBorderFollowPlayCount') cardBorderFollowPlayCount: boolean = false;
  @StorageLink('cardBgOpacity') cardBgOpacity: number = 30;
  @StorageLink('cardBorderWidth') cardBorderWidth: number = 1.5;
  @StorageLink('cardCustomColor') cardCustomColor: string = '';
  @StorageLink('cardCapsuleFollowTheme') cardCapsuleFollowTheme: boolean = false;
  @StorageLink('cardCapsuleShow') cardCapsuleShow: boolean = true;
  @StorageLink('cardCapsuleSize') cardCapsuleSize: number = 12;
  @StorageLink('cardCapsuleRadius') cardCapsuleRadius: number = 7;
  @StorageLink('cardCapsuleColor') cardCapsuleColor: string = '';
  @StorageLink('cardPlayCountShow') cardPlayCountShow: boolean = true;
  @StorageLink('cardPlayCountUnit') cardPlayCountUnit: string = 'wanYi';
  @StorageLink('cardPlayCountSize') cardPlayCountSize: number = 12;
  @StorageLink('cardPlayCountColorMode') cardPlayCountColorMode: string = 'level';
@StorageLink('cardPlayCountIcon') cardPlayCountIcon: boolean = true;
  @StorageLink('cardPlayCountColor') cardPlayCountColor: string = '';
  @StorageLink('cardListBorderRadius') cardListBorderRadius: number = 12;
  @StorageLink('cardListMargin') cardListMargin: number = 12;
  @StorageLink('da') da: boolean = false;

  @State dataSource: VideoDataSource = new VideoDataSource();
  @State banners: RecommendItem[] = [];
  @State carouselVisible: boolean = false;
  @State dotsOpacity: number = 0;
  @State currentSwiperIndex: number = 0;
  @State animatedSwiperIndex: number = 0;
  @State lastCoverUrl: string = '';
  @State bgCoverUrl: string = '';
  @State bgFade: number = 0;
  private feedLaidOut: boolean = false;

  private pendingFeedStart: boolean = false;

  private onFeedLoaded(): void {
    if (!this.isLoading && this.pendingFeedStart) {
      this.getUIContext().postFrameCallback(new PlaybackViewportFrameCallback(() => {
        if (this.pendingFeedStart) this.alignFeedStart();
      }));
    }
  }

  private alignFeedStart(): void {
    this.feedStartAttempts = 0;
    this.applyFeedStart();
  }

  private feedStartAttempts: number = 0;

  private applyFeedStart(): void {
    const scroller = this.externalScroller;
    if (!scroller || !this.feedLaidOut) return;
    this.pendingFeedStart = this.isLoading;
    if (this.pendingFeedStart) return;
    const settled = alignHomeFeedStart(scroller, this.feedSearchHeight);
    if (!settled && ++this.feedStartAttempts < 24) {
      this.pendingFeedStart = true;
      this.getUIContext().postFrameCallback(new PlaybackViewportFrameCallback(() => {
        if (this.pendingFeedStart) this.applyFeedStart();
      }));
    }
  }

  @Prop @Watch('alignFeedStart') feedSearchHeight: number = HOME_SEARCH_ROW_HEIGHT;
  @StorageLink('statusBarHeight') statusBarHeight: number = 0;
  @State carouselHeight: number = 338;
  @State carouselMargin: number = 60;
  @State carouselParallaxY: number = 0;
  @State carouselTitleOpacity: number = 1;
  /**
   * ⭐ 网点装饰层的「滚动淡出」系数（与 carouselTitleOpacity 同一条曲线）。
   * ⚠️ 必须与 dotsOpacity **相乘**使用，不能直接写 dotsOpacity：
   *    dotsOpacity 有 11 个写入方（触摸 400ms / onAnimationStart 600ms / onChange 800ms /
   *    数据加载与可见性切换等），滚动若直接覆盖它，轮播自身的流程会把它抢回 1 ——
   *    表现为"已经滚下去了网点却又冒出来"（autoPlay 自动翻页时尤其明显）。
   *    两个来源相乘即互不干扰：滚动只管这一层淡出，触摸/翻页管那一层。
   */
  @State carouselDotsFade: number = 1;
  @State carouselTitleWidth: number = 200;
  @State landscapeCarouselWidth: number = 0;
  @State landscapeCarouselCols: number = 1;
  @State landscapeCarouselMargin: number = 50;
  @StorageLink('landscapeCarouselCols') landscapeCarouselColsPref: number = 1;
  @State landscapeCarouselVisible: boolean = false;
  @State @Watch('onFeedLoaded') isLoading: boolean = true;
  @State isLoadingMore: boolean = false;
  @State private showPaginationFooter: boolean = false;
  @State private paginationNeedsRetry: boolean = false;
  private recommendationGeneration: number = 0;
  @State isRefreshing: boolean = false;
  @State pageNum: number = 1;
  @State refreshIdx: number = 1;  // 刷新索引，每次刷新递增
  @State columnCount: number = 2;
  @StorageProp('recommendLayout') @Watch('onRecommendLayoutChange') recommendLayout: string = 'grid';
  @StorageLink('cardFeedbackRevision') @Watch('onCardFeedbackChange') feedbackRevision: number = 0;

  private onCardFeedbackChange(): void {
    const items = this.dataSource.getRawItems();
    const remaining = items.filter(item => !VideoCardFeedback.isDismissed(item.id, item.ownerMid));
    if (remaining.length !== items.length) {
      this.dataSource.reloadItems(remaining);
      this.playbackVisibleIndexes.clear();
      this.playbackListStart = 0;
      this.schedulePlaybackListPrefetch();
    }
    const dismissed = AppStorage.get<Set<string>>('cardFeedbackDismissedVideos');
    if (dismissed && dismissed.size > 0) {
      dismissed.forEach(id => this.watchedVideoIds.set(id, Date.now()));
      this.seenVideosDirty = true;
      void this.saveSeenVideos();
    }
  }
  @State private viewportWidth: number = 360;
  private viewportHeight: number = 0;
  private homeLayoutRevision: number = 0;
  private columnPreferences?: preferences.Preferences;
  private columnRequestRevision: number = 0;
  private homeLayoutPending: boolean = false;
  private homeAnchorNeedsUpdate: boolean = false;
  private homeUserScrollActive: boolean = false;
  private homeLayoutCallbacks: Set<() => void> = new Set();
  private homeAnchorIndex: number = -1;
  private homeAnchorTop: number = 0;
  private homeCardDetailHeight: number = 0;
  private homeAnchorViewportWidth: number = 0;
  private homeAnchorColumns: number = 0;
  private homeAnchorLayout: string = 'grid';
  private homeAnchorScrollOffset: number = 0;
  private homeSettleTimer: number = -1;
  @State waterFlowKey: number = 0;  // 记录列布局更新
  @State isLandscape: boolean = false;
  @State bottomPadding: number = 0;
  @State sidePadding: number = 12;
  @State manualLoading: boolean = false;

  // ⭐ 底部弹窗相关状态

  // ⭐ 已看视频 ID 集合（用于去重）- 使用Map存储时间戳，支持7天有效期
  private watchedVideoIds: Map<string, number> = new Map();  // id -> timestamp
  // 最多持久化 5 万条轻量去重记录；有效期仍为 7 天
  private readonly MAX_WATCHED_CACHE: number = 50000;
  // 7天有效期（毫秒）
  private readonly WATCHED_EXPIRE_TIME: number = 7 * 24 * 60 * 60 * 1000;
  // 防抖保存时间（5秒，比原3秒更长以减少写入频次）
  private readonly SAVE_DEBOUNCE_TIME: number = 5000;
  // 防抖保存定时器
  private pendingSaveTimer: number = -1;
  // ⭐ 脏标记：有新增已看视频但尚未持久化
  private seenVideosDirty: boolean = false;
  // ⭐ 滑过的视频ID（持久化存储的key）
  private readonly SEEN_VIDEOS_KEY: string = 'seen_video_ids_v2';  // v2版本，带时间戳

  // ⭐ "上次看到这里"重新实现：刷新时保留旧视频
  private readonly REFRESH_SEPARATOR_ID: string = '__refresh_separator__';

  /**
   * ⭐ 从本地存储加载观看历史和滑过的视频用于去重
   * 这是解决"昨天看过的视频今天又出现"的关键！
   * 同时会清理过期的缓存条目，避免存储膨胀
   */
  private async loadWatchHistoryForDedup(): Promise<void> {
    try {
      const now = Date.now();
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;

      // 1. 加载持久化存储的已看视频ID（带时间戳）
      const pref = await preferences.getPreferences(context, 'my_app_settings');
      
      const cachedStr = await pref.get(this.SEEN_VIDEOS_KEY, '') as string;

      if (cachedStr) {
        try {
          const cached: WatchedVideoCache[] = JSON.parse(cachedStr) as WatchedVideoCache[];
          let expiredCount = 0;

          for (const item of cached) {
            // 检查是否在7天有效期内
            if (now - item.timestamp < this.WATCHED_EXPIRE_TIME) {
              this.watchedVideoIds.set(item.id, item.timestamp);
            } else {
              expiredCount++;
            }
          }

          logInfo(`[去重] 从缓存加载 ${cached.length} 条，过期 ${expiredCount} 条，有效 ${this.watchedVideoIds.size} 条`);
          
          // ⭐ 如果有过期条目，主动清理存储，避免下次还要处理
          if (expiredCount > 0) {
            const validItems: WatchedVideoCache[] = [];
            this.watchedVideoIds.forEach((timestamp, id) => {
              validItems.push({ id, timestamp });
            });
            await pref.put(this.SEEN_VIDEOS_KEY, JSON.stringify(validItems));
            await pref.flush();
            logInfo(`[去重] 已清理 ${expiredCount} 条过期缓存`);
          }
        } catch (e) {
          logWarn(`[去重] 解析缓存失败: ${e}`);
        }
      }

      // 2. 加载观看历史（点进去看的）- 只加载最近100条
      await WatchHistoryHelper.getInstance().init(context);
      const history = await WatchHistoryHelper.getInstance().queryAllHistory(100);

      if (history && history.length > 0) {
        for (const item of history) {
          if (item.bvid && !this.watchedVideoIds.has(item.bvid)) {
            this.watchedVideoIds.set(item.bvid, now);  // 使用当前时间作为时间戳
          }
        }
        logInfo(`[去重] 从观看历史加载 ${history.length} 条`);
      }

      logInfo(`[去重] 总计 ${this.watchedVideoIds.size} 条去重记录（7天有效）`);
    } catch (err) {
      const errorMsg = err instanceof Error ? err.message : String(err);
      logError(`[去重] 加载历史失败: ${errorMsg}`);
    }
  }

  /**
   * ⭐ 保存已看视频ID到持久化存储（带时间戳）
   */
  private async saveSeenVideos(): Promise<void> {
    if (!this.seenVideosDirty) {
      return; // ⭐ 没有新数据，跳过写入
    }
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const pref = await preferences.getPreferences(context, 'my_app_settings');

      // 转换为带时间戳的数组
      const cacheData: WatchedVideoCache[] = [];
      this.watchedVideoIds.forEach((timestamp, id) => {
        cacheData.push({ id, timestamp });
      });

      // 只保存最近的 5 万条
      const toSave = cacheData.slice(-this.MAX_WATCHED_CACHE);
      await pref.put(this.SEEN_VIDEOS_KEY, JSON.stringify(toSave));
      await pref.flush();
      this.seenVideosDirty = false; // ⭐ 重置脏标记

      logInfo(`[去重] 已保存 ${toSave.length} 条已看视频记录`);
    } catch (err) {
      logError(`[去重] 保存失败: ${err}`);
    }
  }

  /**
   * ⭐ 防抖保存：延迟3秒后保存，避免频繁写磁盘
   * 用于自动记录浏览时调用
   */
  private scheduleSaveSeenVideos(): void {
    if (this.pendingSaveTimer !== -1) {
      clearTimeout(this.pendingSaveTimer);
    }
    this.pendingSaveTimer = setTimeout(async () => {
      await this.saveSeenVideos();
      this.pendingSaveTimer = -1;
    }, this.SAVE_DEBOUNCE_TIME);
  }

  /**
   * ⭐ 自动记录浏览过的视频（调用此方法）
   * 在 FlowItem.onAppear 和 onCardClick 中调用
   */
  private autoRecordWatched(item: RecommendItem): void {
    // 如果已记录过，不重复记录（避免频繁触发）
    if (this.watchedVideoIds.has(item.id)) {
      return;
    }
    // 记录到缓存
    this.watchedVideoIds.set(item.id, Date.now());
    this.seenVideosDirty = true; // ⭐ 标记有新数据待持久化
    // 防抖保存
    this.scheduleSaveSeenVideos();
  }

  private pageSize: number = 20;
  private hasMore: boolean = true;
  private barScrollTracker: HomeFeedBarScrollTracker = new HomeFeedBarScrollTracker(HOME_SEARCH_ROW_HEIGHT);
  /**
   * ⭐ 轮播换代（刷新 / 重新可见）时的缩放目标值：可见为 1，隐藏时缩到它。
   * 单独提成常量是因为这个值需要反复实机试手感 —— 调它只改这一处。
   */
  private readonly CAROUSEL_HIDDEN_SCALE: number = 0.86;
  private windowSizeChangeListener: ((size: window.Size) => void) | null = null;
  private mainWindowRef: window.Window | null = null;
  private isPageActive: boolean = false;
  private playbackListPrefetch: PlaybackListPrefetch = new PlaybackListPrefetch(() => this.isPageActive &&
    AppStorage.get<boolean>('homeFeedActive') === true && AppStorage.get<number>('homeChannelIndex') === 2,
    () => 'home:recommend');
  private playbackListStart: number = 0;
  private playbackVisibleIndexes: Set<number> = new Set();
  private playbackPrefetchScheduled: boolean = false;
  // 懒加载重建时按视频 ID 恢复显示状态。
  private entranceRows: HomeEntranceRows = new HomeEntranceRows();
  private revealedCardIds: Set<string> = new Set<string>();
  @StorageLink('homeFeedActive') @Watch('syncPlaybackListPrefetch') playbackHomeActive: boolean = false;
  @StorageLink('homeChannelIndex') @Watch('syncPlaybackListPrefetch') playbackHomeChannel: number = 2;

  private syncPlaybackListPrefetch(): void {
    if (!this.isPageActive || !this.playbackHomeActive || this.playbackHomeChannel !== 2) {
      this.playbackListPrefetch.pause();
      return;
    }
    const items = this.dataSource.getRawItems();
    const visibleIndexes = Array.from(this.playbackVisibleIndexes).sort((left: number, right: number) => left - right);
    const visible: RecommendItem[] = [];
    for (const index of visibleIndexes) {
      const item = items[index];
      if (item !== undefined && item.id !== this.REFRESH_SEPARATOR_ID) visible.push(item);
    }
    const nearby = items.slice(this.playbackListStart, this.playbackListStart + 8)
      .filter((item: RecommendItem) => item.id !== this.REFRESH_SEPARATOR_ID);
    this.playbackListPrefetch.updateViewport(visible, nearby, AppStorage.get<number>('defaultVideoQn') ?? 116);
  }

  private schedulePlaybackListPrefetch(): void {
    if (this.playbackPrefetchScheduled) return;
    this.playbackPrefetchScheduled = true;
    this.getUIContext().postFrameCallback(new PlaybackViewportFrameCallback(() => {
      this.playbackPrefetchScheduled = false;
      this.syncPlaybackListPrefetch();
    }));
  }
  private portraitSwiperController: SwiperController = new SwiperController();
  private landscapeSwiperController: SwiperController = new SwiperController();
  private clickedCarouselIndex: number = -1;

  // 媒体查询监听器
  private landscapeListener: mediaquery.MediaQueryListener | null = null;

  async aboutToAppear() {
    const pool = UIUtils.getCustomComponentContext(this).getReusePool()?.getReusableInfo(VideoCardComponent);
    if (pool && !Array.isArray(pool)) this.onCardReusePool?.(pool);
    this.isPageActive = true;
    await this.getStatusBarHeight();
    await this.waitForStableOrientation();
    await this.initOrientationAndColumn();
    // ⭐ 加载观看历史用于去重
    await this.loadWatchHistoryForDedup();
    // ⭐ 从持久化存储加载屏蔽UP主列表
    await UserBehaviorService.loadBlockedUploaders();
    await this.watchWindowSizeChange();
    await this.refreshData();
    this.updatePaddings();
    this.recalcCarouselHeight();
    this.recalcLandscapeCarouselWidth();
    this.registerOrientationListener();
  }
  async aboutToDisappear() {
    this.cancelHomeSettle();
    this.onCardReusePool?.();
    this.isPageActive = false;
    this.homeLayoutRevision++;
    this.homeLayoutPending = false;
    const observer = this.getUIContext().getUIObserver();
    this.homeLayoutCallbacks.forEach(callback => observer.off('willDraw', callback));
    this.homeLayoutCallbacks.clear();
    this.playbackListPrefetch.pause();
    // 清除防抖保存定时器
    if (this.pendingSaveTimer !== -1) {
      clearTimeout(this.pendingSaveTimer);
      this.pendingSaveTimer = -1;
    }
    // 保存当前列数设置
    await this.saveCurrentColumnCount();
    // ⭐ 不再保存滑过的视频ID - 依赖B站服务端去重
    // await this.saveSeenVideos();
    if (this.mainWindowRef && this.windowSizeChangeListener) {
      this.mainWindowRef.off('windowSizeChange', this.windowSizeChangeListener);
      this.windowSizeChangeListener = null;
    }
    // 移除媒体查询监听
    if (this.landscapeListener) {
      this.landscapeListener.off('change');
      this.landscapeListener = null;
    }
  }

  // 注册媒体查询监听
  private registerOrientationListener() {
    const mediaQuery = this.getUIContext().getMediaQuery();
    this.landscapeListener = mediaQuery.matchMediaSync('(orientation: landscape)');
    this.landscapeListener.on('change', () => {
      if (!this.isPageActive || !this.mainWindowRef) return;
      const rect = this.mainWindowRef.getWindowProperties().windowRect;
      this.updateHomeViewport(this.getUIContext().px2vp(rect.width), this.getUIContext().px2vp(rect.height));
    });
  }

  private async waitForStableOrientation(): Promise<void> {
    await new Promise<void>(resolve => setTimeout(resolve, 150));
  }

  async onPageShow() {
    this.isPageActive = true;
    this.syncPlaybackListPrefetch();
    if (!this.homeWindowSizeUnchanged()) {
      await this.recheckOrientationAndColumn();
    }
    // 每次返回时轮播切到下一张（用保存的点击索引，防止 autoPlay 干扰）
    if (this.clickedCarouselIndex >= 0 && this.banners.length > 0) {
      const nextIndex = (this.clickedCarouselIndex + 1) % this.banners.length;
      this.currentSwiperIndex = nextIndex;
      this.animatedSwiperIndex = nextIndex;
      this.clickedCarouselIndex = -1;
    }
    // 返回页面时渐显渐变网点（离开时可能为 0），首次加载跳过（由 refreshData 统一控制）
    if (this.banners.length > 0) {
      this.getUIContext().animateTo({ expectedFrameRateRange: { min: 60, max: 120, expected: 120 }, duration: 800, curve: Curve.FastOutSlowIn }, () => {
        this.dotsOpacity = 1;
      });
    }
  }

  onPageShowReset() {
    this.isPageActive = true;
    this.syncPlaybackListPrefetch();
    this.isRefreshing = false;
    this.refreshReady = false;
    this.recheckOrientationAndColumn();
    // 回到首页 → 渐显渐变网点
    this.dotsOpacity = 1;
  }

  /** 离开首页 → 渐隐渐变网点 */
  onHomeTabLeaving(): void {
    this.dotsOpacity = 0;
  }

  private async recheckOrientationAndColumn() {
    await this.waitForStableOrientation();
    await this.initOrientationAndColumn();
    this.updatePaddings();
  }

  private homeWindowSizeUnchanged(): boolean {
    const mainWindow = this.mainWindowRef ?? AppStorage.get<window.Window>('mainWindow');
    if (!mainWindow) return false;
    try {
      const rect = mainWindow.getWindowProperties().windowRect;
      const width = this.getUIContext().px2vp(rect.width);
      const height = this.getUIContext().px2vp(rect.height);
      return Math.abs(width - this.viewportWidth) <= 1 &&
        Math.abs(height - this.viewportHeight) <= 1 &&
        (width > height) === this.isLandscape;
    } catch (_error) {
      return false;
    }
  }

  @Watch('onHideStatusBarChange')
  @StorageLink('hideStatusBar') watchHideStatusBarLink: boolean = false;

  private async onHideStatusBarChange() {
    if (this.hideStatusBar) {
      this.statusBarHeight = 0;
    } else {
      // 系统避让区可能还未更新，使用缓存的真实高度
      const cached = AppStorage.get<number>('realStatusBarHeight');
      if (cached && cached > 0) {
        this.statusBarHeight = cached;
      } else {
        await this.getStatusBarHeight();
      }
    }
    this.updatePaddings();
    this.recalcCarouselHeight();
  }

  @Watch('onCarouselToggle')
  @StorageLink('showHomeCarouselPortrait') watchCarouselTogglePortrait: boolean = true;

  @Watch('onCarouselToggle')
  @StorageLink('showHomeCarouselLandscape') watchCarouselToggleLandscape: boolean = true;

  private async onCarouselToggle() {
    // 竖屏或横屏轮播开关变化 — 横屏时重算列数
    if (this.isLandscape) {
      await this.loadColumnCountForOrientation();
      this.recalcLandscapeCarouselWidth();
      this.waterFlowKey++;
    }
  }

  private onReselectHome(): void {
    if (!AppStorage.get<boolean>('homeFeedActive') || AppStorage.get<number>('homeChannelIndex') !== 2) return;
    this.homeAnchorIndex = -1;
    const scroller = this.externalScroller;
    if (scroller && !scrollHomeFeedToTop(scroller, this.da)) {
      this.isRefreshing = true;
    }
  }

  private async initOrientationAndColumn() {
    let mainWindow = AppStorage.get<window.Window>('mainWindow');
    if (!mainWindow) {
      try {
        const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
        mainWindow = await window.getLastWindow(context);
      } catch (err) {
        logError('获取窗口失败', err);
      }
    }
    if (mainWindow) {
      try {
        const props = mainWindow.getWindowProperties();
        const width = props.windowRect.width;
        const height = props.windowRect.height;
        this.viewportWidth = this.getUIContext().px2vp(width);
        this.viewportHeight = this.getUIContext().px2vp(height);
        const newIsLandscape = width > height;
        if (this.isLandscape !== newIsLandscape) {
          this.isLandscape = newIsLandscape;
          logInfo(`initOrientationAndColumn: 方向更新为 ${this.isLandscape ? '横屏' : '竖屏'}`);
        }
      } catch (err) {
        logError('获取窗口属性失败', err);
        this.isLandscape = false;
      }
    } else {
      this.isLandscape = false;
    }
    await this.loadColumnCountForOrientation();
    logInfo(`initOrientationAndColumn: 方向=${this.isLandscape ? '横屏' : '竖屏'}, 列数=${this.columnCount}`);
  }

  private async watchWindowSizeChange() {
    const mainWindow = AppStorage.get<window.Window>('mainWindow');
    if (mainWindow && !this.windowSizeChangeListener) {
      this.mainWindowRef = mainWindow;
      this.windowSizeChangeListener = (size: window.Size) => {
        this.updateHomeViewport(this.getUIContext().px2vp(size.width), this.getUIContext().px2vp(size.height));
      };
      mainWindow.on('windowSizeChange', this.windowSizeChangeListener);
      logInfo('watchWindowSizeChange: 已注册窗口尺寸变化监听器');
    }
  }

  // Preserve the actual card's position below the header, rather than a pixel
  // scroll offset whose meaning changes with columns and the carousel.
  private rememberHomeAnchor(scrollOffset?: number): void {
    if (this.homeLayoutPending || !this.externalScroller) return;
    this.homeAnchorIndex = -1;
    const offset = scrollOffset ?? this.externalScroller.currentOffset().yOffset;
    if (offset <= 0) return;
    const ui = this.getUIContext();
    const flow = ui.getFrameNodeById('home-recommend-flow');
    const viewport = ui.getFrameNodeById('home-recommend-scroll');
    if (!flow || !viewport) return;
    const origin = flow.getPositionToParent().y + viewport.getPositionToWindow().y;
    const header = this.headerContentHeight() + (this.hideStatusBar ? 0 : this.statusBarHeight);
    let first = Number.MAX_SAFE_INTEGER;
    for (const index of this.playbackVisibleIndexes) {
      if (index >= first) continue;
      const node = ui.getFrameNodeById(`home-recommend-card-${index}`);
      if (!node) continue;
      // Scroll's render transform can lag onDidScroll. Content coordinates plus
      // the controller's offset describe the current reading position exactly.
      const top = origin + node.getPositionToParent().y - offset;
      const measured = node.getMeasuredSize();
      const height = ui.px2vp(measured.height);
      if (top + height <= header) continue;
      first = index;
      this.homeAnchorIndex = index;
      this.homeAnchorTop = top - header;
      this.homeAnchorViewportWidth = this.viewportWidth;
      this.homeAnchorColumns = this.columnCount;
      this.homeAnchorLayout = this.recommendLayout;
      this.homeAnchorScrollOffset = offset;
      if (measured.width > 0 && this.dataSource.getData(index)?.id !== this.REFRESH_SEPARATOR_ID) {
        this.homeCardDetailHeight = height - ui.px2vp(measured.width) /
          recommendCoverRatio(this.dataSource.getData(index), this.recommendLayout === 'waterfall');
      }
    }
  }

  private cancelHomeSettle(): void {
    clearTimeout(this.homeSettleTimer);
    this.homeSettleTimer = -1;
  }

  private beginHomeRelayout(): number {
    this.cancelHomeSettle();
    this.homeLayoutPending = true;
    this.homeAnchorNeedsUpdate = false;
    this.homeUserScrollActive = false;
    return ++this.homeLayoutRevision;
  }

  private finishHomeRelayout(revision: number, attempt: number = 0): void {
    const columnRequest = this.columnRequestRevision;
    this.afterHomeLayout(() => {
      if (revision !== this.homeLayoutRevision || columnRequest !== this.columnRequestRevision || !this.isPageActive) return;
      const node = this.getUIContext().getFrameNodeById(`home-recommend-card-${this.homeAnchorIndex}`);
      const flow = this.getUIContext().getFrameNodeById('home-recommend-flow');
      const viewport = this.getUIContext().getFrameNodeById('home-recommend-scroll');
      if (this.externalScroller && this.homeAnchorIndex >= 0 && flow && viewport) {
        const ui = this.getUIContext();
        const width = this.cardWidthVp();
        const header = this.headerContentHeight() + (this.hideStatusBar ? 0 : this.statusBarHeight);
        if (attempt === 0 && this.homeCardDetailHeight > 0) {
          clearTimeout(this.homeSettleTimer);
          const index = this.homeAnchorIndex;
          let corrections = 0;
          const settle = (): void => {
            this.homeSettleTimer = -1;
            if (revision !== this.homeLayoutRevision || columnRequest !== this.columnRequestRevision ||
              !this.isPageActive || index !== this.homeAnchorIndex || !this.externalScroller) return;
            const settled = ui.getFrameNodeById(`home-recommend-card-${index}`);
            if (!settled || Math.abs(ui.px2vp(settled.getMeasuredSize().width) - width) > 1) return;
            const error = settled.getPositionToWindow().y - header - this.homeAnchorTop;
            if (Math.abs(error) <= 0.5) return;
            this.externalScroller.scrollBy(0, error);
            // 滚入新行本身也会触发测量。只有发生修正时才复查，触摸立即取消。
            if (++corrections < 4) this.homeSettleTimer = setTimeout(settle, 100);
          };
          this.homeSettleTimer = setTimeout(settle, 500);
        }
        let cardTop = node?.getPositionToParent().y ?? 0;
        let estimated = false;
        if (this.homeCardDetailHeight > 0) {
          // 离屏锚点有时仍报告上一列布局的位置。先把目标行带回视口，再用实测位置校准。
          const row = Math.floor(this.homeAnchorIndex / this.columnCount);
          const paddingTop = this.showHomeCarouselPortrait && !this.isLandscape ? 0 : header;
          const rowPitch = width * 9 / 16 + this.homeCardDetailHeight + this.cardListMargin;
          const expectedTop = paddingTop + (this.recommendLayout === 'waterfall'
            ? recommendWaterfallTop(this.dataSource.getRawItems(), this.homeAnchorIndex, this.columnCount,
              width, this.cardListMargin, this.homeCardDetailHeight, this.REFRESH_SEPARATOR_ID)
            : row * rowPitch);
          if (!node || Math.abs(ui.px2vp(node.getMeasuredSize().width) - width) > 1 ||
            Math.abs(cardTop - expectedTop) > rowPitch / 2) {
            cardTop = expectedTop;
            estimated = true;
          }
        } else if (!node || (Math.abs(ui.px2vp(node.getMeasuredSize().width) - width) > 1 && attempt < 4)) {
          if (attempt < 4) this.finishHomeRelayout(revision, attempt + 1);
          else this.homeLayoutPending = false;
          return;
        }
        const contentTop = flow.getPositionToParent().y + cardTop;
        // 回到上次主动浏览时的列布局，直接恢复该布局的滚动量。
        const originalLayout = this.homeCardDetailHeight > 0 && this.viewportWidth === this.homeAnchorViewportWidth &&
          this.columnCount === this.homeAnchorColumns && this.recommendLayout === this.homeAnchorLayout;
        const target = originalLayout ? this.homeAnchorScrollOffset :
          Math.max(0, contentTop + viewport.getPositionToWindow().y - header - this.homeAnchorTop);
        this.externalScroller.scrollTo({ xOffset: 0, yOffset: target, animation: false });
        this.afterHomeLayout(() => {
          if (revision !== this.homeLayoutRevision || columnRequest !== this.columnRequestRevision || !this.isPageActive) return;
          // The lazy layout can expand its estimated extent after the first
          // resized frame. A temporarily clamped Scroll must get the same target.
          const actual = ui.getFrameNodeById(`home-recommend-card-${this.homeAnchorIndex}`);
          if (actual && this.externalScroller && this.homeCardDetailHeight > 0 &&
            Math.abs(ui.px2vp(actual.getMeasuredSize().width) - width) <= 1) {
            // 懒网格会更新可视行之前的估算高度，绝对 offset 仍可能指向旧位置。
            const error = actual.getPositionToWindow().y - header - this.homeAnchorTop;
            if (Math.abs(error) > 0.5) this.externalScroller.scrollBy(0, error);
            this.homeLayoutPending = false;
          } else if ((estimated || (this.externalScroller && Math.abs(this.externalScroller.currentOffset().yOffset - target) > 0.5)) && attempt < 8) {
            this.finishHomeRelayout(revision, attempt + 1);
          } else {
            this.homeLayoutPending = false;
          }
        });
        return;
      }
      this.homeLayoutPending = false;
    });
  }

  private afterHomeLayout(action: () => void): void {
    const ui = this.getUIContext();
    const observer = ui.getUIObserver();
    const callback = (): void => {
      observer.off('willDraw', callback);
      this.homeLayoutCallbacks.delete(callback);
      action();
    };
    this.homeLayoutCallbacks.add(callback);
    observer.on('willDraw', callback);
    // Request a frame even when the new direction keeps the same column count.
    // willDraw follows layout; onIdle can be deferred indefinitely.
    ui.postFrameCallback(new HomeLayoutFrameCallback());
  }

  private updateHomeViewport(width: number, height: number): void {
    if (width <= 0 || height <= 0 ||
      (Math.abs(width - this.viewportWidth) < 1 && Math.abs(height - this.viewportHeight) < 1)) return;
    // 将方向、宽度和同步读取的列数一起提交，目标布局随本次窗口旋转生效。
    // 这里只同步应用布局；系统窗口的旋转动画仍由框架驱动。
    this.getUIContext().animateToImmediately({ duration: 0 }, () => {
      this.beginHomeRelayout();
      this.viewportWidth = width;
      this.viewportHeight = height;
      const newIsLandscape = width > height;
      if (newIsLandscape !== this.isLandscape) {
        this.currentSwiperIndex = newIsLandscape && this.banners.length > 1 ? 1 : 0;
        this.animatedSwiperIndex = this.currentSwiperIndex;
      }
      this.isLandscape = newIsLandscape;
      this.carouselVisible = !newIsLandscape && this.showHomeCarouselPortrait;
      this.landscapeCarouselVisible = newIsLandscape && this.showHomeCarouselLandscape;
      this.updatePaddings();
      this.recalcCarouselHeight();
      this.recalcLandscapeCarouselWidth();
      void this.loadColumnCountForOrientation();
    });
  }

  private async onRecommendLayoutChange(): Promise<void> {
    // 数据及已出场记录保留；只替换布局容器，再按原卡片校准阅读位置。
    if (this.recommendLayout === 'waterfall') {
      const generation = this.recommendationGeneration;
      const prepared = await prepareRecommendWaterfall(this.dataSource.getRawItems(),
        () => this.isPageActive && this.recommendLayout === 'waterfall' && generation === this.recommendationGeneration);
      if (!this.isPageActive || this.recommendLayout !== 'waterfall' || generation !== this.recommendationGeneration) return;
      const byId = new Map<string, RecommendItem>();
      prepared.forEach((item: RecommendItem) => byId.set(item.id, item));
      this.dataSource.reloadItems(this.dataSource.getRawItems().map((item: RecommendItem) => byId.get(item.id) || item));
    }
    this.finishHomeRelayout(this.beginHomeRelayout());
  }

  private headerContentHeight(): number {
    // Match the visible popular card edge, including VideoListItem's top spacing.
    return homeHeaderContentHeight(HOME_SEARCH_ROW_HEIGHT, this.isLandscape) + this.cardListMargin / 2;
  }

  /**
   * 首页卡片封面的目标像素宽。
   * 卡片实际只占屏宽的 1/columnCount，接口给的却是原图（实测 2560×1440），
   * 直接丢给 Image 会按原尺寸解码。这里按当前列宽换算出真实需要的宽度，
   * 交给 resizeImageUrl 挂 `@640w` 一类的后缀，取回接近 1:1 的缩略图。
   * 向上取整到 160 的倍数，避免旋转/改列数时 URL 频繁变化导致缓存失效。
   */
  private cardWidthVp(): number {
    const left = this.isLandscape && this.showHomeCarouselLandscape ? this.landscapeCarouselWidth : this.sidePadding;
    return (this.viewportWidth - left - this.sidePadding -
      (this.columnCount - 1) * this.cardListMargin) / this.columnCount;
  }

  private cardCoverWidth(): number {
    const cardPx = this.getUIContext().vp2px(Math.max(this.cardWidthVp(), 120));
    return Math.max(480, Math.min(1080, Math.ceil(cardPx / 160) * 160));
  }

  private cardEntranceCenterX(index: number): number {
    const width = this.cardWidthVp();
    // 瀑布流由最短列决定落位，不再按 index % columns 推断同排中心。
    if (this.recommendLayout === 'waterfall') return width / 2;
    const column = index % this.columnCount;
    return width / 2 + ((this.columnCount - 1) / 2 - column) * (width + this.cardListMargin);
  }

  private updatePaddings() {
    this.bottomPadding = 16;
    this.sidePadding = 6;
  }

  /** 轮播图标题字体粗细：根据设置字符串映射为 FontWeight */
  private resolveCarouselTitleFontWeight(): FontWeight {
    switch (this.carouselTitleFontWeight) {
      case 'bold': return FontWeight.Bold;
      case 'medium': return FontWeight.Medium;
      default: return FontWeight.Normal;
    }
  }

  /**
   * 实时计算轮播图标题胶囊 bar 宽度（vp）。
   * 不依赖 recalcCarouselHeight 的缓存值，保证调节百分比后立即生效：
   * barWidth = itemWidth × 百分比 - 16（contentPadding×4），最小 140。
   */
  private resolveCarouselTitleBarWidth(): number {
    try {
      const displayInfo = display.getDefaultDisplaySync();
      const screenWidthVp = this.getUIContext().px2vp(Math.min(displayInfo.width, displayInfo.height));
      const itemWidth = screenWidthVp - this.carouselMargin * 2;
      return Math.max(140, Math.round(itemWidth * this.carouselTitleCapsuleWidth / 100) - 16);
    } catch (err) {
      logWarn(`resolveCarouselTitleBarWidth 异常: ${errMsg(err)}`);
      return 140;
    }
  }

  /** 根据屏幕宽度动态计算轮播图高度与边距，使不同机型间距一致 */
  private recalcCarouselHeight(): void {
    try {
      const displayInfo = display.getDefaultDisplaySync();
      // 竖屏轮播用短边宽度，避免横竖屏切换时 display 未更新导致高度错误
      const screenWidthVp = this.getUIContext().px2vp(Math.min(displayInfo.width, displayInfo.height));
      // 窄屏机型增大图片可用宽度：边距 = 屏幕宽 × 10%（最小20，最大60）
      this.carouselMargin = Math.max(20, Math.min(60, Math.round(screenWidthVp * 0.1)));
      // Swiper 可见宽度 = 屏幕宽 - prevMargin - nextMargin
      const itemWidth = screenWidthVp - this.carouselMargin * 2;
      // 标题胶囊 bar 宽度：整体视觉 = Swiper 可见宽度 × 用户设置百分比（默认 60%）
      // HdsMiniBarButton 容器总宽 = barWidth + contentPadding*4（16vp），故减 16 取整对齐
      this.carouselTitleWidth = Math.max(140, Math.round(itemWidth * this.carouselTitleCapsuleWidth / 100) - 16);
      // 16:9 图片高度
      const imageH = itemWidth * 9 / 16;
      // 标题区域高度：仅当胶囊高度调大（>40）时按需扩容，默认保持 40 不变，
      // 避免轮播图与信息流间距变大；扩容量 = 胶囊超出 40 的部分
      const titleH = 40 + Math.max(0, this.carouselTitleCapsuleHeight - 40);
      // ⭐ 竖屏下 statusBarHeight 可能因横竖屏切换时序未恢复，用缓存值兜底
      let sbHeight = this.statusBarHeight;
      if (!this.isLandscape && sbHeight <= 0) {
        sbHeight = AppStorage.get<number>('realStatusBarHeight') ?? 40;
      }
      // 顶部 padding + 图片 + 标题 + 底部缓冲
      const paddingTop = this.headerContentHeight() + (this.hideStatusBar ? 0 : sbHeight);
      this.carouselHeight = Math.ceil(paddingTop + imageH + titleH + 12);
    } catch (_) {
      this.carouselHeight = 338;
    }
  }

  /** 计算横屏左侧固定轮播图的宽度（与 WaterFlow 列宽对齐） */
  private recalcLandscapeCarouselWidth(): void {
    try {
      const displayInfo = display.getDefaultDisplaySync();
      const screenWidthVp = this.viewportWidth;
      // 用户配置的横屏轮播占列数，最多 columnCount-1（至少留1列给视频）
      // 默认策略：3列占1列 ≈ 33%，4列占2列 ≈ 50%
      const maxCols = this.columnCount - 1;
      const smartDefaultCols = this.columnCount >= 4 ? 2 : 1;
      const effectivePref = this.landscapeCarouselColsPref === 1 ? smartDefaultCols : this.landscapeCarouselColsPref;
      this.landscapeCarouselCols = Math.max(1, Math.min(effectivePref, maxCols));
      // 计算单列 WaterFlow item 宽度
      const totalGaps = (this.columnCount - 1) * this.cardListMargin;
      const usableWidth = screenWidthVp - this.sidePadding * 2 - totalGaps;
      const singleColWidth = usableWidth / this.columnCount;
      // 轮播区域宽度 = N列内容 + (N-1)个间隔 + 左右两侧 sidePadding
      this.landscapeCarouselWidth = Math.ceil(
        singleColWidth * this.landscapeCarouselCols +
        (this.landscapeCarouselCols - 1) * this.cardListMargin +
        this.sidePadding * 2
      );
      // 横屏轮播垂直 Swiper 的上下预览区域，根据列数动态适配
      const screenHeightVp = this.viewportHeight > 0 ? this.viewportHeight : this.getUIContext().px2vp(displayInfo.height);
      const topPad = this.headerContentHeight() + (this.hideStatusBar ? 0 : this.statusBarHeight);
      const swiperH = screenHeightVp - topPad;
      // 直板机（非折叠屏手机）用小比例，折叠屏/平板用大比例
      const isFoldable: boolean = display.isFoldable?.() ?? false;
      const isRegularPhone: boolean = deviceInfo.deviceType === 'phone' && !isFoldable;
      const ratio = isRegularPhone
        ? (this.columnCount <= 2 ? 0.17 : 0.28)
        : (this.columnCount <= 2 ? 0.26 : 0.33);
      this.landscapeCarouselMargin = Math.max(6, Math.round(swiperH * ratio));
    } catch (_) {
      this.landscapeCarouselWidth = this.landscapeCarouselColsPref >= 2 ? Math.ceil(this.getUIContext().px2vp(800) * 0.5) : Math.ceil(this.getUIContext().px2vp(800) / 3);
    }
  }

  private async loadColumnCountForOrientation() {
    const request = ++this.columnRequestRevision;
    const key = this.columnPreferenceKey();
    const defaultValue = this.viewportWidth >= 600 ? Math.max(3, Math.floor(this.viewportWidth / 230)) : (this.isLandscape ? 3 : 2);
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const pref = this.columnPreferences ?? await preferences.getPreferences(context, 'my_app_settings');
      let saved = pref.getSync(key, defaultValue) as number;
      // 轮播开启时横屏可选 2列/3列（去掉4列）
      if (this.viewportWidth < 600 && this.isLandscape && this.showHomeCarouselLandscape) {
        saved = Math.max(2, Math.min(saved, 3));
      }
      saved = Math.max(2, Math.min(saved, this.maximumColumns()));
      if (request !== this.columnRequestRevision || key !== this.columnPreferenceKey()) return;
      this.columnPreferences = pref;
      logInfo(`loadColumnCountForOrientation: key=${key}, 保存值=${saved}`);
      if (this.columnCount !== saved) {
        this.columnCount = saved;
        // 列数变化后重新计算横屏轮播宽度
        if (this.isLandscape) {
          this.recalcLandscapeCarouselWidth();
        }
      }
    } catch (err) {
      if (request !== this.columnRequestRevision || key !== this.columnPreferenceKey()) return;
      logError('加载列数失败', err);
      this.columnCount = defaultValue;
    } finally {
      if (request === this.columnRequestRevision && this.homeLayoutPending) {
        this.finishHomeRelayout(this.homeLayoutRevision);
      }
    }
  }

  private updateBanners(items: RecommendItem[]): void {
    const valid = items.filter(item =>
      item.id !== this.REFRESH_SEPARATOR_ID && item.playCount > 0
    );
    valid.sort((a, b) => b.playCount - a.playCount);
    this.banners = valid.slice(0, 4);
    if (this.banners.length > 0) {
      this.currentSwiperIndex = 0;
      this.animatedSwiperIndex = 0;
      this.lastCoverUrl = this.bgCoverUrl;
      this.bgCoverUrl = this.banners[Math.min(this.currentSwiperIndex, this.banners.length - 1)].coverUrl;
      this.bgFade = 0;
      this.getUIContext().animateTo({ expectedFrameRateRange: { min: 60, max: 120, expected: 120 }, duration: 1000, curve: Curve.FastOutSlowIn }, () => {
        this.bgFade = 1;
      });
    }
  }

  private async saveCurrentColumnCount() {
    if (!this.isPageActive) return;
    const key = this.columnPreferenceKey();
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const pref = await preferences.getPreferences(context, 'my_app_settings');
      await pref.put(key, this.columnCount);
      await pref.flush();
      logInfo(`saveCurrentColumnCount: 保存 ${key}=${this.columnCount}`);
    } catch (err) {
      logError('保存列数失败', err);
    }
  }

  onRefreshFlagChange() {
    if (this.isPageActive && this.playbackHomeActive && this.playbackHomeChannel === 2) {
      // 让 Refresh 展开提示并从 onRefreshing 发起本次请求，与下拉刷新共用收尾。
      this.isRefreshing = true;
      return;
    }
    this.refreshData();
  }

  private onRefresh() {
    this.refreshData().finally(() => {
      this.isRefreshing = false;
    });
  }

  private async manualRefresh() {
    if (this.manualLoading) return;
    this.manualLoading = true;
    await this.refreshData();
    this.manualLoading = false;
    try {
      this.getUIContext().getPromptAction().showToast({ message: '已刷新推荐内容', duration: 1000 });
    } catch (err) {
      logWarn(`showToast 异常: ${errMsg(err)}`);
    }
  }

  // ⭐ 过滤已看过的视频
  private filterWatched(items: RecommendItem[]): RecommendItem[] {
    const now = Date.now();
    return items.filter(item => {
      const timestamp = this.watchedVideoIds.get(item.id);
      if (!timestamp) return true;  // 没看过
      // 检查是否在有效期内
      if (now - timestamp >= this.WATCHED_EXPIRE_TIME) {
        // 过期了，删除缓存条目并允许显示
        this.watchedVideoIds.delete(item.id);
        return true;
      }
      return false;  // 在有效期内，过滤掉
    });
  }

  private mergeUnique(existing: RecommendItem[], newItems: RecommendItem[]): RecommendItem[] {
    const map = new Map<string, RecommendItem>();
    for (const item of existing) map.set(item.id, item);
    for (const item of newItems) {
      if (!map.has(item.id)) map.set(item.id, item);
    }
    return Array.from(map.values());
  }

  // ⭐ 从 Preferences 读取 recommendApiSource（AppStorage 在 aboutToAppear 异步中不可靠）
  private async readRecommendApiSource(): Promise<string> {
    try {
      const pf = await preferences.getPreferences(this.getUIContext().getHostContext() as common.Context, 'my_app_settings');
      const val: string = await pf.get('recommendApiSource', 'App') as string;
      logInfo(`[PrefDebug] fetchRecommendVideos: Preferences读取recommendApiSource="${val}"`);
      return val;
    } catch (e) {
      logError(`[PrefDebug] fetchRecommendVideos读取Preferences异常: ${e}`);
      return 'Web';
    }
  }

  // ⭐ 根据 recommendApiSource 设置选择推荐 API
  private async fetchRecommendVideos(freshIdx: number, pageSize: number): Promise<RecommendItem[]> {
    const source: string = await this.readRecommendApiSource();
    try {
      if (source === 'App') {
        logInfo(`[推荐] 使用优化API, fresh_idx=${freshIdx}, source=${source}`);
        const items = await getRecommendVideosOptimized(freshIdx, pageSize);
        if (items.length > 0) return items;
        logWarn('[推荐] App推荐为空，尝试 Web 推荐');
        return await getRecommendVideos(freshIdx, pageSize);
      } else {
        logInfo(`[推荐] 使用标准API, fresh_idx=${freshIdx}, source=${source}`);
        return await getRecommendVideos(freshIdx, pageSize);
      }
    } catch (err) {
      logError(`[推荐] API请求异常: ${errMsg(err)}，降级到标准API`);
      try {
        return await getRecommendVideos(freshIdx, pageSize);
      } catch (e) {
        logError(`[推荐] 降级也失败: ${JSON.stringify(e)}`);
        return [];
      }
    }
  }

  async refreshData() {
    this.cancelHomeSettle();
    // 保持当前卡片可见，数据返回后直接替换列表。
    const generation = ++this.recommendationGeneration;
    this.onCardRefreshState?.(true);
    try {
      const oldItems = this.dataSource.getRawItems();
      this.isLoadingMore = false;
      this.showPaginationFooter = false;
      this.paginationNeedsRetry = false;
      this.isLoading = true;
      this.pageNum = 1;
      this.hasMore = true;

      // ⭐ 循环请求，直到获取足够的未观看视频
      let filteredItems: RecommendItem[] = [];
      let attempts = 0;
      const maxAttempts = 5;  // 最多尝试5次
      const minRequired = Math.floor(this.pageSize * 0.5);  // 至少需要一半的数量

      while (filteredItems.length < minRequired && attempts < maxAttempts) {
        let newItems = await this.fetchRecommendVideos(++this.refreshIdx, this.pageSize);
        if (generation !== this.recommendationGeneration) return;

        // ⭐ 调用服务层过滤（屏蔽UP主、已看视频）
        logInfo(`[调试] refreshData: 调用 filterRecommendList 前，原始数量: ${newItems.length}`);
        newItems = UserBehaviorService.filterRecommendList(newItems);
        logInfo(`[调试] refreshData: 调用 filterRecommendList 后，过滤数量: ${newItems.length}`);
      
        // 过滤已看过的视频
        const newFiltered = this.filterWatched(newItems);
        filteredItems = filteredItems.concat(newFiltered);

        logInfo(`[去重] 第${attempts + 1}次请求: 原始${newItems.length}条 → 过滤后${newFiltered.length}条 → 累计${filteredItems.length}条`);

        attempts++;

        // 如果已经获取足够的视频，退出循环
        if (filteredItems.length >= this.pageSize) {
          break;
        }
      }

      // 去重（防止重复）
      let uniqueItems = this.mergeUnique([], filteredItems);

      if (this.recommendLayout === 'waterfall') {
        uniqueItems = await prepareRecommendWaterfall(uniqueItems,
          () => this.recommendLayout === 'waterfall' && generation === this.recommendationGeneration);
        if (generation !== this.recommendationGeneration) return;
      }

      // ⭐ 组合：新视频 + (可选分隔卡片 + 旧视频)
      const combinedItems: RecommendItem[] = [...uniqueItems];
      if (this.showRefreshSeparator && oldItems.length > 0) {
        // 创建分隔卡片
        const separatorItem = new RecommendItem();
        separatorItem.id = this.REFRESH_SEPARATOR_ID;
        combinedItems.push(separatorItem);
        // 追加旧视频（去重，只保留最新 20 条）
        const newIds = new Set(uniqueItems.map(item => item.id));
        let appendedCount = 0;
        for (const old of oldItems) {
          if (appendedCount >= 20) break;
          if (!newIds.has(old.id)) {
            combinedItems.push(old);
            appendedCount++;
          }
        }
      }

      if (combinedItems.length > 0) {
        // ⭐ 记录已看过的视频
        // ⭐ 不再自动标记所有视频为已看，改为滑动/点击时自动记录
        // this.recordWatched(uniqueItems);

        const retainedIds = new Set(combinedItems.map((item: RecommendItem) => item.id));
        this.revealedCardIds.forEach((id: string) => {
          if (!retainedIds.has(id)) this.revealedCardIds.delete(id);
        });
        this.dataSource.replaceForViewport(combinedItems, this.columnCount, this.getUIContext());
        this.playbackListStart = 0;
        this.playbackVisibleIndexes.clear();
        this.syncPlaybackListPrefetch();
        // ⭐ 发布真实推荐流供「应用比例调节」预览直接使用
        // ⭐ 延迟更新轮播图：先淡出旧内容，再更新并淡入新内容
        if (this.showHomeCarouselPortrait && !this.isLandscape && this.banners.length > 0) {
          // 有旧轮播图 → 渐变网点先渐隐（200ms），再淡出旧内容（400ms），然后更新数据 + 淡入
          try {
            this.getUIContext().animateTo({ expectedFrameRateRange: { min: 60, max: 120, expected: 120 }, duration: 200, curve: Curve.FastOutSlowIn }, () => {
              this.dotsOpacity = 0;
            });
          } catch (_) {
            this.dotsOpacity = 0;
          }
          try {
            this.getUIContext().animateTo({ expectedFrameRateRange: { min: 60, max: 120, expected: 120 }, duration: 400, curve: Curve.FastOutSlowIn }, () => {
              this.carouselVisible = false;
            });
          } catch (_) {
            this.carouselVisible = false;
          }
          setTimeout(() => {
            this.updateBanners(uniqueItems);
            if (!this.bgCoverUrl && this.banners.length > 0) {
              this.bgCoverUrl = this.banners[0].coverUrl;
            }
            // ⭐ 淡入用带过冲的弹簧曲线（而不是 FastOutSlowIn 的匀速收敛）：缩放从 CAROUSEL_HIDDEN_SCALE
            //    弹回 1.0 时会略微冲过 1 再回落，这才是"弹回"的手感；线性缓动只会看到"慢慢变大"。
            //    曲线沿用本文件列表加载已经在用的 springCurve(0.15, 1, 80, 8)（8 比 12 更欠阻尼 = 更有弹性）。
            try {
              this.getUIContext().animateTo({ expectedFrameRateRange: { min: 60, max: 120, expected: 120 }, duration: 800, curve: curves.springCurve(0.15, 1, 80, 8) }, () => {
                this.carouselVisible = true;
              });
            } catch (_) {
              this.carouselVisible = true;
            }
            // 轮播图淡入完成后，渐显渐变网点
            setTimeout(() => {
              this.getUIContext().animateTo({ expectedFrameRateRange: { min: 60, max: 120, expected: 120 }, duration: 800, curve: Curve.FastOutSlowIn }, () => {
                this.dotsOpacity = 1;
              });
            }, 800);
          }, 500);
        } else if (this.isLandscape && this.showHomeCarouselLandscape && this.banners.length > 0) {
          // 横屏：左固定轮播图淡出→更新→淡入
          try {
            this.getUIContext().animateTo({ expectedFrameRateRange: { min: 60, max: 120, expected: 120 }, duration: 400, curve: Curve.FastOutSlowIn }, () => {
              this.landscapeCarouselVisible = false;
            });
          } catch (_) {
            this.landscapeCarouselVisible = false;
          }
          setTimeout(() => {
            this.updateBanners(uniqueItems);
            if (!this.bgCoverUrl && this.banners.length > 0) {
              this.bgCoverUrl = this.banners[0].coverUrl;
            }
            try {
              this.getUIContext().animateTo({ expectedFrameRateRange: { min: 60, max: 120, expected: 120 }, duration: 800, curve: Curve.FastOutSlowIn }, () => {
                this.landscapeCarouselVisible = true;
              });
            } catch (_) {
              this.landscapeCarouselVisible = true;
            }
          }, 500);
        } else {
          // 首次加载或轮播图被禁用
          this.updateBanners(uniqueItems);
          if (!this.bgCoverUrl && this.banners.length > 0) {
            this.bgCoverUrl = this.banners[0].coverUrl;
            // ⭐ bgCoverUrl 首次设置，从透明度 0 平滑淡入
            try {
              this.getUIContext().animateTo({ expectedFrameRateRange: { min: 60, max: 120, expected: 120 }, duration: 1500, curve: Curve.FastOutSlowIn }, () => {
                this.bgFade = 1;
              });
            } catch (_) {
              this.bgFade = 1;
            }
          }
          if (this.showHomeCarouselPortrait && !this.isLandscape && this.banners.length > 0) {
            // 重置网点透明度（onPageShow 首次调用时可能已设为 1，此处确保从 0 开始渐显）
            this.dotsOpacity = 0;
            // 等待封面开始加载后再一起渐显，避免先显示边框和黑色背景
            setTimeout(() => {
              try {
                this.getUIContext().animateTo({ expectedFrameRateRange: { min: 60, max: 120, expected: 120 }, duration: 600, curve: Curve.FastOutSlowIn }, () => {
                  this.carouselVisible = true;
                });
              } catch (_) {
                this.carouselVisible = true;
              }
            }, 400);
            // 首次加载：轮播淡入完成后渐显渐变网点
            setTimeout(() => {
              this.getUIContext().animateTo({ expectedFrameRateRange: { min: 60, max: 120, expected: 120 }, duration: 800, curve: Curve.FastOutSlowIn }, () => {
                this.dotsOpacity = 1;
              });
            }, 1500);
          } else if (this.isLandscape && this.showHomeCarouselLandscape && this.banners.length > 0) {
            // 横屏首次加载：淡入左侧固定轮播图
            try {
              this.getUIContext().animateTo({ expectedFrameRateRange: { min: 60, max: 120, expected: 120 }, duration: 1500, curve: Curve.FastOutSlowIn }, () => {
                this.landscapeCarouselVisible = true;
              });
            } catch (_) {
              this.landscapeCarouselVisible = true;
            }
          } else {
            this.carouselVisible = false;
            this.landscapeCarouselVisible = false;
          }
        }
        this.pageNum = 2;
        logInfo(`刷新成功，获取到 ${uniqueItems.length} 条新视频，合并后共 ${combinedItems.length} 条`);

        // ⭐ 刷新时不设置 hasMore = false，让加载更多时再判断
        // 只有返回 0 条数据才说明没有更多了
      } else {
        this.hasMore = false;
      }
      this.isLoading = false;
    } finally {
      if (generation === this.recommendationGeneration) this.onCardRefreshState?.(false);
    }
  }


  private requestMoreNearTail(index: number): void {
    // 给网络请求留出六排卡片的滚动距离，横竖屏按各自列数计算。
    if (this.dataSource.totalCount() - index - 1 <= this.columnCount * 6) {
      void this.loadMore();
    }
  }

  private async loadMore(retry: boolean = false): Promise<void> {
    if (!this.isPageActive || !this.playbackHomeActive || this.playbackHomeChannel !== 2 ||
      this.isLoading || this.isRefreshing || this.isLoadingMore || this.dataSource.isPublishing() || !this.hasMore ||
      (this.paginationNeedsRetry && !retry)) return;
    const generation = this.recommendationGeneration;
    this.paginationNeedsRetry = false;
    this.isLoadingMore = true;
    try {
      // 连续几页都被过滤时交给手动重试，避免页脚一直转。
      for (let attempt = 0; attempt < 3; attempt++) {
        const items = await this.fetchRecommendVideos(++this.refreshIdx, this.pageSize);
        if (generation !== this.recommendationGeneration) return;
        if (items.length === 0) break;
        const filtered = this.filterWatched(UserBehaviorService.filterRecommendList(items));
        const knownIds = new Set(this.dataSource.getRawItems().map((item: RecommendItem) => item.id));
        let newItems = filtered.filter((item: RecommendItem) => {
          if (knownIds.has(item.id)) return false;
          knownIds.add(item.id);
          return true;
        });
        if (newItems.length > 0) {
          if (this.recommendLayout === 'waterfall') {
            newItems = await prepareRecommendWaterfall(newItems,
              () => this.recommendLayout === 'waterfall' && generation === this.recommendationGeneration);
            if (generation !== this.recommendationGeneration) return;
          }
          this.showPaginationFooter = false;
          this.dataSource.addItems(newItems);
          return;
        }
      }
      this.paginationNeedsRetry = true;
    } catch (err) {
      if (generation === this.recommendationGeneration) {
        this.paginationNeedsRetry = true;
        logWarn(`加载更多推荐失败: ${errMsg(err)}`);
      }
    } finally {
      if (generation === this.recommendationGeneration) this.isLoadingMore = false;
    }
  }

  async getStatusBarHeight() {
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const windowClass: window.Window = await window.getLastWindow(context);
      const avoidArea = windowClass.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM);
      const h = this.getUIContext().px2vp(avoidArea.topRect.height);
      if (h > 0) {
        this.statusBarHeight = h;
        AppStorage.setOrCreate('realStatusBarHeight', h);
      }
    } catch (error) {
      // 保留已有值
    }
  }

  formatCount(count: number): string {
    if (count >= 100000000) return (count / 100000000).toFixed(1) + '亿';
    if (count >= 10000) return (count / 10000).toFixed(1) + '万';
    return count.toString();
  }

  getPlayCountColor(count: number): string {
    if (count >= 10000000) return '#FF0000';
    if (count >= 3000000) return '#C2185B';
    if (count >= 1000000) return '#E65100';
    if (count >= 500000) return '#FF8C00';
    if (count >= 100000) return '#FFB800';
    if (count >= 50000) return '#4A90D9';
    return '#999999';
  }

  private readCardCoverRect(item: RecommendItem): HomeCardMorphRect | undefined {
    return readHomeCoverRect(this.getUIContext(), HomeCardMorph.cardCoverId(item.id), true);
  }

  /** 同步快照已渲染的封面图节点；成功即不再依赖网络图 decode。 */
  private captureCardCoverPixel(item: RecommendItem): image.PixelMap | undefined {
    try {
      return this.getUIContext().getComponentSnapshot()
        .getSync(`home-card-cover-image-${item.id}`);
    } catch (e) {
      logWarn(`[HomeCardMorph] 封面快照失败，回退网络图: ${errMsg(e)}`);
      return undefined;
    }
  }

  private armHomeCardMorph(item: RecommendItem, rect: HomeCardMorphRect | undefined,
    coverPixel: image.PixelMap | undefined, flight?: CoverFlight): boolean {
    if (!HomeCardMorph.enabled() || rect === undefined) return false;
    try {
      const armed = HomeCardMorph.arm(HomeCardMorph.sharedId(item.id),
        resizeImageUrl(recommendCoverUrl(item, this.recommendLayout === 'waterfall'), this.cardCoverWidth()), rect,
        item.playCount, item.duration, coverPixel, 2, flight);
      if (armed) {
        HomeCardMorph.cardElementId = HomeCardMorph.cardCoverId(item.id);
        HomeCardMorph.checkRotatedTarget = this.rotatedCardTargetCheck(item.id);
      }
      if (!armed && coverPixel) {
        try { coverPixel.release().catch(() => {}); } catch (_e) { }
      }
      return armed;
    } catch (e) {
      logWarn(`[HomeCardMorph] 登记失败，回退原转场: ${errMsg(e)}`);
      if (coverPixel) {
        try { coverPixel.release().catch(() => {}); } catch (_e) { }
      }
      return false;
    }
  }

  private rotatedCardTargetCheck(itemId: string): HomeCardTargetCheck {
    const ui = this.getUIContext();
    let index = this.dataSource.getRawItems().findIndex(item => item.id === itemId);
    const size = ui.getFrameNodeById(`home-recommend-card-${index}`)?.getMeasuredSize();
    const sourceItem = this.dataSource.getData(index);
    const ratio = sourceItem ? recommendCoverRatio(sourceItem, this.recommendLayout === 'waterfall') : 16 / 9;
    const detailHeight = size ? ui.px2vp(size.height - size.width / ratio) : this.homeCardDetailHeight;
    let positionedRevision = -1;
    return (width: number, height: number, card: HomeCardMorphRect | undefined): boolean => {
      if (!this.isPageActive || this.homeLayoutPending ||
        Math.abs(this.viewportWidth - width) > 1 || this.isLandscape !== (width > height)) return false;
      const flow = ui.getFrameNodeById('home-recommend-flow');
      const viewport = ui.getFrameNodeById('home-recommend-scroll');
      if (!flow || !viewport || Math.abs(ui.px2vp(flow.getMeasuredSize().width) - width) > 1) return false;
      // 列数变化可能回收原卡片；首页刷新后也不能拿旧下标上的另一张卡做锚点。
      if (this.dataSource.getData(index)?.id !== itemId) {
        index = this.dataSource.getRawItems().findIndex(item => item.id === itemId);
      }
      if (index < 0) return false;
      const top = this.headerContentHeight() + (this.hideStatusBar ? 0 : this.statusBarHeight);
      const bottom = Math.min(height, viewport.getPositionToWindow().y + ui.px2vp(viewport.getMeasuredSize().height));
      if (card && Math.abs(card.width - this.cardWidthVp()) <= 1 &&
        card.x < width - 2 && card.x + card.width > 2 && card.y < bottom - 2 && card.y + card.height > top + 2) {
        return true;
      }
      if (!this.externalScroller || this.homeUserScrollActive || !(detailHeight > 0) ||
        positionedRevision === this.homeLayoutRevision) return false;
      // 复用旋转重排的行定位和实测校正，让懒网格创建原卡片。动画只消费之后读到的真实封面矩形。
      this.homeAnchorIndex = index;
      this.homeAnchorTop = 0;
      this.homeCardDetailHeight = detailHeight;
      this.homeAnchorViewportWidth = 0;
      positionedRevision = this.beginHomeRelayout();
      this.finishHomeRelayout(positionedRevision);
      return false;
    };
  }

  private onCardClick(item: RecommendItem, flight?: CoverFlight) {
    this.playbackListPrefetch.pause();
    // 自动记录点击播放的视频（用于去重）
    this.autoRecordWatched(item);
    // 保存被点击的轮播索引（页面隐藏时 autoPlay 会改变 currentSwiperIndex）
    this.clickedCarouselIndex = this.animatedSwiperIndex;
    // 矩形在点击这一帧同步取；首页 Exit 非零时长会把真实首页留在播放页下面。
    const rect: HomeCardMorphRect | undefined =
      HomeCardMorph.enabled() ? this.readCardCoverRect(item) : undefined;
    const coverPixel: image.PixelMap | undefined = !flight && rect !== undefined && HomeCardMorph.enabled()
      ? this.captureCardCoverPixel(item) : undefined;
    const armed = this.armHomeCardMorph(item, rect, coverPixel, flight);
    this.openVideoPage(item, armed ? HomeCardMorph.generation : 0);
  }

  /** 真正的跳转（原 onCardClick 后半段，参数与时机不变）。 */
  private openVideoPage(item: RecommendItem, homeCoverGeneration: number) {

    // ⭐ 番剧卡片（App 推荐 feed 的 bangumi）：走 PGC 入口，
    //   避免把分集/季id当 aid 传入播放页被解析成撞号的 UGC 视频
    if (item.pgcEpId > 0) {
      AppNavigation.pushUrl({
        url: 'pages/VideoPlayerPage',
        params: {
          homeCoverGeneration,
          epId: item.pgcEpId,
          // ⭐ 一并带上 seasonId：PGC 心跳（type=4）缺 sid 会被 B 站静默丢弃，
          //   只传 epId 时播放页才需要多打一次季接口反查
          seasonId: item.pgcSeasonId,
          title: item.title,
          coverUrl: item.coverUrl,
          duration: item.duration
        }
      }).catch((err: Error) => logError(`跳转播放页失败: ${err.message}`));
      return;
    }
    if (item.pgcSeasonId > 0) {
      AppNavigation.pushUrl({
        url: 'pages/VideoPlayerPage',
        params: {
          homeCoverGeneration,
          mediaId: item.pgcSeasonId,
          title: item.title,
          coverUrl: item.coverUrl,
          duration: item.duration
        }
      }).catch((err: Error) => logError(`跳转播放页失败: ${err.message}`));
      return;
    }

    // 点击即开始取详情和播放地址，与页面转场并行；播放页复用进行中的请求。
    prefetchVideoPlayback(item.id.startsWith('BV') ? item.id : (item.aid > 0 ? String(item.aid) : item.id), item.cid,
      AppStorage.get<number>('defaultVideoQn') ?? 116);

    AppNavigation.pushUrl({
      url: 'pages/VideoPlayerPage',
      params: {
        homeCoverGeneration,
        bvid: item.id,
        feedMode: this.recommendLayout === 'waterfall' &&
          AppStorage.get<boolean>('waterfallPortraitFeed') === true &&
          item.videoWidth > 0 && item.videoHeight > item.videoWidth,
        aid: item.aid,  // ⭐ App API 的项只有 aid，没有 bvid
        cid: item.cid,
        title: item.title,
        ownerName: item.ownerName,
        ownerFace: item.ownerFace,
        duration: item.duration,
        pubdate: item.pubdate,
        view: item.playCount,
        videoWidth: item.videoWidth,
        videoHeight: item.videoHeight,
        coverUrl: item.coverUrl
      }
    }).catch((err: Error) => logError(`跳转播放页失败: ${err.message}`));
  }

  /**
   * ⭐ 显示视频菜单（底部弹窗）
   */
  private showVideoMenu(item: RecommendItem): void {
    void VideoCardMenu.show(this.getUIContext(), item.title, item.pgcSeasonId > 0 ? '' : item.id,
      item.ownerMid, this.isDarkMode, item.ownerName);
  }

  /**
   * ⭐ 处理不感兴趣
   */
  private async handleDislike(item: RecommendItem): Promise<void> {
    try {
      // 1. 发送反馈到B站
      const result = await sendDislikeFeedback(item.id, 1);

      // 2. 无论API成功与否，都本地移除（即使B站服务不可用，也立即生效）
      this.removeVideoFromList(item.id);

      // 3. 加入本地去重集合（带时间戳）
      this.watchedVideoIds.set(item.id, Date.now());
      this.seenVideosDirty = true;  // ⭐ 标记脏数据，使 saveSeenVideos 真正写入持久化
      await this.saveSeenVideos();  // 保存到持久化存储

      // 4. ⭐ 同步到 UserBehaviorService 的 AppStorage Set，使 filterRecommendList 也能过滤
      UserBehaviorService.addWatchedVideo(item.id);

      if (result.success) {
        this.getUIContext().getPromptAction().showToast({ message: '已减少此类推荐', duration: 1500 });
        logInfo(`[不感兴趣] ✅ ${item.id} - ${item.title}`);
      } else {
        this.getUIContext().getPromptAction().showToast({ message: '已移除（服务器反馈暂不可用）', duration: 1500 });
        logInfo(`[不感兴趣] ⚠️ 本地移除 ${item.id}（${result.message}）`);
      }
    } catch (err) {
      logError(`[不感兴趣] 异常: ${err}`);
      // 即使异常也尝试本地移除
      try {
        this.removeVideoFromList(item.id);
      } catch (_) { }
      this.getUIContext().getPromptAction().showToast({ message: '已移除', duration: 1500 });
    }
  }
  /**
   * ⭐ 屏蔽UP主
   */
  private async handleBlockUploader(item: RecommendItem): Promise<void> {
    try {
      // 1. 发送反馈到B站（传入bvid和UP主mid）
      const result = await sendDislikeUpFeedback(item.id, item.ownerMid);

      // 2. ⭐ 添加到本地屏蔽列表（持久化存储）
      UserBehaviorService.addBlockedUploader(item.ownerMid, item.ownerName);

      // 3. 从列表中移除该UP主的所有视频
      this.removeVideosByUploader(item.ownerMid);

      if (result.success) {
        this.getUIContext().getPromptAction().showToast({ message: `已屏蔽 ${item.ownerName}`, duration: 1500 });
        logInfo(`[屏蔽UP主] ✅ ${item.ownerMid} - ${item.ownerName}`);
      } else {
        this.getUIContext().getPromptAction().showToast({ message: `已本地屏蔽 ${item.ownerName}`, duration: 1500 });
        logInfo(`[屏蔽UP主] ⚠️ 本地屏蔽 ${item.ownerMid}（${result.message}）`);
      }
    } catch (err) {
      logError(`[屏蔽UP主] 异常: ${err}`);
      // 即使异常也尝试本地屏蔽
      try {
        UserBehaviorService.addBlockedUploader(item.ownerMid, item.ownerName);
        this.removeVideosByUploader(item.ownerMid);
      } catch (_) { }
      this.getUIContext().getPromptAction().showToast({ message: `已本地屏蔽 ${item.ownerName}`, duration: 1500 });
    }
  }

  /**
   * ⭐ 拉黑UP主（API拉黑）
   */
  private async handleBlacklistUploader(item: RecommendItem): Promise<void> {
    try {
      const result = await blacklistUploader(Number(item.ownerMid));
      if (result) {
        // 拉黑成功，也加入本地屏蔽列表
        UserBehaviorService.addBlockedUploader(item.ownerMid, item.ownerName);
        this.removeVideosByUploader(item.ownerMid);
        this.getUIContext().getPromptAction().showToast({ message: `已拉黑 ${item.ownerName}`, duration: 1500 });
        logInfo(`[拉黑UP主] ${item.ownerMid} - ${item.ownerName}`);
      } else {
        this.getUIContext().getPromptAction().showToast({ message: '拉黑失败，请检查登录状态', duration: 2000 });
      }
    } catch (err) {
      this.getUIContext().getPromptAction().showToast({ message: '操作失败', duration: 1500 });
    }
  }

  /**
   * ⭐ 标记为看过类似视频
   */
  private async handleSeenBefore(item: RecommendItem): Promise<void> {
    // 加入本地去重集合
    this.watchedVideoIds.set(item.id, Date.now());
    await this.saveSeenVideos();  // 保存到持久化存储

    // 从列表中移除
    this.removeVideoFromList(item.id);

    try {
      this.getUIContext().getPromptAction().showToast({ message: '已标记为看过', duration: 1500 });
    } catch (err) {
      logWarn(`showToast 异常: ${errMsg(err)}`);
    }
  }

  /**
   * ⭐ 从列表中移除单个视频
   */
  private removeVideoFromList(bvid: string) {
    const items = this.dataSource.getRawItems();
    const newItems = items.filter(item => item.id !== bvid);
    this.dataSource.reloadItems(newItems);
  }

  /**
   * ⭐ 移除某UP主的所有视频
   */
  private removeVideosByUploader(mid: string) {
    const items = this.dataSource.getRawItems();
    const newItems = items.filter(item => item.ownerMid !== mid);
    this.dataSource.reloadItems(newItems);
  }

  private formatPlayCount(count: number): string {
    if (count >= 100000000) return (count / 100000000).toFixed(1) + '亿';
    if (count >= 10000) return (count / 10000).toFixed(1) + '万';
    return count.toString();
  }

  private columnPreferenceKey(): string {
    return (this.viewportWidth >= 600 ? 'homeTabletColumnCount' : 'homeColumnCount') +
      (this.isLandscape ? 'Landscape' : 'Portrait');
  }

  private maximumColumns(): number {
    return this.viewportWidth >= 600 ? Math.min(6, Math.floor(this.viewportWidth / 150)) :
      (this.isLandscape && !this.showHomeCarouselLandscape ? 4 : 3);
  }

  /**
   * 双指缩放调整首页列数，语义与「缩放内容」保持一致：
   * 张开（scale > 1）= 放大卡片 → 减少列数；捏合（scale < 1）= 缩小卡片 → 增加列数。
   * 2026-11-09 用户反馈原实现方向相反，这里把三个分支整体翻转。
   */
  private handlePinch(scale: number) {
    let changed = false;
    if (this.viewportWidth >= 600) {
      const next = Math.max(2, Math.min(this.maximumColumns(), this.columnCount + (scale > 1.05 ? -1 : scale < 0.95 ? 1 : 0)));
      changed = next !== this.columnCount;
      this.columnCount = next;
    } else if (this.isLandscape) {
      // 轮播开启时横屏可选2-3列，关闭时3-4列
      const minCols = this.showHomeCarouselLandscape ? 2 : 3;
      const maxCols = this.showHomeCarouselLandscape ? 3 : 4;
      if (scale > 1.05 && this.columnCount > minCols) {
        this.columnCount--;
        changed = true;
      } else if (scale < 0.95 && this.columnCount < maxCols) {
        this.columnCount++;
        changed = true;
      }
    } else {
      if (scale > 1.05 && this.columnCount > 2) {
        this.columnCount = 2;
        changed = true;
      } else if (scale < 0.95 && this.columnCount < 3) {
        this.columnCount = 3;
        changed = true;
      }
    }
    if (changed) {
      this.saveCurrentColumnCount();
      try {
        this.getUIContext().getPromptAction().showToast({ message: `${this.columnCount}列`, duration: 800 });
      } catch (err) {
        logWarn(`showToast 异常: ${errMsg(err)}`);
      }
    }
  }

  /**
   * ⭐ 底部菜单弹窗内容
   */


  /**
   * ⭐ 菜单项按钮
   */
  @Builder
  MenuItemButton(text: string, onClick: () => void, isCancelButton: boolean = false) {
    Text(text)
      .fontSize(15)
      .fontColor(isCancelButton ? '#FFFFFF' : (this.isDarkMode ? '#FFFFFF' : '#000000'))
      .width('100%')
      .height(50)
      .textAlign(TextAlign.Center)
      .backgroundColor(isCancelButton ? this.customThemeColor : (this.isDarkMode ? '#2A2A2A' : '#F5F5F5'))
      .borderRadius(20)
      .onClick(() => onClick())
  }

  @State refreshReady: boolean = false;

  @Builder
  customRefreshComponent() {
    HomeRefreshIndicator({ refreshing: this.isRefreshing, ready: this.refreshReady, color: this.customThemeColor })
  }

  /**
   * ⭐ "上次看到这里" 分隔卡片
   */
  @Builder
  RefreshSeparatorCard(index: number) {
    PageSurface({ radius: 16 }) {

    Column() {
      Column() {
        Image($r('app.media.arrow_clockwise'))
          .width(40).height(40)
          .fillColor(this.customThemeColor)
          .margin({ bottom: 6 })
        Text('上次看到这里')
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.customThemeColor)
        Text('点击刷新，加载最新内容')
          .fontSize(12)
          .fontColor(this.customThemeColor)
          .opacity(0.7)
          .margin({ top: 2 })
      }
      .alignItems(HorizontalAlign.Center)
      .justifyContent(FlexAlign.Center)
      .width('100%')
      .height(100)
      .borderRadius(16)
      .opacity(this.otherCardGlassEnabled ? 0.8 : 1)
      .padding({ left: 16, right: 16 })
      .clickEffect({ level: 0, scale: 0.95 })
      .onClick(() => {
        if (!this.manualLoading) {
          // 震动反馈
          try {
            VibrateUtils.vibrateTime(20);
          } catch (_e) { }
          // 回到顶部
          if (this.externalScroller) {
            this.externalScroller.scrollTo({ xOffset: 0, yOffset: 0, animation: { duration: this.da ? 0 : 300 } });
          }
          this.manualRefresh();
        }
      })
    }
    .width('100%')
    .padding({ top: 8, bottom: 8 })
    .onVisibleAreaChange([0.5], (visible: boolean) => this.onHomeCardVisibility(index, visible))

    }
  }

  private onHomeCardVisibility(index: number, halfVisible: boolean): void {
    if (this.playbackVisibleIndexes.has(index) === halfVisible) return;
    if (halfVisible) this.playbackVisibleIndexes.add(index);
    else this.playbackVisibleIndexes.delete(index);
    if (!this.playbackHomeActive || this.playbackHomeChannel !== 2) return;
    if (halfVisible) this.requestMoreNearTail(index);
    let first = index;
    for (const candidate of this.playbackVisibleIndexes) first = Math.min(first, candidate);
    this.playbackListStart = Math.max(0, first - 2);
    this.schedulePlaybackListPrefetch();
  }

  @Builder
  RecommendationItems() {
    LazyForEach(this.dataSource, (item: RecommendItem, index: number) => {
      Stack() {
        if (item.id === this.REFRESH_SEPARATOR_ID) {
          this.RefreshSeparatorCard(index)
        } else {
          RecommendCardEntrance({
            item: item,
            coverWidth: this.cardCoverWidth(),
            layoutWidth: this.cardWidthVp(),
            waterfall: this.recommendLayout === 'waterfall',
            entranceCenterX: this.cardEntranceCenterX(index),
            entranceRows: this.entranceRows, cellIndex: index, rowColumns: this.columnCount,
            revealedCardIds: this.revealedCardIds,
            onHalfVisible: (visible: boolean): void => this.onHomeCardVisibility(index, visible),
            onCardClick: (clicked: RecommendItem, flight?: CoverFlight): void => this.onCardClick(clicked, flight),
            onLongPress: (pressed: RecommendItem): void => this.showVideoMenu(pressed)
          })
        }
      }
      .width('100%')
      .id(`home-recommend-card-${index}`)
      .onAppear(() => {
        this.autoRecordWatched(item);
        acquireDecodeSlot();
      })
      .onDisAppear(() => { this.playbackVisibleIndexes.delete(index); })
    // 元数据补齐需要更新对应项；旋转/列数变化不改变 key，保持已加载的封面。
    }, (item: RecommendItem, index: number) => `${item.id}_${index}_${item.videoWidth}x${item.videoHeight}_${item.ffCoverUrl}`)
  }

  build() {
    Stack() {
      // ★ 全页模糊封面渐变背景（由方向对应的轮播背景开关控制）
      // ⭐ 30vp 圆角裁剪：开启轮播背景时，推荐页背景图与频道页统一呈圆角卡片
      if ((this.isLandscape ? this.showHomeCarouselLandscape : this.showHomeCarouselPortrait) && (this.isLandscape ? this.showCarouselBgLandscape : this.showCarouselBgPortrait)) {
        Stack() {
          if (this.lastCoverUrl) {
            Image(resizeImageUrl(this.lastCoverUrl, 640))
              .width('100%')
              .height('100%')
              .objectFit(ImageFit.Cover)
              .blur(150)
              .opacity(1 - this.bgFade)
          }
          if (this.bgCoverUrl) {
            Image(resizeImageUrl(this.bgCoverUrl, 640))
              .width('100%')
              .height('100%')
              .objectFit(ImageFit.Cover)
              .blur(150)
              .opacity(this.bgFade)
          }
          Column()
            .width('100%')
            .height('100%')
            .linearGradient({
              direction: GradientDirection.Bottom,
              colors: [['rgba(0,0,0,0)', 0.3], [this.isDarkMode ? '#1A1A1A' : '#F5F5F5', 0.9]]
            })
        }
        .width('100%')
        .height('100%')
        // ⭐ 背景图仅保留顶部圆角（topLeft/topRight 由"首页轮播→背景圆角"滑块控制，默认 30，底部直角，贴合状态栏边缘）
        .borderRadius({ topLeft: this.carouselBgRadius, topRight: this.carouselBgRadius, bottomLeft: 0, bottomRight: 0 })
        .clip(true)
      }
      Refresh({ refreshing: $$this.isRefreshing, builder: this.customRefreshComponent() }) {
        Scroll(this.externalScroller!) {
          LazyColumnLayout() {
              // ★ 轮播图：播放量最高的 3 个视频 — cover-flow 风格
              // ⭐ 始终渲染（不在 else 分支），opacity 控制显隐动画
              if (this.showHomeCarouselPortrait && !this.isLandscape && !(this.isLoading && this.dataSource.totalCount() === 0)) {
                Stack() {
                  // ★ 渐变网点装饰层（轮播加载完成后渐显）
                  // ⭐ opacity 取两者之积：dotsOpacity=触摸/翻页/加载的显隐（400/600/800ms 缓动），
                  //    carouselDotsFade=上滑时按滚动位移淡出（与标题胶囊同曲线）。详见状态声明处注释。
                  Image($r('app.media.gradient_dots'))
                    .width('65%')
                    .aspectRatio(1)
                    .objectFit(ImageFit.Cover)
                    .position({ x: '17.5%', y: homeHeaderContentHeight(HOME_SEARCH_ROW_HEIGHT) })
                    .scale({ x: 1.55, y: 1.55 })
                    .opacity(this.dotsOpacity * this.carouselDotsFade)
                    .animation({ expectedFrameRateRange: { min: 60, max: 120, expected: 120 }, duration: 800, curve: Curve.FastOutSlowIn })
                    .hitTestBehavior(HitTestMode.Transparent)
                  Swiper(this.portraitSwiperController) {
                  ForEach(this.banners, (item: RecommendItem, index: number) => {
                    Column() {
                      Stack({ alignContent: Alignment.Bottom }) {
                        Image(resizeImageUrl(item.coverUrl, 960))
                          .width('100%')
                          .aspectRatio(16 / 9)
                          .objectFit(ImageFit.Cover)
                          .borderRadius(this.cardListBorderRadius)
                          .backgroundColor('#E0E0E0')
                          .blur(index === this.animatedSwiperIndex ? 0 : 6)
                          .border({
                            width: this.cardTransparentStyle ? this.cardBorderWidth : 0,
                            color: this.cardTransparentStyle
                              ? (this.isDarkMode ? `rgba(255,255,255,${this.cardBorderOpacity / 100})` : 'rgba(255,255,255,0.25)')
                              : Color.Transparent
                          })
                          .align(Alignment.Top)

                      }
                      .width('100%')
                      .borderRadius(this.cardListBorderRadius)
                      .clip(true)
                      // ★ 标题（居中）沉浸光感胶囊遮罩 — 与左上角导航胶囊同款 HdsMiniBarButton 系统材质
                      // Stack 包裹：@BuilderParam 尾随闭包组件不能直接链式挂通用属性
                      Stack({ alignContent: Alignment.Center }) {
                        HdsMiniBarButton({
                          barWidth: this.resolveCarouselTitleBarWidth(),
                          barHeight: this.carouselTitleCapsuleHeight,
                          contentPadding: 4,
                          materialType: GlassMaterial.hdsType(),
                          materialLevel: GlassMaterial.hdsLevel(true),
                          barOverlap: true,
                          barPosition: BarPosition.End,
                          onButtonClick: (): void => {
                            this.onCardClick(item)
                          }
                        }) {
                          Text(item.title)
                            .fontSize(this.carouselTitleFontSize)
                            .fontWeight(this.resolveCarouselTitleFontWeight())
                            .fontColor(this.isDarkMode ? '#FFFFFF' : '#000000')
                            .maxLines(1)
                            .textOverflow({ overflow: TextOverflow.Ellipsis })
                            .letterSpacing(this.carouselTitleLetterSpacing)
                            .textAlign(TextAlign.Center)
                            .width('100%')
                        }
                      }
                      // 与导航胶囊一致：外层不裁剪，避免 Swiper/容器裁剪影响沉浸光感阴影
                      .clip(false)
                      .margin({ top: 12 })
                      .opacity(index === this.currentSwiperIndex ? this.carouselTitleOpacity : 0)
                      .animation({ expectedFrameRateRange: { min: 60, max: 120, expected: 120 }, duration: 800, curve: Curve.FastOutSlowIn })
                    }
                    .width('100%')
                    .scale({
                      x: index === this.animatedSwiperIndex ? 1.0 : 0.85,
                      y: index === this.animatedSwiperIndex ? 1.0 : 0.85
                    })
                    .opacity(index === this.animatedSwiperIndex ? 1.0 : 0.7)
                    .animation({ expectedFrameRateRange: { min: 60, max: 120, expected: 120 }, curve: curves.springMotion(0.5, 0.85, 0) })
                    .clickEffect({ level: 0, scale: 0.9 })
                    .onClick(() => this.onCardClick(item))
                  }, (item: RecommendItem) => item.id)
                }
                .width('100%')
                .height(this.carouselHeight)
                .prevMargin(this.carouselMargin)
                .nextMargin(this.carouselMargin)
                .itemSpace(4)
                .curve(Curve.FastOutSlowIn)
                .indicator(false)
                .autoPlay(true)
                // 不裁剪子内容，避免沉浸光感胶囊阴影/光效被 Swiper 裁掉
                .clip(false)
                .interval(4000)
                .loop(true)
                .index(this.currentSwiperIndex)
                .onAnimationStart((_index: number, targetIndex: number) => {
                  this.animatedSwiperIndex = targetIndex;
                  this.lastCoverUrl = this.bgCoverUrl;
                  this.bgCoverUrl = this.banners[targetIndex].coverUrl;
                  this.bgFade = 0;
                  this.getUIContext().animateTo({ expectedFrameRateRange: { min: 60, max: 120, expected: 120 }, duration: 1000, curve: Curve.FastOutSlowIn }, () => {
                    this.bgFade = 1;
                  });
                  // 轮播开始移动时渐隐网点，为切换后的渐显做准备
                  this.getUIContext().animateTo({ expectedFrameRateRange: { min: 60, max: 120, expected: 120 }, duration: 600, curve: Curve.FastOutSlowIn }, () => {
                    this.dotsOpacity = 0;
                  });
                })
                .onChange((index: number) => {
                  this.currentSwiperIndex = index;
                  // 轮播到位后渐显网点
                  this.getUIContext().animateTo({ expectedFrameRateRange: { min: 60, max: 120, expected: 120 }, duration: 800, curve: Curve.FastOutSlowIn }, () => {
                    this.dotsOpacity = 1;
                  });
                })
                // 手动触摸时立即渐隐网点
                .onTouch((event: TouchEvent) => {
                  if (event.type === TouchType.Down) {
                    this.getUIContext().animateTo({ expectedFrameRateRange: { min: 60, max: 120, expected: 120 }, duration: 400, curve: Curve.FastOutSlowIn }, () => {
                      this.dotsOpacity = 0;
                    });
                  }
                })
                .padding({ top: this.headerContentHeight() + (this.hideStatusBar ? 0 : this.statusBarHeight), bottom: 0 })
                }
                .opacity(this.banners.length > 0 && this.carouselVisible ? 1 : 0)
                // ⭐ 轮播换代时的缩放：隐藏时缩到 CAROUSEL_HIDDEN_SCALE、可见时弹回 1.0。
                //    大小变化比纯透明度更容易被眼睛捕捉 —— 光靠 opacity 的"消失/出现"几乎看不出是一次换代。
                // ⚠️ **从 carouselVisible 派生，不另外开状态**：carouselVisible 有 6 处独立置 true 的路径
                //    （旋屏回来 / 页面重新可见 / 数据首次到位 …），独立状态只要漏掉任意一条，轮播就会
                //    永久缩在 CAROUSEL_HIDDEN_SCALE。派生之后任何路径都自动一致。
                // ⚠️ 必须写在 .animation() **之前**，让它受这条隐式动画管辖（每条 600ms 平滑）；
                //    .translate(视差) 则必须留在 .animation() 之后 —— 视差要跟手，不能有缓动。
                .scale({
                  x: this.carouselVisible ? 1 : this.CAROUSEL_HIDDEN_SCALE,
                  y: this.carouselVisible ? 1 : this.CAROUSEL_HIDDEN_SCALE
                })
                .animation({ expectedFrameRateRange: { min: 60, max: 120, expected: 120 }, duration: 600, curve: Curve.FastOutSlowIn })
                .translate({ y: this.carouselParallaxY })
                .margin({ bottom: 15 })
              }   // if showHomeCarouselPortrait
            if (this.isLoading && this.dataSource.totalCount() === 0) {
              HomeInitialLoading({ color: this.customThemeColor,
                refreshing: this.isRefreshing || this.refreshReady,
                topInset: homeHeaderTopInset(this.statusBarHeight, this.hideStatusBar, HOME_SEARCH_ROW_HEIGHT, this.isLandscape) })
            } else {
              // 外层 Scroll 提供视口，网格按可见范围创建和回收卡片。
              if (this.waterFlowKey >= 0) {
              if (this.recommendLayout === 'waterfall') {
                LazyVWaterFlowLayout() {
                  this.RecommendationItems()
                }
                .width(this.viewportWidth)
                .columnsTemplate('1fr '.repeat(this.columnCount).trim())
                .id('home-recommend-flow')
                .columnsGap(LengthMetrics.vp(this.cardListMargin)).rowsGap(LengthMetrics.vp(this.cardListMargin))
                .padding({ left: this.isLandscape && this.showHomeCarouselLandscape ? this.landscapeCarouselWidth : this.sidePadding, right: this.sidePadding, top: this.showHomeCarouselPortrait && !this.isLandscape ? 0 : this.headerContentHeight() + (this.hideStatusBar ? 0 : this.statusBarHeight), bottom: this.bottomPadding + (this.floatingBottomBar ? 84 + this.navIndicatorHeight : 0) })
                .backgroundColor('transparent')
                .clip(false)
                .gesture(PinchGesture().onActionEnd((event: GestureEvent) => this.handlePinch(event.scale)))
              } else {
                LazyVGridLayout() {
                  this.RecommendationItems()
              }
              .width(this.viewportWidth)
              .columnsTemplate('1fr '.repeat(this.columnCount).trim())
              .id('home-recommend-flow')
              .columnsGap(LengthMetrics.vp(this.cardListMargin)).rowsGap(LengthMetrics.vp(this.cardListMargin))
              .padding({ left: this.isLandscape && this.showHomeCarouselLandscape ? this.landscapeCarouselWidth : this.sidePadding, right: this.sidePadding, top: this.showHomeCarouselPortrait && !this.isLandscape ? 0 : this.headerContentHeight() + (this.hideStatusBar ? 0 : this.statusBarHeight), bottom: this.bottomPadding + (this.floatingBottomBar ? 84 + this.navIndicatorHeight : 0) })
              .backgroundColor('transparent')
              .clip(false)
              .gesture(PinchGesture().onActionEnd((event: GestureEvent) => this.handlePinch(event.scale)))
              }
              }
            }
            if (this.showPaginationFooter && this.isLoadingMore) {
              Row() { LoadingProgress().width(24).height(24).color(this.customThemeColor); Text('努力获取新内容...').fontSize(12).fontColor(this.pageWallpaperEnabled ? (this.isDarkMode ? '#C9CDD3' : '#50545A') : '#999999').margin({ left: 8 }) }
              .width('100%').height(40).justifyContent(FlexAlign.Center).backgroundColor('transparent')
            } else if (this.showPaginationFooter && this.paginationNeedsRetry) {
              Text('加载未完成，点击重试')
                .fontSize(12).fontColor(this.customThemeColor).width('100%').height(40).textAlign(TextAlign.Center)
                .onClick(() => { void this.loadMore(true); })
            } else if (!this.hasMore && this.dataSource.totalCount() > 0) {
              Text('没有更多推荐了，试试“换一批”')
                .fontSize(12).fontColor(this.pageWallpaperEnabled ? (this.isDarkMode ? '#C9CDD3' : '#50545A') : '#999999').width('100%').height(40).textAlign(TextAlign.Center)
            }
          }.width('100%').clip(false)
        }
        .scrollBar(BarState.Off).edgeEffect(EdgeEffect.Spring).backgroundColor('transparent')
        .align(Alignment.TopStart)
        .id('home-recommend-scroll')
        .onSizeChange(() => {
          if (this.feedLaidOut) return;
          this.feedLaidOut = true;
          if (this.feedSearchHeight === 0) this.alignFeedStart();
        })
        .onWillScroll((_, yOffset: number, _state: ScrollState, source: ScrollSource) => {
          // A column change can put earlier videos in the anchor's new row.
          // Only a subsequent user scroll may replace the reading anchor.
          const userScroll = source === ScrollSource.DRAG || source === ScrollSource.FLING ||
              source === ScrollSource.OTHER_USER_INPUT || source === ScrollSource.SCROLL_BAR ||
              source === ScrollSource.SCROLL_BAR_FLING;
          if (userScroll && this.homeSettleTimer >= 0) {
            this.cancelHomeSettle();
            this.homeLayoutRevision++;
            this.homeLayoutPending = false;
          }
          this.homeAnchorNeedsUpdate = !this.homeLayoutPending && userScroll;
          if (this.homeAnchorNeedsUpdate) this.homeUserScrollActive = true;
          if (this.homeAnchorNeedsUpdate && yOffset < 0 && this.showPaginationFooter) {
            this.showPaginationFooter = false;
          }
          if (this.homeLayoutPending || !AppStorage.get<boolean>('homeFeedActive') || yOffset === 0 || AppStorage.get<number>('homeChannelIndex') !== 2) return;
          this.playbackListPrefetch.noteHomeScroll();
          if (this.showHomeCarouselPortrait && !this.isLandscape) {
            const absoluteOffset = this.externalScroller!.currentOffset().yOffset;
            this.carouselParallaxY = absoluteOffset * 0.2;
            this.carouselTitleOpacity = Math.max(0, 1 - absoluteOffset / 50);
            this.carouselDotsFade = this.carouselTitleOpacity;
          }

          const hidden = this.barScrollTracker.update(yOffset, source);
          if (hidden !== undefined) {
            AppStorage.set('homeBarsHidden', hidden);
          }
        })
        .onDidScroll(() => {
          const offset = Math.max(0, this.externalScroller!.currentOffset().yOffset);
          if (this.homeScrollOffset !== offset) this.homeScrollOffset = offset;
          if (!this.homeLayoutPending && offset === 0) this.homeAnchorIndex = -1;
          else if (this.homeAnchorNeedsUpdate) this.rememberHomeAnchor(offset);
          this.homeAnchorNeedsUpdate = false;
        })
        .onTouch((event: TouchEvent) => {
          if (event.type === TouchType.Down) this.pendingFeedStart = false;
          const hidden = this.barScrollTracker.onTouch(event);
          if (hidden !== undefined) AppStorage.set('homeBarsHidden', hidden);
          AppNavigation.onChannelTouch(2, event);
        })
        .onScrollStart(() => {
          this.onCardScrolling?.(true);
          AppNavigation.setChannelScrolling(2, true);
        })
        .onScrollStop(() => {
          this.onCardScrolling?.(false);
          AppNavigation.setChannelScrolling(2, false);
          if (!this.homeUserScrollActive) return;
          this.homeUserScrollActive = false;
          const revision = this.homeLayoutRevision;
          // onDidScroll can run before the last native position update. Read
          // the settled frame once, so the final fling pixels survive rotation.
          this.afterHomeLayout(() => {
            if (revision === this.homeLayoutRevision && this.isPageActive) this.rememberHomeAnchor();
          });
        })
        .onReachEnd(() => {
          if (this.dataSource.totalCount() === 0 || !this.hasMore) return;
          void this.loadMore();
          this.showPaginationFooter = this.isLoadingMore || this.paginationNeedsRetry;
        })
      }
      .onStateChange((refreshStatus: RefreshStatus) => {
        this.refreshReady = refreshStatus === RefreshStatus.OverDrag;
      })
      .onRefreshing(() => this.onRefresh())
      .width('100%')
      .height('100%')
      .backgroundColor('transparent')
      // ★ 横屏：左侧固定悬浮轮播图（不随滚动移动）
      if (this.isLandscape && this.showHomeCarouselLandscape && this.banners.length > 0) {
        Column() {
          Swiper(this.landscapeSwiperController) {
            ForEach(this.banners, (item: RecommendItem, index: number) => {
              Column() {
                // ⭐ 封面图
                Stack({ alignContent: Alignment.Bottom }) {
                  Image(resizeImageUrl(item.coverUrl, 960))
                    .width('100%')
                    .aspectRatio(16 / 9)
                    .objectFit(ImageFit.Cover)
                    .borderRadius(this.cardListBorderRadius)
                    .backgroundColor('#E0E0E0')
                    .blur(index === this.animatedSwiperIndex ? 0 : 6)
                    .border({
                      width: this.cardTransparentStyle ? this.cardBorderWidth : 0,
                      color: this.cardTransparentStyle
                        ? (this.isDarkMode ? `rgba(255,255,255,${this.cardBorderOpacity / 100})` : 'rgba(255,255,255,0.25)')
                        : Color.Transparent
                    })
                    .align(Alignment.Top)
                }
                .width('100%')
                .borderRadius(this.cardListBorderRadius)
                .clip(true)
                // ⭐ 标题 — 渐显
                Text(item.title)
                  .fontFamily('OhosThemeFont')
                  .fontSize(16)
                  .fontWeight(FontWeight.Bolder)
                  .fontColor(this.isDarkMode ? '#FFFFFF' : '#FFFFFF')
                  .opacity(index === this.animatedSwiperIndex ? 0.85 : 0)
                  .animation({ expectedFrameRateRange: { min: 60, max: 120, expected: 120 }, duration: 800, curve: Curve.FastOutSlowIn })
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .width('100%')
                  .textAlign(TextAlign.Center)
                  .padding({ top: 8, left: 4, right: 4 })
              }
              .width('100%')
              .scale({
                x: index === this.animatedSwiperIndex ? 1.0 : 0.88,
                y: index === this.animatedSwiperIndex ? 1.0 : 0.88
              })
              .opacity(index === this.animatedSwiperIndex ? 1.0 : 0.7)
              .animation({ expectedFrameRateRange: { min: 60, max: 120, expected: 120 }, curve: curves.springMotion(0.5, 0.85, 0) })
              .clickEffect({ level: 0, scale: 0.9 })
              .onClick(() => this.onCardClick(item))
            }, (item: RecommendItem) => item.id)
          }
          .width('100%')
          .height('100%')
          .vertical(true)
          .index(this.currentSwiperIndex)
          .prevMargin(this.landscapeCarouselMargin)
          .nextMargin(this.landscapeCarouselMargin)
          .itemSpace(4)
          .curve(Curve.FastOutSlowIn)
          .indicator(false)
          .autoPlay(true)
          .interval(4000)
          .loop(true)
          .onAnimationStart((_index: number, targetIndex: number) => {
            this.animatedSwiperIndex = targetIndex;
            this.lastCoverUrl = this.bgCoverUrl;
            this.bgCoverUrl = this.banners[targetIndex].coverUrl;
            this.bgFade = 0;
            this.getUIContext().animateTo({ expectedFrameRateRange: { min: 60, max: 120, expected: 120 }, duration: 1000, curve: Curve.FastOutSlowIn }, () => {
              this.bgFade = 1;
            });
          })
          .onChange((index: number) => {
            this.currentSwiperIndex = index;
          })
        }
        .width(this.landscapeCarouselWidth)
        .height('100%')
        .position({ x: 0, y: 0 })
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP])
        .padding({ left: this.sidePadding, right: this.sidePadding, top: 0, bottom: 0 })
        .opacity(this.landscapeCarouselVisible ? 1 : 0)
        // ⭐ 横屏轮播换代加缩放：原先横屏只有纯透明度淡出淡入，观感上"看不出是一次换代"
        //    （竖屏那边同时有缩放 + 弹簧过冲，所以更明显）。此处只补缩放，与竖屏用同一个
        //    CAROUSEL_HIDDEN_SCALE；淡入曲线不动 —— 那条隐式动画(600ms)还管着宽度变化，
        //    换成弹簧会连宽度一起弹跳，属于另一件事。
        //    ⚠️ 必须写在 .animation() **之前**：节点自带的 .animation() 只管它前面声明的属性，
        //      否则缩放不受它管辖、与透明度的时长对不上（这与竖屏那条的顺序要求同源）。
        .scale({
          x: this.landscapeCarouselVisible ? 1 : this.CAROUSEL_HIDDEN_SCALE,
          y: this.landscapeCarouselVisible ? 1 : this.CAROUSEL_HIDDEN_SCALE
        })
        .animation({ expectedFrameRateRange: { min: 60, max: 120, expected: 120 }, duration: 600, curve: Curve.FastOutSlowIn })
        .hitTestBehavior(HitTestMode.Default)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor('transparent')
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
    .onSizeChange((_old: SizeOptions, size: SizeOptions) => {
      this.updateHomeViewport(Number(size.width), Number(size.height));
    })
  }
}
