import { setSeasonFollowed } from '../api/DynamicFollowApi';
import { FavoriteFolderForm } from '../components/FavoriteFolderForm';
import { SelectionDock, SwipeDelete } from '../components/SelectionDock';
import { HomeRefreshIndicator } from '../components/HomeRefreshIndicator';
import { FavoriteFollowPane } from '../components/FavoriteFollowPane';
import { FavoritesDataService } from '../services/FavoritesDataService';
import { extractMidFromCookie } from '../api/FeedbackService';
import { HeaderGlassControl } from '../components/HeaderGlassControl';
import { HeaderBackButton } from '../components/HeaderBackButton';
import { PageSurface } from '../components/PageSurface';
import { cardItemBg } from '../utils/CardStyle';
import { PageHeader } from '../components/PageHeader';
import { PageWallpaper } from '../components/PageWallpaper';
import { AppNavigation, NavPageHost } from '../services/AppNavigation';
import { VideoListItem } from '../components/VideoListItem';
import { VideoCardFeedback } from '../services/VideoCardFeedback';
import { FirstScreenDataSource } from '../model/FirstScreenDataSource';
import { resizeImageUrl } from '../utils/ImageUrl';
// FavoritesPage.ets - 我的收藏页面（同步B站官方收藏夹）
import { mediaquery, window, curves } from '@kit.ArkUI';
import { logInfo, logWarn, logError } from '../utils/Logger';
import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import {
  batchDealFavResource, deleteFavoriteFolder, setCollectionFavorited, FavFolderItem,
  FavResourceItem,
  isDefaultFavoriteFolder, getFavFolderResources
} from '../api/FavoritesApi';
import { getUserInfo, prefetchVideoPlayback } from '../api/BilibiliApi';
import { hdsMaterial } from '@hms.hds.hdsMaterial';
import { deviceInfo } from '@kit.BasicServicesKit';
import { motion } from '@kit.MultimodalAwarenessKit';
import { StatusBarUtils } from '../utils/StatusBarUtils';
import { VibrateUtils } from '../utils/VibrateUtils';
import { HdsMiniBarButton } from '../components/infra/HdsMiniBarButton';

export interface FavoriteFolderRoute {
  folderId: number;
  folderTitle: string;
  ownerMid: number;
}

enum PageMode {
  FOLDER_LIST,
  FOLDER_DETAIL
}

@Observed
class FavoriteFolderState {
  folders: FavFolderItem[] = [];
  loading: boolean = false;
  loaded: boolean = false;
  error: string = '';
  refreshing: boolean = false;
  generation: number = 0;
}

@Component({ freezeWhenInactive: true })
export struct FavoritesPage {
  @StorageLink('pageWallpaperEnabled') pageWallpaperEnabled: boolean = false;
  @StorageProp('otherCardGlassEnabled') otherCardGlassEnabled: boolean = true;
  @StorageLink('isDarkMode') isDarkMode: boolean = false;
  @StorageLink('wallpaper') wallpaper: string = 'default';
  @StorageLink('customWallpaper') customWallpaper: string = '';
  @StorageLink('wallpaperBlur') wallpaperBlur: number = 0;
  @StorageLink('wallpaperDarkness') wallpaperDarkness: number = 50;
  @StorageLink('wallpaperColor') wallpaperColor: string = '#007DFF';
  @StorageLink('customThemeColor') customThemeColor: string = '#007DFF';
  @StorageLink('da') da: boolean = false;
  @StorageLink('cardTransparentStyle') cardTransparentStyle: boolean = false;
  @StorageLink('cardBorderFollowTheme') cardBorderFollowTheme: boolean = false;
  @StorageLink('cardCapsuleFollowTheme') cardCapsuleFollowTheme: boolean = false;
  @StorageLink('cardCapsuleShow') cardCapsuleShow: boolean = true;
  @StorageLink('cardCapsuleSize') cardCapsuleSize: number = 12;
  @StorageLink('cardCapsuleRadius') cardCapsuleRadius: number = 7;
  @StorageLink('cardCapsuleColor') cardCapsuleColor: string = '';
  @StorageLink('cardBorderOpacity') cardBorderOpacity: number = 40;
  @StorageLink('cardBgOpacity') cardBgOpacity: number = 30;
  @StorageLink('cardBorderWidth') cardBorderWidth: number = 1.5;
  @StorageLink('cardCustomColor') cardCustomColor: string = '';
  @StorageLink('cardListBorderRadius') cardListBorderRadius: number = 12;
  @StorageLink('cardListMargin') cardListMargin: number = 0;
  @StorageLink('hideStatusBar') hideStatusBar: boolean = false;
  @StorageLink('statusBarHeight') globalStatusBarHeight: number = 0;

  @StorageLink('smartGripEnabled') smartGripEnabled: boolean = true;
  @StorageLink('floatBtnFollowTheme') floatBtnFollowTheme: boolean = true;
  @StorageLink('favoritesFloatBtnSide') favoritesFloatBtnSide: string = 'right';
  @StorageLink('favoritesFloatBtnY') favoritesFloatBtnY: number = 120;

  @State pageMode: PageMode = PageMode.FOLDER_LIST;
  @State activeTabIndex: number = 0;
  private readonly folderSources: FirstScreenDataSource<FavFolderItem>[] = [
    new FirstScreenDataSource<FavFolderItem>(), new FirstScreenDataSource<FavFolderItem>()
  ];
  @State @Watch('syncFolderSources') folderPages: FavoriteFolderState[] = [new FavoriteFolderState(), new FavoriteFolderState()];
  @State tabPosition: number = 0;
  @State tabStripWidth: number = 0;
  private folderTabs: TabsController = new TabsController();
  navParams: FavoriteFolderRoute | null = null;
  private openingFolder: boolean = false;
  private lastRevision: number = 0;
  private disposed: boolean = false;
  @StorageProp('navIndicatorHeight') bottomInset: number = 0;
  @State private creating: boolean = false;
  private savingFolder: boolean = false;
  @State private refreshReady: boolean = false;
  private folderRequestVersion: number = 0;
  @State private pagerWidth: number = 0;
  @State currentFolderId: number = 0;
  @State currentFolderTitle: string = '';
  private readonly resourceDataSource = new FirstScreenDataSource<FavResourceItem>();
  @State @Watch('syncResourceDataSource') resourceList: FavResourceItem[] = [];

  private syncResourceDataSource(): void {
    this.resourceDataSource.replaceForViewport(this.resourceList, this.columnCount, this.getUIContext());
  }

  private syncFolderSources(): void {
    const ui = this.getUIContext();
    for (let index = 0; index < this.folderSources.length; index++) {
      const source = this.folderSources[index];
      const folders = this.folderPages[index].folders;
      if (source.getRawItems() !== folders) source.replaceForViewport(folders, this.columnCount, ui);
    }
  }
  @State resourceError: string = '';
  @StorageLink('cardFeedbackRevision') @Watch('onCardFeedbackChange') feedbackRevision: number = 0;

  private onCardFeedbackChange(): void {
    this.resourceList = this.resourceList.filter(item =>
      !VideoCardFeedback.isDismissed(item.bvid, item.upper ? String(item.upper.mid) : ''));
    if (this.managing && this.pageMode === PageMode.FOLDER_DETAIL) this.reconcileSelection();
  }
  @State isLoadingResources: boolean = false;
  @State resourcePage: number = 1;
  @State resourceHasMore: boolean = true;
  @State isLoadingMore: boolean = false;
  @State isLoggedIn: boolean = false;
  @State loginResolved: boolean = false;
  private sessionCookie: string = '';
  @StorageProp('biliCookie') @Watch('onSessionChanged') favoriteSession: string = '';
  @State userMid: number = 0;
  @State isLoadingCovers: boolean = false;
  @State isLandscape: boolean = false;
  @State columnCount: number = 1;

