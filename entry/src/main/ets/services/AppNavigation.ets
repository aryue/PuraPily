import { FloatingVideoTransition } from './FloatingVideoTransition';
import { HomeCardMorph } from './HomeCardMorph';
import { logWarn } from '../utils/Logger';

/** Navigation destination name for every in-app page (without the `pages/` prefix). */
export class AppRoutes {
  static readonly INDEX: string = 'Index';
  static readonly VIDEO_PLAYER: string = 'VideoPlayerPage';
  static readonly LIVE_PLAYER: string = 'LivePlayerPage';
}

export interface AppRouteOptions {
  url: string;
  params?: ESObject;
}

export interface AppPopOptions {
  url?: string;
  animated?: boolean;
}

type PushIntent = 'morph' | 'floating' | 'none';

interface PendingRoute {
  url: string;
  params?: ESObject;
  replace: boolean;
  pushIntent: PushIntent;
}

export interface AppRouteState {
  path: string;
  name: string;
}

export interface SettingsSectionRouteParams {
  section: string;
}

export type AppRouteListener = (path: string) => void;
export type BeforeVideoPush = () => Promise<void> | void;

export const EMPTY_ROUTE_PARAMS: Record<string, Object> = {};

type NavShownCallback = () => void;
type NavBackCallback = () => boolean | void;

/**
 * Per-destination lifecycle bridge.
 *
 * Pages keep their existing onPageShow / onPageHide / onBackPress methods so the
 * same component can be hosted by a NavDestination without duplicating logic.
 */
export class NavPageHost {
  private shownCallback: NavShownCallback | null = null;
  private hiddenCallback: NavShownCallback | null = null;
  private backCallback: NavBackCallback | null = null;
  private shownPending: boolean = false;
  private visible: boolean = false;

  attach(shown: NavShownCallback, hidden: NavShownCallback, back: NavBackCallback | null): void {
    this.shownCallback = shown;
    this.hiddenCallback = hidden;
    this.backCallback = back;
    if (this.shownPending) {
      this.shownPending = false;
      this.notifyShown();
    }
  }

  detach(): void {
    this.shownCallback = null;
    this.hiddenCallback = null;
    this.backCallback = null;
    this.shownPending = false;
    this.visible = false;
  }

  notifyShown(): void {
    if (!this.shownCallback) {
      this.shownPending = true;
      return;
    }
    if (this.visible) return;
    this.visible = true;
    this.shownCallback();
  }

  notifyHidden(): void {
    if (!this.visible) return;
    this.visible = false;
    if (this.hiddenCallback) this.hiddenCallback();
  }

  notifyBack(): boolean {
    if (!this.backCallback) return false;
    return this.backCallback() === true;
  }
}

type RetirePlayer = (removed: () => void) => void;

interface CardEntryRetirement {
  generation: number;
  outgoing: NavigationTransitionProxy;
  entryEnded: boolean;
  navigationEnded: boolean;
}

class AppNavigationService {
  private stack: NavPathStack | null = null;
  private indexVisible: boolean = false;
  private appInBackground: boolean = false;
  private pendingRoutes: PendingRoute[] = [];
  private topListeners: AppRouteListener[] = [];
  private visibleHosts: NavPageHost[] = [];
  private popScrollChannel: number = -1;
  private popChannelScrolling: boolean = false;
  private popCoverSettled: boolean = false;
  private popHoldArmed: boolean = false;
  private popProxy: NavigationTransitionProxy | null = null;
  private previousPlayer?: CardEntryRetirement;
  private leavePlayer?: () => void;
  private popTouches: Set<number> = new Set<number>();
  private popIdleTimer: number = -1;
  private retirePlayer?: RetirePlayer;
  private removingPlayer: boolean = false;
  private instantPushArmed: boolean = false;
  private livePushArmed: boolean = false;
  private pushHoldArmed: boolean = false;
  private pushProxy: NavigationTransitionProxy | null = null;
  private restorePushDeadline_: number = -1;
  private instantPopArmed: boolean = false;
  private beforeVideoPush_: BeforeVideoPush | null = null;

