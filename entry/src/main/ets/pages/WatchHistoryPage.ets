import { PageHeader } from '../components/PageHeader';
import { SelectionDock, SwipeDelete } from '../components/SelectionDock';
import { HomeRefreshIndicator } from '../components/HomeRefreshIndicator';
import { removeWatchEntries } from '../services/WatchListRemoval';
import { HeaderGlassControl } from '../components/HeaderGlassControl';
import { GlassMaterial } from '../utils/GlassMaterial';
import { HeaderBackButton } from '../components/HeaderBackButton';
import { PageWallpaper } from '../components/PageWallpaper';
import { VideoListItem } from '../components/VideoListItem';
import { VideoCardFeedback } from '../services/VideoCardFeedback';
import { resizeImageUrl } from '../utils/ImageUrl';
// WatchHistoryPage.ets - 观看历史页面
import { mediaquery, window, curves } from '@kit.ArkUI';
import { logInfo, logWarn, logError } from '../utils/Logger';
import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { WatchHistoryItem } from '../model/WatchHistoryItem';
import { FirstScreenDataSource } from '../model/FirstScreenDataSource';
import { WatchHistoryHelper } from '../model/WatchHistoryHelper';
import { getVideoInfo, getPgcEpIdByBvid, prefetchVideoPlayback } from '../api/BilibiliApi';
import { VibrateUtils } from '../utils/VibrateUtils';
import { HdsTabs } from '@kit.UIDesignKit';
import { motion } from '@kit.MultimodalAwarenessKit';
import { HdsMiniBarButton } from '../components/infra/HdsMiniBarButton';
import { StatusBarUtils } from '../utils/StatusBarUtils';
import { AppNavigation, NavPageHost } from '../services/AppNavigation';
import { FrameCallback } from '@ohos.arkui.UIContext';

class HistoryFirstFrameCallback extends FrameCallback {
  private done: boolean = false;
  private start: () => void;
  constructor(start: () => void) { super(); this.start = start; }
  onFrame(_frameTimeInNano: number): void {}
  onIdle(_timeLeftInNano: number): void {
    if (this.done) return;
    this.done = true;
    this.start();
  }
}

@Component({ freezeWhenInactive: true })
export struct WatchHistoryPage {
  @StorageLink('pageWallpaperEnabled') pageWallpaperEnabled: boolean = false;
  @State historyList: WatchHistoryItem[] = [];
  @StorageLink('cardFeedbackRevision') @Watch('onCardFeedbackChange') feedbackRevision: number = 0;

  private onCardFeedbackChange(): void {
    this.historyList = this.historyList.filter(item => !VideoCardFeedback.isDismissed(item.bvid, String(item.ownerMid)));
    this.filterHistory();
    this.isEmpty = this.historyList.length === 0;
  }
  @State isLoading: boolean = true;
  @State isEmpty: boolean = false;
  @State isEditMode: boolean = false;  // 编辑模式
  @State private selectedIds: Set<string> = new Set<string>();
  @State private busy: boolean = false;
  @StorageLink('isDarkMode') isDarkMode: boolean = false;
  @StorageLink('wallpaper') wallpaper: string = 'default';
  @StorageLink('customWallpaper') customWallpaper: string = '';
  @StorageLink('wallpaperBlur') wallpaperBlur: number = 0;
  @StorageLink('wallpaperDarkness') wallpaperDarkness: number = 50;
  @StorageLink('wallpaperColor') wallpaperColor: string = '#007DFF';
  @StorageLink('customThemeColor') customThemeColor: string = '#007DFF';
  @StorageLink('da') da: boolean = false;
  @StorageLink('statusBarHeight') globalStatusBarHeight: number = 0;
  @StorageLink('navIndicatorHeight') navIndicatorHeight: number = 0;
  @State imageLoadFailed: boolean = false;
  @State isLandscape: boolean = false;
  @State columnCount: number = 1;
  @State bottomSafeHeight: number = 0; // 底部安全区域高度

  // ⭐ 智感握持 - 边距
  @State private gripSafeAreaRight: number = 24;
  @State private gripSafeAreaLeft: number = 24;
  // ⭐ 智感握持 - 最终计算出的按钮定位
  @State private smartGripBottom: number = 120;
  @State private smartGripRight: number = 32;
  @State private smartGripLeft: number = -1;
  // ⭐ 智感握持 - 当前握持状态
  @State private hand: number = 16; // motion.HoldingHandStatus.UNKNOWN_STATUS
  // ⭐ 智感握姿开关
  @StorageLink('smartGripEnabled') smartGripEnabled: boolean = true;
  @StorageLink('floatBtnFollowTheme') floatBtnFollowTheme: boolean = true;
  // ⭐ 拖拽自定义按钮位置（智感握姿关闭时生效）
  @StorageLink('watchHistoryFloatBtnSide') watchHistoryFloatBtnSide: string = 'right';
  @StorageLink('watchHistoryFloatBtnY') watchHistoryFloatBtnY: number = 120;
  @State private dragStartY: number = 0;
  @State private dragOffsetX: number = 0;
  @State private isDragging: boolean = false;
  @State private dragDeltaY: number = 0;
  private touchStartWX: number = 0;
  private touchStartWY: number = 0;
  private touchMoved: boolean = false;
  @State private btnScale: number = 1;
  @State private maxFloatBtnBottom: number = 592; // 按钮顶部距屏幕顶部至少80vp
  // 是否已监听握持事件
  private gripListenersInitialized: boolean = false;
  @State showBackToTop: boolean = false;

