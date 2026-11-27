import type { PlaybackPlayer } from './PlaybackPlayer';
import PiPWindow from '@ohos.PiPWindow';
import { UIContext } from '@kit.ArkUI';
import { media } from '@kit.MediaKit';
import { image } from '@kit.ImageKit';
import { FloatingVideoSurface } from './FloatingVideoSurface';
import { FloatingVideoTransition } from './FloatingVideoTransition';
import { LiveViewHelper } from './LiveViewHelper';
import { PlayerService } from './PlayerService';
import { logInfo, logWarn } from '../utils/Logger';
import { AppNavigation } from './AppNavigation';
import { PlayerSurfaceNode } from './PlayerSurfaceNode';

/** One system PiP session owns the floating video, both inside and outside the app. */
export class FloatingPiP {
  private static instance_: FloatingPiP = new FloatingPiP();
  private controller_: PiPWindow.PiPController | null = null;
  private uiContext_: UIContext | null = null;
  private opening_: boolean = false;
  private active_: boolean = false;
  private restoring_: boolean = false;
  private closing_: boolean = false;
  private observedVideo_: PlaybackPlayer | null = null;
  private onPlaybackState_: (state: string) => void = (state: string): void => {
    const player = PlayerService.getInstance();
    if (player.videoPlayer !== this.observedVideo_) return;
    player.playbackState = state === 'playing' ? 'playing' : 'paused';
    if (player.playerState) player.playerState.isPlaying = state === 'playing';
    if (state === 'completed') {
      LiveViewHelper.updateProgress((this.observedVideo_?.duration || 0) / 1000);
    }
    if (state === 'playing' || state === 'paused' || state === 'completed') {
      LiveViewHelper.updatePlayState(state === 'playing');
    }
    // 页面已退出，浮窗/后台播放也到结尾：没有可控制对象了，播控中心必须一起收掉。
    if (state === 'completed') LiveViewHelper.end();
    this.syncPlayback();
  };
  private onPlaybackTime_: (time: number) => void = (time: number): void => {
    const player = PlayerService.getInstance();
    if (player.videoPlayer !== this.observedVideo_) return;
    if (this.seekPlayer_ === player.videoPlayer && this.activeSeekMs_ >= 0) return;
    if (player.playerState) player.playerState.currentTime = time / 1000;
    if (this.observedVideo_?.state === 'playing') {
      player.getDashServer?.()?.prefetchForPlayback?.(time, player.playerState?.playbackRate || 1);
    }
    AppStorage.setOrCreate('cardCurrentTime', time / 1000);
    LiveViewHelper.updateProgress(time / 1000);
  };
  private seekPlayer_: PlaybackPlayer | null = null;
  private pendingSeekMs_: number = -1;
  private lastSeekAt_: number = 0;
  private activeSeekMs_: number = -1;
  private seekDoneTimer_: number = -1;
  private onSeekDone_: (position: number) => void = (position: number): void => {
    if (this.activeSeekMs_ >= 0 && Math.abs(position - this.activeSeekMs_) <= 1000) this.finishSeek();
  };
  private seekDelay_: number = -1;
  private seekInterval_: number = -1;
  private seekDirection_: number = 0;
  private seekHeld_: boolean = false;
  private seekWasPlaying_: boolean = false;

  static getInstance(): FloatingPiP { return FloatingPiP.instance_; }

