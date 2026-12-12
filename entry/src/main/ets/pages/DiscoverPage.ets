import { alignHomeFeedStart } from '../utils/HomeFeedStart';
import { scrollHomeFeedToTop } from '../utils/HomeScrollOffset';
import { armChannelCover } from '../services/HomeCardMorphSource';
import { HomeChannelReadingPosition } from '../utils/HomeChannelReadingPosition';
import { HomeEntranceRows } from '../utils/HomeEntranceRows';
import { resizeImageUrl } from '../utils/ImageUrl';
import { HomeInitialLoading } from '../components/HomeInitialLoading';
import { HomeChannelCardEntrance } from '../components/HomeChannelCardEntrance';
import { pageBackgroundColor } from '../utils/SurfaceColors';
import { HOME_SEARCH_ROW_HEIGHT, homeHeaderTopInset } from '../utils/HomeHeaderLayout';
import { VideoCardMenu } from '../services/VideoCardMenu';
import { VideoCardFeedback } from '../services/VideoCardFeedback';
import { VideoListItem, videoListPublished } from '../components/VideoListItem';
import { HomeFeedBarScrollTracker } from '../utils/HomeFeedBarScrollTracker';
import { HomeRefreshIndicator } from '../components/HomeRefreshIndicator';
// DiscoverPage.ets - 热门横向列表：四成宽封面、双行标题、UP与播放时间。
// 使用媒体查询监听横竖屏变化，响应式更新列表列数。
import { common } from '@kit.AbilityKit';
import { logInfo, logWarn, logError, errMsg } from '../utils/Logger';
import { window, mediaquery } from '@kit.ArkUI';
import { AppNavigation } from '../services/AppNavigation';
import { getPopularVideos, blacklistUploader, prefetchVideoPlayback } from '../api/BilibiliApi';
import { RecommendItem } from '../model/RecommendItem';
import { sendDislikeFeedback, sendDislikeUpFeedback } from '../api/FeedbackService';
import { UserBehaviorService } from '../services/UserBehaviorService';
import { FirstScreenDataSource } from '../model/FirstScreenDataSource';
import { PlaybackListPrefetch } from '../services/PlaybackListPrefetch';
import { PlaybackViewportFrameCallback } from '../utils/PlaybackViewportFrameCallback';