  /** loadContent replaces Index asynchronously; never enqueue restoration on its old stack. */
  prepareForWindowReload(): void {
    this.finishPreviousPlayer();
    this.finishPopHold();
    this.finishPushHold();
    this.stack = null;
    this.indexVisible = false;
    this.visibleHosts = [];
    this.pendingRoutes = [];
    this.beforeVideoPush_ = null;
    this.instantPushArmed = false;
    this.instantPopArmed = false;
    this.livePushArmed = false;
    this.syncDepth();
  }

  bind(stack: NavPathStack): void {
    this.finishPreviousPlayer();
    this.stack = stack;
    this.indexVisible = false;
    this.appInBackground = false;
    this.visibleHosts = [];
    this.resetPopHold();
    this.instantPushArmed = false;
    this.syncDepth();
  }

  /**
   * 打开完整播放页前先清理系统小窗。必须在 push 之前完成：系统 PiP 缓存的
   * 栈顶页会在导航开始时抢先恢复，晚到页面里的 detach 已经来不及。
   */
  setBeforeVideoPush(handler: BeforeVideoPush | null): void {
    this.beforeVideoPush_ = handler;
  }

  markIndexVisible(visible: boolean): void {
    this.indexVisible = visible;
    if (visible) {
      this.flushPending();
      this.emitTopChanged();
    }
  }

  notifyAppBackground(): void {
    this.appInBackground = true;
    this.finishPreviousPlayer();
    if (this.popCoverSettled && this.popScrollChannel >= 0) this.finishPopHold();
    const host = this.topHost();
    if (host) host.notifyHidden();
  }

  notifyAppForeground(): void {
    if (!this.appInBackground) return;
    this.appInBackground = false;
    const host = this.topHost();
    if (host) host.notifyShown();
  }

  registerHost(host: NavPageHost): void {
    if (!this.visibleHosts.includes(host)) this.visibleHosts.push(host);
  }

  unregisterHost(host: NavPageHost): void {
    const index = this.visibleHosts.indexOf(host);
    if (index >= 0) this.visibleHosts.splice(index, 1);
    host.detach();
  }

  hostShown(host: NavPageHost): void {
    this.registerHost(host);
    host.notifyShown();
  }

  hostHidden(host: NavPageHost): void {
    host.notifyHidden();
    // Keep the host registered until its destination is destroyed. App background can
    // hide the top destination without a navigation event; foreground must still find it.
  }

  subscribeTopChanged(listener: AppRouteListener): void {
    if (!this.topListeners.includes(listener)) this.topListeners.push(listener);
  }

  unsubscribeTopChanged(listener: AppRouteListener): void {
    const index = this.topListeners.indexOf(listener);
    if (index >= 0) this.topListeners.splice(index, 1);
  }

  emitTopChanged(): void {
    const path = this.currentPath();
    this.syncDepth();
    for (const listener of this.topListeners) listener(path);
  }

  async pushUrl(options: AppRouteOptions): Promise<void> {
    this.finishPreviousPlayer();
    const generation = Number(options.params?.['homeCoverGeneration']);
    const morph = HomeCardMorph.peekArmed(generation);
    const floating = FloatingVideoTransition.active();
    const pushIntent: PushIntent = morph ? 'morph' : (floating ? 'floating' : 'none');
    if (!this.stack || !this.indexVisible) {
      if (this.popProxy && this.popScrollChannel >= 0) this.finishPopHold();
      this.pendingRoutes.push({ url: options.url, params: options.params, replace: false,
        pushIntent: pushIntent });
      return Promise.resolve();
    }
    const name = this.normalize(options.url);
    if (this.popProxy && this.popScrollChannel >= 0) {
      if (morph && (name === AppRoutes.VIDEO_PLAYER || name === AppRoutes.LIVE_PLAYER)) {
        const leave = this.leavePlayer;
        this.previousPlayer = { generation, outgoing: this.popProxy,
          entryEnded: false, navigationEnded: false };
        this.resetPopHold();
        leave?.();
      } else {
        this.finishPopHold();
      }
    }
    if (name === AppRoutes.INDEX) {
      this.stack.clear(true);
      this.emitTopChanged();
      return Promise.resolve();
    }
    const previous = this.previousPlayer;
    if (name === AppRoutes.VIDEO_PLAYER && !floating && this.beforeVideoPush_) {
      try { await this.beforeVideoPush_(); } catch (error) {
        logWarn(`[AppNavigation] before video push: ${error}`);
      }
    }
    try {
      this.pushPath(name, options.params ?? EMPTY_ROUTE_PARAMS, pushIntent, true);
    } catch (error) {
      if (previous === this.previousPlayer) this.finishPreviousPlayer();
      throw error as Error;
    }
    this.emitTopChanged();
    this.schedulePopHoldCleanup();
    return Promise.resolve();
  }