  async open(uiContext: UIContext, width: number, height: number,
    onSourceFrame?: (frame: image.PixelMap) => void): Promise<boolean> {
    if (this.active_) return true;
    if (this.opening_ || AppStorage.get<boolean>('appInBackground') || !PiPWindow.isPiPEnabled()) return false;
    this.opening_ = true;
    this.uiContext_ = uiContext;
    try {
      await this.detach();
      if (!await FloatingVideoSurface.waitForLayout()) throw new Error('Source video layout is not ready');
      const controller = await PiPWindow.create({
        context: uiContext.getHostContext(), componentController: FloatingVideoSurface.controller,
        navigationId: 'main-navigation',
        contentWidth: Math.max(1, Math.round(width)), contentHeight: Math.max(1, Math.round(height)),
        templateType: PiPWindow.PiPTemplateType.VIDEO_PLAY,
        controlGroups: [PiPWindow.VideoPlayControlGroup.FAST_FORWARD_BACKWARD]
      });
      this.controller_ = controller;
      this.restoring_ = false;
      this.closing_ = false;
      controller.on('stateChange', (state: PiPWindow.PiPState, reason: string) => {
        if (this.controller_ !== controller) return;
        const video = PlayerService.getInstance().videoPlayer;
        logInfo(`[FloatingPiP] state=${state}, reason=${reason}, surface=${video?.surfaceId}, time=${video?.currentTime}, player=${video?.state}`);
        if (state === PiPWindow.PiPState.ABOUT_TO_START) {
          FloatingVideoSurface.setBlackout(false);
          AppStorage.setOrCreate('floatingPiPActive', true);
        } else if (state === PiPWindow.PiPState.STARTED) {
          this.active_ = true;
          FloatingVideoSurface.bindPlayer();
          FloatingVideoSurface.park();
          this.syncPlayback();
        } else if (state === PiPWindow.PiPState.ABOUT_TO_RESTORE) {
          this.restoring_ = true;
          // Must be synchronous: the system can start its cached-page push before our
          // async frame reads finish. Arm the instant/hold transition first, then let
          // the system push land without the platform slide animation.
          FloatingVideoTransition.begin('restore');
          FloatingVideoTransition.restoreExpanded = true;
          AppNavigation.armSystemRestorePush();
          FloatingVideoSurface.setBlackout(false);
          // The old pre-minimize frame is stale. Drop it; a fresh frame is
          // captured from the live PiP source right below.
          FloatingVideoTransition.clearPausedFrame();
          if (this.uiContext_ && FloatingVideoTransition.source) FloatingVideoSurface.prepare(this.uiContext_, FloatingVideoTransition.source);
          this.restorePlayer();
        } else if (state === PiPWindow.PiPState.STOPPED) {
          this.active_ = false;
          AppStorage.setOrCreate('floatingPiPActive', false);
          if (this.restoring_) {
            this.restoring_ = false;
            this.endPlaybackObservation();
            this.disposeController(controller);
            // 系统恢复可能复用旧页面实例，也可能页面接管失败；无论如何，
            // 恢复用的整窗 Overlay 和持有转场都必须在窗口停止后兜底收掉，
            // 否则它们会永久挡住触摸和系统返回键。
            setTimeout((): void => {
              FloatingVideoSurface.release();
              FloatingVideoTransition.restoreExpanded = false;
              FloatingVideoTransition.finish();
              AppNavigation.finishPushHold();
              AppStorage.setOrCreate('floatingPiPActive', false);
            }, 1200);
          } else if (!this.closing_ && (reason === 'panelActionDelete' || reason === 'dragDelete' || reason === '0')) {
            this.endPlaybackObservation();
            this.disposeController(controller);
            // Detach the OverlayManager entry instead of only hiding it: a parked
            // wrapper can keep a full-window input region and swallow every touch.
            FloatingVideoSurface.release();
            LiveViewHelper.end();
            AppStorage.set('videoMinimized', false);
            AppStorage.set('minimizedVideoState', '');
            FloatingVideoTransition.clearPausedFrame();
            PlayerService.getInstance().release();
          }
        } else if (state === PiPWindow.PiPState.ERROR) {
          this.active_ = false;
          AppStorage.setOrCreate('floatingPiPActive', false);
        }
      });
      controller.on('controlPanelActionEvent', (event: PiPWindow.PiPActionEventType, status?: number) => {
        if (event === 'fastForward') { this.seekBy(15); return; }
        if (event === 'fastBackward') { this.seekBy(-15); return; }
        if (event === 'playbackStateChanged') {
          const player = PlayerService.getInstance();
          if (status === PiPWindow.PiPControlStatus.PLAY) { FloatingVideoTransition.clearPausedFrame(); player.play(); }
          else player.pause();
          this.syncPlayback();
        }
      });
      // Let the system restore the cached Navigation top itself. The page must not be
      // pushed again by the app, otherwise two player pages compete and the top one can
      // swallow input. The platform push animation is intercepted in AppNavigation.
      controller.setAutoStartEnabled(true);
      // Snapshot the *PiP source surface* after binding: completed/paused players may
      // fail the page-surface readback, and the app page needs a real frame to cover
      // the black video rect while the surface is owned by the PiP window.
      if (onSourceFrame) {
        try {
          await new Promise<void>((resolve) => { setTimeout(resolve, 48); });
          const frame = await image.createPixelMapFromSurfaceWithTransformation(
            FloatingVideoSurface.controller.getXComponentSurfaceId(), true);
          if (frame) onSourceFrame(frame);
        } catch (_e) { logWarn('[FloatingPiP] source frame snapshot unavailable'); }
      }
      // waitForLayout() has already bound the player to this surface. Give the decoder one
      // frame (paused players are seeked in bindPlayer) before the system snapshots the
      // window for its start animation — otherwise the PiP window flashes black.
      await new Promise<void>((resolve) => { setTimeout(resolve, 160); });
      await controller.startPiP();
      FloatingVideoSurface.bindPlayer();
      // Keep the player page (with its snapshot cover) on screen until the system PiP
      // window is actually started; popping earlier leaves a gap where neither side draws.
      await this.waitUntilStarted(400);
      return true;
    } catch (error) {
      logWarn(`[FloatingPiP] open: ${error}`);
      await this.detach();
      return false;
    } finally { this.opening_ = false; }
  }

