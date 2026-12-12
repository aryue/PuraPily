import { HeaderGlassControl } from '../components/HeaderGlassControl';
import { BlurChannelHeader } from '../components/BlurChannelHeader';
import { pageBackgroundColor } from '../utils/SurfaceColors';
import { PageWallpaper } from '../components/PageWallpaper';
import { NativeHeaderGlass } from '../components/NativeHeaderGlass';
import { HomeCardMorph } from '../services/HomeCardMorph';
import { AppNavigation } from '../services/AppNavigation';
import { HomeRefreshReusePools } from '../utils/HomeRefreshReusePools';
import { NavRouteShell } from '../components/NavRouteShell';
import { HOME_SEARCH_ROW_HEIGHT, HOME_CHANNEL_ROW_HEIGHT, homeChannelRevealOffset,
  blurTabProgress, blurTabScale, blurTabColor } from '../utils/HomeHeaderLayout';
import { HOME_CHANNEL_CURVE, HOME_CHANNEL_DURATION } from '../utils/HomeChannelMotion';
import { common } from '@kit.AbilityKit';
import { window, uiMaterial } from '@kit.ArkUI';
import { preferences } from '@kit.ArkData';
import { HomeChannelContainer, CHANNEL_TABS, ChannelTabDef, channelPagerIndex } from '../components/HomeChannelContainer';
import { FloatingBottomBar } from '../components/FloatingBottomBar';
import { MinimalHome } from '../components/MinimalHome';
import { DynamicsPage } from './DynamicsPage';
import { ProfilePage } from './ProfilePage';
import { initializeReferenceAppearance } from '../utils/ReferenceAppearance';
import { StatusBarUtils } from '../utils/StatusBarUtils';
import { logError, logInfo } from '../utils/Logger';
import { tabIndicatorCenter } from '../utils/TabIndicatorGeometry';
import { WarmSurfaceController, WarmSurfaceHost } from '../services/WarmSurfaceHost';
import { ImGrpcService } from '../services/ImGrpcService';
import { IjkWarmPool } from '../services/IjkWarmPool';
import { FloatingPiP } from '../services/FloatingPiP';
import { FloatingVideoSurface } from '../services/FloatingVideoSurface';
import { PlayerSurfaceGlobalHost, PlayerSurfaceNode } from '../services/PlayerSurfaceNode';
import systemApp from '@system.app';

const HOME_MESSAGE_REFRESH_MS: number = 30000;
const IMAGE_FILE_CACHE_BYTES: number = 1024 * 1024 * 1024;