  private pushPath(name: string, params: ESObject, pushIntent: PushIntent, animated: boolean): void {
    const generation = Number(params['homeCoverGeneration']);
    const morph = pushIntent === 'morph' && HomeCardMorph.peekArmed(generation);
    if (!morph && this.previousPlayer?.generation === generation) this.finishPreviousPlayer();
    // A delayed push can fail after a newer card has already armed its native transition.
    const previousInstant = this.instantPushArmed;
    const previousHold = this.pushHoldArmed;
    const previousLive = this.livePushArmed;
    if (name === AppRoutes.VIDEO_PLAYER) {
      this.instantPushArmed = morph || pushIntent === 'floating';
      this.pushHoldArmed = this.instantPushArmed;
    }
    this.livePushArmed = name === AppRoutes.LIVE_PLAYER && morph;
    try {
      this.stack!.pushPathByName(name, params, animated);
    } catch (error) {
      HomeCardMorph.discardPending(generation);
      this.instantPushArmed = previousInstant;
      this.pushHoldArmed = previousHold;
      this.livePushArmed = previousLive;
      throw error as Error;
    }
    if (this.instantPushArmed) setTimeout((): void => { this.instantPushArmed = false; }, 200);
  }

  replaceUrl(options: AppRouteOptions): Promise<void> {
    this.finishPreviousPlayer();
    if (this.popCoverSettled) this.finishPopHold();
    if (!this.stack || !this.indexVisible) {
      this.pendingRoutes.push({ url: options.url, params: options.params, replace: true,
        pushIntent: 'none' });
      return Promise.resolve();
    }
    const name = this.normalize(options.url);
    if (name === AppRoutes.INDEX) {
      this.stack.clear(true);
    } else {
      this.stack.replacePathByName(name, options.params ?? EMPTY_ROUTE_PARAMS, true);
    }
    this.emitTopChanged();
    this.schedulePopHoldCleanup();
    return Promise.resolve();
  }

  back(options?: AppPopOptions): Promise<void> {
    this.finishPreviousPlayer();
    if (this.popCoverSettled) this.finishPopHold();
    if (!this.stack) return Promise.resolve();
    const size = this.stack.size();
    if (size <= 0) return Promise.resolve();
    const target = options?.url ? this.normalize(options.url) : '';
    const animated = options?.animated ?? true;
    if (target.length > 0) {
      if (target === AppRoutes.INDEX) {
        this.stack.clear(animated);
        this.emitTopChanged();
        this.schedulePopHoldCleanup();
        return Promise.resolve();
      }
      const indexes = this.stack.getIndexByName(target);
      if (indexes.length > 0) {
        this.stack.popToIndex(indexes[indexes.length - 1], animated);
        this.emitTopChanged();
        this.schedulePopHoldCleanup();
        return Promise.resolve();
      }
    }
    this.stack.pop(animated);
    this.emitTopChanged();
    this.schedulePopHoldCleanup();
    return Promise.resolve();
  }