  /** Foregrounding the app leaves the same system window and Surface in place. */
  foreground(): void { this.syncPlayback(); }

  /**
   * Node-migration PiP: the player stays bound to the single persistent
   * PlayerSurfaceNode surface (never rebound). Source-mode PiP pulls that same
   * surface into the system window; the page's video area simply goes black
   * (surface left) and the PiP shows the live video — no snapshot cover.
   */
  async openWithNode(uiContext: UIContext, width: number, height: number,
    onStarted?: () => void): Promise<boolean> {
    if (this.active_) return true;
    if (this.opening_ || AppStorage.get<boolean>('appInBackground') || !PiPWindow.isPiPEnabled()) return false;
    this.opening_ = true;
    this.uiContext_ = uiContext;
    try {
      await this.detach();
      const controller = await PiPWindow.create({
        context: uiContext.getHostContext(),
        componentController: PlayerSurfaceNode.controller,
        navigationId: 'main-navigation',
        contentWidth: Math.max(1, Math.round(width)), contentHeight: Math.max(1, Math.round(height)),
        templateType: PiPWindow.PiPTemplateType.VIDEO_PLAY,
        controlGroups: [PiPWindow.VideoPlayControlGroup.FAST_FORWARD_BACKWARD]
      });
      this.controller_ = controller;
      this.restoring_ = false;
      this.closing_ = false;
      controller.on('stateChange', (state: PiPWindow.PiPState, reason: string) => {
        if (this.controller_ !== controller) return;
        const video = PlayerService.getInstance().videoPlayer;
        logInfo(`[FloatingPiP:node] state=${state}, reason=${reason}, surface=${video?.surfaceId}, time=${video?.currentTime}, player=${video?.state}`);
        if (state === PiPWindow.PiPState.ABOUT_TO_START) {
          AppStorage.setOrCreate('floatingPiPActive', true);
        } else if (state === PiPWindow.PiPState.STARTED) {
          this.active_ = true;
          this.syncPlayback();
          if (onStarted) { try { onStarted(); } catch (_e) { logWarn('[FloatingPiP:node] onStarted error'); } }
        } else if (state === PiPWindow.PiPState.ABOUT_TO_RESTORE) {
          this.restoring_ = true;
          FloatingVideoTransition.begin('restore');
          FloatingVideoTransition.restoreExpanded = true;
          AppNavigation.armSystemRestorePush();
          this.endPlaybackObservation();
          // Put the (currently empty, Surface is in the PiP) XComponent back into
          // the page BEFORE the PiP releases the Surface. When the window stops,
          // the system hands the same Surface straight back to this now-in-page
          // XComponent, so the page goes video with no black gap after landing.
          PlayerSurfaceNode.moveToPageHost();
          this.restoreNodePlayer();
        } else if (state === PiPWindow.PiPState.STOPPED) {
          this.active_ = false;
          AppStorage.setOrCreate('floatingPiPActive', false);
          if (this.restoring_) {
            this.restoring_ = false;
            this.endPlaybackObservation();
            this.disposeController(controller);
            setTimeout((): void => {
              FloatingVideoTransition.restoreExpanded = false;
              FloatingVideoTransition.finish();
              AppNavigation.finishPushHold();
            }, 1200);
          } else if (!this.closing_ && (reason === 'panelActionDelete' || reason === 'dragDelete' || reason === '0')) {
            this.endPlaybackObservation();
            this.disposeController(controller);
            LiveViewHelper.end();
            AppStorage.set('videoMinimized', false);
            AppStorage.set('minimizedVideoState', '');
            AppStorage.setOrCreate('pipNodeMode', false);
            PlayerService.getInstance().release();
          }
        } else if (state === PiPWindow.PiPState.ERROR) {
          this.active_ = false;
          AppStorage.setOrCreate('floatingPiPActive', false);
        }
      });
      controller.on('controlPanelActionEvent', (event: PiPWindow.PiPActionEventType, status?: number) => {
        if (event === 'fastForward') { this.seekBy(15); return; }
        if (event === 'fastBackward') { this.seekBy(-15); return; }
        if (event === 'playbackStateChanged') {
          const player = PlayerService.getInstance();
          if (status === PiPWindow.PiPControlStatus.PLAY) player.play();
          else player.pause();
          this.syncPlayback();
        }
      });
      // create 阶段（页面仍在、系统已从视频矩形取到源矩形）之后、真正 startPiP 把 Surface
      // 拉走之前，先让页面 pop 回纯首页。这样「拉走 Surface」那几帧的黑只发生在离屏全局宿主里，
      // 被首页盖住；随后小窗再从视频矩形处出现/移动 —— 即「播放页先消失、小窗再出现」。
      // ⚠️ 顺序关键：先发起 startPiP（此刻页面还在、系统从视频矩形取源矩形），
      //    同一拍立刻 pop 回首页把页面拆掉，再 await 起窗结果。这样「拉走 Surface」的
      //    黑帧落在页面已消失之后（被首页盖住），且不会出现 startPiP 报「already started」。
      controller.setAutoStartEnabled(false);
      const startPromise: Promise<void> = controller.startPiP();
      // 让小窗先按视频矩形起「放大」动画，再 pop 页面。否则页面一先消失，源节点没了，
      // 系统找不到起点，只能让小窗直接从角落出现（用户反馈的「从底部出现」）。
      await startPromise;
      await this.waitUntilStarted(400);
      controller.setAutoStartEnabled(true);
      return true;
    } catch (error) {
      logWarn(`[FloatingPiP:node] open: ${error}`);
      await this.detach();
      return false;
    } finally { this.opening_ = false; }
  }