@Entry
@Component({ freezeWhenInactive: true })
struct Index {
  @StorageLink('pageWallpaperEnabled') pageWallpaperEnabled: boolean = false;
  @StorageProp('minimalMode') @Watch('updateHomeActivity') minimalMode: boolean = false;
  private tabs: TabsController = new TabsController();
  @State private homeHeaderSearchWidth: number = 200;
  private lastExitBackTime: number = 0;
  private homeSurfaceActive: boolean = true;
  private homeSurfaceInitialized: boolean = false;
  private mainWindow: window.Window | null = null;
  private warmHostCtl: WarmSurfaceController = new WarmSurfaceController();
  @StorageProp('warmSurfaceRequested') private warmSurfaceRequested: boolean = false;
  private playerSurfaceGlobalHost: PlayerSurfaceGlobalHost = new PlayerSurfaceGlobalHost();
  // 全局 Surface 宿主在窗口里的位置/尺寸（vp，窗口坐标）。平时 -3000 离屏隐藏；
  // 进入小窗时由播放页按视频矩形赋值，让系统据此算出小窗的放大起点。
  @StorageLink('pipSurfaceX') pipSurfaceX: number = -3000;
  @StorageLink('pipSurfaceY') pipSurfaceY: number = 0;
  @StorageLink('pipSurfaceW') pipSurfaceW: number = 1;
  @StorageLink('pipSurfaceH') pipSurfaceH: number = 1;
  private sizeListener: ((size: window.Size) => void) | null = null;
  private avoidListener: ((data: window.AvoidAreaOptions) => void) | null = null;
  @State @Watch('updateHomeActivity') private pageVisible: boolean = true;
  @StorageProp('biliCookie') @Watch('onMessageAccountChanged') private messageCookie: string = '';
  @StorageProp('appInBackground') @Watch('updateMessagePolling') private appInBackground: boolean = false;
  @State private messageUnread: number = 0;
  private privateUnread: number = 0;
  private noticeUnread: number = 0;
  private messagePollTimer: number = -1;
  private messagePollGeneration: number = 0;
  private messagePollInFlight: boolean = false;
  @State ready: boolean = false;
  @StorageLink('continuationMainTab') @Watch('updateHomeActivity') activeTab: number = 0;
  @State private dynamicsHasSettled: boolean = false;
  @StorageLink('navStackDepth') @Watch('onNavDepthChanged') navStackDepth: number = 0;
  private readonly pageStack: NavPathStack = new NavPathStack();
  @StorageProp('bottomBarAutoHide') bottomBarAutoHide: boolean = true;
  @StorageProp('homeBlurHeader') @Watch('onHeaderStyleChange') homeBlurHeader: boolean = true;
  @StorageLink('floatingBottomBar') @Watch('updateSearchVisibility') floatingBottomBar: boolean = true;
  @StorageLink('homeBarsHidden') @Watch('updateSearchVisibility') bottomBarHidden: boolean = false;
  @StorageProp('isLandscape') @Watch('updateSearchVisibility') landscapeHeader: boolean = false;
  @StorageLink('homeSearchRowHeight') searchRowHeight: number = HOME_SEARCH_ROW_HEIGHT;
  @State titleContentHeight: number = HOME_SEARCH_ROW_HEIGHT + HOME_CHANNEL_ROW_HEIGHT;
  @State private headerMaterialWidth: number = 0;
  private searchAnimationGeneration: number = 0;
  @State private searchAnimationRunning: boolean = false;
  @StorageLink('userProfileFace') avatar: string = '';
  @StorageLink('isDarkMode') isDarkMode: boolean = true;
  @StorageLink('statusBarHeight') statusBarHeight: number = 0;
  @StorageLink('navIndicatorHeight') navIndicatorHeight: number = 0;
  @StorageLink('homeChannelIndex') @Watch('onChannelChange') channel: number = 2;
  @StorageLink('homeChannelPosition') channelPosition: number = 2;
  @StorageProp('homeChannelTitleAnimating') channelTitleAnimating: boolean = false;
  @State homeTabCenters: number[] = [32, 88, 144, 200, 256, 312];
  private blurChannelScroller: Scroller = new Scroller();
  private blurChannelViewportWidth: number = 0;
  private blurChannelContentWidth: number = 0;
  @StorageLink('homeScrollOffset') homeScrollOffset: number = 0;
  async aboutToAppear(): Promise<void> {
    this.dynamicsHasSettled = this.activeTab === 1;
    // 供播放页 pop 后仍可用的 app 级 UIContext（PiP 小窗在首页创建时要用）。
    PlayerSurfaceNode.setUIContext(this.getUIContext());
    // Keeps the shared-element switch snapshot in the same lifecycle order as the old
    // pageTransition path; card clicks can only happen after this page has appeared.
    HomeCardMorph.primeExitInstant();
    AppStorage.setOrCreate('homeNavigationTransitioning', false);
    this.pageStack.setInterception({
      willShow: (): void => {
        AppStorage.setOrCreate('homeNavigationTransitioning', true);
        HomeRefreshReusePools.notifyActivityChanged();
      },
      didShow: (): void => { this.onNavigationChanged(); }
    });
    AppNavigation.bind(this.pageStack);
    AppNavigation.setBeforeVideoPush(async (): Promise<void> => {
      await FloatingPiP.getInstance().detach();
      FloatingVideoSurface.release();
    });
    this.updateHomeActivity();
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    try {
      systemApp.setImageFileCacheSize(IMAGE_FILE_CACHE_BYTES);
    } catch (error) {
      logError('[Index] configure image file cache failed', error as Error);
    }
    try {
      await initializeReferenceAppearance(context);
      const pref = await preferences.getPreferences(context, 'my_app_settings');
      const cookie = AppStorage.get<string>('biliCookie') ?? '';
      const cachedFace = await pref.get('userProfileFace', '') as string;
      const cachedName = await pref.get('userProfileName', '') as string;
      const cachedMid = await pref.get('userProfileMid', 0) as number;
      const currentMid = Number(cookie.match(/(?:^|;\s*)DedeUserID=(\d+)/)?.[1] ?? 0);
      if (cookie === (AppStorage.get<string>('biliCookie') ?? '')) {
        AppStorage.setOrCreate('userProfileName', cookie.includes('SESSDATA') && currentMid > 0 && cachedMid === currentMid ? cachedName : '');
        this.avatar = cookie.includes('SESSDATA') ? cachedFace : '';
      }
      this.mainWindow = await window.getLastWindow(context);
      const rect = this.mainWindow.getWindowProperties().windowRect;
      this.updateOrientation(rect.width, rect.height);
      this.sizeListener = (size: window.Size): void => this.updateOrientation(size.width, size.height);
      this.mainWindow.on('windowSizeChange', this.sizeListener);
      this.avoidListener = (_data: window.AvoidAreaOptions): void => {
        if (this.mainWindow) {
          this.statusBarHeight = StatusBarUtils.statusBarInset(this.mainWindow);
          const area = this.mainWindow.getWindowAvoidArea(window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR);
          const bottom = this.getUIContext().px2vp(area.bottomRect.height);
          StatusBarUtils.updateNavigationInset(bottom);
        }
      };
      this.mainWindow.on('avoidAreaChange', this.avoidListener);
      StatusBarUtils.updateStatusBarColor(context, this.isDarkMode);
    } catch (error) {
      logError('[Index] initialize failed', error);
    }
    this.ready = true;
    this.updateHomeActivity();
  }