  @State customMaterialLevel: hdsMaterial.MaterialLevel = hdsMaterial.MaterialLevel.ADAPTIVE;
  @State customMaterialType: hdsMaterial.MaterialType = hdsMaterial.MaterialType.IMMERSIVE;
  @State supportImmersive: boolean = false;
  @State imageLoadFailed: boolean = false;

  @State isRefreshing: boolean = false;
  @State showBackToTop: boolean = false;
  @State btnScale: number = 1;
  @State hand: number = 0;
  @State dragOffsetX: number = 0;
  @State isDragging: boolean = false;

  @State tabExpandAnimated: boolean = false;

  private landscapeListener: mediaquery.MediaQueryListener | null = null;
  private resourceScroller: ListScroller = new ListScroller();
  private folderScrollers: Scroller[] = [new Scroller(), new Scroller()];

  private folderScroller(index: number = this.activeTabIndex): Scroller {
    return this.folderScrollers[index];
  }
  private touchStartWX: number = 0;
  private touchStartWY: number = 0;
  private dragStartY: number = 0;
  private gripListenersInitialized: boolean = false;
  private gripSafeAreaLeft: number = 0;
  private gripSafeAreaRight: number = 0;
  private smartGripLeft: number = 0;
  private smartGripRight: number = 0;
  private smartGripBottom: number = 0;
  private maxFloatBtnBottom: number = 592;
  private bottomSafeHeight: number = 0;
  navHost: NavPageHost | null = null;

  aboutToAppear(): void {
    this.disposed = false;
    if (this.navParams) {
      this.pageMode = PageMode.FOLDER_DETAIL;
      this.currentFolderId = this.navParams.folderId;
      this.currentFolderTitle = this.navParams.folderTitle;
    }
    this.lastRevision = AppStorage.get<number>('favoritesDataRevision') ?? 0;
    if (this.navHost) this.navHost.attach(() => this.onPageShown(), (): void => {}, (): boolean => this.onBackPress());
    this.initOrientation();
    this.checkImmersiveSupport();
    this.initSmartGrip();
    this.setStatusBarTransparent();
    this.initBottomSafeHeight();
    this.checkLoginState();
  }

  // 列表和详情各自保留滚动位置；只有后续页面真正改过收藏时才刷新。
  private onPageShown(): void {
    this.openingFolder = false;
    const revision = AppStorage.get<number>('favoritesDataRevision') ?? 0;
    if (this.lastRevision === revision || !this.isLoggedIn || !this.loginResolved || this.removing) return;
    this.lastRevision = revision;
    if (this.navParams) {
      this.loadFolderResources(true);
    } else {
      this.loadFolders(0, true);
    }
  }

  aboutToDisappear(): void {
    this.disposed = true;
    this.folderRequestVersion++;
    this.folderPages[0].generation++;
    if (this.navHost) this.navHost.detach();
    if (this.gripListenersInitialized) {
      try { motion.off('holdingHandChanged', this.onGrip); } catch (_) {}
      this.gripListenersInitialized = false;
    }
    if (this.landscapeListener) {
      this.landscapeListener.off('change');
      this.landscapeListener = null;
    }
  }

  private initOrientation(): void {
    const mainWindow = AppStorage.get<window.Window>('mainWindow');
    if (mainWindow) {
      const props = mainWindow.getWindowProperties();
      this.isLandscape = props.windowRect.width > props.windowRect.height;
      this.columnCount = this.isLandscape ? 2 : 1;
    }
    const mediaQuery = this.getUIContext().getMediaQuery();
    this.landscapeListener = mediaQuery.matchMediaSync('(orientation: landscape)');
    this.landscapeListener.on('change', (result: mediaquery.MediaQueryResult) => {
      const newIsLandscape = result.matches;
      if (this.isLandscape !== newIsLandscape) {
        this.isLandscape = newIsLandscape;
        this.columnCount = this.isLandscape ? 2 : 1;
        this.maxFloatBtnBottom = this.isLandscape ? 392 : 592;
      }
    });
  }

  private checkImmersiveSupport(): void {
    try {
      const apiVersion = deviceInfo.sdkApiVersion ?? 0;
      this.supportImmersive = apiVersion >= 23;
      if (this.supportImmersive) {
        const types: Array<hdsMaterial.MaterialType> = hdsMaterial.getSystemMaterialTypes();
        if (types && types.includes(hdsMaterial.MaterialType.IMMERSIVE)) {
          this.customMaterialType = hdsMaterial.MaterialType.IMMERSIVE;
        } else {
          this.customMaterialType = hdsMaterial.MaterialType.ADAPTIVE;
        }
      }
    } catch (e) {
      this.supportImmersive = false;
    }
  }