  /** Node PiP restore: the system re-shows the cached player page which adopts the live player. */
  private restoreNodePlayer(): void {
    /* The restored page's onPageShow/aboutToAppear sees `pipNodeMode` and moves the
       persistent surface back into the page NodeContainer. No surface rebind needed. */
    void this.waitForRestoredPlayerPage();
  }

  /**
   * 从「已经停在视频矩形处的离屏全局宿主」起小窗：调用前页面已 pop 回首页、持久 Surface
   * 已移到全局宿主并摆到视频矩形。系统据此把窗口从视频区放大/移动到位；全局宿主在动画
   * 全程保持不动，所以动画能完整走完；背后是首页，没有黑底页。
   */
  async startNodePiP(uiContext: UIContext, width: number, height: number,
    autoStartOnly: boolean = false): Promise<boolean> {
    if (this.active_) return true;
    if (this.opening_ || !PiPWindow.isPiPEnabled()) return false;
    this.opening_ = true;
    // PlayerAbility 场景下页面不会 pop，用调用方（PlayerAbility 页面）自己的 UIContext，
    // 不要用 PlayerSurfaceNode 里登记的 Index（首页 Ability）UIContext，否则 PiP 会绑到首页窗口。
    const appUi: UIContext = uiContext;
    this.uiContext_ = appUi;
    try {
      await this.detach();
      const controller = await PiPWindow.create({
        context: appUi.getHostContext(),
        componentController: PlayerSurfaceNode.controller,
        contentWidth: Math.max(1, Math.round(width)), contentHeight: Math.max(1, Math.round(height)),
        templateType: PiPWindow.PiPTemplateType.VIDEO_PLAY,
        controlGroups: [PiPWindow.VideoPlayControlGroup.FAST_FORWARD_BACKWARD]
      });
      this.controller_ = controller;
      this.restoring_ = false;
      this.closing_ = false;
      controller.on('stateChange', (state: PiPWindow.PiPState, reason: string) => {
        if (this.controller_ !== controller) return;
        const video = PlayerService.getInstance().videoPlayer;
        logInfo(`[FloatingPiP:node] state=${state}, reason=${reason}, surface=${video?.surfaceId}, time=${video?.currentTime}, player=${video?.state}`);
        if (state === PiPWindow.PiPState.ABOUT_TO_START) {
          AppStorage.setOrCreate('floatingPiPActive', true);
        } else if (state === PiPWindow.PiPState.STARTED) {
          this.active_ = true;
          this.syncPlayback();
        } else if (state === PiPWindow.PiPState.ABOUT_TO_RESTORE) {
          this.restoring_ = true;
          FloatingVideoTransition.begin('restore');
          FloatingVideoTransition.restoreExpanded = true;
          AppNavigation.armSystemRestorePush();
          this.endPlaybackObservation();
          PlayerSurfaceNode.moveToPageHost();
          this.restoreNodePlayer();
        } else if (state === PiPWindow.PiPState.STOPPED) {
          this.active_ = false;
          AppStorage.setOrCreate('floatingPiPActive', false);
          if (this.restoring_) {
            this.restoring_ = false;
            this.endPlaybackObservation();
            this.disposeController(controller);
            setTimeout((): void => {
              FloatingVideoTransition.restoreExpanded = false;
              FloatingVideoTransition.finish();
              AppNavigation.finishPushHold();
            }, 1200);
          } else if (!this.closing_ && (reason === 'panelActionDelete' || reason === 'dragDelete' || reason === '0')) {
            this.endPlaybackObservation();
            this.disposeController(controller);
            LiveViewHelper.end();
            AppStorage.set('videoMinimized', false);
            AppStorage.set('minimizedVideoState', '');
            AppStorage.setOrCreate('pipNodeMode', false);
            PlayerService.getInstance().release();
          }
        } else if (state === PiPWindow.PiPState.ERROR) {
          this.active_ = false;
          AppStorage.setOrCreate('floatingPiPActive', false);
        }
      });
      controller.on('controlPanelActionEvent', (event: PiPWindow.PiPActionEventType, status?: number) => {
        if (event === 'fastForward') { this.seekBy(15); return; }
        if (event === 'fastBackward') { this.seekBy(-15); return; }
        if (event === 'playbackStateChanged') {
          const player = PlayerService.getInstance();
          if (status === PiPWindow.PiPControlStatus.PLAY) player.play();
          else player.pause();
          this.syncPlayback();
        }
      });
      if (autoStartOnly) {
        // 交给系统：开自动 PiP，随后把应用转后台，由系统做 one-shot 收窗动画。
        controller.setAutoStartEnabled(true);
        return true;
      }
      controller.setAutoStartEnabled(false);
      try {
        await controller.startPiP();
      } catch (startError) {
        // 页面先 pop 时系统可能已自行起窗（从全局宿主视频矩形起），此时显式 start 会报
        // 「already started」——这不是失败，窗口已经在起，忽略即可。
        const msg = String((startError as Error)?.message ?? startError);
        if (!msg.includes('already started') && !msg.includes('about to start')) throw new Error(msg);
        logWarn(`[FloatingPiP:node] startPiP tolerated: ${msg}`);
      }
      controller.setAutoStartEnabled(true);
      return true;
    } catch (error) {
      logWarn(`[FloatingPiP:node] startNodePiP: ${error}`);
      await this.detach();
      return false;
    } finally { this.opening_ = false; }
  }