  aboutToDisappear(): void {
    this.pageVisible = false;
    WarmSurfaceHost.resetRequest();
    this.stopMessagePolling();
    if (this.mainWindow && this.sizeListener) {
      this.mainWindow.off('windowSizeChange', this.sizeListener);
    }
    if (this.mainWindow && this.avoidListener) this.mainWindow.off('avoidAreaChange', this.avoidListener);
  }

  private updateOrientation(width: number, height: number): void {
    AppStorage.setOrCreate('isLandscape', width > height);
    if (this.mainWindow) {
      const bottom = this.mainWindow.getWindowAvoidArea(window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR);
      this.statusBarHeight = StatusBarUtils.statusBarInset(this.mainWindow);
      const inset = this.getUIContext().px2vp(bottom.bottomRect.height);
      StatusBarUtils.updateNavigationInset(inset);
      if (this.pageVisible) this.restoreSystemBars();
    }
  }

  onChannelChange(): void {
    this.revealBlurChannel();
    AppStorage.set('homeScrollingChannel', -1);
    this.homeScrollOffset = 0;
    const scene = this.channel === 2 ? 'home:recommend' : this.channel === 3 ? 'home:popular' : '';
    IjkWarmPool.get().activateHomeScene(this.minimalMode ? '' : scene);
  }

  private updateHomeActivity(): void {
    AppStorage.setOrCreate('homeNavCovered', this.navStackDepth > 0);
    const surfaceActive = this.pageVisible && this.activeTab === 0 && this.navStackDepth === 0;
    if (!surfaceActive) AppStorage.set('homeScrollingChannel', -1);
    AppStorage.setOrCreate('homeFeedActive', this.ready && surfaceActive && !this.minimalMode);
    if (this.minimalMode && this.activeTab === 0 && this.navStackDepth === 0) WarmSurfaceHost.resetRequest();
    if (this.homeSurfaceInitialized && surfaceActive && !this.homeSurfaceActive) {
      this.bumpHomeEntranceSettle();
    }
    this.homeSurfaceActive = surfaceActive;
    this.homeSurfaceInitialized = true;
    HomeRefreshReusePools.notifyActivityChanged();
    if (this.minimalMode || this.activeTab !== 0) IjkWarmPool.get().activateHomeScene('');
    this.updateMessagePolling();
    this.updateSearchVisibility();
  }

  private onHeaderStyleChange(): void {
    this.blurChannelViewportWidth = 0;
    this.blurChannelContentWidth = 0;
    this.updateMessagePolling();
    this.updateSearchVisibility();
  }

  private onMessageAccountChanged(): void {
    this.stopMessagePolling();
    this.privateUnread = 0;
    this.noticeUnread = 0;
    this.messageUnread = 0;
    this.updateMessagePolling();
  }

  private updateMessagePolling(): void {
    if (!this.ready || this.minimalMode || this.homeBlurHeader || !this.pageVisible || this.activeTab !== 0 || this.navStackDepth !== 0 || this.appInBackground ||
      !this.messageCookie.includes('SESSDATA=')) {
      this.stopMessagePolling();
      return;
    }
    if (this.messagePollTimer !== -1) return;
    this.messagePollTimer = setInterval(() => { this.refreshMessageUnread(); }, HOME_MESSAGE_REFRESH_MS);
    this.refreshMessageUnread();
  }

  private stopMessagePolling(): void {
    if (this.messagePollTimer === -1) return;
    clearInterval(this.messagePollTimer);
    this.messagePollTimer = -1;
    this.messagePollGeneration++;
    this.messagePollInFlight = false;
  }

  private async refreshMessageUnread(): Promise<void> {
    if (this.messagePollInFlight) return;
    this.messagePollInFlight = true;
    const generation = this.messagePollGeneration;
    const cookie = this.messageCookie;
    try {
      logInfo('[Index] refresh home unread counts');
      const results = await Promise.allSettled([
        ImGrpcService.fetchPrivateUnread(), ImGrpcService.fetchTotalUnread()
      ]);
      if (generation !== this.messagePollGeneration || cookie !== AppStorage.get<string>('biliCookie')) return;
      const messages = results[0];
      const notices = results[1];
      if (messages.status === 'fulfilled') this.privateUnread = messages.value;
      if (notices.status === 'fulfilled') {
        const unread = notices.value;
        this.noticeUnread = unread.reply + unread.at + unread.like + unread.sysMsg;
      }
      this.messageUnread = this.privateUnread + this.noticeUnread;
    } finally {
      if (generation === this.messagePollGeneration) this.messagePollInFlight = false;
    }
  }