  /**
   * 无动画清栈回首页。进小窗专用：instant（clear(false)）避免播放页走“收起/视频放大”的
   * 过场动画——那会和 PiP 窗口的放大叠在一起，造成“先放大再变条”的怪异路径。
   */
  clearToHomeImmediate(): void {
    this.finishPreviousPlayer();
    if (!this.stack) return;
    this.stack.clear(false);
    this.emitTopChanged();
    this.schedulePopHoldCleanup();
  }

  getParams(): Record<string, Object> | undefined {
    if (!this.stack) return undefined;
    const size = this.stack.size();
    if (size <= 0) return undefined;
    const param: Object | undefined = this.stack.getParamByIndex(size - 1) as Object | undefined;
    return param as Record<string, Object> | undefined;
  }

  getState(): AppRouteState {
    const name = this.topName();
    return { path: 'pages/', name: name.length > 0 ? name : AppRoutes.INDEX };
  }

  currentPath(): string {
    const name = this.topName();
    return 'pages/' + (name.length > 0 ? name : AppRoutes.INDEX);
  }

  // A new touch can precede onScrollStart, or stop a fling without starting another.
  onChannelTouch(channel: number, event: TouchEvent): void {
    if (channel !== this.popScrollChannel || event.type === TouchType.Move) return;
    if (event.type === TouchType.Cancel) {
      this.popTouches.clear();
    } else {
      for (const touch of event.changedTouches) {
        if (event.type === TouchType.Down) this.popTouches.add(touch.id);
        if (event.type === TouchType.Up) this.popTouches.delete(touch.id);
      }
    }
    if (this.popTouches.size > 0) this.cancelPopIdle();
    else this.schedulePopIdle();
  }

  isChannelReturnScrolling(channel: number): boolean {
    return channel === this.popScrollChannel && this.popChannelScrolling;
  }

  setChannelScrolling(channel: number, scrolling: boolean): boolean {
    if (scrolling) {
      if (AppStorage.get<boolean>('homeFeedActive') && AppStorage.get<number>('homeChannelIndex') === channel) {
        AppStorage.setOrCreate('homeScrollingChannel', channel);
      }
    } else if (AppStorage.get<number>('homeScrollingChannel') === channel) {
      AppStorage.set('homeScrollingChannel', -1);
    }
    if (this.popScrollChannel !== channel) return false;
    this.popChannelScrolling = scrolling;
    if (scrolling) this.cancelPopIdle();
    else this.schedulePopIdle();
    return scrolling;
  }

  /** The caller can release playback as soon as the source cover is visible. */
  settlePopCover(retirePlayer?: RetirePlayer): boolean {
    this.popCoverSettled = true;
    if (this.popScrollChannel >= 0 && this.popProxy && !this.appInBackground) {
      this.retirePlayer = retirePlayer;
      this.schedulePopIdle();
      return true;
    }
    this.finishPopHold();
    return false;
  }

  private cancelPopIdle(): void {
    if (this.popIdleTimer !== -1) clearTimeout(this.popIdleTimer);
    this.popIdleTimer = -1;
  }

  private schedulePopIdle(): void {
    const owner = this.popProxy;
    if (!owner || !this.popCoverSettled || this.removingPlayer || this.popChannelScrolling ||
      this.popTouches.size > 0 || this.popIdleTimer !== -1) return;
    // Let a follow-up drag interrupt either phase. Removing the ArkUI tree and ending
    // the navigation transaction in the same frame used to block the list's stop callback.
    this.popIdleTimer = setTimeout(() => {
      if (owner !== this.popProxy) return;
      this.popIdleTimer = -1;
      const retire = this.retirePlayer;
      if (retire) {
        this.retirePlayer = undefined;
        this.removingPlayer = true;
        retire(() => {
          if (owner !== this.popProxy) return;
          this.removingPlayer = false;
          this.schedulePopIdle();
        });
      } else {
        this.finishPopHold();
      }
    }, 240);
  }