  private waitUntilStarted(timeoutMs: number): Promise<void> {
    return new Promise<void>((resolve) => {
      if (this.active_) { resolve(); return; }
      const start = Date.now();
      const tick = (): void => {
        if (this.active_ || Date.now() - start >= timeoutMs) { resolve(); return; }
        setTimeout(tick, 16);
      };
      tick();
    });
  }

  private disposeController(controller: PiPWindow.PiPController): void {
    controller.setAutoStartEnabled(false);
    controller.off('stateChange');
    controller.off('controlPanelActionEvent');
    if (this.controller_ === controller) this.controller_ = null;
  }

  private async restorePlayer(): Promise<void> {
    const state = PlayerService.getInstance().playerState;
    const uiContext = this.uiContext_;
    if (!state || !uiContext) return;
    this.endPlaybackObservation();
    await FloatingVideoSurface.waitForLayout();
    // The transition state was armed synchronously in ABOUT_TO_RESTORE, before the
    // system could start restoring the cached Navigation page.
    if (await this.waitForRestoredPlayerPage()) {
      logInfo('[FloatingPiP] restore: original page restored by system');
      return;
    }
    try {
      await AppNavigation.pushUrl({ url: 'pages/VideoPlayerPage', params: {
        bvid: state.bvid, cid: state.cid, title: state.title, coverUrl: state.cover,
        initialProgress: (PlayerService.getInstance().videoPlayer?.currentTime ?? state.currentTime * 1000) / 1000
      } });
    } catch (error) {
      FloatingVideoTransition.restoreExpanded = false;
      FloatingVideoTransition.finish();
      FloatingVideoSurface.park();
      AppNavigation.finishPushHold();
      logWarn(`[FloatingPiP] restore: ${error}`);
      await this.open(uiContext, state.videoAspectRatio * 1000, 1000);
    }
  }