  private updateSearchVisibility(): void {
    // 单行顶栏没有可收起的搜索行，保持频道滚动补偿为零。
    const hidden = !this.homeBlurHeader && this.floatingBottomBar && this.activeTab === 0 && this.bottomBarHidden;
    const height = hidden ? 0 : HOME_SEARCH_ROW_HEIGHT;
    // 横屏固定显示整行，仅记录转回竖屏时需要的搜索栏状态。
    if (this.landscapeHeader || this.homeBlurHeader) {
      this.searchAnimationGeneration++;
      this.searchAnimationRunning = false;
      this.searchRowHeight = height;
      this.titleContentHeight = height + HOME_CHANNEL_ROW_HEIGHT;
      return;
    }
    if (this.searchRowHeight === height) {
      if (!this.searchAnimationRunning) this.titleContentHeight = height + HOME_CHANNEL_ROW_HEIGHT;
      return;
    }
    const generation = ++this.searchAnimationGeneration;
    this.searchAnimationRunning = true;
    // Keep the native title large enough for the exiting surface until it has slid out.
    // On entry restore that scope first, then animate the visible glass and content.
    if (!hidden) this.titleContentHeight = HOME_SEARCH_ROW_HEIGHT + HOME_CHANNEL_ROW_HEIGHT;
    this.getUIContext().animateTo({ expectedFrameRateRange: { min: 60, max: 120, expected: 120 },
      duration: 280, curve: Curve.FastOutSlowIn,
      onFinish: (): void => {
        if (generation !== this.searchAnimationGeneration) return;
        this.searchAnimationRunning = false;
        this.titleContentHeight = height + HOME_CHANNEL_ROW_HEIGHT;
      }
    }, () => {
      this.searchRowHeight = height;
    });
  }

  onPageShow(): void {
    this.lastExitBackTime = 0;
    this.pageVisible = true;
    AppNavigation.markIndexVisible(true);
    AppNavigation.notifyAppForeground();
    this.navStackDepth = this.pageStack.size();
    this.updateHomeActivity();
    this.restoreSystemBars();
    this.consumeGoHomeRequest();
  }

  onPageHide(): void {
    AppStorage.setOrCreate('nativeCardLightActive', false);
    this.lastExitBackTime = 0;
    this.pageVisible = false;
    AppNavigation.markIndexVisible(false);
    AppNavigation.notifyAppBackground();
    // Frozen child components may defer @Watch delivery; stop list prefetch synchronously.
    this.updateHomeActivity();
  }

  onNavDepthChanged(): void {
    this.updateHomeActivity();
    this.consumeGoHomeRequest();
    if (this.navStackDepth === 0) {
      this.lastExitBackTime = 0;
      this.restoreSystemBars();
    }
  }

  private onNavigationChanged(): void {
    this.navStackDepth = this.pageStack.size();
    AppStorage.setOrCreate('homeNavigationTransitioning', false);
    AppNavigation.emitTopChanged();
    this.updateHomeActivity();
    this.consumeGoHomeRequest();
    if (this.navStackDepth === 0) {
      this.lastExitBackTime = 0;
      this.restoreSystemBars();
    }
  }

  private consumeGoHomeRequest(): void {
    if (this.navStackDepth !== 0) return;
    if (!AppStorage.get<boolean>('goHome')) return;
    AppStorage.set('goHome', false);
    this.activeTab = 0;
    this.tabs.changeIndex(0);
  }

  private bumpHomeEntranceSettle(): void {
    const revision = (AppStorage.get<number>('homeEntranceSettleRevision') ?? 0) + 1;
    AppStorage.setOrCreate('homeEntranceSettleRevision', revision);
  }

  private restoreSystemBars(): void {
    if (!this.mainWindow) return;
    StatusBarUtils.setSystemBars(this.mainWindow,
      !(AppStorage.get<boolean>('hideStatusBar') ?? false), true);
  }

  onBackPress(): boolean {
    const now = Date.now();
    if (this.lastExitBackTime > 0 && now >= this.lastExitBackTime && now - this.lastExitBackTime < 2000) {
      this.lastExitBackTime = 0;
      return false;
    }
    this.lastExitBackTime = now;
    this.getUIContext().getPromptAction().showToast({ message: '再按一次返回退出应用', duration: 2000 });
    return true;
  }

  private selectTab(index: number): void {
    this.lastExitBackTime = 0;
    if (index === this.activeTab) {
      if (index === 1) {
        AppStorage.setOrCreate('reselectDynamicsFlag', Date.now());
      } else if (index === 0) {
        AppStorage.setOrCreate(`reselectHomeChannel${this.channel}`, Date.now());
      }
      return;
    }
    this.tabs.changeIndex(index);
    this.activeTab = index;
  }

  private navigate(page: string): void {
    AppNavigation.pushUrl({ url: page }).catch((error: Error) => {
      logError('[Index] navigation failed', error);
    });
  }

  private headerControlSize(): number {
    return this.landscapeHeader ? 28 : 40;
  }

  private showSearchPrompt(): boolean {
    return !this.landscapeHeader || this.homeHeaderSearchWidth >= 140;
  }