  requestPopHold(scrollChannel: number = -1, leavePlayer?: () => void): void {
    this.leavePlayer = leavePlayer;
    this.popScrollChannel = scrollChannel;
    this.popChannelScrolling = false;
    this.popCoverSettled = false;
    this.popHoldArmed = true;
  }

  private resetPopHold(): void {
    this.cancelPopIdle();
    this.leavePlayer = undefined;
    this.popTouches.clear();
    this.retirePlayer = undefined;
    this.removingPlayer = false;
    this.popScrollChannel = -1;
    this.popCoverSettled = false;
    this.popChannelScrolling = false;
    this.popHoldArmed = false;
    this.popProxy = null;
  }

  finishPopHold(): void {
    const proxy = this.popProxy;
    this.resetPopHold();
    if (proxy) proxy.finishTransition();
  }

  cardEntryEnded(generation: number): void {
    const previous = this.previousPlayer;
    if (!previous || previous.generation !== generation) return;
    previous.entryEnded = true;
    if (previous.navigationEnded) this.schedulePreviousPlayerRelease(previous);
  }

  private schedulePreviousPlayerRelease(previous: CardEntryRetirement): void {
    setTimeout(() => {
      if (this.previousPlayer === previous) this.finishPreviousPlayer();
    }, 0);
  }

  private finishPreviousPlayer(): void {
    const previous = this.previousPlayer;
    if (!previous) return;
    this.previousPlayer = undefined;
    previous.outgoing.finishTransition();
  }

  /**
   * 卡片共享元素进入播放页：在封面飞行结束前保持 Navigation push 转场未完成，
   * 让首页（from 页）继续 live 渲染 —— 否则瞬时 push 会把首页整棵树撤掉，
   * 透明播放页底下只剩壁纸，别的卡片全部消失。
   */
  finishPushHold(): void {
    this.pushHoldArmed = false;
    if (this.restorePushDeadline_ !== -1) {
      clearTimeout(this.restorePushDeadline_);
      this.restorePushDeadline_ = -1;
    }
    const proxy = this.pushProxy;
    this.pushProxy = null;
    if (proxy) proxy.finishTransition();
  }

  /**
   * 最小化到系统小窗：POP 必须瞬时完成，几何收缩由 FloatingVideoTransition 自己负责。
   * 不能依赖调用点的 `FloatingVideoTransition.finish()` 先后顺序 —— 转场回调可能晚于它。
   */
  armInstantPop(): void {
    this.instantPopArmed = true;
    setTimeout((): void => { this.instantPopArmed = false; }, 500);
  }

  /**
   * 系统 PiP 还原会自己 push 缓存的播放页。提前截住这次 push 的平台推拉动画，
   * 并让首页保持 live 到底层页面接管完成；否则系统恢复会和 PiP 窗口展开叠加成推拉。
   */
  armSystemRestorePush(): void {
    this.instantPushArmed = true;
    this.pushHoldArmed = true;
    if (this.restorePushDeadline_ !== -1) clearTimeout(this.restorePushDeadline_);
    // 系统恢复不保证一定发 STOPPED/转场结束。超过这个上限必须强制收尾，
    // 否则 Navigation 会一直停在“转场未完成”，触摸和系统返回键都会被吃掉。
    this.restorePushDeadline_ = setTimeout((): void => {
      this.restorePushDeadline_ = -1;
      this.instantPushArmed = false;
      this.pushHoldArmed = false;
      const proxy = this.pushProxy;
      this.pushProxy = null;
      if (proxy) proxy.finishTransition();
    }, 800);
  }