  // 搜索相关状态
  @State showSearchBar: boolean = false;  // 是否显示搜索栏
  @State searchText: string = '';
  @State @Watch('onFilteredItemsChanged') filteredItems: WatchHistoryItem[] = [];
  private historyDataSource: FirstScreenDataSource<WatchHistoryItem> = new FirstScreenDataSource<WatchHistoryItem>();
  private onFilteredItemsChanged(): void {
    const visible = this.filteredItems.filter(item => !VideoCardFeedback.isDismissed(item.bvid, String(item.ownerMid)));
    this.historyDataSource.replaceForViewport(visible, 2, this.getUIContext());
    if (this.isEditMode) {
      const valid = this.selectableKeys();
      this.selectedIds = new Set<string>(Array.from(this.selectedIds).filter(key => valid.has(key)));
      if (!valid.size) this.finishEdit();
    }
  }
  @State showClearButton: boolean = false; // 是否显示清除按钮
  @State searchBarW: number = 200;  // 搜索栏宽度（对齐 SearchPage：屏宽 60% - 左右 margin，barWidth 需要具体数值）
  // 内容就绪标志（代替逐项 cardVisibleSet 动画）
  // 搜索输入框控制器，用于设置光标位置
  private searchInputController: TextInputController = new TextInputController();
  // 搜索输入框的组件id，用于 focusControl 自动聚焦
  private readonly SEARCH_INPUT_ID: string = 'watchHistorySearchInput';

  // 下拉刷新相关状态
  @State isRefreshing: boolean = false;
  @State private refreshReady: boolean = false;
  private historyScroller: ListScroller = new ListScroller();

  // 媒体查询监听器
  private landscapeListener: mediaquery.MediaQueryListener | null = null;

  private historyRequestVersion: number = 0;
  private historyPageActive: boolean = false;
  private historyStarted: boolean = false;
  private loadedHistoryCookie: string = '';
  @StorageProp('biliCookie') @Watch('onHistorySessionChanged') historySession: string = '';
  private helper: WatchHistoryHelper = WatchHistoryHelper.getInstance();
  private searchDebounceTimer: number = -1;
  navHost: NavPageHost | null = null;

  aboutToAppear() {
    if (this.navHost) {
      this.navHost.attach((): void => this.onPageShow(), (): void => this.onPageHide(), (): boolean => this.consumeBack());
    }
    this.historyPageActive = true;
    this.getUIContext().postFrameCallback(new HistoryFirstFrameCallback(() => {
      if (!this.historyPageActive || this.historyStarted) return;
      this.historyStarted = true;
      this.loadHistory();
    }));
    this.initBottomSafeHeight();
    this.initSmartGrip();
    // 横竖屏媒体查询
    try {
      const mq = this.getUIContext().getMediaQuery();
      this.landscapeListener = mq.matchMediaSync('(orientation: landscape)');
      this.isLandscape = this.landscapeListener.matches;
      this.maxFloatBtnBottom = this.isLandscape ? 392 : 592;
      this.updateSearchBarWidth();
      this.landscapeListener.on('change', (result: mediaquery.MediaQueryResult) => {
        this.isLandscape = result.matches;
        this.maxFloatBtnBottom = this.isLandscape ? 392 : 592;
        this.updateSearchBarWidth();
      });
    } catch (e) {
      // 静默
    }
  }

  // 计算搜索栏宽度（与 SearchPage 的 searchInputBarW 保持同一算法）
  private updateSearchBarWidth(): void {
    try {
      const mainWindow = AppStorage.get<window.Window>('mainWindow');
      const screenW = mainWindow ? this.getUIContext().px2vp(mainWindow.getWindowProperties().windowRect.width) : 360;
      this.searchBarW = Math.max(120, Math.min(Math.round(screenW * 0.6) - 16, screenW - 100));
    } catch (e) {
      this.searchBarW = 200;
    }
  }

  onPageShow(): void {
    AppStorage.setOrCreate('historyStatusBarVisible', true);
    void this.setStatusBarTransparent();
  }

  onPageHide(): void {
    AppStorage.setOrCreate('historyStatusBarVisible', false);
  }