  @Builder
  HomeSearchRow() {
    Row({ space: this.landscapeHeader ? 10 : 12 }) {
      Column() {
        HeaderGlassControl({ label: '个人主页', controlId: 'home-header-profile',
          controlWidth: this.headerControlSize(), controlHeight: this.headerControlSize(),
          onActivate: () => this.selectTab(2) }) {
          if (this.avatar) {
            Image(this.avatar).width(this.headerControlSize() - 6).height(this.headerControlSize() - 6)
              .borderRadius((this.headerControlSize() - 6) / 2).objectFit(ImageFit.Cover)
              .hitTestBehavior(HitTestMode.None)
          } else {
            Image($r('app.media.ref_profile')).width(this.landscapeHeader ? 18 : 26).aspectRatio(1)
              .fillColor(this.isDarkMode ? '#A2A7AE' : '#757A81').hitTestBehavior(HitTestMode.None)
          }
        }
      }.width(this.headerControlSize()).height(this.headerControlSize())
      Row() {
        HeaderGlassControl({ controlWidth: this.homeHeaderSearchWidth, controlHeight: this.headerControlSize(),
          label: '搜索视频、UP主',
          controlId: 'home-header-search',
          onActivate: () => this.navigate('pages/SearchPage') }) {
          Row({ space: this.landscapeHeader ? 6 : 8 }) {
            Image($r('app.media.ref_search')).width(this.landscapeHeader ? 16 : 20).aspectRatio(1)
              .fillColor(this.isDarkMode ? '#E7E9EB' : '#454A50')
              .hitTestBehavior(HitTestMode.None)
            // HitTestMode.None on the Row does not exclude its children from hit testing.
            if (this.showSearchPrompt()) {
              Text('搜索视频、UP主').fontSize(this.landscapeHeader ? 13 : 14)
                .fontColor(this.isDarkMode ? '#CFD3D8' : '#61666D').maxLines(1)
                .hitTestBehavior(HitTestMode.None)
            }
          }.width('100%').padding({ left: this.landscapeHeader ? 10 : 14, right: this.landscapeHeader ? 10 : 14 })
            .justifyContent(this.showSearchPrompt() ? FlexAlign.Start : FlexAlign.Center)
            .hitTestBehavior(HitTestMode.None)
        }
      }.layoutWeight(1).height(this.headerControlSize())
        .onSizeChange((_old: SizeOptions, size: SizeOptions) => {
          const width = Number(size.width);
          if (width > 0 && Math.abs(width - this.homeHeaderSearchWidth) > 0.5) this.homeHeaderSearchWidth = width;
        })
      HeaderGlassControl({ label: this.messageUnread > 0 ? `消息中心，${this.messageUnread} 条未读` : '消息中心',
        controlWidth: this.headerControlSize(), controlHeight: this.headerControlSize(),
        controlId: 'home-header-message',
        onActivate: () => this.navigate('pages/MessagesPage') }) {
        Stack() {
          Image($r('app.media.ref_message')).width(this.landscapeHeader ? 17 : 23).aspectRatio(1)
            .fillColor(this.isDarkMode ? '#E7E9EB' : '#454A50').hitTestBehavior(HitTestMode.None)
          if (this.messageUnread > 0) {
            Stack({ alignContent: Alignment.TopEnd }) {
              Text(this.messageUnread > 99 ? '99+' : `${this.messageUnread}`)
                .id('home-header-message-unread').fontSize(this.landscapeHeader ? 9 : 10).fontWeight(FontWeight.Medium)
                .fontColor(Color.White).textAlign(TextAlign.Center).maxLines(1)
                .constraintSize({ minWidth: this.landscapeHeader ? 14 : 16 }).height(this.landscapeHeader ? 14 : 16)
                .padding({ left: 3, right: 3 })
                .translate({ x: this.landscapeHeader ? 4 : 0, y: this.landscapeHeader ? -3 : 0 })
                .backgroundColor('#E53958').borderRadius(8)
                .accessibilityLevel('no').hitTestBehavior(HitTestMode.None)
            }.width('100%').height('100%').hitTestBehavior(HitTestMode.None)
          }
        }.width(this.headerControlSize()).height(this.headerControlSize()).hitTestBehavior(HitTestMode.None)
      }
    }.width('100%').height(this.landscapeHeader ? HOME_CHANNEL_ROW_HEIGHT : HOME_SEARCH_ROW_HEIGHT)
      .padding({ left: 14, right: 14 })
  }

  private channelTitleMotion(): AnimateParam {
    return { duration: this.channelTitleAnimating ? HOME_CHANNEL_DURATION : 0, curve: HOME_CHANNEL_CURVE,
      expectedFrameRateRange: { min: 60, max: 120, expected: 120 } };
  }