  /**
   * The system restores the cached Navigation top itself. Never push a second player
   * page while that restore is still in flight: duplicate destinations leave the top
   * one unresponsive. Wait until the PiP window has stopped, then allow a short grace
   * period for the restored destination to appear.
   */
  private async waitForRestoredPlayerPage(): Promise<boolean> {
    for (let i = 0; i < 150; i++) {
      if (AppNavigation.currentPath() === 'pages/VideoPlayerPage') return true;
      if (!AppStorage.get<boolean>('floatingPiPActive')) break;
      await new Promise<void>((resolve) => { setTimeout(resolve, 20); });
    }
    for (let i = 0; i < 20; i++) {
      if (AppNavigation.currentPath() === 'pages/VideoPlayerPage') return true;
      await new Promise<void>((resolve) => { setTimeout(resolve, 10); });
    }
    return AppNavigation.currentPath() === 'pages/VideoPlayerPage';
  }

  takeoverPlayback(): void {
    this.endPlaybackObservation();
    const player = PlayerService.getInstance();
    this.observedVideo_ = player.videoPlayer;
    this.observedVideo_?.on('stateChange', this.onPlaybackState_);
    this.observedVideo_?.on('timeUpdate', this.onPlaybackTime_);
    LiveViewHelper.setControlHandlers({
      play: () => { FloatingVideoTransition.clearPausedFrame(); player.play(); this.syncPlayback(); },
      pause: () => { player.pause(); this.syncPlayback(); },
      seek: (time: number) => { this.seekTo(time); }
    });
  }

  private endPlaybackObservation(): void {
    this.resetSeek();
    if (!this.observedVideo_) return;
    this.observedVideo_.off('stateChange', this.onPlaybackState_);
    this.observedVideo_.off('timeUpdate', this.onPlaybackTime_);
    this.observedVideo_ = null;
    LiveViewHelper.setControlHandlers({});
  }

  beginSeek(direction: number): void {
    this.endSeek(true);
    this.seekDirection_ = direction;
    this.seekDelay_ = setTimeout(() => {
      this.seekDelay_ = -1;
      const player = PlayerService.getInstance();
      if (!player.hasActivePlayer) return;
      this.seekHeld_ = true;
      this.seekWasPlaying_ = player.playbackState === 'playing';
      if (this.seekWasPlaying_) player.pause();
      this.seekBy(this.seekDirection_ * 2);
      this.seekInterval_ = setInterval(() => this.seekBy(this.seekDirection_ * 2), 160);
    }, 380);
  }

  endSeek(cancelled: boolean = false): void {
    if (this.seekDelay_ !== -1) clearTimeout(this.seekDelay_);
    if (this.seekInterval_ !== -1) clearInterval(this.seekInterval_);
    this.seekDelay_ = -1;
    this.seekInterval_ = -1;
    if (this.seekHeld_) {
      if (this.seekWasPlaying_) PlayerService.getInstance().play();
    } else if (!cancelled && this.seekDirection_ !== 0) {
      this.seekBy(this.seekDirection_ * 15);
    }
    this.seekDirection_ = 0;
    this.seekHeld_ = false;
    this.seekWasPlaying_ = false;
    this.syncPlayback();
  }

  /** 应用内与系统画中画共用固定秒数跳转，音视频同步且保留播放/暂停状态。 */
  seekBy(seconds: number): void {
    const player = PlayerService.getInstance();
    const video = player.videoPlayer;
    if (!player.hasActivePlayer || !video) return;
    let current = player.audioPlayer ? player.audioPlayer.currentTime : video.currentTime;
    if (!Number.isFinite(current) || current < 0) current = video.currentTime;
    if (!Number.isFinite(current) || current < 0) current = 0;
    // 连点时从最后一次请求的进度累计。
    if (this.seekPlayer_ === video && this.pendingSeekMs_ >= 0 &&
      (this.activeSeekMs_ >= 0 || (Date.now() - this.lastSeekAt_ < 1200 &&
        Math.abs(current - this.pendingSeekMs_) > 750))) current = this.pendingSeekMs_;
    this.seekTo(current + seconds * 1000);
  }