  // 历史记录始终显示透明状态栏，返回本页时也恢复。
  private async setStatusBarTransparent() {
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const windowClass: window.Window = await window.getLastWindow(context);
      await windowClass.setWindowSystemBarProperties({
        statusBarColor: '#00000000',
        statusBarContentColor: this.isDarkMode ? '#FFFFFF' : '#000000'
      });
      if (!(AppStorage.get<boolean>('historyStatusBarVisible') ?? false)) return;
      await StatusBarUtils.setStatusBarHidden(context, false);
    } catch (error) {
      logError('设置状态栏透明失败', error);
    }
  }

  // 获取底部安全区域高度
  async initBottomSafeHeight() {
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const win = await window.getLastWindow(context);
      // 获取导航条区域高度
      const navArea = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR);
      this.bottomSafeHeight = this.getUIContext().px2vp(navArea.bottomRect.height);
    } catch (e) {
      logError('获取底部安全区域高度失败:', e);
    }
  }

  aboutToDisappear() {
    if (this.navHost) this.navHost.detach();
    this.historyPageActive = false;
    this.historyRequestVersion++;
    this.cancelSearchDebounce();
    if (this.landscapeListener) {
      this.landscapeListener.off('change');
      this.landscapeListener = null;
    }
  }

  async loadHistory() {
    const request = ++this.historyRequestVersion;
    const cookie = AppStorage.get<string>('biliCookie') ?? '';
    if (cookie !== this.loadedHistoryCookie) {
      this.historyList = []; this.filteredItems = []; this.isEmpty = false;
      this.loadedHistoryCookie = cookie;
      this.busy = false;
      this.isEditMode = false;
      this.selectedIds = new Set<string>();
    }
    this.helper.setCookie(cookie);
    if (!cookie) {
      this.historyList = []; this.filteredItems = []; this.isEmpty = true; this.isLoading = false;
      return;
    }
    if (this.historyList.length === 0) {
      const cached = this.helper.peekHistory(200);
      if (cached !== undefined) { this.historyList = cached; this.filterHistory(); this.isEmpty = cached.length === 0; }
    }
    this.isLoading = true;
    try {
      const list = await this.helper.queryAllHistory(200, true);
      if (request !== this.historyRequestVersion || cookie !== (AppStorage.get<string>('biliCookie') ?? '')) return;
      this.historyList = list;
      this.filterHistory();
      this.isEmpty = list.length === 0;
    } catch (err) {
      if (request !== this.historyRequestVersion || cookie !== (AppStorage.get<string>('biliCookie') ?? '')) return;
      logError('加载观看历史失败:', err);
      this.isEmpty = this.historyList.length === 0;
    } finally {
      if (request === this.historyRequestVersion) this.isLoading = false;
    }
  }

  private onHistorySessionChanged(): void {
    if (this.historyStarted && this.loadedHistoryCookie !== (AppStorage.get<string>('biliCookie') ?? '')) this.loadHistory();
  }

  private triggerHaptic(): void {
    VibrateUtils.vibrateTime(15);
  }

  // ═══════════════════════════════════════════
  // 智感握持 —— 回到顶部按钮定位
  // ═══════════════════════════════════════════

  private recalcSmartGripPosition(): void {
    const screenH: number = this.isLandscape ? 520 : 720;
    const bottomSafe: number = 24;
    if (this.isLandscape) {
      this.smartGripBottom = Math.max(bottomSafe + 24, screenH * 0.20);
    } else {
      this.smartGripBottom = Math.max(bottomSafe + 12, screenH * 0.15);
    }
    const LEFT_HAND = 1;
    // 两边始终保持有效值，避免 position 跳变触发平移动画
    this.smartGripLeft = this.gripSafeAreaLeft + 16;
    this.smartGripRight = this.gripSafeAreaRight + 8;
  }

  private initSmartGrip(): void {
    if (this.gripListenersInitialized) return;
    try {
      motion.on('holdingHandChanged', (data: number) => {
        if (data !== this.hand && (data === 1 || data === 2)) {
          this.hand = data;
          this.recalcSmartGripPosition();
        }
      });
      this.gripListenersInitialized = true;
    } catch (err) {
      logWarn('[WatchHistory] 初始化智感握持失败:', err);
    }
  }

  private consumeBack(): boolean {
    if (this.busy) return false;
    if (this.isEditMode) {
      this.finishEdit();
      return true;
    }
    if (this.showSearchBar) {
      this.toggleHeaderSearch();
      return true;
    }
    return false;
  }

  private finishEdit(): void {
    this.isEditMode = false;
    this.selectedIds = new Set<string>();
  }

  private enterEdit(): void {
    if (this.busy || this.isEditMode) return;
    try { this.historyScroller.closeAllSwipeActions(); } catch (_) {}
    if (this.showSearchBar) {
      this.searchInputController.stopEditing();
      this.getUIContext().getFocusController().clearFocus();
      if (this.searchDebounceTimer !== -1) {
        this.cancelSearchDebounce();
        this.filterHistory();
      }
    }
    if (!this.selectableKeys().size) return;
    this.isEditMode = true;
  }

  private selectableKeys(): Set<string> {
    return new Set<string>(this.historyDataSource.getRawItems().map(item => item.historyKey).filter(key => !!key));
  }

  private toggleSelect(item: WatchHistoryItem): void {
    if (!item.historyKey || this.busy) return;
    this.enterEdit();
    if (!this.isEditMode || !this.historyDataSource.getRawItems().some(row => row.historyKey === item.historyKey)) return;
    this.triggerHaptic();
    const next = new Set<string>(this.selectedIds);
    if (next.has(item.historyKey)) next.delete(item.historyKey);
    else next.add(item.historyKey);
    this.selectedIds = next;
  }

  private allSelected(): boolean {
    return this.selectedIds.size > 0 && this.selectedIds.size === this.selectableKeys().size;
  }

  private selectAll(): void {
    if (!this.isEditMode || this.busy) return;
    this.selectedIds = this.allSelected() ? new Set<string>() : this.selectableKeys();
  }

  private async confirmDelete(rows: WatchHistoryItem[]): Promise<void> {
    if (!rows.length || this.busy) return;
    if (this.isLoading) {
      this.getUIContext().getPromptAction().showToast({ message: '正在刷新，请稍后再试' });
      return;
    }
    const request = this.historyRequestVersion;
    const cookie = this.loadedHistoryCookie;
    const current = (): boolean => this.historyPageActive && request === this.historyRequestVersion &&
      !!cookie && cookie === AppStorage.get<string>('biliCookie');
    this.busy = true;
    try { this.historyScroller.closeAllSwipeActions(); } catch (_) {}
    try {
      const removed = await removeWatchEntries(this.getUIContext(), rows, true, current,
        (key: string) => this.helper.deleteRecord(key, cookie));
      if (!current() || !removed.size) return;
      this.selectedIds = new Set<string>(Array.from(this.selectedIds).filter(key => !removed.has(key)));
      this.historyList = this.historyList.filter(item => !removed.has(item.historyKey));
      this.isEmpty = this.historyList.length === 0;
      this.filterHistory();
      if (this.isEditMode && !this.selectedIds.size) this.finishEdit();
    } finally {
      if (request === this.historyRequestVersion) this.busy = false;
    }
  }

  async playVideo(item: WatchHistoryItem) {
    this.triggerHaptic();

    // 检查是否有有效的视频标识
    if (!item.bvid && !item.aid) {
      this.getUIContext().getPromptAction().showToast({ message: '视频ID无效' });
      return;
    }

    // ⭐ PGC（番剧）记录反查 epId：v2 历史接口的 PGC 记录无 epId，但可凭 bvid 调 view 接口
    //   拿 redirect_url（"//www.bilibili.com/bangumi/play/ep4723795"）反查分集 id，
    //   否则被当 UGC 播放（bvid+cid 无效组合 → playurl -404），不依赖先播放过番剧
    // ⚠️ 这个 await 在 pushUrl **之前**：每点一次卡片都要先等一个网络往返才发生转场。
    //   原来对所有记录都做（含 UGC 记录，而 UGC 反查必然返回 0 = 纯浪费），
    //   现在用记录自身的 isPgc 门控 —— 只有"确实是番剧且还没拿到 epId"才反查。
    let epIdToPlay: number = item.epId || 0;
    if (epIdToPlay <= 0 && item.isPgc && item.bvid) {
      try {
        const lookedUpEpId: number = await getPgcEpIdByBvid(item.bvid);
        if (lookedUpEpId > 0) {
          epIdToPlay = lookedUpEpId;
          logInfo(`[WatchHistory] bvid 反查 PGC epId: ${item.bvid} → ${lookedUpEpId}`);
        }
      } catch (e) {
        // 反查失败（非 PGC 或网络异常），按原逻辑播放
      }
    }

    // ⭐ 预热详情（fire-and-forget）：非 PGC 记录播放页要用详情里的 cid 才能起播，
    //   把这次 RTT 藏在转场+播放器初始化里；PGC 记录已直接传 cid，命中缓存也是 0 开销。
    if (!item.isPgc && epIdToPlay <= 0) {
      prefetchVideoPlayback(item.bvid || (item.aid > 0 ? String(item.aid) : ''), item.cid || 0,
        AppStorage.get<number>('defaultVideoQn') ?? 116);
    }

    // ⭐ 调试日志
    logInfo(`[WatchHistory] 播放视频: bvid=${item.bvid}, aid=${item.aid}, playProgress=${item.playProgress}, totalDuration=${item.totalDuration}`);

    // 注：优先使用bvid，如果没有bvid但有aid，VideoPlayerPage会通过aid获取视频信息
    AppNavigation.pushUrl({
      url: 'pages/VideoPlayerPage',
      params: {
        bvid: item.bvid || '',  // 可能为空，但aid会有值
        aid: item.aid,          // 传入aid作为备选
        // ⭐ cid 必须传：历史接口顶层就有真实 cid（item.cid）。
        //   以前写死 0 → 播放页 PGC 分支判定 cid 无效，于是串行打两次反查
        //   （getPgcEpisodeInfo 实测对剧集 epId 恒返回 data 空 = 白等 ~190ms，
        //     再 getPgcSeasonInfoByEpId ~300ms）→ 这 ~490ms 是"历史页进播放页慢"的主因；
        //   而且 cid 不到手 playurl 就不能发起，首帧还要再往后顺延。
        cid: item.cid || 0,
        title: item.title,
        coverUrl: item.coverUrl,
        initialProgress: item.playProgress || 0,  // 传入已观看进度（秒）
        // ⭐ PGC（番剧）历史记录：传 epId/seasonId，VideoPlayerPage 走 PGC 路径（bvid 为空时）
        //   epIdToPlay 为上方 bvid 反查结果（item.epId 为 0 时用反查的 epId，否则 PGC 记录被当 UGC -404）
        epId: epIdToPlay,
        seasonId: item.seasonId || 0
      }
    });
  }

  goBack(): void {
    this.triggerHaptic();
    if (!this.consumeBack()) AppNavigation.back();
  }

  private cancelSearchDebounce(): void {
    if (this.searchDebounceTimer !== -1) clearTimeout(this.searchDebounceTimer);
    this.searchDebounceTimer = -1;
  }

  // 搜索文本变化处理（带防抖，避免每次按键都触发列表重排）
  onSearchTextChange(value: string) {
    this.searchText = value;
    this.showClearButton = value.length > 0;
    this.cancelSearchDebounce();
    this.searchDebounceTimer = setTimeout(() => {
      this.searchDebounceTimer = -1;
      this.filterHistory();
    }, 200);
  }

  // 清空搜索文本
  clearSearchText() {
    this.cancelSearchDebounce();
    this.searchText = '';
    this.showClearButton = false;
    this.filteredItems = [...this.historyList];
  }

  // 过滤历史记录
  filterHistory() {
    const keyword = this.searchText.trim().toLowerCase();
    if (!keyword) {
      this.filteredItems = [...this.historyList];
      return;
    }

    this.filteredItems = this.historyList.filter(item => {
      // 搜索标题
      if (item.title && item.title.toLowerCase().includes(keyword)) {
        return true;
      }
      // 搜索UP主名称
      if (item.ownerName && item.ownerName.toLowerCase().includes(keyword)) {
        return true;
      }
      return false;
    });
  }

  private getSolidBackground(): string {
    switch (this.wallpaper) {
      case 'dark': return '#0A0E1A';
      case 'light': return '#FFFFFF';
      case 'mint': return '#E0F7F0';
      case 'blue': return '#1E2A4F';
      case 'custom_color': return this.wallpaperColor;
      default: return this.isDarkMode ? '#121212' : '#FFFFFF';
    }
  }

  private getSearchBarTopOffset(): number {
    return this.globalStatusBarHeight;
  }

  private getHistoryContentTop(): number {
    return this.getSearchBarTopOffset() + (this.showSearchBar ? 112 : 56);
  }

  private onRefresh(): void {
    this.refreshReady = false;
    if (this.busy || this.isEditMode) {
      this.isRefreshing = false;
      return;
    }
    this.loadHistory().finally(() => { this.isRefreshing = false; });
  }

  // ────────── Builder：搜索输入栏（HdsTabs 承载沉浸光感，对齐 SearchPage）──────────
  @Builder
  historySearchBar() {
    Row() {
      SymbolGlyph($r('sys.symbol.magnifyingglass'))
        .fontSize(18)
        .fontColor([this.isDarkMode ? '#FFFFFF' : '#000000'])
        .margin({ left: 14 })

      TextInput({ placeholder: '搜索历史记录', text: this.searchText, controller: this.searchInputController })
        .id(this.SEARCH_INPUT_ID)
        .defaultFocus(true)
        .layoutWeight(1)
        .backgroundColor(Color.Transparent)
        .placeholderColor(this.isDarkMode ? '#FFFFFF' : '#000000')
        .placeholderFont({ size: 15 })
        .fontColor(this.isDarkMode ? '#FFFFFF' : '#000000')
        .caretColor('#FB7299')
        .textAlign(TextAlign.Center)
        .margin({ left: 8, right: 8 })
        .onChange((value) => {
          this.onSearchTextChange(value);
        })

      if (this.showClearButton) {
        SymbolGlyph($r('sys.symbol.xmark_circle_fill'))
          .fontSize(18)
          .fontColor([this.isDarkMode ? '#FFFFFF' : '#000000'])
          .margin({ right: 14 })
          .onClick(() => {
            this.clearSearchText();
          })
      } else {
        Row().width(32)
      }
    }
    .width('100%')
    .height('100%')
    .alignItems(VerticalAlign.Center)
    .backgroundColor(Color.Transparent)
  }

  @Builder
  customRefreshComponent() {
    HomeRefreshIndicator({ topInset: this.getHistoryContentTop(), refreshing: this.isRefreshing,
      ready: this.refreshReady, color: this.customThemeColor })
  }

  @Builder
  swipeDelete(item: WatchHistoryItem) {
    SwipeDelete({ onConfirm: () => { if (!this.isEditMode) this.confirmDelete([item]); } })
  }

  @Builder
  HistoryItemBuilder(item: WatchHistoryItem) {
    VideoListItem({
      title: item.title, cover: resizeImageUrl(item.coverUrl, 640), duration: item.totalDuration,
      videoId: item.isPgc ? '' : item.bvid, ownerMid: String(item.ownerMid),
      owner: item.ownerName, dateText: item.watchedAtText,
      progress: item.totalDuration > 0 ? item.playProgress / item.totalDuration * 100 : -1,
      managed: true, selectable: this.isEditMode, selected: this.selectedIds.has(item.historyKey),
      primaryActionText: this.isEditMode ? '选择记录' : '播放视频',
      onActivate: () => {
        if (this.busy) return;
        if (this.isEditMode) this.toggleSelect(item);
        else this.playVideo(item);
      },
      onHold: () => { if (!this.isEditMode) this.toggleSelect(item); }
    })
  }

  private toggleHeaderSearch(): void {
    if (this.isEditMode || this.busy) return;
    this.triggerHaptic();
    if (this.showSearchBar) {
      this.searchInputController.stopEditing();
      this.clearSearchText();
    }
    this.showSearchBar = !this.showSearchBar;
  }

  @Builder
  HeaderBackControl() {
    PageHeader({ withTabs: false }) {
      Row({ space: 10 }) {
        HeaderBackButton({ onBack: () => this.goBack() })
        Text(this.isEditMode ? '已选择 ' + this.selectedIds.size + ' 项' : '观看历史')
          .fontSize(18).fontWeight(FontWeight.Medium).layoutWeight(1)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          .fontColor(this.isDarkMode ? '#F2F4F8' : '#18191C')
        if (!this.isEditMode && !this.isEmpty) {
          HeaderGlassControl({ label: this.showSearchBar ? '收起搜索' : '搜索', controlId: 'history-header-search',
            actionEnabled: !this.busy, onActivate: () => this.toggleHeaderSearch() }) {
            Image($r('app.media.ref_search')).width(20).height(20)
              .fillColor(this.isDarkMode ? '#F2F4F8' : '#18191C').hitTestBehavior(HitTestMode.None)
          }
        }
        if (this.isEditMode || this.filteredItems.length > 0) {
          HeaderGlassControl({ label: this.isEditMode ? '完成' : '管理', controlWidth: 60, controlId: 'history-manage',
            actionEnabled: !this.busy, onActivate: () => { if (this.isEditMode) this.finishEdit(); else this.enterEdit(); } }) {
            Text(this.isEditMode ? '完成' : '管理').fontSize(14).maxFontScale(1.35)
              .fontColor(this.isEditMode ? (this.isDarkMode ? '#FF94B3' : '#C03664') : (this.isDarkMode ? '#F2F4F8' : '#18191C'))
              .hitTestBehavior(HitTestMode.None)
          }
        }
      }.width('100%').height(56 + this.globalStatusBarHeight)
        .padding({ left: 12, right: 12, top: this.globalStatusBarHeight })
    }
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      PageWallpaper()
      Column() {
          // ── 列表内容 ──
          if (this.isLoading && this.historyList.length === 0) {
            Column({ space: 10 }) {
              LoadingProgress().width(28).height(28).color('#D34E7E')
              Text('加载中…').fontSize(13).fontColor(this.isDarkMode ? '#C9CDD3' : '#606773')
            }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
              .id('history-initial-loading')
          } else if (this.isEmpty) {
            Column() {
              Image($r('app.media.ic_settings_history'))
                .width(64).height(64)
                .fillColor(this.isDarkMode ? '#444444' : '#CCCCCC')
                .opacity(0.5)
              Text('暂无观看历史')
                .fontSize(16)
                .fontColor(this.isDarkMode ? '#666666' : '#AAAAAA')
                .margin({ top: 16 })
              Text('去首页发现感兴趣的视频吧')
                .fontSize(13)
                .fontColor(this.isDarkMode ? '#555555' : '#BBBBBB')
                .margin({ top: 8 })
            }
            .width('100%')
            .layoutWeight(1)
            .justifyContent(FlexAlign.Center)
          } else {
            Refresh({ refreshing: $$this.isRefreshing, builder: this.customRefreshComponent() }) {
              List({ scroller: this.historyScroller }) {
                if (!this.filteredItems.length && this.searchText.trim()) {
                  ListItem() {
                    Text('没有匹配的观看记录').fontSize(14).textAlign(TextAlign.Center).width('100%').padding(24)
                      .fontColor(this.isDarkMode ? '#BBC0C5' : '#696F77')
                  }
                }
                LazyForEach(this.historyDataSource, (item: WatchHistoryItem) => {
                  ListItem() {
                    this.HistoryItemBuilder(item)
                  }.swipeAction({ end: this.isEditMode || this.busy || !item.historyKey ? undefined : () => {
                    this.swipeDelete(item);
                  } })
                }, (item: WatchHistoryItem) => (item.historyKey || 'local_' + item.id) + ':' + item.cid + ':' +
                  item.watchedAt + ':' + item.playProgress)
              }
              .id('history-list').width('100%').height('100%').lanes(this.columnCount, 20)
              .contentStartOffset(this.getHistoryContentTop()).contentEndOffset(this.navIndicatorHeight + 72)
              .scrollBar(BarState.Off).edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
              .padding({ left: 12, right: 12 })
              .onScrollIndex(() => { this.showBackToTop = this.historyScroller.currentOffset().yOffset > 300; })
            }
            .pullToRefresh(!this.isEditMode && !this.busy)
            .onStateChange((state: RefreshStatus) => { this.refreshReady = state === RefreshStatus.OverDrag; })
            .onRefreshing(() => this.onRefresh())
            .width('100%').layoutWeight(1)
          }
      }.width('100%').height('100%')
      Column() {
        this.HeaderBackControl()
      }.width('100%').position({ x: 0, y: 0 })
      if (this.isEditMode) {
        SelectionDock({ allSelected: this.allSelected(), selectedCount: this.selectedIds.size, busy: this.busy,
          onSelectAll: () => this.selectAll(),
          onConfirm: () => this.confirmDelete(this.historyDataSource.getRawItems().filter(item => this.selectedIds.has(item.historyKey))) })
      }
      // ── 搜索栏（固定在标题栏正下方，HdsTabs 承载沉浸光感，结构对齐 SearchPage）──
      if (this.showSearchBar && !this.isEmpty) {
        Row() {
          HdsTabs() {
            TabContent()
              .tabBar(this.historySearchBar())
              .backgroundColor(Color.Transparent)
          }
          .barWidth(this.searchBarW)
          .barHeight(40)
          .barOverlap(true)
          .barPosition(BarPosition.End)
          .barFloatingStyle({
            // ★ 必须显式关闭渐变遮罩，否则 bar 会渲染成一条渐变黑色矩形（SearchPage 同款写法）
            gradientMask: {
              maskColor: Color.Transparent
            },
            barBottomMargin: 0,
            systemMaterialEffect: {
              materialType: GlassMaterial.hdsType(),
              materialLevel: GlassMaterial.hdsLevel()
            }
          })
          .scrollable(false)
          .animationDuration(0)
          .backgroundColor(Color.Transparent)
          .width(this.searchBarW)
          .height(40)
          .clip(false)
        }
        .width('100%')
        .justifyContent(FlexAlign.Center)
        .position({ x: 0, y: this.getSearchBarTopOffset() + 60 })
        .enabled(!this.isEditMode && !this.busy)
        .hitTestBehavior(HitTestMode.Transparent)
        .transition(TransitionEffect.opacity(0).combine(TransitionEffect.translate({ y: -12 }))
          .animation({ duration: this.da ? 0 : 200, curve: Curve.FastOutSlowIn,
            expectedFrameRateRange: { min: 60, max: 120, expected: 120 } }))
      }
      if (!this.isEditMode) {
        this.backToTopControls()
      }
    }.width('100%').height('100%')
      .onSizeChange((_old: SizeOptions, next: SizeOptions) => { this.columnCount = Number(next.width) >= 720 ? 2 : 1; })
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }

  // ⭐ 回到顶部悬浮按钮
  @Builder
  backToTopControls() {
      if (this.smartGripEnabled && !this.isLandscape) {
        // ⭐ 左侧按钮（左手握持时显示）
        Stack() {
          HdsMiniBarButton({
            barWidth: 48,
            barHeight: 48,
            contentPadding: 0,
            containerSize: { width: 48, height: 48 },
            barBottomMargin: 0,
            barOverlap: true,
            barPosition: BarPosition.End
          }) {
            Image($r('app.media.chevron_down'))
              .width(20).height(20)
              .fillColor(this.floatBtnFollowTheme ? this.customThemeColor : (this.isDarkMode ? Color.White : Color.Black))
              .rotate({ angle: 180 })
          }
          Column()
            .width(48).height(48)
            .hitTestBehavior(HitTestMode.Block)
            .onTouch((event: TouchEvent) => {
              if (event.type === TouchType.Down) {
                this.touchStartWX = event.touches[0].windowX;
                this.touchStartWY = event.touches[0].windowY;
                this.dragStartY = this.watchHistoryFloatBtnY;
                this.touchMoved = false;
                this.isDragging = true;
              } else if (event.type === TouchType.Move) {
                const offYpx = event.touches[0].windowY - this.touchStartWY;
                if (Math.abs(offYpx) > 5) {
                  this.touchMoved = true;
                }
                this.watchHistoryFloatBtnY = Math.max(20, Math.min(this.maxFloatBtnBottom, this.dragStartY - Math.round(this.getUIContext().px2vp(offYpx))));
              } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
                this.isDragging = false;
                if (this.touchMoved) {
                  AppStorage.set('watchHistoryFloatBtnY', this.watchHistoryFloatBtnY);
                  this.saveFloatBtnPrefs();
                } else if (event.type === TouchType.Up) {
                  this.triggerHaptic();
                  animateTo({ expectedFrameRateRange: { min: 60, max: 120, expected: 120 }, duration: 100, curve: Curve.FastOutLinearIn }, () => {
                    this.btnScale = 0.8;
                  });
                  setTimeout(() => {
                    animateTo({ expectedFrameRateRange: { min: 60, max: 120, expected: 120 }, duration: 300, curve: curves.springMotion(0.4, 0.8) }, () => {
                      this.btnScale = 1;
                    });
                  }, 100);
                  this.historyScroller.scrollTo({ xOffset: 0, yOffset: 0, animation: { duration: this.da ? 0 : 300, curve: Curve.EaseOut } });
                }
              }
            })
        }
        .width(48).height(48)
        .position({ bottom: this.watchHistoryFloatBtnY, left: this.smartGripLeft })
        .opacity(this.hand === 1 && this.showBackToTop ? 1 : 0)
        .translate({ x: this.hand === 1 && this.showBackToTop ? 0 : -20 })
        .scale({ x: this.showBackToTop ? this.btnScale : 0, y: this.showBackToTop ? this.btnScale : 0 })
        .hitTestBehavior(this.hand === 1 && this.showBackToTop ? HitTestMode.Default : HitTestMode.None)
        .animation(this.da || this.isDragging ? { duration: 0 } : {
          duration: 300,
          curve: curves.springMotion(0.3, 0.4), expectedFrameRateRange: { min: 60, max: 120, expected: 120 }
        })
        // ⭐ 右侧按钮（右手/默认握持时显示）
        Stack() {
          HdsMiniBarButton({
            barWidth: 48,
            barHeight: 48,
            contentPadding: 0,
            containerSize: { width: 48, height: 48 },
            barBottomMargin: 0,
            barOverlap: true,
            barPosition: BarPosition.End
          }) {
            Image($r('app.media.chevron_down'))
              .width(20).height(20)
              .fillColor(this.floatBtnFollowTheme ? this.customThemeColor : (this.isDarkMode ? Color.White : Color.Black))
              .rotate({ angle: 180 })
          }
          Column()
            .width(48).height(48)
            .hitTestBehavior(HitTestMode.Block)
            .onTouch((event: TouchEvent) => {
              if (event.type === TouchType.Down) {
                this.touchStartWX = event.touches[0].windowX;
                this.touchStartWY = event.touches[0].windowY;
                this.dragStartY = this.watchHistoryFloatBtnY;
                this.touchMoved = false;
                this.isDragging = true;
              } else if (event.type === TouchType.Move) {
                const offYpx = event.touches[0].windowY - this.touchStartWY;
                if (Math.abs(offYpx) > 5) {
                  this.touchMoved = true;
                }
                this.watchHistoryFloatBtnY = Math.max(20, Math.min(this.maxFloatBtnBottom, this.dragStartY - Math.round(this.getUIContext().px2vp(offYpx))));
              } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
                this.isDragging = false;
                if (this.touchMoved) {
                  AppStorage.set('watchHistoryFloatBtnY', this.watchHistoryFloatBtnY);
                  this.saveFloatBtnPrefs();
                } else if (event.type === TouchType.Up) {
                  this.triggerHaptic();
                  animateTo({ expectedFrameRateRange: { min: 60, max: 120, expected: 120 }, duration: 100, curve: Curve.FastOutLinearIn }, () => {
                    this.btnScale = 0.8;
                  });
                  setTimeout(() => {
                    animateTo({ expectedFrameRateRange: { min: 60, max: 120, expected: 120 }, duration: 300, curve: curves.springMotion(0.4, 0.8) }, () => {
                      this.btnScale = 1;
                    });
                  }, 100);
                  this.historyScroller.scrollTo({ xOffset: 0, yOffset: 0, animation: { duration: this.da ? 0 : 300, curve: Curve.EaseOut } });
                }
              }
            })
        }
        .width(48).height(48)
        .position({ bottom: this.watchHistoryFloatBtnY, right: this.smartGripRight })
        .opacity(this.hand !== 1 && this.showBackToTop ? 1 : 0)
        .translate({ x: this.hand !== 1 && this.showBackToTop ? 0 : 20 })
        .scale({ x: this.showBackToTop ? this.btnScale : 0, y: this.showBackToTop ? this.btnScale : 0 })
        .hitTestBehavior(this.hand !== 1 && this.showBackToTop ? HitTestMode.Default : HitTestMode.None)
        .animation(this.da || this.isDragging ? { duration: 0 } : {
          duration: 300,
          curve: curves.springMotion(0.3, 0.4), expectedFrameRateRange: { min: 60, max: 120, expected: 120 }
        })
      } else {
        // ⭐ 智感握姿关闭：单个可拖拽按钮
        Stack() {
          HdsMiniBarButton({
            barWidth: 48,
            barHeight: 48,
            contentPadding: 0,
            containerSize: { width: 48, height: 48 },
            barBottomMargin: 0,
            barOverlap: true,
            barPosition: BarPosition.End
          }) {
            Image($r('app.media.chevron_down'))
              .width(20).height(20)
              .fillColor(this.floatBtnFollowTheme ? this.customThemeColor : (this.isDarkMode ? Color.White : Color.Black))
              .rotate({ angle: 180 })
          }
          Column()
            .width(48).height(48)
            .hitTestBehavior(HitTestMode.Block)
            .onTouch((event: TouchEvent) => {
              if (event.type === TouchType.Down) {
                this.touchStartWX = event.touches[0].windowX;
                this.touchStartWY = event.touches[0].windowY;
                this.dragStartY = this.watchHistoryFloatBtnY;
                this.dragOffsetX = 0;
                this.touchMoved = false;
                this.isDragging = true;
              } else if (event.type === TouchType.Move) {
                const offYpx = event.touches[0].windowY - this.touchStartWY;
                const offXpx = event.touches[0].windowX - this.touchStartWX;
                if (Math.abs(offYpx) > 5 || Math.abs(offXpx) > 5) {
                  this.touchMoved = true;
                }
                this.watchHistoryFloatBtnY = Math.max(20, Math.min(this.maxFloatBtnBottom, this.dragStartY - Math.round(this.getUIContext().px2vp(offYpx))));
                this.dragOffsetX = Math.round(this.getUIContext().px2vp(offXpx));
              } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
                this.isDragging = false;
                if (this.touchMoved) {
                  const totalOffsetX: number = this.dragOffsetX;
                  let newSide: string = this.watchHistoryFloatBtnSide;
                  let sideChanged: boolean = false;
                  if (totalOffsetX < -60) {
                    newSide = 'left';
                    sideChanged = true;
                  } else if (totalOffsetX > 60) {
                    newSide = 'right';
                    sideChanged = true;
                  }
                  if (sideChanged || totalOffsetX !== 0) {
                    animateTo({ expectedFrameRateRange: { min: 60, max: 120, expected: 120 }, duration: 300, curve: Curve.Ease }, () => {
                      this.dragOffsetX = 0;
                      if (sideChanged) {
                        this.watchHistoryFloatBtnSide = newSide;
                      }
                    });
                  } else {
                    this.dragOffsetX = 0;
                  }
                  AppStorage.set('watchHistoryFloatBtnSide', this.watchHistoryFloatBtnSide);
                  AppStorage.set('watchHistoryFloatBtnY', this.watchHistoryFloatBtnY);
                  this.saveFloatBtnPrefs();
                } else {
                  this.dragOffsetX = 0;
                  if (event.type === TouchType.Up) {
                    this.triggerHaptic();
                    animateTo({ expectedFrameRateRange: { min: 60, max: 120, expected: 120 }, duration: 100, curve: Curve.FastOutLinearIn }, () => {
                      this.btnScale = 0.8;
                    });
                    setTimeout(() => {
                      animateTo({ expectedFrameRateRange: { min: 60, max: 120, expected: 120 }, duration: 300, curve: curves.springMotion(0.4, 0.8) }, () => {
                        this.btnScale = 1;
                      });
                    }, 100);
                    this.historyScroller.scrollTo({ xOffset: 0, yOffset: 0, animation: { duration: this.da ? 0 : 300, curve: Curve.EaseOut } });
                  }
                }
              }
            })
        }
        .width(48).height(48)
        .position(this.watchHistoryFloatBtnSide === 'left'
          ? { bottom: this.watchHistoryFloatBtnY, left: 32 }
          : { bottom: this.watchHistoryFloatBtnY, right: 32 })
        .opacity(this.showBackToTop ? 1 : 0)
        .scale({ x: this.showBackToTop ? this.btnScale : 0, y: this.showBackToTop ? this.btnScale : 0 })
        .hitTestBehavior(this.showBackToTop ? HitTestMode.Default : HitTestMode.None)
        .animation(this.da || this.isDragging ? { duration: 0 } : { duration: 300, curve: Curve.Ease, expectedFrameRateRange: { min: 60, max: 120, expected: 120 } })
        .translate({ x: this.dragOffsetX })
      }

  }

  private async saveFloatBtnPrefs(): Promise<void> {
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const pref = await preferences.getPreferences(context, 'my_app_settings');
      await pref.put('watchHistoryFloatBtnSide', this.watchHistoryFloatBtnSide);
      await pref.put('watchHistoryFloatBtnY', this.watchHistoryFloatBtnY);
      await pref.flush();
    } catch (e) {
      logError('保存历史页悬浮按钮位置失败', e);
    }
  }
}
