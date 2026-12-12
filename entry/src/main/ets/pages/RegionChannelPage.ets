import { PlaybackViewportFrameCallback } from '../utils/PlaybackViewportFrameCallback';
import { armChannelCover } from '../services/HomeCardMorphSource';
import { HomeChannelReadingPosition } from '../utils/HomeChannelReadingPosition';
import { HomeEntranceRows } from '../utils/HomeEntranceRows';
import { resizeImageUrl } from '../utils/ImageUrl';
import { AppNavigation } from '../services/AppNavigation';
import { HomeInitialLoading } from '../components/HomeInitialLoading';
import { HomeChannelCardEntrance } from '../components/HomeChannelCardEntrance';
import { HOME_SEARCH_ROW_HEIGHT, homeHeaderTopInset } from '../utils/HomeHeaderLayout';
import { HomeFeedBarScrollTracker } from '../utils/HomeFeedBarScrollTracker';
import { HomeRefreshIndicator } from '../components/HomeRefreshIndicator';
import { VideoListItem, videoListPublished } from '../components/VideoListItem';
import { fetchRegionContent, REGION_TABS, RegionTab } from '../api/RegionApi';
import { RecommendItem } from '../model/RecommendItem';
import { prefetchVideoPlayback } from '../api/BilibiliApi';
import { FirstScreenDataSource } from '../model/FirstScreenDataSource';
import { logError } from '../utils/Logger';
import { VideoCardFeedback } from '../services/VideoCardFeedback';
import { alignHomeFeedStart } from '../utils/HomeFeedStart';
import { publishHomeScrollOffset, scrollHomeFeedToTop } from '../utils/HomeScrollOffset';

class RegionContentState {
  items: RecommendItem[] = [];
  page: number = 0;
  hasMore: boolean = false;
  offset: number = 0;
  loaded: boolean = false;
  failed: boolean = false;
  pending: Promise<void> | null = null;
  revision: number = 0;
}