  private async setStatusBarTransparent(): Promise<void> {
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const windowClass: window.Window = await window.getLastWindow(context);
      await windowClass.setWindowSystemBarProperties({
        statusBarColor: '#00000000',
        statusBarContentColor: this.isDarkMode ? '#FFFFFF' : '#000000'
      });
      const hideSb: boolean = AppStorage.get<boolean>('hideStatusBar') ?? false;
      await StatusBarUtils.setStatusBarHidden(context, hideSb);
    } catch (error) {
      logError('设置状态栏透明失败', error);
    }
  }

  private async initBottomSafeHeight(): Promise<void> {
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const win = await window.getLastWindow(context);
      const navArea = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR);
      this.bottomSafeHeight = this.getUIContext().px2vp(navArea.bottomRect.height);
    } catch (e) {
      logError('获取底部安全区域高度失败', e);
    }
  }

  private readonly onGrip = (data: number): void => {
    if (data !== this.hand && (data === 1 || data === 2)) {
      this.hand = data;
      this.recalcSmartGripPosition();
    }
  };

  private initSmartGrip(): void {
    if (this.gripListenersInitialized) return;
    try {
      motion.on('holdingHandChanged', this.onGrip);
      this.gripListenersInitialized = true;
    } catch (err) {
      logWarn('[Favorites] 初始化智感握持失败:', err);
    }
  }

  private recalcSmartGripPosition(): void {
    const screenH: number = this.isLandscape ? 520 : 720;
    const bottomSafe: number = 24;
    if (this.isLandscape) {
      this.smartGripBottom = Math.max(bottomSafe + 24, screenH * 0.20);
    } else {
      this.smartGripBottom = Math.max(bottomSafe + 12, screenH * 0.15);
    }
    this.smartGripLeft = this.gripSafeAreaLeft + 16;
    this.smartGripRight = this.gripSafeAreaRight + 8;
  }

  private async checkLoginState(): Promise<void> {
    const cookie = AppStorage.get<string>('biliCookie') ?? '';
    this.sessionCookie = cookie;
    this.isLoggedIn = cookie.includes('SESSDATA');
    if (!this.isLoggedIn) { this.loginResolved = true; return; }
    this.userMid = Number(extractMidFromCookie(cookie));
    if (this.userMid <= 0) {
      const user = await getUserInfo();
      if (this.disposed || cookie !== (AppStorage.get<string>('biliCookie') ?? '')) return;
      if (!user?.isLogin) { this.isLoggedIn = false; this.loginResolved = true; return; }
      this.userMid = user.mid;
    }
    const cache = FavoritesDataService.getInstance();
    if (this.navParams) {
      this.loginResolved = true;
      if (this.navParams.ownerMid !== this.userMid || !(this.currentFolderId > 0)) {
        this.resourceError = '请返回收藏夹列表后重新打开';
        return;
      }
      const cached = cache.peekResources(this.userMid, this.currentFolderId);
      this.resourceList = cached?.items ?? [];
      this.resourceHasMore = cached?.hasMore ?? true;
      await this.loadFolderResources(true);
      return;
    }
    const items = cache.peekFolders(this.userMid, 0);
    if (items !== undefined) { this.folderPages[0].folders = items; this.folderPages[0].loaded = true; }
    this.folderPages = [...this.folderPages];
    this.loginResolved = true;
    await this.loadFolders(0);
  }

  private onSessionChanged(): void {
    if (this.sessionCookie === (AppStorage.get<string>('biliCookie') ?? '')) return;
    this.folderRequestVersion++;
    this.endManagement();
    this.folderPages = [new FavoriteFolderState(), new FavoriteFolderState()];
    this.resourceList = [];
    this.userMid = 0;
    this.creating = false;
    this.savingFolder = false;
    this.followKeys = [];
    this.openingFolder = false;
    this.isRefreshing = false;
    this.isLoadingResources = false;
    this.isLoadingMore = false;
    this.loginResolved = false;
    this.checkLoginState();
  }

  private async loadFolders(index: number = this.activeTabIndex, refresh: boolean = false): Promise<void> {
    const state = this.folderPages[index];
    if (state.loading && !refresh) return;
    const revision = AppStorage.get<number>('favoritesDataRevision') ?? 0;
    const generation = ++state.generation;
    state.loading = true;
    state.error = '';
    this.folderPages = [...this.folderPages];
    try {
      const folders = await FavoritesDataService.getInstance().loadFolders(this.userMid, index, refresh);
      if (state !== this.folderPages[index] || generation !== state.generation ||
        this.sessionCookie !== (AppStorage.get<string>('biliCookie') ?? '')) return;
      if (revision !== (AppStorage.get<number>('favoritesDataRevision') ?? 0)) return;
      if (folders) {
        this.lastRevision = revision;
        state.folders = folders;
        state.loaded = true;
      } else {
        state.error = '获取收藏夹列表失败，请点击重试';
      }
    } catch (err) {
      logError('[FavoritesPage] 加载收藏夹失败', err);
      state.error = '加载失败，请稍后重试';
    } finally {
      if (state !== this.folderPages[index] || generation !== state.generation) return;
      state.loading = false;
      state.refreshing = false;
      this.folderPages = [...this.folderPages];
    }
    if (state.loaded && !state.error) {
      if (this.managing && this.activeTabIndex === index) this.reconcileSelection();
      this.loadAllFolderCovers(index, generation);
    }
  }

  private async loadAllFolderCovers(index: number, generation: number): Promise<void> {
    const state = this.folderPages[index];
    const revision = AppStorage.get<number>('favoritesDataRevision') ?? 0;
    const folders = state.folders.slice(0, 6);
    for (const folder of folders) {
      if (generation !== state.generation || state !== this.folderPages[index]) return;
      if (folder.cover || (folder.covers && folder.covers.length >= 3)) continue;
      try {
        const result = await getFavFolderResources(folder.id, 1, 3);
        if (generation !== state.generation || state !== this.folderPages[index] ||
          revision !== (AppStorage.get<number>('favoritesDataRevision') ?? 0) ||
          this.sessionCookie !== (AppStorage.get<string>('biliCookie') ?? '')) return;
        if (result && result.medias) {
          const covers = result.medias.map(item => item.cover).filter(cover => cover.length > 0);
          while (covers.length > 0 && covers.length < 3) covers.push(covers[0]);
          if (covers.length > 0) {
            // 保留默认夹标记等元数据，不能只重建显示字段。
            folder.covers = covers;
            state.folders = state.folders.slice();
            FavoritesDataService.getInstance().rememberFolders(this.userMid, index, state.folders);
            this.folderPages = [...this.folderPages];
          }
        }
      } catch (err) {
        logWarn('[FavoritesPage] 获取收藏夹封面失败', err);
      }
    }
  }

  private onTabChange(index: number): void {
    if (this.managing && index !== this.activeTabIndex) this.endManagement();
    this.activeTabIndex = index;
    this.tabPosition = index;
    this.showBackToTop = Math.abs(this.folderScroller(index).currentOffset()?.yOffset ?? 0) > 300;
    if (index === 1) return;
    const state = this.folderPages[index];
    if (this.isLoggedIn && !state.loaded && !state.loading) this.loadFolders(index);
  }

  private async onFolderClick(folder: FavFolderItem): Promise<void> {
    if (this.openingFolder || this.managing || this.removing || !this.isLoggedIn || !(folder.id > 0)) return;
    this.openingFolder = true;
    const params: FavoriteFolderRoute = { folderId: folder.id, folderTitle: folder.title, ownerMid: this.userMid };
    try {
      await AppNavigation.pushUrl({ url: 'pages/FavoriteFolderPage', params: params });
    } catch (_) {
      this.openingFolder = false;
      this.getUIContext().getPromptAction().showToast({ message: '无法打开收藏夹' });
    }
  }

  private folderCreated(folder: FavFolderItem): void {
    this.creating = false;
    if (this.disposed || this.sessionCookie !== (AppStorage.get<string>('biliCookie') ?? '')) return;
    const state = this.folderPages[0];
    if (!state.folders.some(item => item.id === folder.id)) {
      state.folders = [...state.folders, folder];
      state.loaded = true;
      this.folderPages = [...this.folderPages];
    }
    this.loadFolders(0, true);
  }

  private async loadFolderResources(isRefresh: boolean): Promise<void> {
    if (this.disposed || !this.isLoggedIn || !(this.currentFolderId > 0) || this.navParams?.ownerMid !== this.userMid ||
      this.sessionCookie !== (AppStorage.get<string>('biliCookie') ?? '')) return;
    const revision = AppStorage.get<number>('favoritesDataRevision') ?? 0;
    const page = isRefresh ? 1 : this.resourcePage + 1;
    if (!isRefresh) {
      if (!this.resourceHasMore || this.isLoadingMore || this.isLoadingResources) return;
      this.isLoadingMore = true;
    } else {
      this.isLoadingResources = true;
      this.resourceError = '';
      this.isLoadingMore = false;
    }
    const version = ++this.folderRequestVersion;
    try {
      const result = await getFavFolderResources(
        this.currentFolderId,
        page,
        20,
        'mtime'
      );
      if (version !== this.folderRequestVersion || this.pageMode !== PageMode.FOLDER_DETAIL ||
        this.sessionCookie !== (AppStorage.get<string>('biliCookie') ?? '')) return;
      if (revision !== (AppStorage.get<number>('favoritesDataRevision') ?? 0)) return;
      if (result) {
        this.lastRevision = revision;
        this.resourcePage = page;
        const medias = result.medias || [];
        if (isRefresh) {
          this.resourceList = medias;
          FavoritesDataService.getInstance().rememberResources(this.userMid, this.currentFolderId, medias, result.has_more || false);
          if (this.managing) this.reconcileSelection();
        } else {
          // 删除会改变下一页的起点；回读边界页时按资源类型和 ID 去重。
          const existing = new Set<string>(this.resourceList.map(item => this.resourceKey(item)));
          this.resourceList = this.resourceList.concat(medias.filter(item => !existing.has(this.resourceKey(item))));
        }
        this.resourceHasMore = result.has_more || false;
      } else {
        this.resourceError = '加载失败，点击重试';
        if (this.resourceList.length === 0) this.resourceHasMore = false;
      }
    } catch (err) {
      if (version !== this.folderRequestVersion || this.pageMode !== PageMode.FOLDER_DETAIL ||
        this.sessionCookie !== (AppStorage.get<string>('biliCookie') ?? '')) return;
      let error = err as Error;
      this.resourceError = '加载失败，点击重试';
      logError(`[FavoritesPage] loadFolderResources异常: ${error.message}`);
    } finally {
      if (version === this.folderRequestVersion) {
        this.isLoadingResources = false;
        this.isLoadingMore = false;
        this.isRefreshing = false;
      }
    }
  }

  private async onLoadMore(): Promise<void> {
    if (this.isLoadingResources || this.isLoadingMore || !this.resourceHasMore ||
      this.pageMode !== PageMode.FOLDER_DETAIL) return;
    if (!this.removing) await this.loadFolderResources(false);
  }

  private goToVideo(video: FavResourceItem): void {
    // ⭐ 预热详情（fire-and-forget）：收藏页只传 bvid，播放页要等详情里的 cid 才能起播，
    //   在转场这一刻先把这次 RTT 发出去，与转场/播放器初始化重叠
    prefetchVideoPlayback(video.bvid, 0, AppStorage.get<number>('defaultVideoQn') ?? 116);
    AppNavigation.pushUrl({
      url: 'pages/VideoPlayerPage',
      params: {
        bvid: video.bvid,
        title: video.title,
        coverUrl: video.cover,
        duration: video.duration
      }
    }).catch((err: Error) => {
      logError('跳转视频播放失败', err.message);
      this.getUIContext().getPromptAction().showToast({ message: '播放页面暂不可用' });
    });
  }

  @State private managing: boolean = false;
  @State private removing: boolean = false;
  @State private selectedKeys: string[] = [];
  @State private followRefresh: number = 0;
  @State private followKeys: string[] = [];

  private enterManagement(): void {
    if (this.removing || this.managing) return;
    if (this.pageMode === PageMode.FOLDER_DETAIL) {
      try { this.resourceScroller.closeAllSwipeActions(); } catch (_) {}
    }
    this.managing = true;
  }

  private endManagement(): void {
    this.managing = false;
    this.selectedKeys = [];
  }

  private folderKey(folder: FavFolderItem): string {
    return !(folder.id > 0) || isDefaultFavoriteFolder(folder) ? '' : `folder:${folder.id}`;
  }

  private resourceKey(item: FavResourceItem): string {
    return `resource:${item.id}:${item.type || 2}`;
  }

  private toggleKey(key: string): void {
    if (!key || this.removing) return;
    this.enterManagement();
    this.selectedKeys = this.selectedKeys.includes(key) ? this.selectedKeys.filter(value => value !== key) :
      [...this.selectedKeys, key];
  }

  private selectableKeys(): string[] {
    if (this.pageMode === PageMode.FOLDER_DETAIL) {
      // VideoListItem 隐藏的反馈项不应被全选后误删。
      return this.resourceList.filter(item => item.id > 0 &&
        !VideoCardFeedback.isDismissed(item.bvid, item.upper ? String(item.upper.mid) : ''))
        .map(item => this.resourceKey(item));
    }
    if (this.activeTabIndex === 1) return this.followKeys;
    return this.folderPages[0].folders.map(item => this.folderKey(item)).filter(key => !!key);
  }

  private reconcileSelection(): void {
    if (!this.managing || this.removing) return;
    const keys = new Set<string>(this.selectableKeys());
    if (keys.size === 0) this.endManagement();
    else this.selectedKeys = this.selectedKeys.filter(key => keys.has(key));
  }

  private selectAll(): void {
    if (this.removing) return;
    const keys = this.selectableKeys();
    this.selectedKeys = this.selectedKeys.length === keys.length ? [] : keys.slice();
  }

  private async confirmRemoval(singleKey: string = ''): Promise<void> {
    if (this.removing || this.disposed || !this.isLoggedIn || (singleKey && this.managing)) return;
    const available = new Set<string>(this.selectableKeys());
    const keys = (singleKey ? [singleKey] : this.selectedKeys).filter(key => available.has(key));
    if (keys.length === 0) return;
    const folderId = this.currentFolderId;
    const cookie = this.sessionCookie;
    const resources = keys[0].startsWith('resource:');
    const folders = keys[0].startsWith('folder:');
    if (resources) {
      try { this.resourceScroller.closeAllSwipeActions(); } catch (_) {}
    }
    this.removing = true;
    let reloadFollow = false;
    try {
      const message = folders ? '删除收藏夹会同时移除夹内收藏，此操作无法撤销。' :
        resources ? '仅从「' + this.currentFolderTitle + '」移除，其他收藏夹不受影响。' : '取消所选作品的追更。';
      const action = folders ? '删除' : resources ? '移除' : '取消追更';
      const answer = await this.getUIContext().getPromptAction().showDialog({
        title: action + ' ' + keys.length + ' 项？', message: message,
        buttons: [{ text: '取消', color: this.isDarkMode ? '#FFFFFF' : '#18191C' }, { text: action, color: '#E24757' }]
      });
      if (answer.index !== 1) return;
      const removed = new Set<string>();
      const valid = new Set<string>(this.selectableKeys());
      for (const key of keys) {
        if (this.disposed || cookie !== (AppStorage.get<string>('biliCookie') ?? '') || cookie !== this.sessionCookie) return;
        if (!valid.has(key)) continue;
        const fields = key.split(':');
        const id = Number(fields[1]);
        if (!(id > 0)) continue;
        let success = false;
        try {
          if (fields[0] === 'resource') {
            success = await batchDealFavResource(id, Number(fields[2]), undefined, String(folderId), cookie);
          } else if (fields[0] === 'show') {
            await setSeasonFollowed(id, false, cookie);
            success = true;
          } else if (fields[0] === 'collection') {
            await setCollectionFavorited(id, false, cookie);
            success = true;
          } else if (fields[0] === 'folder') {
            success = await deleteFavoriteFolder(id, cookie);
          }
        } catch (_) {}
        if (success) removed.add(key);
      }
      if (this.disposed || cookie !== this.sessionCookie || cookie !== (AppStorage.get<string>('biliCookie') ?? '')) return;
      const failed = keys.filter(key => !removed.has(key));
      if (!singleKey) this.selectedKeys = failed;
      if (removed.size > 0) {
        if (resources) {
          this.folderRequestVersion++;
          this.isLoadingResources = false;
          this.isLoadingMore = false;
          this.isRefreshing = false;
          this.lastRevision = AppStorage.get<number>('favoritesDataRevision') ?? 0;
          this.resourceList = this.resourceList.filter(item => !removed.has(this.resourceKey(item)));
          if (this.resourceHasMore) {
            this.resourcePage = Math.floor(this.resourceList.length / 20);
            if (!this.resourceList.length) this.loadFolderResources(true);
          }
        } else if (folders) {
          this.folderPages[0].folders = this.folderPages[0].folders.filter(item => !removed.has(this.folderKey(item)));
          this.folderPages = [...this.folderPages];
          this.loadFolders(0, true);
        } else {
          reloadFollow = true;
        }
      }
      if (failed.length === 0) this.endManagement();
      this.getUIContext().getPromptAction().showToast({ message: failed.length > 0 ?
        '已' + action + ' ' + removed.size + ' 项，' + failed.length + ' 项失败' : '已' + action + ' ' + removed.size + ' 项' });
    } catch (_) {
      // The system back action can dismiss the confirmation dialog.
    } finally {
      this.removing = false;
      if (reloadFollow) this.followRefresh++;
      else if (!this.disposed && this.managing) this.reconcileSelection();
    }
  }

  onBackPress(): boolean {
    if (this.removing || this.savingFolder) return true;
    if (this.creating) { this.creating = false; return true; }
    if (this.managing) { this.endManagement(); return true; }
    return false;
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

  private opacityToHexAlpha(opacity: number): string {
    const clamped = Math.max(0, Math.min(100, opacity));
    const hex = Math.round(clamped / 100 * 255).toString(16).toUpperCase();
    return hex.length < 2 ? '0' + hex : hex;
  }

  private getCardBgColor(): string {
    if (this.cardCustomColor && this.cardCustomColor !== '#007DFF') {
      if (this.cardTransparentStyle) {
        return '#' + this.opacityToHexAlpha(this.cardBgOpacity) + this.cardCustomColor.slice(1);
      }
      return this.cardCustomColor;
    }
    return cardItemBg(this.isDarkMode, this.cardTransparentStyle, this.cardBgOpacity, this.pageWallpaperEnabled);
  }

  private getCardBorderColor(): string {
    if (!this.cardTransparentStyle) return 'transparent';
    if (this.cardBorderFollowTheme) {
      return '#' + this.opacityToHexAlpha(this.cardBorderOpacity) + this.customThemeColor.slice(1);
    }
    if (this.isDarkMode) {
      return `rgba(255,255,255,${this.cardBorderOpacity / 100})`;
    }
    return 'rgba(255,255,255,0.25)';
  }

  private getCoverByIndex(folder: FavFolderItem, idx: number): string {
    const fallback = folder.cover ?? '';
    if (folder.covers && folder.covers.length > idx) {
      return folder.covers[idx];
    }
    return fallback;
  }

  private triggerHaptic(): void {
    try {
      VibrateUtils.vibrateTime(15);
    } catch (err) {
    }
  }

  private async saveFloatBtnPrefs(): Promise<void> {
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const pref = await preferences.getPreferences(context, 'my_app_settings');
      await pref.put('favoritesFloatBtnSide', this.favoritesFloatBtnSide);
      await pref.put('favoritesFloatBtnY', this.favoritesFloatBtnY);
      await pref.flush();
    } catch (e) {
      logError('保存收藏页悬浮按钮位置失败', e);
    }
  }

  // ==================== Build ====================

  @Builder
  private createFolderSheet() {
    FavoriteFolderForm({
      canSubmit: () => this.creating && !this.disposed && this.isLoggedIn &&
        this.sessionCookie === (AppStorage.get<string>('biliCookie') ?? ''),
      onBusy: (busy: boolean) => { this.savingFolder = busy; },
      onCreated: (folder: FavFolderItem) => this.folderCreated(folder),
      onCancel: () => { this.creating = false; }
    })
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      this.FolderScene(this.pageMode === PageMode.FOLDER_DETAIL)
      if (this.managing) {
        SelectionDock({
          allSelected: this.selectedKeys.length > 0 && this.selectedKeys.length === this.selectableKeys().length,
          selectedCount: this.selectedKeys.length, busy: this.removing,
          label: this.pageMode === PageMode.FOLDER_DETAIL ? '移除' : this.activeTabIndex === 1 ? '取消追更' : '删除',
          onSelectAll: () => this.selectAll(), onConfirm: () => { this.confirmRemoval(); }
        })
      } else {
        this.FloatButtonLayer()
      }
    }.width('100%').height('100%')
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
      .bindSheet($$this.creating, this.createFolderSheet(), {
        height: SheetSize.FIT_CONTENT, showClose: false, preferType: SheetType.BOTTOM,
        shouldDismiss: (action: SheetDismiss) => { if (!this.savingFolder) action.dismiss(); }
      })
  }

  // 两侧均为固定槽位，不依赖当前 tab、登录状态或列表加载结果。窄窗先收紧管理按钮，
  // 再缩短返回键后的留白。320vp 时两侧各 88，两个标签各 52，保留 16fp 字号。
  private folderActionsWidth(): number {
    return Math.min(108, Math.max(88, (this.pagerWidth - 24 - 16 - 104) / 2));
  }

  private folderBackWidth(): number {
    return Math.min(this.folderActionsWidth(), Math.max(40, this.pagerWidth - 24 - 16 - 104 - this.folderActionsWidth()));
  }

  @Builder
  private ManageButton(controlWidth: number) {
    if (this.managing || this.selectableKeys().length > 0) {
      HeaderGlassControl({ label: this.managing ? '完成' : '管理', controlWidth: controlWidth, controlId: 'favorites-manage',
        actionEnabled: !this.removing,
        onActivate: () => { if (this.managing) this.endManagement(); else this.enterManagement(); } }) {
        Text(this.managing ? '完成' : '管理').fontSize(14).maxFontScale(controlWidth < 48 ? 1.15 : 1.35)
          .fontColor(this.managing ? (this.isDarkMode ? '#FF94B3' : '#C03664') : (this.isDarkMode ? '#F2F4F8' : '#18191C'))
          .hitTestBehavior(HitTestMode.None)
      }
    }
  }

  @Builder
  private FolderScene(detail: boolean) {
    Stack({ alignContent: Alignment.TopStart }) {
      PageWallpaper()
      Column() {
        if (detail) {
          if (!this.loginResolved) {
            this.InitialLoadingView()
          } else if (!this.isLoggedIn) {
            this.NotLoggedInView()
          } else {
            this.FolderDetailView()
          }
        } else {
            Tabs({ controller: this.folderTabs, index: this.activeTabIndex }) {
              TabContent() { this.FolderPane(0) }
              TabContent() {
                if (!this.loginResolved) {
                  this.InitialLoadingView()
                } else if (!this.isLoggedIn) {
                  this.NotLoggedInView()
                } else {
                  FavoriteFollowPane({ cookie: this.favoriteSession, scroller: this.folderScroller(1),
                    columns: this.columnCount, managing: this.managing, removing: this.removing, selectedKeys: this.selectedKeys, refreshToken: this.followRefresh,
                    onSelect: (key: string) => this.toggleKey(key),
                    onKeys: (keys: string[]) => {
                      this.followKeys = keys;
                      if (this.activeTabIndex === 1) this.reconcileSelection();
                    },
                    active: this.activeTabIndex === 1,
                    onScrollTopChange: (visible: boolean) => {
                      if (this.activeTabIndex === 1) this.showBackToTop = visible;
                    } })
                }
              }
            }.width('100%').height('100%').scrollable(!this.managing).barHeight(0).barPosition(BarPosition.End)
              .animationDuration(this.da ? 0 : 200).animationCurve(Curve.Ease)
              .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
              .onAreaChange((_old: Area, area: Area) => { this.pagerWidth = Number(area.width); })
              .onGestureSwipe((index: number, event: TabsAnimationEvent) => {
                if (this.pagerWidth > 0) this.tabPosition = Math.max(0, Math.min(1, index - event.currentOffset / this.pagerWidth));
              })
              .onAnimationStart((_from: number, to: number) => {
                this.getUIContext().animateTo({ expectedFrameRateRange: { min: 60, max: 120, expected: 120 }, duration: this.da ? 0 : 200, curve: Curve.Ease }, () => { this.tabPosition = to; });
              })
              .onChange((index: number) => this.onTabChange(index))
              .onAnimationEnd((index: number) => this.onTabChange(index))
        }
      }.width('100%').height('100%')
      Column() {
        PageHeader({ withTabs: !detail, scopeId: 'favorites-header-native-scope' }) {
          Column() {
            Row({ space: 8 }) {
              Row() {
                HeaderBackButton({ onBack: () => {
                  this.triggerHaptic();
                  if (!this.onBackPress()) AppNavigation.back();
                } })
              }.width(detail || this.managing ? 40 : this.folderBackWidth())
              if (this.managing) {
                Text('已选择 ' + this.selectedKeys.length + ' 项').layoutWeight(1).fontSize(18).fontWeight(FontWeight.Bold)
                  .fontColor(this.isDarkMode ? '#F2F4F8' : '#18191C').maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
              } else if (!detail) {
                this.TabBar()
              } else {
                Text(this.currentFolderTitle)
                  .fontSize(20).fontWeight(FontWeight.Medium).maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
                  .fontColor(this.isDarkMode ? '#F2F4F8' : '#18191C')
              }
              if (!detail && !this.managing) {
                Row({ space: 8 }) {
                  if (this.activeTabIndex === 0 && this.isLoggedIn && this.loginResolved) {
                    HeaderGlassControl({ label: '新建收藏夹', controlId: 'favorites-create',
                      onActivate: () => { this.creating = true; } }) {
                      Text('+').fontSize(24).maxFontScale(1.2).fontColor(this.isDarkMode ? '#F2F4F8' : '#18191C')
                        .hitTestBehavior(HitTestMode.None)
                    }
                  }
                  this.ManageButton(this.folderActionsWidth() - 48)
                }.width(this.folderActionsWidth()).justifyContent(FlexAlign.End)
              } else {
                this.ManageButton(60)
              }
            }.width('100%').height(48 + this.globalStatusBarHeight)
              .padding({ left: 12, right: 12, top: this.globalStatusBarHeight })
          }.width('100%')
        }
      }.width('100%').position({ x: 0, y: 0 }).zIndex(3)
    }.width('100%').height('100%')
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }

  // ==================== 背景层 ====================

  // ==================== 未登录 ====================

  @Builder
  NotLoggedInView() {
    Column() {
      Blank()
      Text('请先登录B站账号')
        .fontSize(16)
        .fontColor(this.isDarkMode ? '#999999' : '#666666')
      Button('去登录')
        .type(ButtonType.Capsule)
        .backgroundColor('#FB7299')
        .fontColor(Color.White)
        .margin({ top: 16 })
        .onClick(() => {
          AppNavigation.pushUrl({ url: 'pages/QrCodeLoginPage' }).catch(() => {});
        })
      Blank()
    }
    .width('100%')
    .height('100%')
  }

  // ==================== 首次加载 ====================

  @Builder
  InitialLoadingView() {
    Column({ space: 10 }) {
      LoadingProgress().width(28).height(28).color(this.customThemeColor)
      Text('加载中…').fontSize(13).fontColor(this.isDarkMode ? '#C9CDD3' : '#606773')
    }.width('100%').height('100%').justifyContent(FlexAlign.Center)
      .id('favorites-initial-loading')
  }

  // ==================== 错误状态 ====================

  @Builder
  ErrorView(index: number) {
    Column() {
      Blank()
      Text(this.folderPages[index].error)
        .fontSize(14)
        .fontColor('#FF4444')
        .margin({ bottom: 12 })
      Button('重试')
        .type(ButtonType.Capsule)
        .backgroundColor('#FB7299')
        .fontColor(Color.White)
        .onClick(() => this.loadFolders(index, true))
      Blank()
    }
    .width('100%')
    .height('100%')
  }

  // ==================== 空状态 ====================

  @Builder
  EmptyView(index: number) {
    Column() {
      Blank()
      Text('还没有创建收藏夹')
        .fontSize(16)
        .fontColor(this.isDarkMode ? '#999999' : '#666666')
      Blank()
    }
    .width('100%')
    .height('100%')
  }

  // ==================== 收藏夹列表内容 ====================

  @Builder
  private refreshIndicator() {
    HomeRefreshIndicator({
      topInset: this.globalStatusBarHeight + 56, ready: this.refreshReady, color: this.customThemeColor,
      refreshing: this.pageMode === PageMode.FOLDER_DETAIL ? this.isRefreshing : this.folderPages[0].refreshing
    })
  }

  @Builder
  FolderContent(index: number) {
    Column() {
      Refresh({ refreshing: $$this.folderPages[index].refreshing, builder: this.refreshIndicator() }) {
        WaterFlow({ scroller: this.folderScroller(index) }) {
          LazyForEach(this.folderSources[index], (item: FavFolderItem) => {
            FlowItem() {
              this.FolderCard(item)
            }
            .width('100%')
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
          }, (item: FavFolderItem) => `${item.id}:${item.title}:${item.media_count}:${this.folderKey(item)}:${item.cover || ''}:${item.covers?.join(',') || ''}`)
        }
        .columnsTemplate(this.columnCount === 2 ? '1fr 1fr' : '1fr')
        .contentStartOffset(this.globalStatusBarHeight + 48)
        .contentEndOffset(this.bottomInset + 72)
        .columnsGap(this.cardListMargin)
        .rowsGap(this.cardListMargin + 8)
        .width('100%')
        .layoutWeight(1)
        .scrollBar(BarState.Off)
        .cachedCount(4)
        .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
        .padding({ left: 12, right: 12, top: 12, bottom: 0 })
        .backgroundColor('transparent')
        .onScrollIndex((firstIndex: number) => {
          if (index === this.activeTabIndex && this.pageMode === PageMode.FOLDER_LIST) {
            const scrollOffset = this.folderScroller(index).currentOffset()?.yOffset ?? 0;
            this.showBackToTop = Math.abs(scrollOffset) > 300;
          }
        })
      }
      .pullToRefresh(!this.managing && !this.removing)
      .onStateChange((status: RefreshStatus) => { this.refreshReady = status === RefreshStatus.OverDrag; })
      .onRefreshing(() => { this.loadFolders(index, true); })
      .width('100%')
      .layoutWeight(1)
      .backgroundColor('transparent')
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  FolderPane(index: number) {
    if (!this.loginResolved) {
      this.InitialLoadingView()
    } else if (!this.isLoggedIn) {
      this.NotLoggedInView()
    } else if (!this.folderPages[index].loaded && this.folderPages[index].folders.length === 0 && !this.folderPages[index].error) {
      this.InitialLoadingView()
    } else if (this.folderPages[index].error.length > 0 && this.folderPages[index].folders.length === 0) {
      this.ErrorView(index)
    } else if (this.folderPages[index].loaded && this.folderPages[index].folders.length === 0) {
      this.EmptyView(index)
    } else {
      this.FolderContent(index)
    }
  }

  @Builder
  TabBar() {
    Row() {
      Stack({ alignContent: Alignment.BottomStart }) {
        Row() {
          ForEach(['收藏夹', '追更'], (title: string, index: number) => {
            Column() {
              Text(title).fontSize(16).maxLines(1).minFontSize(12).maxFontSize(16)
                .width('100%').textAlign(TextAlign.Center).id('favorites-tab-' + index)
                .fontWeight(Math.round(this.tabPosition) === index ? FontWeight.Bold : FontWeight.Medium)
                .fontColor(Math.round(this.tabPosition) === index ? '#FB7299' : (this.isDarkMode ? '#F2F3F5' : '#30343B'))
            }.layoutWeight(1).height(40).justifyContent(FlexAlign.End).padding({ bottom: 10 })
              .onClick(() => { this.triggerHaptic(); this.folderTabs.changeIndex(index); })
          }, (title: string) => title)
        }.width('100%')
        Row().width(16).height(3).borderRadius(2).backgroundColor('#FB7299')
          .translate({ x: this.tabStripWidth * (this.tabPosition + 0.5) / 2 - 8, y: -3 })
          .hitTestBehavior(HitTestMode.None)
      }.height(40).width('100%').constraintSize({ maxWidth: 160 })
        .onSizeChange((_old: SizeOptions, size: SizeOptions) => { this.tabStripWidth = Number(size.width); })
    }.height(40).layoutWeight(1).justifyContent(FlexAlign.Center)
  }

  // ==================== 收藏夹卡片 ====================

  @Builder
  private folderSelection(folder: FavFolderItem) {
    Stack() {
      if (!this.folderKey(folder)) {
        Row().width(14).height(1.5).borderRadius(1).rotate({ angle: -45 })
          .backgroundColor(this.isDarkMode ? '#A2A7AF' : '#838990').id('favorites-protected-' + folder.id)
      } else if (this.selectedKeys.includes(this.folderKey(folder))) {
        Image($r('app.media.ref_check')).width(15).height(15).fillColor(Color.White)
      }
    }.width(21).height(21).borderRadius(11)
      .position({ x: 6, y: (144 - 21) / 2 })
      .border({ width: 1, color: this.selectedKeys.includes(this.folderKey(folder)) ? '#FB7299' :
        (this.isDarkMode ? '#C0C6CE' : '#777D85') })
      .backgroundColor(this.selectedKeys.includes(this.folderKey(folder)) ? '#FB7299' : Color.Transparent)
      .translate({ x: this.managing ? 0 : -32 }).opacity(this.managing ? 1 : 0)
      .animation({ duration: this.da ? 0 : 220, curve: Curve.FastOutSlowIn,
        expectedFrameRateRange: { min: 60, max: 120, expected: 120 } })
      .id('favorites-check-' + folder.id)
      .hitTestBehavior(HitTestMode.None).accessibilityLevel('no-hide-descendants')
  }

  @Builder
  FolderCard(folder: FavFolderItem) {
    PageSurface({ radius: this.cardListBorderRadius }) {
      Stack({ alignContent: Alignment.TopStart }) {
        Row() {
          Stack() {
            if (this.getCoverByIndex(folder, 0)) {
              Image(resizeImageUrl(this.getCoverByIndex(folder, 2), 640)).autoResize(true)
                .width('100%')
                .height('100%')
                .borderRadius(this.cardListBorderRadius)
                .objectFit(ImageFit.Cover)
                .border({ width: 1, color: this.isDarkMode ? '#33FFFFFF' : '#33000000' })
                .offset({ x: 24, y: 18 })
                .opacity(0.20)

              Image(resizeImageUrl(this.getCoverByIndex(folder, 1), 640)).autoResize(true)
                .width('100%')
                .height('100%')
                .borderRadius(this.cardListBorderRadius)
                .objectFit(ImageFit.Cover)
                .border({ width: 1, color: this.isDarkMode ? '#55FFFFFF' : '#55000000' })
                .offset({ x: 12, y: 9 })
                .opacity(0.50)

              Image(resizeImageUrl(this.getCoverByIndex(folder, 0), 640)).autoResize(true)
                .width('100%')
                .height('100%')
                .borderRadius(this.cardListBorderRadius)
                .objectFit(ImageFit.Cover)
            } else {
              Text('📁')
                .fontSize(36)
                .opacity(0.5)
            }
          }
          .width('42%')
          .height(100)
          .margin({ right: 32 })

          Column() {
            Text(folder.title)
              .fontSize(16)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.isDarkMode ? '#E5E5E5' : '#333333')
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .lineHeight(22)
              .width('100%')

            Row() {
              Text(String(folder.media_count) + ' 个内容')
                .fontSize(13)
                .fontColor(this.isDarkMode ? '#999999' : '#999999')
            }
            .width('100%')
            .margin({ top: 6 })
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)
        }
        .width('100%')
        .height(144)
        .padding({ left: 12, right: 44, top: 12, bottom: 32 })
        .opacity(this.managing && !this.folderKey(folder) ? 0.5 : 1)
        .translate({ x: this.managing ? 32 : 0 })
        .animation({ duration: this.da ? 0 : 220, curve: Curve.FastOutSlowIn,
          expectedFrameRateRange: { min: 60, max: 120, expected: 120 } })
        this.folderSelection(folder)
      }.width('100%').height(144)
      .borderRadius(this.cardListBorderRadius)
      .clip(true)
      .shadow({
        radius: this.otherCardGlassEnabled ? 16 : 0,
        color: this.isDarkMode ? 'rgba(0, 0, 0, 0.3)' : 'rgba(0, 0, 0, 0.08)',
        offsetX: 0,
        offsetY: 2
      })
      .id('favorites-folder-' + folder.id)
      .enabled(!this.managing || !!this.folderKey(folder))
      .accessibilitySelected(this.managing && this.selectedKeys.includes(this.folderKey(folder)))
      .gesture(LongPressGesture({ repeat: false }).onAction(() => { if (!this.managing) this.toggleKey(this.folderKey(folder)); }))
      .onClick(() => {
        if (this.managing && !this.folderKey(folder)) return;
        this.triggerHaptic();
        if (this.managing) this.toggleKey(this.folderKey(folder));
        else this.onFolderClick(folder);
      })
      .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
    }
  }

  // ==================== 收藏夹详情（视频列表） ====================

  @Builder
  private swipeDelete(item: FavResourceItem) {
    SwipeDelete({ label: '从当前收藏夹移除', onConfirm: () => {
      if (!this.managing) this.confirmRemoval(this.resourceKey(item));
    } })
  }

  @Builder
  FolderDetailView() {
    Column() {
      if (this.isLoadingResources && this.resourceList.length === 0) {
        this.InitialLoadingView()
      } else if (this.resourceList.length === 0) {
        Text(this.resourceError || '收藏夹为空')
          .fontSize(16)
          .fontColor(this.isDarkMode ? '#999999' : '#666666')
          .margin({ top: this.globalStatusBarHeight + 56 })
          .onClick(() => { if (this.resourceError) this.loadFolderResources(true); })
      } else {
        Refresh({ refreshing: $$this.isRefreshing, builder: this.refreshIndicator() }) {
          List({ scroller: this.resourceScroller }) {
            LazyForEach(this.resourceDataSource, (item: FavResourceItem) => {
              ListItem() {
                this.VideoCard(item)
              }
              .width('100%')
              .swipeAction({ end: this.managing || this.removing ? undefined : () => { this.swipeDelete(item); } })
            }, (item: FavResourceItem) => this.resourceKey(item))

            if (this.resourceHasMore) {
              ListItem() {
                if (this.isLoadingMore) {
                  Row() {
                    LoadingProgress()
                      .width(20)
                      .height(20)
                      .color('#FB7299')
                    Text('加载中...')
                      .fontSize(13)
                      .fontColor(this.isDarkMode ? '#999999' : '#666666')
                      .margin({ left: 8 })
                  }
                  .width('100%')
                  .height(48)
                  .justifyContent(FlexAlign.Center)
                } else {
                  Text('点击加载更多')
                    .fontSize(13)
                    .fontColor('#FB7299')
                    .width('100%')
                    .height(48)
                    .textAlign(TextAlign.Center)
                    .onClick(() => this.onLoadMore())
                }
              }
            }
          }
          .lanes(this.columnCount, 20)
          .id('favorites-resources')
          .contentStartOffset(this.globalStatusBarHeight + 48)
          .contentEndOffset(this.bottomInset + 72)
          .width('100%')
          .layoutWeight(1)
          .scrollBar(BarState.Off)
          .cachedCount(6)
          .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
          .padding({ left: 12, right: 12, top: 8, bottom: 0 })
          .backgroundColor('transparent')
          .onScrollIndex((firstIndex: number) => {
            if (this.pageMode === PageMode.FOLDER_DETAIL) {
              const scrollOffset = this.resourceScroller.currentOffset()?.yOffset ?? 0;
              this.showBackToTop = Math.abs(scrollOffset) > 300;
            }
          })
        }
        .pullToRefresh(!this.managing && !this.removing)
        .onStateChange((status: RefreshStatus) => { this.refreshReady = status === RefreshStatus.OverDrag; })
        .onRefreshing(() => { this.loadFolderResources(true); })
        .width('100%')
        .layoutWeight(1)
        .backgroundColor('transparent')
      }
    }
    .width('100%')
    .height('100%')
  }

  // ==================== 视频卡片 ====================

  @Builder
  VideoCard(video: FavResourceItem) {
    VideoListItem({
      title: video.title, cover: resizeImageUrl(video.cover, 640), duration: video.duration,
      videoId: video.bvid, ownerMid: video.upper ? String(video.upper.mid) : '',
      playCount: video.cnt_info ? video.cnt_info.play : -1,
      tag: video.title === '已失效视频' ? '已失效' : '',
      managed: true, selectable: this.managing, selected: this.selectedKeys.includes(this.resourceKey(video)),
      primaryActionText: this.managing ? '选择视频' : '播放视频',
      onHold: () => { if (!this.managing) this.toggleKey(this.resourceKey(video)); },
      onActivate: () => { if (this.removing) return; if (this.managing) this.toggleKey(this.resourceKey(video)); else { this.triggerHaptic(); this.goToVideo(video); } }
    })
  }

  // ==================== 骨架屏视频卡片 ====================


  @Builder
  FloatButtonLayer() {
    if (this.smartGripEnabled && !this.isLandscape) {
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
              this.touchStartWY = event.touches[0].windowY;
              this.dragStartY = this.favoritesFloatBtnY;
              this.isDragging = true;
            } else if (event.type === TouchType.Move) {
              const offYpx = event.touches[0].windowY - this.touchStartWY;
              this.favoritesFloatBtnY = Math.max(20, Math.min(this.maxFloatBtnBottom, this.dragStartY - Math.round(this.getUIContext().px2vp(offYpx))));
            } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
              this.isDragging = false;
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
                if (this.pageMode === PageMode.FOLDER_LIST) {
                  this.folderScroller().scrollTo({ xOffset: 0, yOffset: 0, animation: { duration: this.da ? 0 : 300, curve: Curve.EaseOut } });
                } else {
                  this.resourceScroller.scrollTo({ xOffset: 0, yOffset: 0, animation: { duration: this.da ? 0 : 300, curve: Curve.EaseOut } });
                }
              }
            }
          })
      }
      .width(48).height(48)
      .position({ bottom: this.favoritesFloatBtnY, left: this.smartGripLeft })
      .opacity(this.hand === 1 && this.showBackToTop ? 1 : 0)
      .scale({ x: this.showBackToTop ? this.btnScale : 0, y: this.showBackToTop ? this.btnScale : 0 })
      .hitTestBehavior(this.hand === 1 && this.showBackToTop ? HitTestMode.Default : HitTestMode.None)
      .animation(this.da || this.isDragging ? { duration: 0 } : { duration: 300, curve: curves.springMotion(0.3, 0.4) })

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
              this.touchStartWY = event.touches[0].windowY;
              this.dragStartY = this.favoritesFloatBtnY;
              this.isDragging = true;
            } else if (event.type === TouchType.Move) {
              const offYpx = event.touches[0].windowY - this.touchStartWY;
              this.favoritesFloatBtnY = Math.max(20, Math.min(this.maxFloatBtnBottom, this.dragStartY - Math.round(this.getUIContext().px2vp(offYpx))));
            } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
              this.isDragging = false;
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
                if (this.pageMode === PageMode.FOLDER_LIST) {
                  this.folderScroller().scrollTo({ xOffset: 0, yOffset: 0, animation: { duration: this.da ? 0 : 300, curve: Curve.EaseOut } });
                } else {
                  this.resourceScroller.scrollTo({ xOffset: 0, yOffset: 0, animation: { duration: this.da ? 0 : 300, curve: Curve.EaseOut } });
                }
              }
            }
          })
      }
      .width(48).height(48)
      .position({ bottom: this.favoritesFloatBtnY, right: this.smartGripRight })
      .opacity(this.hand !== 1 && this.showBackToTop ? 1 : 0)
      .scale({ x: this.showBackToTop ? this.btnScale : 0, y: this.showBackToTop ? this.btnScale : 0 })
      .hitTestBehavior(this.hand !== 1 && this.showBackToTop ? HitTestMode.Default : HitTestMode.None)
      .animation(this.da || this.isDragging ? { duration: 0 } : { duration: 300, curve: curves.springMotion(0.3, 0.4) })
    } else {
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
              this.dragStartY = this.favoritesFloatBtnY;
              this.dragOffsetX = 0;
              this.isDragging = true;
            } else if (event.type === TouchType.Move) {
              const offYpx = event.touches[0].windowY - this.touchStartWY;
              const offXpx = event.touches[0].windowX - this.touchStartWX;
              this.favoritesFloatBtnY = Math.max(20, Math.min(this.maxFloatBtnBottom, this.dragStartY - Math.round(this.getUIContext().px2vp(offYpx))));
              this.dragOffsetX = Math.round(this.getUIContext().px2vp(offXpx));
            } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
              this.isDragging = false;
              if (event.type === TouchType.Up) {
                const totalOffsetX: number = this.dragOffsetX;
                let newSide: string = this.favoritesFloatBtnSide;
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
                      this.favoritesFloatBtnSide = newSide;
                    }
                  });
                } else {
                  this.dragOffsetX = 0;
                }
                AppStorage.set('favoritesFloatBtnSide', this.favoritesFloatBtnSide);
                AppStorage.set('favoritesFloatBtnY', this.favoritesFloatBtnY);
                this.saveFloatBtnPrefs();
                this.triggerHaptic();
                animateTo({ expectedFrameRateRange: { min: 60, max: 120, expected: 120 }, duration: 100, curve: Curve.FastOutLinearIn }, () => {
                  this.btnScale = 0.8;
                });
                setTimeout(() => {
                  animateTo({ expectedFrameRateRange: { min: 60, max: 120, expected: 120 }, duration: 300, curve: curves.springMotion(0.4, 0.8) }, () => {
                    this.btnScale = 1;
                  });
                }, 100);
                if (this.pageMode === PageMode.FOLDER_LIST) {
                  this.folderScroller().scrollTo({ xOffset: 0, yOffset: 0, animation: { duration: this.da ? 0 : 300, curve: Curve.EaseOut } });
                } else {
                  this.resourceScroller.scrollTo({ xOffset: 0, yOffset: 0, animation: { duration: this.da ? 0 : 300, curve: Curve.EaseOut } });
                }
              }
            }
          })
      }
      .width(48).height(48)
      .position(this.favoritesFloatBtnSide === 'left'
        ? { bottom: this.favoritesFloatBtnY, left: 32 }
        : { bottom: this.favoritesFloatBtnY, right: 32 })
      .opacity(this.showBackToTop ? 1 : 0)
      .scale({ x: this.showBackToTop ? this.btnScale : 0, y: this.showBackToTop ? this.btnScale : 0 })
      .hitTestBehavior(this.showBackToTop ? HitTestMode.Default : HitTestMode.None)
      .animation(this.da || this.isDragging ? { duration: 0 } : { duration: 300, curve: Curve.Ease })
      .translate({ x: this.dragOffsetX })
    }
  }
}