  @Builder
  HomeChannelTitle(item: ChannelTabDef) {
    Column() {
      Text(item.name).fontSize(16).maxLines(1).flexShrink(0)
        .fontWeight(Math.round(this.channelPosition) === channelPagerIndex(item.index) + 1 ? FontWeight.Bold : FontWeight.Medium)
        .fontColor(Math.round(this.channelPosition) === channelPagerIndex(item.index) + 1 ? '#FB7299' : (this.isDarkMode ? '#A2A7AE' : '#757A81'))
        .animation(this.channelTitleMotion())
    }.layoutWeight(1)
      .height(HOME_CHANNEL_ROW_HEIGHT).justifyContent(FlexAlign.End).padding({ bottom: 8 })
      .onAreaChange((_oldArea: Area, area: Area) => {
        const center = Number(area.position.x) + Number(area.width) / 2;
        if (Math.abs(this.homeTabCenters[channelPagerIndex(item.index)] - center) < 0.1) return;
        const centers = [...this.homeTabCenters];
        centers[channelPagerIndex(item.index)] = center;
        this.homeTabCenters = centers;
      })
      .onClick(() => { this.channel = item.index; })
  }

  @Builder
  HomeChannelTabs() {
    Row() {
      Scroll() {
        Stack({ alignContent: Alignment.BottomStart }) {
          Row() {
            ForEach(CHANNEL_TABS, (item: ChannelTabDef) => {
              this.HomeChannelTitle(item)
            }, (item: ChannelTabDef) => item.index.toString())
          }.width('100%').padding({ left: 8, right: 8 })
          Row().width(16).height(3).borderRadius(2)
            .backgroundColor('#FB7299')
            .translate({ x: tabIndicatorCenter(this.homeTabCenters, this.channelPosition - 1) - 8, y: -3 })
            .animation(this.channelTitleMotion())
            .hitTestBehavior(HitTestMode.None)
        }.width('100%').height(HOME_CHANNEL_ROW_HEIGHT)
          .constraintSize({ minWidth: this.landscapeHeader ? CHANNEL_TABS.length * 42 + 16 : 0 })
      }.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).layoutWeight(1)
    }.width('100%').height(HOME_CHANNEL_ROW_HEIGHT)
      .id('home-channel-strip')
  }

  private headerSurfaceHeight(): number {
    return this.headerTopInset() + HOME_CHANNEL_ROW_HEIGHT + (this.landscapeHeader ? 0 : HOME_SEARCH_ROW_HEIGHT);
  }

  // 拖动时直接跟随 Swiper 的小数页码，松手或点按后沿频道曲线补完剩余行程。
  private blurTabProgress(item: ChannelTabDef): number {
    return blurTabProgress(this.channelPosition - 1, channelPagerIndex(item.index));
  }

  private revealBlurChannel(): void {
    if (!this.homeBlurHeader || this.minimalMode || this.activeTab !== 0 ||
      this.blurChannelViewportWidth <= 0 || this.blurChannelContentWidth <= this.blurChannelViewportWidth) return;
    const current = this.blurChannelScroller.currentOffset();
    const x = homeChannelRevealOffset(current.xOffset, this.blurChannelViewportWidth,
      this.blurChannelContentWidth, channelPagerIndex(this.channel), CHANNEL_TABS.length);
    if (Math.abs(x - current.xOffset) > 0.5) {
      this.blurChannelScroller.scrollTo({ xOffset: x, yOffset: 0, animation: false });
    }
  }

  @Builder
  BlurHomeTitle() {
    Stack() {
      BlurChannelHeader() {
        Row({ space: 8 }) {
          Scroll(this.blurChannelScroller) {
            Row() {
              ForEach(CHANNEL_TABS, (item: ChannelTabDef) => {
                Stack() {
                  // 固定字形，按同一份进度插值字色和缩放。整层 brightness 在真机会给文字加矩形底。
                  Text(item.name).fontSize(20).maxLines(1).maxFontScale(1.08)
                    .fontWeight(650, { enableVariableFontWeight: true })
                    .textShadow({ radius: 5, color: this.isDarkMode ? '#99000000' : '#99FFFFFF' })
                    .fontColor(blurTabColor(this.blurTabProgress(item), this.isDarkMode))
                    .scale({ x: blurTabScale(this.blurTabProgress(item)), y: blurTabScale(this.blurTabProgress(item)) })
                    .animation(this.channelTitleAnimating ? this.channelTitleMotion() : undefined)
                }.height(HOME_CHANNEL_ROW_HEIGHT).layoutWeight(1)
                  .accessibilityGroup(true).accessibilityText(item.name)
                  .accessibilitySelected(this.channel === item.index)
                  .onClick(() => { this.channel = item.index; })
              }, (item: ChannelTabDef) => item.index.toString())
            }.width('100%').constraintSize({ minWidth: CHANNEL_TABS.length * 48 })
              .onSizeChange((_old: SizeOptions, size: SizeOptions) => {
                this.blurChannelContentWidth = Number(size.width);
                this.revealBlurChannel();
              })
          }.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
            .height(HOME_CHANNEL_ROW_HEIGHT).layoutWeight(1)
            .constraintSize({ maxWidth: 480 }).id('home-blur-channel-strip')
            .onSizeChange((_old: SizeOptions, size: SizeOptions) => {
              this.blurChannelViewportWidth = Number(size.width);
              this.revealBlurChannel();
            })
          HeaderGlassControl({ controlWidth: 32, controlHeight: 32, label: '搜索视频、UP主', controlId: 'home-header-search',
            onActivate: () => this.navigate('pages/SearchPage') }) {
            Image($r('app.media.ref_search')).width(18).aspectRatio(1)
              .fillColor(this.isDarkMode ? '#F2F4F8' : '#18191C')
              .hitTestBehavior(HitTestMode.None)
          }
        }.width('100%').justifyContent(FlexAlign.SpaceBetween)
          .padding({ left: 8, right: 14 })
      }
    }.width('100%').id('home-blur-title')
      .visibility(this.activeTab === 0 ? Visibility.Visible : Visibility.None)
  }

  @Builder
  HomeTitle() {
    Stack({ alignContent: Alignment.TopStart }) {
      Stack({ alignContent: Alignment.TopStart }) {
        // Keep the native title scope fixed; glass and controls inherit one translation.
        NativeHeaderGlass({ surfaceWidth: this.headerMaterialWidth,
          materialStyle: uiMaterial.ImmersiveStyle.THICK,
          surfaceHeight: this.headerSurfaceHeight(),
          scopeId: 'home-header-native-scope' })
        if (this.landscapeHeader) {
          Row() {
            Row() { this.HomeChannelTabs() }
              .layoutWeight(1).constraintSize({ maxWidth: 480 })
              .height(HOME_CHANNEL_ROW_HEIGHT)
            // 左右按钮和间距共 104vp，搜索框保留 48～160vp。
            Row() { this.HomeSearchRow() }
              .width('44%').constraintSize({ minWidth: 152, maxWidth: 264 })
              .height(HOME_CHANNEL_ROW_HEIGHT)
          }
          .width('100%').height(HOME_CHANNEL_ROW_HEIGHT).justifyContent(FlexAlign.SpaceBetween)
          .position({ x: 0, y: this.headerTopInset() })
        } else {
          Stack({ alignContent: Alignment.TopStart }) {
            Column() { this.HomeSearchRow() }
              .width('100%').height(HOME_SEARCH_ROW_HEIGHT)
              .translate({ y: this.searchRowHeight - HOME_SEARCH_ROW_HEIGHT })
          }
          // Only mask the portrait slide. At rest the native press can extend above the row.
          .width('100%').height(80).clip(this.searchAnimationRunning)
          .position({ x: 0, y: this.headerTopInset() })
          // Keep the mask below the status bar while the shared group slides upward.
          .translate({ y: HOME_SEARCH_ROW_HEIGHT - this.searchRowHeight })
          // The clip alone still samples all three native capsules over the status bar.
          // The title shrinks on exit completion and expands before the reverse animation.
          .visibility(this.titleContentHeight > HOME_CHANNEL_ROW_HEIGHT ? Visibility.Visible : Visibility.Hidden)
          .hitTestBehavior(this.searchRowHeight === 0 ? HitTestMode.None : HitTestMode.Default)
          .accessibilityLevel(this.searchRowHeight === 0 ? 'no-hide-descendants' : 'auto')
          Row() { this.HomeChannelTabs() }
            .width('100%').height(HOME_CHANNEL_ROW_HEIGHT)
            .position({ x: 0, y: this.headerTopInset() + HOME_SEARCH_ROW_HEIGHT })
        }
      }
      .width('100%').height(this.headerSurfaceHeight())
      .translate({ y: this.landscapeHeader ? 0 : this.searchRowHeight - HOME_SEARCH_ROW_HEIGHT })
      .clip(true)
      .id('home-title-moving-group')
    }
    .width('100%').height(this.landscapeHeader ? this.headerSurfaceHeight() : this.headerTopInset() + this.titleContentHeight)
      // 子控件命中后停止探测下层 Tabs，空白处仍允许滑动信息流。
      .clip(true).hitTestBehavior(HitTestMode.Default)
      .id('home-title-viewport')
      .visibility(this.activeTab === 0 ? Visibility.Visible : Visibility.None)
      .onSizeChange((_previous: SizeOptions, size: SizeOptions) => {
        const width = Number(size.width);
        if (width > 0 && Math.abs(width - this.headerMaterialWidth) > 0.5) this.headerMaterialWidth = width;
      })
  }

  private headerTopInset(): number {
    // Keep interactive controls below the full system camera/status safe area.
    return Math.max(0, this.statusBarHeight);
  }

  @Builder
  NavItem(label: string, icon: Resource, selectedIcon: Resource, index: number) {
    Column({ space: 4 }) {
      Image(this.activeTab === index ? selectedIcon : icon).width(25).height(25)
        .fillColor(this.activeTab === index ? '#FB7299' : '#757A81')
      Text(label).fontSize(11).fontColor(this.activeTab === index ? '#FB7299' : '#757A81')
    }
    .layoutWeight(1).height(54).justifyContent(FlexAlign.Center)
    .onClick(() => this.selectTab(index))
  }

  @Builder
  PageMap(name: string, param: Object) {
    NavRouteShell({ routeName: name, routeParam: param === undefined ? null : param })
  }

  build() {
    Stack() {
      PageWallpaper()
      // 普通首页提前给卡片预热准备宿主；极简模式在其他页面有预热请求时才创建。
      if (this.ready && (!this.minimalMode || (this.warmSurfaceRequested &&
        (this.activeTab !== 0 || this.navStackDepth > 0)))) {
        XComponent({ id: 'warm_host_xc', type: XComponentType.SURFACE, controller: this.warmHostCtl })
          .id('warm-host-surface')
          .width(2).height(2).opacity(0.01)
          .hitTestBehavior(HitTestMode.None)
          // 预热播放器释放后 Surface 仍保留末帧，低透明度也会参与 Surface 重叠判定。
          // 2vp 宿主始终整体离屏，避免连刷满屏视频因与它重叠而回落到 GPU 合成。
          .position({ x: -4, y: 0 })
      }
      // 全局常驻 Surface 宿主：播放页 pop 后（PiP 小窗 / 卡片返回）仍持有同一个
      // XComponent Surface，避免改绑造成的黑帧/快照遮罩。离屏摆放，不参与命中。
      NodeContainer(this.playerSurfaceGlobalHost)
        .width(1080).height(1920)
        .position({ x: -3000, y: 0 })
        .opacity(0.01)
        .hitTestBehavior(HitTestMode.None)
    Stack() {
      if (this.ready) {
        Navigation(this.pageStack) {
          Column() {
            Stack({ alignContent: Alignment.Top }) {
              Tabs({ controller: this.tabs, index: this.activeTab }) {
                TabContent() {
                  if (this.minimalMode) {
                    MinimalHome({ visible: this.pageVisible && this.activeTab === 0 && this.navStackDepth === 0 })
                  } else {
                    HomeChannelContainer()
                  }
                }
                TabContent() { DynamicsPage({ prepareOffscreenRows: this.dynamicsHasSettled }) }
                TabContent() { ProfilePage() }
              }
              .barHeight(0).scrollable(false).animationDuration(150)
              .onChange((index: number) => {
                this.activeTab = index;
                if (index === 1 && !this.dynamicsHasSettled) this.dynamicsHasSettled = true;
              })
              .width('100%').height('100%')
              // Keep the controls mounted while the search row slides. Only the clipped
              // viewport changes height; each glass surface retains its native title scope.
              if (!this.minimalMode) {
                if (this.homeBlurHeader) {
                  this.BlurHomeTitle()
                } else {
                  this.HomeTitle()
                }
              }
            }.width('100%').layoutWeight(1).clip(true)
            if (!this.floatingBottomBar) {
              Row() {
                this.NavItem('首页', $r('app.media.ref_home'), $r('app.media.ref_home_selected'), 0)
                this.NavItem('动态', $r('app.media.ref_dynamic'), $r('app.media.ref_dynamic_selected'), 1)
                this.NavItem('我的', $r('app.media.ref_profile'), $r('app.media.ref_profile_selected'), 2)
              }
              .width('100%').padding({ bottom: this.navIndicatorHeight })
              .backgroundColor(this.pageWallpaperEnabled ? Color.Transparent : pageBackgroundColor(this.isDarkMode))
              .border({ width: { top: 0.5 }, color: this.isDarkMode ? '#242628' : '#E3E5E7' })
            }
          }.width('100%').height('100%')
        }
        .backgroundColor(Color.Transparent)
        .hideTitleBar(true).hideBackButton(true).mode(NavigationMode.Stack)
        .navDestination(this.PageMap)
        .customNavContentTransition((from: NavContentInfo, to: NavContentInfo,
          operation: NavigationOperation): NavigationAnimatedTransition | undefined =>
          AppNavigation.navTransition(from, to, operation))
        .id('main-navigation')
        .ignoreLayoutSafeArea([LayoutSafeAreaType.SYSTEM], [LayoutSafeAreaEdge.TOP, LayoutSafeAreaEdge.BOTTOM])
        .width('100%').height('100%')
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
        if (this.floatingBottomBar && this.navStackDepth === 0) {
          Stack({ alignContent: Alignment.Bottom }) {
            FloatingBottomBar({
              activeIndex: this.activeTab,
              pageActive: this.pageVisible,
              hidden: !this.minimalMode && this.bottomBarAutoHide && this.activeTab === 0 && this.bottomBarHidden,
              onSelect: (index: number) => this.selectTab(index)
            })
          }.width('100%').height('100%').hitTestBehavior(HitTestMode.Transparent).zIndex(10)
        }

      } else {
        LoadingProgress().width(28).height(28).color('#D34E7E')
      }
    }
    .width('100%').height('100%').backgroundColor(this.pageWallpaperEnabled ? Color.Transparent : pageBackgroundColor(this.isDarkMode))
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
    }.width('100%').height('100%')
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
      // 共享元素转场：用于读取首页可视区矩形，校验卡片落点。
      .id('home-morph-root')
  }
}