/** 首页分区：完整左侧列表，右侧展示对应的视频或节目索引。 */
@Component
export struct RegionChannelPage {
  onCardRefreshState?: (refreshing: boolean) => void;
  onCardScrolling?: (scrolling: boolean) => void;
  @Prop prepareOffscreenRows: boolean = true;
  private entranceRows: HomeEntranceRows[] = [new HomeEntranceRows(), new HomeEntranceRows()];
  private readingPositions: HomeChannelReadingPosition[] = [new HomeChannelReadingPosition(), new HomeChannelReadingPosition()];
  private revealedCardIds: Set<string> = new Set<string>();
  @StorageLink('pageWallpaperEnabled') pageWallpaperEnabled: boolean = false;
  @StorageLink('isDarkMode') isDarkMode: boolean = true;
  @StorageLink('cardListMargin') cardListMargin: number = 12;
  @StorageLink('customThemeColor') customThemeColor: string = '#007DFF';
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
    const scroller = this.currentScroller();
    if (!scroller || !this.feedLaidOut) return;
    this.pendingFeedStart = this.isLoading;
    if (this.pendingFeedStart) return;
    const sidebarSettled = alignHomeFeedStart(this.sidebarScroller, this.feedSearchHeight);
    const item = this.regionState(this.selectedRid).items[0];
    const first = item ? this.getUIContext().getFrameNodeById(
      `home-region-grid-${this.activePane}-entrance-${this.selectedRid}:${item.id}`) : undefined;
    const settled = first ? alignHomeFeedStart(scroller, this.feedSearchHeight,
      homeHeaderTopInset(this.statusBarHeight, this.hideStatusBar, HOME_SEARCH_ROW_HEIGHT, this.landscapeHeader, this.homeBlurHeader),
      first.getPositionToWindow().y) : false;
    if ((!settled || !sidebarSettled) && ++this.feedStartAttempts < 24) {
      this.pendingFeedStart = true;
      this.getUIContext().postFrameCallback(new PlaybackViewportFrameCallback(() => {
        if (this.pendingFeedStart) this.applyFeedStart();
      }));
    }
  }

  @Prop @Watch('alignFeedStart') feedSearchHeight: number = HOME_SEARCH_ROW_HEIGHT;
  @StorageProp('isLandscape') landscapeHeader: boolean = false;
  @StorageProp('homeBlurHeader') @Watch('alignFeedStart') homeBlurHeader: boolean = true;
  @StorageLink('statusBarHeight') statusBarHeight: number = 0;
  @StorageLink('navIndicatorHeight') navIndicatorHeight: number = 0;
  @StorageLink('hideStatusBar') hideStatusBar: boolean = false;
  @StorageLink('refreshHomeFlag') @Watch('onRefreshFlagChange') refreshFlag: number = 0;
  @StorageProp('reselectHomeChannel0') @Watch('onReselectHome') reselectHomeFlag: number = 0;
  @State selectedRid: number = 0;
  @StorageLink('cardFeedbackRevision') @Watch('onCardFeedbackChange') feedbackRevision: number = 0;
  @State @Watch('onFeedLoaded') isLoading: boolean = true;
  @State isRefreshing: boolean = false;
  @State loadingMore: boolean = false;
  @State itemCount: number = 0;
  @State hasMore: boolean = false;
  @State contentOffset: number = 0;
  @State transitionActive: boolean = false;
  @State activePane: number = 0;
  @State paneRids: number[] = [0, 0];
  @State paneCounts: number[] = [0, 0];
  @State paneLoaded: boolean[] = [false, false];
  @State transitionDirection: number = 1;
  @State incomingItems: RecommendItem[] = [];
  @State incomingLoaded: boolean = false;
  private queuedRid: number | null = null;
  private paneScrollers: Scroller[] = [new Scroller(), new Scroller()];
  private paneDataSources: FirstScreenDataSource<RecommendItem>[] = [
    new FirstScreenDataSource<RecommendItem>(), new FirstScreenDataSource<RecommendItem>()
  ];
  private paneItemSets: RecommendItem[][] = [[], []];
  @State refreshReady: boolean = false;
  @State private contentWidth: number = 300;
  private generation: number = 0;
  private pendingRefreshes: number = 0;
  private disposed: boolean = false;
  private page: number = 1;
  private ids: Set<string> = new Set();
  private regionStates: Map<number, RegionContentState> = new Map();
  private currentDataSource(): FirstScreenDataSource<RecommendItem> { return this.paneDataSources[this.activePane]; }
  private currentScroller(): Scroller { return this.paneScrollers[this.activePane]; }
  private incomingDataSource(): FirstScreenDataSource<RecommendItem> { return this.paneDataSources[1 - this.activePane]; }
  private incomingScroller(): Scroller { return this.paneScrollers[1 - this.activePane]; }
  private sidebarScroller: Scroller = new Scroller();
  private returnScroller?: Scroller;
  private barScrollTracker: HomeFeedBarScrollTracker = new HomeFeedBarScrollTracker(HOME_SEARCH_ROW_HEIGHT);

  aboutToAppear(): void { this.disposed = false; void this.loadRanking(true, true); }
  aboutToDisappear(): void {
    this.disposed = true;
    this.generation++;
    this.readingPositions.forEach((position: HomeChannelReadingPosition) => position.reset());
  }
  private isActive(): boolean {
    return (AppStorage.get<boolean>('homeFeedActive') ?? false) && AppStorage.get<number>('homeChannelIndex') === 0;
  }

  private onCardFeedbackChange(): void {
    this.regionStates.forEach(state => {
      const items = state.items.filter(item => !VideoCardFeedback.isDismissed(item.id, item.ownerMid));
      if (items.length !== state.items.length) state.items = items;
    });
    if (!this.transitionActive) this.restoreRegion(this.regionState(this.selectedRid));
  }
  private onRefreshFlagChange(): void {
    if (this.isActive() && !this.transitionActive) this.isRefreshing = true;
  }
  private onReselectHome(): void {
    if (!this.isActive() || this.transitionActive) return;
    this.readingPositions[this.activePane].reset();
    const scroller = this.currentScroller();
    if (scroller && !scrollHomeFeedToTop(scroller, false, homeHeaderTopInset(this.statusBarHeight, this.hideStatusBar, HOME_SEARCH_ROW_HEIGHT, this.landscapeHeader, this.homeBlurHeader))) {
      this.isRefreshing = true;
    }
  }

  private regionState(rid: number): RegionContentState {
    let state = this.regionStates.get(rid);
    if (!state) {
      state = new RegionContentState();
      this.regionStates.set(rid, state);
    }
    return state;
  }

  private restoreRegion(state: RegionContentState, updateItems: boolean = true): void {
    if (updateItems && this.paneItemSets[this.activePane] !== state.items) {
      this.publishPaneItems(this.currentDataSource(), state);
      this.paneItemSets[this.activePane] = state.items;
    }
    this.paneRids[this.activePane] = this.selectedRid;
    this.paneCounts[this.activePane] = state.items.length;
    this.paneLoaded[this.activePane] = state.loaded || state.failed;
    this.ids = new Set(state.items.map(item => item.id));
    this.itemCount = state.items.length;
    this.page = state.page;
    this.hasMore = state.hasMore;
    this.isLoading = !state.loaded && !state.failed;
    this.isRefreshing = false;
    this.loadingMore = false;
  }

  private prepareIncoming(state: RegionContentState): void {
    const pane = 1 - this.activePane;
    this.paneRids[pane] = this.selectedRid;
    this.paneCounts[pane] = state.items.length;
    this.paneLoaded[pane] = state.loaded || state.failed;
    this.incomingItems = state.items.slice();
    if (this.paneItemSets[pane] !== state.items) {
      this.publishPaneItems(this.incomingDataSource(), state);
      this.paneItemSets[pane] = state.items;
    }
    this.incomingLoaded = state.loaded;
  }

  private publishPaneItems(source: FirstScreenDataSource<RecommendItem>, state: RegionContentState): void {
    // Restoring a scrolled category needs its full extent before scrollTo runs.
    if (state.offset > 0) {
      source.reloadItems(state.items);
    } else {
      source.replaceForViewport(state.items, 2, this.getUIContext());
    }
  }

  private async fetchRegionPage(rid: number, state: RegionContentState, page: number,
    refresh: boolean, revision: number): Promise<void> {
    try {
      const items = await fetchRegionContent(rid, page);
      if (this.disposed || revision !== state.revision) return;
      const all = refresh ? [] : state.items.slice();
      const ids = new Set(all.map(item => item.id));
      items.forEach(item => {
        if (item.id && !ids.has(item.id) && !VideoCardFeedback.isDismissed(item.id, item.ownerMid)) { ids.add(item.id); all.push(item); }
      });
      if (refresh) {
        const prefix = `${rid}:`;
        const retainedIds = new Set(all.map((item: RecommendItem) => prefix + item.id));
        this.revealedCardIds.forEach((id: string) => {
          if (id.startsWith(prefix) && !retainedIds.has(id)) this.revealedCardIds.delete(id);
        });
      }
      state.items = all;
      state.page = page;
      state.loaded = true;
      state.failed = false;
      state.hasMore = !!REGION_TABS.find(tab => tab.rid === rid)?.seasonType && items.length === 30;
      if (refresh) state.offset = 0;
    } catch (error) {
      if (!this.disposed && revision === state.revision) state.failed = true;
      throw new Error(String(error));
    } finally { if (revision === state.revision) state.pending = null; }
  }

  private async loadRanking(refresh: boolean, initial: boolean = false): Promise<void> {
    if (refresh) this.readingPositions[this.activePane].reset();
    if (!refresh && (!this.hasMore || this.isLoading || this.loadingMore)) return;
    const state = this.regionState(this.selectedRid);
    if (initial && state.loaded) { this.restoreRegion(state); return; }
    const generation = refresh ? ++this.generation : this.generation;
    const rid = this.selectedRid;
    const page = refresh ? 1 : state.page + 1;
    if (refresh) {
      if (++this.pendingRefreshes === 1) this.onCardRefreshState?.(true);
      this.isRefreshing = !initial;
    }
    else this.loadingMore = true;
    try {
      if (!initial || !state.pending) {
        state.pending = this.fetchRegionPage(rid, state, page, refresh, ++state.revision);
      }
      await state.pending;
      if (this.disposed || generation !== this.generation || rid !== this.selectedRid) return;
      if (this.transitionActive) {
        this.prepareIncoming(state);
      } else this.restoreRegion(state);
    } catch (error) {
      logError('[RegionChannelPage] 获取分区失败', error);
      if (!this.disposed && generation === this.generation && rid === this.selectedRid) {
        if (this.transitionActive) this.prepareIncoming(state);
        else this.restoreRegion(state);
      }
    }
    finally {
      if (refresh && --this.pendingRefreshes === 0) this.onCardRefreshState?.(false);
      if (generation === this.generation && !this.transitionActive) {
        this.isLoading = false;
        this.isRefreshing = false;
        this.loadingMore = false;
      }
    }
  }

  private slideContent(offset: number): Promise<void> {
    return new Promise<void>(resolve => {
      this.getUIContext().animateTo({ expectedFrameRateRange: { min: 60, max: 120, expected: 120 }, duration: 260, curve: Curve.EaseOut, onFinish: resolve }, () => {
        this.contentOffset = offset;
      });
    });
  }

  private waitForPaneLayout(): Promise<void> {
    return new Promise<void>(resolve => { setTimeout(resolve, 32); });
  }

  private outgoingTranslation(progress: number): number {
    return -this.transitionDirection * this.contentWidth * progress;
  }

  private incomingTranslation(progress: number): number {
    return this.transitionDirection * this.contentWidth * (1 - progress);
  }

  private paneTranslation(pane: number): number {
    if (this.transitionActive) return pane === this.activePane
      ? this.outgoingTranslation(this.contentOffset) : this.incomingTranslation(this.contentOffset);
    return pane === this.activePane ? 0 : this.contentWidth;
  }

  private async onRegionSelect(rid: number): Promise<void> {
    this.readingPositions.forEach((position: HomeChannelReadingPosition) => position.reset());
    if (this.transitionActive) { this.queuedRid = rid; return; }
    if (rid === this.selectedRid) return;
    const from = REGION_TABS.findIndex(tab => tab.rid === this.selectedRid);
    const to = REGION_TABS.findIndex(tab => tab.rid === rid);
    if (to < 0) return;
    const direction: number = to > from ? 1 : -1;
    const outgoing = this.regionState(this.selectedRid);
    this.onCardScrolling?.(false);
    if (outgoing.loaded) outgoing.offset = this.currentScroller().currentOffset().yOffset;
    ++this.generation;
    this.transitionDirection = direction;
    this.contentOffset = 0;
    this.transitionActive = true;
    this.selectedRid = rid;
    const state = this.regionState(rid);
    this.prepareIncoming(state);
    if (!state.loaded) void this.loadRanking(true, true);
    await this.waitForPaneLayout();
    if (this.disposed) return;
    this.incomingScroller().scrollTo({ xOffset: 0, yOffset: state.offset });
    await this.slideContent(1);
    if (this.disposed) return;
    // Promote the already rendered list, preserving its Image nodes and scroll position.
    this.activePane = 1 - this.activePane;
    this.restoreRegion(state, false);
    this.transitionActive = false;
    this.contentOffset = 0;
    this.incomingItems = [];
    const queued = this.queuedRid;
    this.queuedRid = null;
    if (queued !== null && queued !== rid) void this.onRegionSelect(queued);
  }

  private coverElementId(item: RecommendItem, pane: number): string {
    return `region-cover-${pane}-${this.paneRids[pane]}-${item.id}`;
  }

  private onCardClick(item: RecommendItem, pane: number): void {
    const params: Record<string, Object> = {};
    params['title'] = item.title;
    params['coverUrl'] = item.coverUrl;
    if (item.pgcSeasonId > 0) {
      params['mediaId'] = item.pgcSeasonId;
      params['indexShow'] = item.ownerName;
    } else {
      params['bvid'] = item.id;
      params['aid'] = item.aid;
      params['ownerName'] = item.ownerName;
      params['cid'] = item.cid || 0;
      prefetchVideoPlayback(item.id || String(item.aid), item.cid || 0,
        AppStorage.get<number>('defaultVideoQn') ?? 116);
    }
    params['homeCoverGeneration'] = armChannelCover(this.getUIContext(), 0, this.coverElementId(item, pane), resizeImageUrl(item.coverUrl, 640));
    AppNavigation.pushUrl({
      url: 'pages/VideoPlayerPage',
      params
    }).catch((error: Error) => logError('[RegionChannelPage] 跳转失败', error));
  }

  private startReturnScroll(scroller: Scroller): void {
    if (AppNavigation.setChannelScrolling(0, true)) this.returnScroller = scroller;
  }

  private stopReturnScroll(scroller: Scroller): void {
    if (this.returnScroller !== scroller) return;
    this.returnScroller = undefined;
    AppNavigation.setChannelScrolling(0, false);
  }

  @Builder
  private Sidebar() {
    Scroll(this.sidebarScroller) {
      Column() {
        ForEach(REGION_TABS, (tab: RegionTab) => {
          Stack({ alignContent: Alignment.Start }) {
            if (tab.rid === this.selectedRid) {
              Row().width(3).height(24).backgroundColor(this.customThemeColor).borderRadius(1)
            }
            Text(tab.name).fontSize(14).maxLines(1).width('100%').textAlign(TextAlign.Center)
              .fontWeight(tab.rid === this.selectedRid ? FontWeight.Medium : FontWeight.Regular)
              .fontColor(tab.rid === this.selectedRid ? this.customThemeColor : (this.isDarkMode ? '#F2F3F5' : '#30343B'))
          }.width('100%').height(36).id(`region-tab-${tab.rid}`)
          .accessibilityText(`分区：${tab.name}`).onClick(() => { void this.onRegionSelect(tab.rid); })
        }, (tab: RegionTab) => tab.rid.toString())
      }.width('100%').padding({
        top: homeHeaderTopInset(this.statusBarHeight, this.hideStatusBar, HOME_SEARCH_ROW_HEIGHT, this.landscapeHeader, this.homeBlurHeader),
        bottom: 100 + this.navIndicatorHeight
      })
    }.width(60).height('100%').align(Alignment.TopStart)
      .scrollable(ScrollDirection.Vertical).scrollBar(BarState.Off).edgeEffect(EdgeEffect.Spring)
      .onScrollStart(() => this.startReturnScroll(this.sidebarScroller))
      .onScrollStop(() => this.stopReturnScroll(this.sidebarScroller))
  }

  @Builder
  private RefreshIndicator() {
    HomeRefreshIndicator({ refreshing: this.isRefreshing, ready: this.refreshReady, color: this.customThemeColor })
  }

  private contentColumns(): number {
    return this.contentWidth >= 560 ? 2 : 1;
  }

  private contentItemWidth(): number {
    const columns = this.contentColumns();
    return Math.max(0, (this.contentWidth - 16 - (columns - 1) * this.cardListMargin) / columns);
  }

  @Builder
  private Content(pane: number) {
      List({ scroller: this.paneScrollers[pane], space: 0 }) {
        if (!this.paneLoaded[pane] && this.paneCounts[pane] === 0) {
          ListItem() {
            HomeInitialLoading({ color: this.customThemeColor, refreshing: this.isRefreshing || this.refreshReady })
          }
        } else if (this.paneCounts[pane] === 0) {
          ListItem() {
            Column({ space: 12 }) {
              Text('暂未获取到内容').fontSize(14).fontColor(this.pageWallpaperEnabled ? (this.isDarkMode ? '#C9CDD3' : '#50545A') : '#999999')
              Text('点击重试').fontSize(13).fontColor(this.customThemeColor).onClick(() => { this.isRefreshing = true; })
            }.width('100%').height(220).justifyContent(FlexAlign.Center)
          }
        }
        LazyForEach(this.paneDataSources[pane], (item: RecommendItem, index: number) => {
          ListItem() {
            HomeChannelCardEntrance({
              cardKey: `${this.paneRids[pane]}:${item.id}`, gridId: `home-region-grid-${pane}`,
              channelIndex: 0, paneActive: pane === this.activePane, entranceRows: this.entranceRows[pane], cellIndex: index, rowColumns: this.contentColumns(),
              rowWidth: this.contentWidth - 16, columnGap: this.cardListMargin,
              readingPosition: this.readingPositions[pane],
              revealedCardIds: this.revealedCardIds
            }) {
              VideoListItem({ title: item.title, cover: resizeImageUrl(item.coverUrl, 640), homeChannel: 0, coverElementId: this.coverElementId(item, pane), duration: item.duration, owner: item.ownerName,
                availableWidth: this.contentItemWidth(), showDivider: false, titleFontSize: 14,
                videoId: item.pgcSeasonId > 0 ? '' : item.id, ownerMid: item.ownerMid,
                playCount: item.pgcSeasonId > 0 ? -1 : item.playCount,
                dateText: videoListPublished(item.pubdate), detailText: item.rcmdReason,
                onActivate: () => this.onCardClick(item, pane) })
                .clickEffect({ level: 0, scale: 0.9 })
            }
          }.width(this.contentItemWidth())
        }, (item: RecommendItem) => `${this.paneRids[pane]}:${item.id}`)
        if (pane === this.activePane && this.loadingMore) { ListItem() { LoadingProgress().width(24).height(32).color(this.customThemeColor) } }
      }.width(this.contentWidth).height('100%').scrollBar(BarState.Off).cachedCount(this.prepareOffscreenRows ? 8 : 0)
      .lanes(this.paneCounts[pane] > 0 ? this.contentColumns() : 1, this.cardListMargin)
      .id(`home-region-grid-${pane}`)
      .onSizeChange(() => {
        if (this.feedLaidOut || pane !== this.activePane) return;
        this.feedLaidOut = true;
        if (this.feedSearchHeight === 0) this.alignFeedStart();
      })
      .padding({ left: 8, right: 8 })
      .contentStartOffset(homeHeaderTopInset(this.statusBarHeight, this.hideStatusBar, HOME_SEARCH_ROW_HEIGHT, this.landscapeHeader, this.homeBlurHeader))
      .contentEndOffset(100 + this.navIndicatorHeight)
      .onReachEnd(() => {
        if (pane === this.activePane && this.isActive() && !this.transitionActive &&
          !this.paneDataSources[pane].isPublishing()) void this.loadRanking(false);
      })
      .onDidScroll(() => {
        if (pane !== this.activePane || !this.isActive() || this.transitionActive) return;
        const offset = Math.max(0, this.currentScroller().currentOffset().yOffset);
        const state = this.regionState(this.selectedRid);
        if (state.offset !== offset) state.offset = offset;
        publishHomeScrollOffset(offset);
      })
      .onScrollStart(() => {
        if (pane === this.activePane) this.onCardScrolling?.(true);
        if (pane === this.activePane) this.startReturnScroll(this.paneScrollers[pane]);
      })
      .onScrollStop(() => {
        this.barScrollTracker.onScrollStop();
        if (pane === this.activePane) this.onCardScrolling?.(false);
        this.stopReturnScroll(this.paneScrollers[pane]);
        this.readingPositions[pane].remember(this.getUIContext(), this.paneScrollers[pane],
          homeHeaderTopInset(this.statusBarHeight, this.hideStatusBar, HOME_SEARCH_ROW_HEIGHT, this.landscapeHeader, this.homeBlurHeader));
      })
      .onWillScroll((yOffset: number, _state: ScrollState, source: ScrollSource) => {
        this.readingPositions[pane].onScroll(source);
        if (pane !== this.activePane || !this.isActive() || yOffset === 0) return;
        if (this.transitionActive) return;
        const hidden = this.barScrollTracker.update(yOffset, source);
        if (hidden !== undefined) {
          AppStorage.setOrCreate('homeBarsHidden', hidden);
          AppStorage.setOrCreate('tabBarHidden', hidden);
        }
      })
  }

  build() {
    Row() {
      this.Sidebar()
      // One native refresh controller owns the active region; panes retain their lists only.
      Refresh({ refreshing: $$this.isRefreshing, builder: this.RefreshIndicator() }) {
      Stack() {
        Column() { this.Content(0) }.width('100%').height('100%')
          .translate({ x: this.paneTranslation(0) })
          .hitTestBehavior(this.activePane === 0 && !this.transitionActive ? HitTestMode.Default : HitTestMode.None)
          .accessibilityLevel(this.activePane === 0 && !this.transitionActive ? 'auto' : 'no-hide-descendants')
        Column() { this.Content(1) }.width('100%').height('100%')
          .translate({ x: this.paneTranslation(1) })
          .hitTestBehavior(this.activePane === 1 && !this.transitionActive ? HitTestMode.Default : HitTestMode.None)
          .accessibilityLevel(this.activePane === 1 && !this.transitionActive ? 'auto' : 'no-hide-descendants')
      }.width('100%').height('100%').clip(true)
      .onAreaChange((_old, area) => {
        const width = Number(area.width);
        if (!(width > 0) || width === this.contentWidth) return;
        const columns = width >= 560 ? 2 : 1;
        if (AppStorage.get<number>('homeChannelIndex') === 0 && AppStorage.get<boolean>('homeFeedActive')) {
          this.readingPositions[this.activePane].resize(this.getUIContext(), this.currentScroller(),
            homeHeaderTopInset(this.statusBarHeight, this.hideStatusBar, HOME_SEARCH_ROW_HEIGHT, this.landscapeHeader, this.homeBlurHeader), columns,
            (width - 16 - (columns - 1) * this.cardListMargin) / columns, 0);
        }
        this.contentWidth = width;
      })
      }.layoutWeight(1).height('100%')
      .onStateChange((state: RefreshStatus) => { this.refreshReady = state === RefreshStatus.OverDrag; })
      .onRefreshing(() => {
        if (!this.transitionActive) void this.loadRanking(true);
        else this.isRefreshing = false;
      })
    }.width('100%').height('100%').alignItems(VerticalAlign.Top)
    .padding({ right: 12 })
    .onTouch((event: TouchEvent) => {
      if (event.type === TouchType.Down) this.pendingFeedStart = false;
      const hidden = this.barScrollTracker.onTouch(event);
      if (hidden !== undefined) AppStorage.set('homeBarsHidden', hidden);
      AppNavigation.onChannelTouch(0, event);
    })
  }
}