  /**
   * Navigation custom transition protocol.
   *
   * - Home-card player push is instant: the player itself runs the cover morph.
   * - Player minimize/restore pops/pushes are instant: the floating window owns motion.
   * - Player return with the shared-element shrink keeps the destination alive until the
   *   page has finished collapsing, so the live home/source page stays visible underneath.
   * - Everything else returns undefined, keeping the platform transition.
   */
  navTransition(from: NavContentInfo, to: NavContentInfo, operation: NavigationOperation): NavigationAnimatedTransition | undefined {
    if (operation === NavigationOperation.PUSH) {
      if ((to.name === AppRoutes.VIDEO_PLAYER && (this.instantPushArmed || FloatingVideoTransition.active())) ||
        (to.name === AppRoutes.LIVE_PLAYER && this.livePushArmed)) {
        this.livePushArmed = false;
        this.instantPushArmed = false;
        this.pushHoldArmed = false;
        const previous = this.previousPlayer;
        let owner: NavigationTransitionProxy | null = null;
        return {
          timeout: 1200,
          transition: (proxy: NavigationTransitionProxy): void => {
            owner = proxy;
            this.pushProxy = proxy;
          },
          onTransitionEnd: (_success: boolean): void => {
            if (this.pushProxy === owner) this.pushProxy = null;
            if (previous && this.previousPlayer === previous) {
              previous.navigationEnded = true;
              // Navigation can time out while the player still holds its cover for the first frame.
              if (previous.entryEnded || HomeCardMorph.peekArmed(previous.generation)) {
                this.schedulePreviousPlayerRelease(previous);
              }
            }
          }
        };
      }
      return undefined;
    }
    if (operation !== NavigationOperation.POP ||
      (from.name !== AppRoutes.VIDEO_PLAYER && from.name !== AppRoutes.LIVE_PLAYER)) return undefined;
    if (from.name === AppRoutes.VIDEO_PLAYER && (this.instantPopArmed || FloatingVideoTransition.active())) {
      this.instantPopArmed = false;
      return {
        timeout: 1,
        transition: (proxy: NavigationTransitionProxy): void => { proxy.finishTransition(); }
      };
    }
    if (this.popHoldArmed) {
      this.popHoldArmed = false;
      let owner: NavigationTransitionProxy | null = null;
      return {
        timeout: this.popScrollChannel >= 0 ? 15000 : 1000,
        transition: (proxy: NavigationTransitionProxy): void => {
          owner = proxy;
          this.popProxy = proxy;
        },
        onTransitionEnd: (_success: boolean): void => {
          if (this.previousPlayer?.outgoing === owner) this.previousPlayer = undefined;
          if (owner !== this.popProxy) return;
          this.resetPopHold();
        }
      };
    }
    return undefined;
  }

  private flushPending(): void {
    if (!this.stack || this.pendingRoutes.length === 0) return;
    const pending = this.pendingRoutes;
    this.pendingRoutes = [];
    for (const route of pending) {
      const name = this.normalize(route.url);
      if (name === AppRoutes.INDEX) continue;
      if (route.replace) {
        this.stack.replacePathByName(name, route.params ?? EMPTY_ROUTE_PARAMS, false);
      } else {
        try {
          this.pushPath(name, route.params ?? EMPTY_ROUTE_PARAMS, route.pushIntent, false);
        } catch (error) {
          logWarn(`[AppNavigation] queued push ${name}: ${error}`);
        }
      }
    }
    this.emitTopChanged();
  }

  private schedulePopHoldCleanup(): void {
    setTimeout((): void => {
      if (this.popHoldArmed && this.popProxy === null) this.popHoldArmed = false;
    }, 100);
  }

  private topHost(): NavPageHost | null {
    if (this.visibleHosts.length === 0) return null;
    return this.visibleHosts[this.visibleHosts.length - 1];
  }

  private topName(): string {
    if (!this.stack || this.stack.size() <= 0) return '';
    const names = this.stack.getAllPathName();
    return names.length > 0 ? names[names.length - 1] : '';
  }

  private syncDepth(): void {
    AppStorage.setOrCreate('navStackDepth', this.stack ? this.stack.size() : 0);
  }

  private normalize(url: string): string {
    let name = url.trim();
    if (name.startsWith('/')) name = name.substring(1);
    if (name.startsWith('pages/')) name = name.substring(6);
    name = name.replace(/\.(ets|js|ts)$/, '');
    if (name.length === 0) logWarn('[AppNavigation] empty route url');
    return name;
  }
}

export const AppNavigation = new AppNavigationService();