@Component({ freezeWhenInactive: true })
export struct DiscoverPage {
  onCardRefreshState?: (refreshing: boolean) => void;
  onCardScrolling?: (scrolling: boolean) => void;
  @Prop prepareOffscreenRows: boolean = true;
  private entranceRows: HomeEntranceRows = new HomeEntranceRows();
  private readingPosition: HomeChannelReadingPosition = new HomeChannelReadingPosition();
  private revealedCardIds: Set<string> = new Set<string>();
  @StorageLink('pageWallpaperEnabled') pageWallpaperEnabled: boolean = false;
  // ★ 由父组件传入，供 Scroll 组件和 HdsNavigation.bindToScrollable 使用
  externalScroller: Scroller = new Scroller();
  @StorageLink('isDarkMode') isDarkMode: boolean = false;
  @StorageLink('cardListMargin') cardListMargin: number = 12;
  @StorageLink('navIndicatorHeight') navIndicatorHeight: number = 0;
  @StorageLink('floatingBottomBar') floatingBottomBar: boolean = true;
  @StorageProp('reselectHomeChannel3') @Watch('onReselectHome') reselectHomeFlag: number = 0;
  @StorageLink('hideStatusBar') hideStatusBar: boolean = false;
  @StorageLink('pageShowCounter') @Watch('onPageShowReset') pageShowCounter: number = 0;
  @StorageLink('refreshDiscoverFlag') @Watch('onRefreshDiscoverFlagChange') refreshDiscoverFlag: number = 0;
  @StorageLink('homeScrollOffset') homeScrollOffset: number = 0;
  @StorageLink('customThemeColor') customThemeColor: string = '#007DFF';
  @StorageLink('da') da: boolean = false;
  // 滚动隐藏底栏相关
  private barScrollTracker: HomeFeedBarScrollTracker = new HomeFeedBarScrollTracker(HOME_SEARCH_ROW_HEIGHT);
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
    const settled = alignHomeFeedStart(scroller, this.feedSearchHeight, homeHeaderTopInset(this.statusBarHeight, this.hideStatusBar, HOME_SEARCH_ROW_HEIGHT, this.landscapeHeader, this.homeBlurHeader));
    if (!settled && ++this.feedStartAttempts < 24) {
      this.pendingFeedStart = true;
      this.getUIContext().postFrameCallback(new PlaybackViewportFrameCallback(() => {
        if (this.pendingFeedStart) this.applyFeedStart();
      }));
    }
  }

  @Prop @Watch('alignFeedStart') feedSearchHeight: number = HOME_SEARCH_ROW_HEIGHT;
  @StorageProp('isLandscape') landscapeHeader: boolean = false;
  // List 调大 contentStartOffset 时会保留第一项的旧位置，沿用首屏校准，深处阅读位置不动。
  @StorageProp('homeBlurHeader') @Watch('alignFeedStart') homeBlurHeader: boolean = true;
  @StorageLink('statusBarHeight') statusBarHeight: number = 0;
  private dataSource: FirstScreenDataSource<RecommendItem> = new FirstScreenDataSource<RecommendItem>();
  @State @Watch('onFeedLoaded') isLoading: boolean = true;
  @State isLoadingMore: boolean = false;
  @State isRefreshing: boolean = false;
  @State pageNum: number = 1;
  @State isLandscape: boolean = false;      // 当前是否横屏
  @State columnCount: number = 1;           // 600vp 以上双列，窄窗口单列
  @StorageLink('cardFeedbackRevision') @Watch('onCardFeedbackChange') feedbackRevision: number = 0;

  private onCardFeedbackChange(): void {
    if (this.dataSource.removeItems(item => VideoCardFeedback.isDismissed(item.id, item.ownerMid)) > 0) {
      this.resetPlaybackViewportAfterRemoval();
    }
  }
  @State private contentWidth: number = 360;
  private pageSize: number = 20;
  private hasMore: boolean = true;
  private isPageActive: boolean = true;
  private playbackListPrefetch: PlaybackListPrefetch = new PlaybackListPrefetch(() => this.isPageActive &&
    AppStorage.get<boolean>('homeFeedActive') === true && AppStorage.get<number>('homeChannelIndex') === 3,
    () => 'home:popular');
  private playbackVisibleIndexes: Set<number> = new Set();
  private playbackFirstIndex: number = 0;
  private playbackPrefetchScheduled: boolean = false;
  @StorageLink('homeFeedActive') @Watch('syncPlaybackListPrefetch') playbackHomeActive: boolean = false;
  @StorageLink('homeChannelIndex') @Watch('syncPlaybackListPrefetch') playbackHomeChannel: number = 2;

  private syncPlaybackListPrefetch(): void {
    if (!this.isPageActive || !this.playbackHomeActive || this.playbackHomeChannel !== 3) {
      this.playbackListPrefetch.pause();
      return;
    }
    const items = this.dataSource.getRawItems();
    const visibleIndexes = Array.from(this.playbackVisibleIndexes).sort((left: number, right: number) => left - right);
    if (visibleIndexes.length > 0) this.playbackFirstIndex = visibleIndexes[0];
    const start = Math.max(0, Math.min(this.playbackFirstIndex, Math.max(0, items.length - 1)));
    const visible: RecommendItem[] = [];
    for (const index of visibleIndexes) {
      const item = items[index];
      if (item !== undefined) visible.push(item);
    }
    this.playbackListPrefetch.updateViewport(visible, items.slice(start, start + 8),
      AppStorage.get<number>('defaultVideoQn') ?? 116);
  }

  private schedulePlaybackListPrefetch(): void {
    if (this.playbackPrefetchScheduled) return;
    this.playbackPrefetchScheduled = true;
    this.getUIContext().postFrameCallback(new PlaybackViewportFrameCallback(() => {
      this.playbackPrefetchScheduled = false;
      this.syncPlaybackListPrefetch();
    }));
  }

  private resetPlaybackViewportAfterRemoval(): void {
    this.playbackVisibleIndexes.clear();
    this.playbackFirstIndex = 0;
    this.schedulePlaybackListPrefetch();
  }

  // 底部弹窗相关状态

  // 媒体查询监听器
  private landscapeListener: mediaquery.MediaQueryListener | null = null;

  // 入场动画相关

  async aboutToAppear() {
    this.getStatusBarHeight();
    await this.initOrientationAndMediaQuery();
    this.loadData(true);
  }

  aboutToDisappear() {
    this.readingPosition.reset();
    this.playbackListPrefetch.pause();
    // 移除媒体查询监听
    if (this.landscapeListener) {
      this.landscapeListener.off('change');
      this.landscapeListener = null;
    }
  }

  onPageShow() {
    this.isPageActive = true;
    this.syncPlaybackListPrefetch();
    // 重新检查方向，确保从播放器返回后方向正确
    this.updateOrientationFromWindow();
  }

  onPageHide() {
    this.isPageActive = false;
    this.playbackListPrefetch.pause();
  }

  onPageShowReset() {
    this.isRefreshing = false;
    this.refreshReady = false;
  }

  @Watch('onHideStatusBarChange')
  @StorageLink('hideStatusBar') watchHideStatusBarLink: boolean = false;

  private onHideStatusBarChange() {
    if (this.hideStatusBar) {
      this.statusBarHeight = 0;
    } else {
      const cached = AppStorage.get<number>('realStatusBarHeight');
      if (cached && cached > 0) {
        this.statusBarHeight = cached;
      } else {
        this.getStatusBarHeight();
      }
    }
  }

  private onReselectHome(): void {
    if (!AppStorage.get<boolean>('homeFeedActive') || AppStorage.get<number>('homeChannelIndex') !== 3) return;
    this.readingPosition.reset();
    const scroller = this.externalScroller;
    if (scroller && !scrollHomeFeedToTop(scroller, this.da, homeHeaderTopInset(this.statusBarHeight, this.hideStatusBar, HOME_SEARCH_ROW_HEIGHT, this.landscapeHeader, this.homeBlurHeader))) {
      this.isRefreshing = true;
    }
  }

  private onRefreshDiscoverFlagChange() {
    this.isRefreshing = true;
  }

  // 通过窗口属性更新方向（用于手动触发）
  private updateOrientationFromWindow() {
    const mainWindow = AppStorage.get<window.Window>('mainWindow');
    if (mainWindow) {
      try {
        const props = mainWindow.getWindowProperties();
        const newIsLandscape = props.windowRect.width > props.windowRect.height;
        if (this.isLandscape !== newIsLandscape) {
          this.isLandscape = newIsLandscape;
          this.updateColumnCount();
        }
      } catch (err) {
        logWarn(`updateOrientationFromWindow 异常: ${errMsg(err)}`);
      }
    }
  }

  // 初始化方向并注册媒体查询监听
  private async initOrientationAndMediaQuery() {
    // 获取当前方向（优先从 AppStorage，取不到则直接从 context 获取）
    let mainWindow = AppStorage.get<window.Window>('mainWindow');
    if (!mainWindow) {
      try {
        const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
        mainWindow = await window.getLastWindow(context);
      } catch (e) {
        logWarn('[DiscoverPage] 无法获取窗口对象:', e);
      }
    }
    if (mainWindow) {
      try {
        const props = mainWindow.getWindowProperties();
        this.isLandscape = props.windowRect.width > props.windowRect.height;
        this.updateColumnCount();
        logInfo(`[DiscoverPage] 初始方向: ${this.isLandscape ? '横屏' : '竖屏'}, 列数=${this.columnCount}`);
      } catch (err) {
        logWarn(`initOrientationAndMediaQuery 异常: ${errMsg(err)}`);
      }
    }

    // 注册媒体查询监听横竖屏变化（官方推荐方式）
    const mediaQuery = this.getUIContext().getMediaQuery();
    this.landscapeListener = mediaQuery.matchMediaSync('(orientation: landscape)');
    this.landscapeListener.on('change', (result: mediaquery.MediaQueryResult) => {
      if (!this.isPageActive) return;
      const newIsLandscape = result.matches;
      if (this.isLandscape !== newIsLandscape) {
        this.isLandscape = newIsLandscape;
        this.updateColumnCount();
        logInfo(`[DiscoverPage] 方向变化，横屏=${this.isLandscape}, 列数=${this.columnCount}`);
      }
    });
  }

  private updateColumnCount() {
    this.columnCount = this.contentWidth >= 600 ? 2 : 1;
  }

  private async loadData(refresh: boolean = false) {
    if (refresh) {
      this.onCardRefreshState?.(true);
      this.readingPosition.reset();
      this.pageNum = 1;
      this.hasMore = true;
      this.isLoading = true;
      this.isRefreshing = this.isRefreshing || this.dataSource.totalCount() > 0;
    } else {
      if (this.isLoadingMore || !this.hasMore) return;
      this.isLoadingMore = true;
    }
    try {
      // 规则过滤发生在接口层；整页都被过滤时继续取下一页，避免首屏直接空白。
      let filteredItems: RecommendItem[] = [];
      let lastRawCount: number = 0;
      let attempts: number = 0;
      while (attempts < 3) {
        const newItems = await getPopularVideos(this.pageNum, this.pageSize);
        lastRawCount = newItems.length;
        filteredItems = UserBehaviorService.filterBlockedUploadersOnly(newItems);
        this.pageNum++;
        attempts++;
        if (filteredItems.length > 0 || newItems.length < this.pageSize) break;
      }
      if (filteredItems.length > 0) {
        if (refresh) {
          this.playbackVisibleIndexes.clear();
          this.playbackFirstIndex = 0;
          const retainedIds = new Set(filteredItems.map((item: RecommendItem) => item.id));
          this.revealedCardIds.forEach((id: string) => {
            if (!retainedIds.has(id)) this.revealedCardIds.delete(id);
          });
          this.dataSource.replaceForViewport(filteredItems, this.columnCount, this.getUIContext());
        } else {
          this.dataSource.addItems(filteredItems);
        }
      } else {
        this.hasMore = lastRawCount >= this.pageSize;
      }
      this.isLoading = false;
      this.isRefreshing = false;
      this.isLoadingMore = false;
      this.syncPlaybackListPrefetch();
    } finally {
      if (refresh) this.onCardRefreshState?.(false);
    }
  }


  private onRefresh() {
    this.loadData(true);
  }

  private loadMore() {
    if (!this.isLoadingMore && this.hasMore && !this.isRefreshing) {
      this.loadData(false);
    }
  }

  private coverElementId(item: RecommendItem): string {
    return `popular-cover-${item.id}`;
  }

  private onCardClick(item: RecommendItem) {
    // ⭐ 预热详情（fire-and-forget）：把加载详情的 RTT 藏在转场+播放器初始化期间
    prefetchVideoPlayback(item.id.startsWith('BV') ? item.id : (item.aid > 0 ? String(item.aid) : item.id), item.cid || 0,
      AppStorage.get<number>('defaultVideoQn') ?? 116);
    const homeCoverGeneration = armChannelCover(this.getUIContext(), 3, this.coverElementId(item), resizeImageUrl(item.coverUrl, 640));
    AppNavigation.pushUrl({
      url: 'pages/VideoPlayerPage',
      params: {
        homeCoverGeneration,
        bvid: item.id,
        aid: item.aid,  // ⭐ App API 的项只有 aid，没有 bvid
        title: item.title,
        ownerName: item.ownerName,
        coverUrl: item.coverUrl,
        cid: item.cid || 0
      }
    }).catch((err: Error) => {
      logError(`跳转播放页失败: ${err.message}`);
    });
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
      const result = await sendDislikeFeedback(item.id, 1);
      this.removeVideoFromList(item.id);
      if (result.success) {
        this.getUIContext().getPromptAction().showToast({ message: '已减少此类推荐', duration: 1500 });
        logInfo(`[不感兴趣] ✅ ${item.id} - ${item.title}`);
      } else {
        this.getUIContext().getPromptAction().showToast({ message: '已移除（服务器反馈暂不可用）', duration: 1500 });
        logInfo(`[不感兴趣] ⚠️ 本地移除 ${item.id}（${result.message}）`);
      }
    } catch (err) {
      logError(`[不感兴趣] 异常: ${err}`);
      try { this.removeVideoFromList(item.id); } catch (_) { }
      this.getUIContext().getPromptAction().showToast({ message: '已移除', duration: 1500 });
    }
  }

  /**
   * ⭐ 屏蔽UP主
   */
  private async handleBlockUploader(item: RecommendItem): Promise<void> {
    try {
      const result = await sendDislikeUpFeedback(item.id, item.ownerMid);
      UserBehaviorService.addBlockedUploader(item.ownerMid, item.ownerName);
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
    if (this.dataSource.removeItem((item: RecommendItem) => item.id === bvid)) {
      this.resetPlaybackViewportAfterRemoval();
    }
  }

  /**
   * ⭐ 移除某UP主的所有视频
   */
  private removeVideosByUploader(mid: string) {
    if (this.dataSource.removeItems((item: RecommendItem) => item.ownerMid === mid) > 0) {
      this.resetPlaybackViewportAfterRemoval();
    }
  }

  @State refreshReady: boolean = false;

  @Builder
  customRefreshComponent() {
    HomeRefreshIndicator({ refreshing: this.isRefreshing, ready: this.refreshReady, color: this.customThemeColor })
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

  private cardWidth(): number {
    return Math.max(0, (this.contentWidth - 24 - (this.columnCount - 1) * this.cardListMargin) / this.columnCount);
  }

  @Builder
  VideoCard(item: RecommendItem) {
    VideoListItem({
      titleFontSize: 14,
      availableWidth: this.cardWidth(), showDivider: false,
      title: item.title, cover: resizeImageUrl(item.coverUrl, 640), homeChannel: 3, coverElementId: this.coverElementId(item), duration: item.duration,
      videoId: item.pgcSeasonId > 0 ? '' : item.id, ownerMid: item.ownerMid,
      owner: item.ownerName, playCount: item.playCount,
      dateText: videoListPublished(item.pubdate), tag: item.rcmdReason,
      onActivate: (): void => { this.onCardClick(item); },
      onMore: () => this.showVideoMenu(item), onHold: () => this.showVideoMenu(item)
    })
    .clickEffect({ level: 0, scale: 0.9 })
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

  @Builder
  listFooter() {
    Column() {
      if (this.isLoading && this.dataSource.totalCount() === 0) {
        HomeInitialLoading({ color: this.customThemeColor, refreshing: this.isRefreshing || this.refreshReady })
      } else if (this.isLoadingMore) {
        Row({ space: 8 }) {
          LoadingProgress().width(24).height(24).color(this.customThemeColor)
          Text('加载更多...').fontSize(12).fontColor(this.pageWallpaperEnabled ? (this.isDarkMode ? '#C9CDD3' : '#50545A') : '#999999')
        }.width('100%').height(40).justifyContent(FlexAlign.Center)
      } else if (!this.hasMore && this.dataSource.totalCount() > 0) {
        Text('没有更多了').fontSize(12).fontColor(this.pageWallpaperEnabled ? (this.isDarkMode ? '#C9CDD3' : '#50545A') : '#999999')
          .width('100%').height(40).textAlign(TextAlign.Center)
      }
    }.width('100%').padding({ bottom: this.floatingBottomBar ? 100 + this.navIndicatorHeight : 16 })
  }

  build() {
    Refresh({ refreshing: $$this.isRefreshing, builder: this.customRefreshComponent() }) {
      // Keep the viewport full-height; the header clearance scrolls with the items.
      List({ scroller: this.externalScroller, space: 0 }) {
        ListItemGroup({ footer: this.listFooter }) {
          LazyForEach(this.dataSource, (item: RecommendItem, index: number) => {
            ListItem() {
              HomeChannelCardEntrance({
                cardKey: item.id, gridId: 'home-popular-grid',
                channelIndex: 3, entranceRows: this.entranceRows, cellIndex: index, rowColumns: this.columnCount,
                rowWidth: this.contentWidth - 24, columnGap: this.cardListMargin,
                readingPosition: this.readingPosition,
                revealedCardIds: this.revealedCardIds
              }) {
                this.VideoCard(item)
              }
            }
              .width(this.cardWidth())
              .onVisibleAreaChange([0], (visible: boolean) => {
                if (visible) this.playbackVisibleIndexes.add(index);
                else this.playbackVisibleIndexes.delete(index);
                if (visible || this.playbackVisibleIndexes.size > 0) this.schedulePlaybackListPrefetch();
              })
          }, (item: RecommendItem) => item.id)
        }
      }
      .lanes(this.columnCount, this.cardListMargin)
      // 保留快滑的预布局余量，避免按整屏预创建热门卡片。
      .cachedCount(this.prepareOffscreenRows ? 4 : 0)
      .id('home-popular-grid')
      .onSizeChange(() => {
        if (this.feedLaidOut) return;
        this.feedLaidOut = true;
        if (this.feedSearchHeight === 0) this.alignFeedStart();
      })
      .contentStartOffset(homeHeaderTopInset(this.statusBarHeight, this.hideStatusBar, HOME_SEARCH_ROW_HEIGHT, this.landscapeHeader, this.homeBlurHeader))
      .padding({ left: 12, right: 12 })
      .width(this.contentWidth).height('100%')
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
      .scrollBar(BarState.Off).edgeEffect(EdgeEffect.Spring)
      .onTouch((event: TouchEvent) => {
        if (event.type === TouchType.Down) this.pendingFeedStart = false;
        const hidden = this.barScrollTracker.onTouch(event);
        if (hidden !== undefined) AppStorage.set('homeBarsHidden', hidden);
        AppNavigation.onChannelTouch(3, event);
      })
      .onScrollStart(() => {
        this.onCardScrolling?.(true);
        AppNavigation.setChannelScrolling(3, true);
      })
      .onScrollStop(() => {
        this.barScrollTracker.onScrollStop();
        this.onCardScrolling?.(false);
        AppNavigation.setChannelScrolling(3, false);
        this.readingPosition.remember(this.getUIContext(), this.externalScroller,
          homeHeaderTopInset(this.statusBarHeight, this.hideStatusBar, HOME_SEARCH_ROW_HEIGHT, this.landscapeHeader, this.homeBlurHeader));
      })
      .onWillScroll((yOffset: number, _state: ScrollState, source: ScrollSource) => {
        this.readingPosition.onScroll(source);
        if (!AppStorage.get<boolean>('homeFeedActive') || yOffset === 0 || AppStorage.get<number>('homeChannelIndex') !== 3) return;
        this.playbackListPrefetch.noteHomeScroll();
        const hidden = this.barScrollTracker.update(yOffset, source);
        if (hidden !== undefined) AppStorage.set('homeBarsHidden', hidden);
      })
      .onDidScroll(() => {
        if (!AppStorage.get<boolean>('homeFeedActive') || AppStorage.get<number>('homeChannelIndex') !== 3) return;
        const offset = Math.max(0, this.externalScroller.currentOffset().yOffset);
        if (this.homeScrollOffset !== offset) this.homeScrollOffset = offset;
      })
      .onReachEnd(() => {
        if (!this.isLoadingMore && !this.isLoading && !this.isRefreshing && !this.dataSource.isPublishing() &&
          this.hasMore) this.loadMore();
      })
    }
    .onStateChange((refreshStatus: RefreshStatus) => {
      this.refreshReady = refreshStatus === RefreshStatus.OverDrag;
    })
    .onRefreshing(() => this.onRefresh())
    .width('100%')
    .height('100%')
    .onSizeChange((_old: SizeOptions, size: SizeOptions) => {
      const width = Number(size.width);
      if (!(width > 0) || width === this.contentWidth) return;
      const columns = width >= 600 ? 2 : 1;
      if (AppStorage.get<number>('homeChannelIndex') === 3 && AppStorage.get<boolean>('homeFeedActive')) {
        this.readingPosition.resize(this.getUIContext(), this.externalScroller,
          homeHeaderTopInset(this.statusBarHeight, this.hideStatusBar, HOME_SEARCH_ROW_HEIGHT, this.landscapeHeader, this.homeBlurHeader), columns,
          (width - 24 - (columns - 1) * this.cardListMargin) / columns, 0);
      }
      this.contentWidth = width;
      this.columnCount = columns;
    })
    .backgroundColor(this.pageWallpaperEnabled ? Color.Transparent : pageBackgroundColor(this.isDarkMode))
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }
}