  private seekTo(position: number): void {
    const player = PlayerService.getInstance();
    const video = player.videoPlayer;
    if (!player.hasActivePlayer || !video || !Number.isFinite(position)) return;
    try {
      const duration = video.duration > 0 ? video.duration : (player.playerState?.duration ?? 0) * 1000;
      let target = Math.max(0, Math.round(position));
      if (Number.isFinite(duration) && duration > 0) target = Math.min(duration, target);
      if (this.seekPlayer_ !== video) {
        this.resetSeek();
        this.seekPlayer_ = video;
        video.on('seekDone', this.onSeekDone_);
      }
      this.pendingSeekMs_ = target;
      this.lastSeekAt_ = Date.now();
      FloatingVideoTransition.clearPausedFrame();
      if (player.playerState) player.playerState.currentTime = target / 1000;
      AppStorage.setOrCreate('cardCurrentTime', target / 1000);
      LiveViewHelper.updateProgress(target / 1000);
      if (this.activeSeekMs_ < 0) this.sendSeek(video, target);
    } catch (error) { this.resetSeek(); logWarn(`[FloatingPiP] seek: ${error}`); }
  }

  private sendSeek(video: PlaybackPlayer, target: number): void {
    this.activeSeekMs_ = target;
    this.seekDoneTimer_ = setTimeout(() => this.finishSeek(), 900);
    try {
      // 先下发音频，视频即使同步回调也可以直接交接到排队的目标。
      PlayerService.getInstance().audioPlayer?.seek(target, media.SeekMode.SEEK_CLOSEST);
      video.seek(target, media.SeekMode.SEEK_CLOSEST);
      logInfo(`[FloatingPiP] seek to ${target}ms`);
    } catch (error) { this.resetSeek(); logWarn(`[FloatingPiP] seek: ${error}`); }
  }

  private finishSeek(): void {
    clearTimeout(this.seekDoneTimer_);
    this.seekDoneTimer_ = -1;
    const previous = this.activeSeekMs_;
    this.activeSeekMs_ = -1;
    const video = this.seekPlayer_;
    if (video && PlayerService.getInstance().videoPlayer === video && this.pendingSeekMs_ !== previous) {
      this.sendSeek(video, this.pendingSeekMs_);
    }
  }

  private resetSeek(): void {
    clearTimeout(this.seekDoneTimer_);
    this.seekDoneTimer_ = -1;
    this.seekPlayer_?.off('seekDone', this.onSeekDone_);
    this.seekPlayer_ = null;
    this.activeSeekMs_ = -1;
    this.pendingSeekMs_ = -1;
  }

  syncPlayback(): void {
    try {
      this.controller_?.updatePiPControlStatus(PiPWindow.PiPControlType.VIDEO_PLAY_PAUSE,
      PlayerService.getInstance().playbackState === 'playing' ?
        PiPWindow.PiPControlStatus.PLAY : PiPWindow.PiPControlStatus.PAUSE);
    } catch (error) { logWarn(`[FloatingPiP] sync: ${error}`); }
  }

  async detach(): Promise<void> {
    const controller = this.controller_;
    logInfo(`[FloatingPiP] detach begin: active=${this.active_}, restoring=${this.restoring_}, ` +
      `closing=${this.closing_}, controller=${controller !== null}, minimized=${AppStorage.get<boolean>('videoMinimized')}`);
    this.endSeek(true);
    this.endPlaybackObservation();
    if (!controller) return;
    this.closing_ = true;
    controller.setAutoStartEnabled(false);
    // `active_` is set by STARTED, but the system window can already be visible while
    // an earlier open/restore is still settling. Always stop when a controller exists;
    // otherwise the stale window stays on top of the next video and keeps showing it.
    try { await controller.stopPiP(); } catch (error) { logWarn(`[FloatingPiP] detach stop: ${error}`); }
    this.disposeController(controller);
    this.active_ = false;
    AppStorage.setOrCreate('floatingPiPActive', false);
    logInfo('[FloatingPiP] detach complete');
  }
}
