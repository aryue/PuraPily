import { StatusBarUtils } from '../utils/StatusBarUtils';
import { offlineResume, offlineTime } from '../utils/OfflineCachePresentation';
import { media } from '@kit.MediaKit';
import type { PlaybackPlayer } from '../services/PlaybackPlayer';
import { PlaybackResources } from '../services/PlaybackResources';
import { startOfflinePlayback } from '../services/PlaybackStartupSource';
import { PlaybackDeadline } from '../utils/PlaybackDeadline';
import { BusinessError } from '@kit.BasicServicesKit';
import { window, display } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { audio } from '@kit.AudioKit';
import { preferences } from '@kit.ArkData';
import { logWarn } from '../utils/Logger';
import { VibrateUtils } from '../utils/VibrateUtils';

// 页面顶层唯一的本地 Surface。切换方向只改变尺寸，不重建列表中的解码器或重绑 Surface。
@Component
export struct OfflineInlinePlayer {
  @Prop videoPath: string = ''
  @Prop audioPath: string = ''
  @Prop title: string = ''
  @Prop resumeAt: number = 0
  @StorageProp('appInBackground') @Watch('onBackground') appInBackground: boolean = false
  @Link @Watch('onLockChanged') locked: boolean
  @State private safeTop: number = AppStorage.get<number>('statusBarHeight') ?? 0
  @State private safeBottom: number = AppStorage.get<number>('navIndicatorHeight') ?? 0
  @State private safeLeft: number = 0
  @State private safeRight: number = 0
  onClose: () => void = () => {}
  onPosition: (position: number, duration: number) => void = () => {}
  private mw: window.Window | null = null
  private changedOrientation: boolean = false
  private hideTimer: number = -1
  private lockHideTimer: number = -1
  @State private lockButtonVisible: boolean = false
  private startTimer: number = -1
  private startRequested: boolean = false
  private lastSaved: number = -1
  private startPaused: boolean = false
  private changingPlayback: boolean = false
  private originalBrightness: number = -1
  private changedBrightness: boolean = false
  private playbackResources_: PlaybackResources = new PlaybackResources()
  private startupDeadline_: PlaybackDeadline | null = null
  private active_: boolean = false
  private xc: XComponentController = new XComponentController()
  private surfaceId_: string = ''
  private initStarted_: boolean = false

  private syncTimer_: number = -1
  private lastSyncSeekTime_: number = 0
  private syncSeekCooldownMs_: number = 5000

  private seekDone_: ((video: boolean, position: number) => void) | null = null
  private cancelSeek_: (() => void) | null = null

  @State playing: boolean = false
  @State loading: boolean = true
  @State currentTime: number = 0
  @State duration: number = 0
  @State err: string = ''
  @State controlsVisible: boolean = true

  @State sm: string = 'auto'

  @State vol: number = 0.8
  @State mute: boolean = false
  @State bri: number = 0.5

  private sx_: number = 0
  private sy_: number = 0
  private st_: number = 0
  private sv_: number = 0
  private sb_: number = 0
  private gm_: string = ''          // '' / 'seek' / 'volume' / 'brightness'
  private ml_: boolean = false      // 是否已移动（区分点击与滑动）
  private sk_2: boolean = false     // 手势 seek 中标记

  private sliderDragging_: boolean = false  // 进度条拖动中：冻结 timeUpdate 回写，避免滑块被播放位置拽回
  private seekInFlight_: boolean = false    // seek 进行中：last-wins 合并，避免并发 seek 打乱双流对齐
  private pendingSeekMs_: number = -1      // seek 期间收到的最新目标，结束后补提交
  private lastSeekBarCommitV_: number = -1  // 本次手势已提交的目标（Click/End 连续上报去重）
  private lastSeekHapticPct_: number = -1   // 手势 seek 档位震动（每 10% 一次）
  private screenH_: number = 0      // 屏幕高度 vp（手势灵敏度）
  private maxVol_: number = 15      // 系统媒体音量最大档位
  private ghTimer_: number = -1     // 手势提示隐藏计时器
  // 手势提示 UI（与完整播放器 sGH 一致：居中文字 + 进度条，800ms 自动隐藏）
  @State ghShow: boolean = false
  @State ghText: string = ''
  @State ghProgress: number = -1
  // 容器宽度 vp（手势 seek 灵敏度）
  private containerW_: number = 0
  private topAreaTouch_: boolean = false
  aboutToAppear(): void {
    this.active_ = true;
    this.loadState();
    this.prepareWindow();
  }

  aboutToDisappear(): void {
    this.active_ = false;
    this.saveProgress();
    if (this.ghTimer_ !== -1) clearTimeout(this.ghTimer_);
    if (this.hideTimer !== -1) clearTimeout(this.hideTimer);
    this.hideLockButton();
    this.releaseAll();
    this.restoreWindow();
  }

  private async prepareWindow(): Promise<void> {
    try {
      const win = await window.getLastWindow(this.getUIContext().getHostContext() as common.Context);
      if (!this.active_) return;
      this.mw = win;
      this.originalBrightness = win.getWindowProperties().brightness;
      this.updateControlInsets();
      win.on('avoidAreaChange', this.onAvoidChange);
      await StatusBarUtils.setSystemBars(win, false, false);
      this.updateControlInsets();
    } catch (e) { logWarn('[Offline] 初始化播放窗口失败', e); }
  }

  private onAvoidChange = (_data: window.AvoidAreaOptions): void => {
    this.updateControlInsets();
  }

  // 画面继续铺满窗口。每次用当前方向的四边重新取并集，不把状态栏、挖孔和同侧手势条相加。
  private updateControlInsets(): void {
    const win = this.mw;
    if (!win || !this.active_) return;
    let bounds: window.Rect;
    try { bounds = win.getWindowProperties().windowRect; } catch (_) { return; }
    const ui = this.getUIContext();
    let left = 0;
    let right = 0;
    let top = 0;
    let bottom = 0;
    for (const type of [window.AvoidAreaType.TYPE_SYSTEM, window.AvoidAreaType.TYPE_CUTOUT,
      window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR, window.AvoidAreaType.TYPE_SYSTEM_GESTURE]) {
      try {
        const area = win.getWindowAvoidArea(type);
        const l = area.leftRect;
        const r = area.rightRect;
        const t = area.topRect;
        const b = area.bottomRect;
        // 悬空挖孔与边缘之间还有空隙，按远边而不是只按孔径避让。
        if (l.width > 0) left = Math.max(left, l.left + l.width);
        if (r.width > 0) right = Math.max(right, r.left > 0 ? bounds.width - r.left : r.width);
        if (t.height > 0) top = Math.max(top, t.top + t.height);
        if (b.height > 0) bottom = Math.max(bottom, b.top > 0 ? bounds.height - b.top : b.height);
      } catch (_) {} // 部分设备没有对应的避让区。
    }
    // 全屏隐藏系统栏会返回 0；竖屏仍为下拉和底部手势保留已测高度，横屏不沿用竖屏顶部。
    const portrait = bounds.height >= bounds.width;
    const status = portrait ? AppStorage.get<number>('realStatusBarHeight') ||
      AppStorage.get<number>('statusBarHeight') || 0 : 0;
    const nav = AppStorage.get<number>('navIndicatorHeight') ?? 0;
    this.safeTop = Math.max(ui.px2vp(top), status);
    this.safeBottom = Math.max(ui.px2vp(bottom), nav);
    this.safeLeft = ui.px2vp(left);
    this.safeRight = ui.px2vp(right);
  }

  private rotateScreen(): void {
    if (!this.mw) return;
    this.changedOrientation = true;
    const target = this.containerW_ > this.screenH_
      ? window.Orientation.AUTO_ROTATION_PORTRAIT : window.Orientation.AUTO_ROTATION_LANDSCAPE;
    this.mw.setPreferredOrientation(target).catch(() => {});
    this.scheduleHide();
  }

  private restoreWindow(): void {
    const win = this.mw;
    if (!win) return;
    this.mw = null;
    try { win.off('avoidAreaChange', this.onAvoidChange); } catch (_) {}
    if (this.changedBrightness) win.setWindowBrightness(this.originalBrightness).catch(() => {});
    if (this.changedOrientation) {
      const lock = AppStorage.get<string>('screenOrientationLock') ?? '跟随系统';
      const target = lock === '锁定横屏' ? window.Orientation.AUTO_ROTATION_LANDSCAPE :
        lock === '锁定竖屏' ? window.Orientation.PORTRAIT : window.Orientation.AUTO_ROTATION_RESTRICTED;
      win.setPreferredOrientation(target).catch(() => {});
    }
    StatusBarUtils.setSystemBars(win, !(AppStorage.get<boolean>('hideStatusBar') ?? false) &&
      !(AppStorage.get<boolean>('isLandscape') ?? false), true);
  }

  private onBackground(): void {
    if (!this.appInBackground) return;
    this.hideLockButton();
    this.startPaused = true;
    this.controlsVisible = true;
    if (this.playing) this.togglePlay();
  }

  /** 加载状态记忆：缩放模式（Preferences 'VPS'.sm）+ 音量/静音（AppStorage globalVolume/globalMuted） */
  private loadState(): void {
    try {
      const sm = AppStorage.get<string>('playerScaleMode');
      if (sm) this.sm = sm;
      const gv = AppStorage.get<number>('globalVolume');
      if (gv !== undefined) this.vol = gv;
      const gm = AppStorage.get<boolean>('globalMuted');
      if (gm !== undefined) this.mute = gm;
    } catch (e) { }
    try {
      const ctx = this.getUIContext().getHostContext() as common.Context;
      preferences.getPreferences(ctx, 'VPS').then((pf) => {
        pf.get('sm', 'auto').then((saved: preferences.ValueType) => {
          if (typeof saved === 'string' && saved) {
            this.sm = saved;
            AppStorage.setOrCreate<string>('playerScaleMode', saved);
          }
        }).catch(() => { });
      }).catch(() => { });
    } catch (e) { }
  }

  private async initPlayer(): Promise<void> {
    if (!this.active_ || this.initStarted_) return;
    this.surfaceId_ = this.xc.getXComponentSurfaceId();
    if (!this.surfaceId_ || !this.videoPath) {
      this.failPlayback();
      return;
    }
    this.initStarted_ = true;
    this.loading = true;
    this.err = '';
    this.startRequested = false;
    this.startPaused = this.appInBackground;
    const deadline = new PlaybackDeadline();
    this.startupDeadline_ = deadline;
    const current = (): boolean => this.active_ && this.startupDeadline_ === deadline && !deadline.isCancelled();
    this.startTimer = setTimeout(() => { if (current()) this.failPlayback(); }, 15000);
    try {
      await startOfflinePlayback(this.playbackResources_, deadline, {
        videoPath: this.videoPath, audioPath: this.audioPath, current,
        observeVideo: (): void => { this.setupL(); },
        observeAudio: (): void => { this.setupAudioL(); }
      });
    } catch (e) {
      if (current()) this.failPlayback();
    }
  }

  private failPlayback(): void {
    if (!this.active_) return;
    this.loading = false;
    this.playing = false;
    this.controlsVisible = true;
    this.locked = false;
    this.err = '本地播放失败，请重试或重新缓存';
    this.releaseAll();
    this.initStarted_ = false;
  }

  // 首次解码直接从续播点开始；设备不支持预定位时在 prepared 后仅补齐未就位的轨道。
  private async prepareTrack(player: PlaybackPlayer): Promise<void> {
    const at = offlineResume(this.resumeAt, 0);
    if (at > 0) {
      try {
        await player.setPlaybackRange(Math.round(at * 1000), -1, media.SeekMode.SEEK_CLOSEST);
      } catch (_) {}
      if (player !== this.playbackResources_.video && player !== this.playbackResources_.audio) return;
    }
    await player.prepare();
  }

  // 两轨都到达续播点再一起播放，避免视频已跳到中间而声音从头开始。
  private async startPrepared(): Promise<void> {
    const video = this.playbackResources_.video;
    const audioTrack = this.playbackResources_.audio;
    if (this.startRequested || !video || video.state !== 'prepared' ||
      (this.audioPath && audioTrack?.state !== 'prepared')) return;
    this.startRequested = true;
    this.duration = Math.max(0, video.duration / 1000);
    const at = offlineResume(this.resumeAt, this.duration);
    const ms = Math.round(at * 1000);
    if (this.resumeAt > 0 && !await this.seekTracks(video, audioTrack, ms, true)) {
      if (this.playbackResources_.video === video) this.failPlayback();
      return;
    }
    if (!this.active_ || this.playbackResources_.video !== video) return;
    this.currentTime = at;
    clearTimeout(this.startTimer);
    this.startTimer = -1;
    this.loading = false;
    this.saveProgress();
    if (!this.appInBackground && !this.startPaused) await this.togglePlay();
  }

  private setupL(): void {
    const player = this.playbackResources_.video;
    if (!player) return;
    player.on('stateChange', async (st: string) => {
      if (this.playbackResources_.video !== player) return;
      try {
        if (st === 'initialized') {
          player.surfaceId = this.surfaceId_;
          await this.prepareTrack(player);
        } else if (st === 'prepared') {
          try { player.videoScaleType = this.getVideoScaleType(); } catch (_) {}
          await this.startPrepared();
        } else if (st === 'completed' && !this.seekInFlight_) {
          this.playing = false;
          this.controlsVisible = true;
          this.cancelSpeedSync();
          this.currentTime = this.duration;
          this.saveProgress();
          const audioTrack = this.playbackResources_.audio;
          if (audioTrack?.state === 'playing') audioTrack.pause().catch(() => {});
        } else if (st === 'error') this.failPlayback();
      } catch (_) {
        if (this.playbackResources_.video === player) this.failPlayback();
      }
    });
    player.on('timeUpdate', (t: number) => {
      if (this.playbackResources_.video !== player || this.loading || this.sliderDragging_ ||
        this.seekInFlight_ || this.sk_2) return;
      // 跳转后可能仍有旧 timeUpdate 在队列里；只在时钟突变时核对当前轨道，避免每帧 IPC。
      if (Math.abs(t - this.currentTime * 1000) > 750 && Math.abs(player.currentTime - t) > 250) return;
      this.currentTime = t / 1000;
      if (this.duration > 0 && Math.abs(this.currentTime - this.lastSaved) >= 5) this.saveProgress();
    });
    player.on('seekDone', (pos: number) => {
      if (this.playbackResources_.video === player) this.seekDone_?.(true, pos);
    });
    player.on('error', (e: BusinessError) => {
      if (this.playbackResources_.video === player && e.code !== 5400102) this.failPlayback();
    });
  }

  private setupAudioL(): void {
    const player = this.playbackResources_.audio;
    if (!player) return;
    player.on('stateChange', async (st: string) => {
      if (this.playbackResources_.audio !== player) return;
      try {
        if (st === 'initialized') await this.prepareTrack(player);
        else if (st === 'prepared') await this.startPrepared();
        else if (st === 'error') this.failPlayback();
      } catch (_) {
        if (this.playbackResources_.audio === player) this.failPlayback();
      }
    });
    player.on('error', (e: BusinessError) => {
      if (this.playbackResources_.audio === player && e.code !== 5400102) this.failPlayback();
    });
    player.on('seekDone', (pos: number) => {
      if (this.playbackResources_.audio === player) this.seekDone_?.(false, pos);
    });
  }

  private saveProgress(): void {
    if (!this.startRequested || this.loading || this.err || this.duration <= 0) return;
    const seconds = Math.round(this.currentTime * 1000) / 1000;
    if (this.lastSaved === seconds) return;
    this.lastSaved = seconds;
    this.onPosition(seconds, this.duration);
  }

  private scheduleHide(): void {
    if (this.hideTimer !== -1) clearTimeout(this.hideTimer);
    this.hideTimer = setTimeout(() => {
      if (this.playing && !this.sliderDragging_ && !this.sk_2 && !this.seekInFlight_) this.controlsVisible = false;
    }, 3500);
  }

  private hideLockButton(): void {
    if (this.lockHideTimer !== -1) clearTimeout(this.lockHideTimer);
    this.lockHideTimer = -1;
    this.lockButtonVisible = false;
  }

  private revealLockButton(): void {
    this.hideLockButton();
    if (!this.active_ || this.appInBackground || !this.locked) return;
    this.lockButtonVisible = true;
    this.lockHideTimer = setTimeout(() => {
      this.lockHideTimer = -1;
      this.lockButtonVisible = false;
    }, 3500);
  }

  // 原生返回和显式按钮共用同一把锁，只撤销手势预览，不取消已提交的定位或改变播放状态。
  private onLockChanged(): void {
    if (this.hideTimer !== -1) clearTimeout(this.hideTimer);
    this.hideTimer = -1;
    if ((this.sliderDragging_ || this.sk_2) && !this.seekInFlight_) {
      const video = this.playbackResources_.video;
      if (video && video.currentTime >= 0) this.currentTime = video.currentTime / 1000;
      if (this.sliderDragging_ && this.playing && this.playbackResources_.audio) this.startSpeedSync();
    }
    this.sliderDragging_ = false;
    this.topAreaTouch_ = true;
    this.onTC();
    this.controlsVisible = !this.locked;
    if (this.locked) {
      this.revealLockButton();
    } else {
      this.hideLockButton();
      if (this.playing) this.scheduleHide();
    }
  }

  private toggleFromTouch(): void {
    if (!this.locked) this.togglePlay();
  }

  private toggleControls(): void {
    if (this.locked) {
      this.revealLockButton();
      return;
    }
    this.controlsVisible = !this.controlsVisible;
    if (this.controlsVisible) this.scheduleHide();
  }

  private async togglePlay(): Promise<void> {
    const video = this.playbackResources_.video;
    if (!video || this.loading || this.err) return;
    this.playing = !this.playing && !this.appInBackground;
    if (this.playing && !this.seekInFlight_ && this.duration > 0 && this.currentTime >= this.duration) {
      this.seekTo(0);
      return;
    }
    await this.applyPlayback();
  }

  private seekTo(sec: number): void {
    if (!this.active_ || !this.playbackResources_.video || this.loading || !Number.isFinite(sec)) return;
    this.pendingSeekMs_ = Math.round(Math.min(this.duration, Math.max(0, sec)) * 1000);
    this.currentTime = this.pendingSeekMs_ / 1000;
    this.seekInFlight_ = true;
    this.cancelSpeedSync();
    this.applyPlayback();
  }

  private async setTrackPlaying(player: PlaybackPlayer | null, play: boolean): Promise<void> {
    if (!player) return;
    if (play && player.state !== 'playing') await player.play();
    else if (!play && player.state === 'playing') await player.pause();
  }

  // 唯一的播放/暂停/定位写入者。双轨定位时先停住时钟，长 GOP 解码期间不能让音频先跑。
  private async applyPlayback(): Promise<void> {
    const video = this.playbackResources_.video;
    const audioTrack = this.playbackResources_.audio;
    if (!video || this.changingPlayback) return;
    this.changingPlayback = true;
    const current = (): boolean => this.active_ && this.playbackResources_.video === video &&
      this.playbackResources_.audio === audioTrack;
    try {
      while (current()) {
        if (this.pendingSeekMs_ >= 0) {
          if (audioTrack) {
            await Promise.all([this.setTrackPlaying(video, false), this.setTrackPlaying(audioTrack, false)]);
            if (!current()) return;
          }
          const target = this.pendingSeekMs_;
          this.pendingSeekMs_ = -1;
          const ok = await this.seekTracks(video, audioTrack, target);
          if (!current()) return;
          if (this.pendingSeekMs_ >= 0 && this.pendingSeekMs_ !== target) continue;
          if (!ok) {
            this.failPlayback();
            return;
          }
          this.pendingSeekMs_ = -1;
          this.seekInFlight_ = false;
          // 正好落在末尾时保持结束状态，不把 completed 的播放器再次 play 到片头。
          if (target >= Math.round(this.duration * 1000)) this.playing = false;
          if (!this.sliderDragging_ && !this.sk_2) this.saveProgress();
        }
        const play = this.playing;
        await Promise.all([this.setTrackPlaying(video, play), this.setTrackPlaying(audioTrack, play)]);
        if (!current()) return;
        if (this.pendingSeekMs_ >= 0 || play !== this.playing) continue;
        if (play) {
          if (audioTrack) this.startSpeedSync();
          this.scheduleHide();
        } else {
          this.controlsVisible = true;
          this.cancelSpeedSync();
          this.saveProgress();
        }
        return;
      }
    } catch (_) {
      if (current()) this.failPlayback();
    } finally {
      if (this.playbackResources_.video === video) this.changingPlayback = false;
    }
  }

  // seekDone 返回请求的毫秒值。旧目标、独立校时和已释放播放器的回调不能解锁本次定位。
  private seekTracks(video: PlaybackPlayer, audioTrack: PlaybackPlayer | null, ms: number,
    startup: boolean = false): Promise<boolean> {
    const audioMs = audioTrack && audioTrack.duration > 0 ? Math.min(ms, audioTrack.duration) : ms;
    let videoReady = startup && Math.abs(video.currentTime - ms) <= 80;
    let audioReady = !audioTrack || (startup && Math.abs(audioTrack.currentTime - audioMs) <= 80);
    if (videoReady && audioReady) return Promise.resolve(true);
    return new Promise<boolean>((resolve) => {
      const finish = (ok: boolean): void => {
        clearTimeout(timer);
        this.seekDone_ = null;
        this.cancelSeek_ = null;
        resolve(ok);
      };
      // 仅在系统漏报时核对真实时钟，绝不因短超时提前启动音频或释放下一次定位。
      const timer = setTimeout(() => {
        try {
          finish((videoReady || Math.abs(video.currentTime - ms) <= 100) &&
            (audioReady || !audioTrack || Math.abs(audioTrack.currentTime - audioMs) <= 100));
        } catch (_) { finish(false); }
      }, 5000);
      this.cancelSeek_ = () => { finish(false); };
      this.seekDone_ = (isVideo: boolean, pos: number): void => {
        if (isVideo && pos === ms) videoReady = true;
        if (!isVideo && pos === audioMs) audioReady = true;
        if (videoReady && audioReady) finish(true);
      };
      try {
        if (!videoReady) video.seek(ms, media.SeekMode.SEEK_CLOSEST);
        if (!audioReady && audioTrack) audioTrack.seek(audioMs);
      } catch (_) { finish(false); }
    });
  }

  /** 档位触觉反馈（与完整播放器 fireHaptic 对齐） */
  private fireHaptic_(durationMs: number = 10): void {
    try {
      VibrateUtils.vibrateTime(durationMs);
    } catch (e) { }
  }

  /** 只在 Click/End 提交，避免移动时连续触发 seek。 */
  private onSeekBarChange_(v: number, mode: SliderChangeMode): void {
    if (this.locked) return;
    this.scheduleHide();

    //   （拖动中每条上报都会续期，松手后 800ms 自动淡出；时长未知时不弹）
    if (this.duration > 0) {
      this.showGestureHint(offlineTime(v), v / this.duration);
    }
    if (mode === SliderChangeMode.Begin) {
      this.lastSeekBarCommitV_ = -1;
      this.sliderDragging_ = true;
      this.cancelSpeedSync();   // 拖动期停声画追赶，避免和 seek 抢解码器
      return;
    }
    if (mode === SliderChangeMode.Moving) {
      this.sliderDragging_ = true;
      this.currentTime = v;
      return;
    }
    // 同一次轻触会依次上报 Click 和 End，只允许一次物理定位。
    if (!this.sliderDragging_ && this.lastSeekBarCommitV_ === v) return;
    this.lastSeekBarCommitV_ = v;
    this.sliderDragging_ = false;
    if (this.duration <= 0) {
      // 时长未知不提交（避免 seek 到 0），但必须把拖动期暂停的声画追赶恢复回来
      if (this.playing) this.startSpeedSync();
      return;
    }
    this.seekTo(v);
  }

  /** 拖动被系统中断（来电/多任务/父容器抢事件）时不会回调 onChange End，这里兜底解冻并提交 */
  private onSeekBarTouch_(e: TouchEvent): void {
    if (this.locked) return;
    if (e.type === TouchType.Down) {
      this.lastSeekBarCommitV_ = -1;
      this.topAreaTouch_ = true;
      this.sk_2 = false;
      this.gm_ = '';
    }
    if (e.type === TouchType.Cancel && this.sliderDragging_) {
      this.sliderDragging_ = false;
      if (this.duration > 0) {
        this.seekTo(this.currentTime);
      } else if (this.playing) {
        this.startSpeedSync();
      }
    }
  }

  /**
   * 根据当前缩放模式获取对应的 VideoScaleType（与 VideoPlayerPage.getVideoScaleType 一致）
   */
  private getVideoScaleType(): media.VideoScaleType {
    switch (this.sm) {
      case 'stretch':
        // 拉伸模式：强制拉伸视频至窗口大小，不保持宽高比
        return media.VideoScaleType.VIDEO_SCALE_TYPE_FIT;
      case 'fill':
      case 'fitHeight':
        // 填充模式/等高模式：保持宽高比，裁剪填充
        return media.VideoScaleType.VIDEO_SCALE_TYPE_FIT_CROP;
      case 'auto':
      case 'fitWidth':
      default:
        // 自动模式/等宽模式：保持宽高比，可能留黑边
        return media.VideoScaleType.VIDEO_SCALE_TYPE_SCALED_ASPECT;
    }
  }

  /** 切换缩放模式（auto → fill → stretch 循环）并持久化，与完整播放器共享 Preferences 键 'sm' */
  private cycleScaleMode(): void {
    this.scheduleHide();
    const modes: string[] = ['auto', 'fill', 'stretch'];
    const curIdx: number = modes.indexOf(this.sm);
    this.sm = modes[(curIdx + 1) % modes.length];
    try {
      if (this.playbackResources_.video) this.playbackResources_.video.videoScaleType = this.getVideoScaleType();
    } catch (e) { }

    try {
      const ctx = this.getUIContext().getHostContext() as common.Context;
      preferences.getPreferences(ctx, 'VPS').then((pf) => {
        pf.put('sm', this.sm).then(() => { pf.flush(); });
      }).catch(() => { });
    } catch (e) { }
  }

  /** 缩放模式显示文案（与完整播放器比例按钮一致） */
  private scaleModeLabel(): string {
    switch (this.sm) {
      case 'fill':
        return '填充';
      case 'stretch':
        return '拉伸';
      case 'auto':
      default:
        return '适应';
    }
  }

  /** 启动声画同步检测（播放开始时调用，每 5s 检查一次） */
  private startSpeedSync(): void {
    this.cancelSpeedSync();
    this.syncTimer_ = setInterval(() => { this.checkAndSyncSpeed(); }, 5000);
  }

  /** 停止声画同步检测 */
  private cancelSpeedSync(): void {
    if (this.syncTimer_ !== -1) {
      clearInterval(this.syncTimer_);
      this.syncTimer_ = -1;
    }
  }

  /**
   * 检查声画同步状态（参考 VideoPlayerPage.checkAndSyncSpeed 精简版）
   * diffMs = 音频位置 - 视频位置；正数=视频落后，负数=音频落后
   */
  private checkAndSyncSpeed(): void {
    if (!this.playbackResources_.video || !this.playbackResources_.audio) return;
    if (this.playbackResources_.video.state === 'released' || this.playbackResources_.audio.state === 'released') return;
    if (!this.playing) {
      this.cancelSpeedSync();
      return;
    }
    let videoPos: number = 0;
    let audioPos: number = 0;
    try { videoPos = this.playbackResources_.video.currentTime; } catch (e) { }
    try { audioPos = this.playbackResources_.audio.currentTime; } catch (e) { }
    if (videoPos <= 0 || audioPos <= 0) return;

    const diffMs: number = audioPos - videoPos;

    // 以视频为时钟修正独立音轨。旧的 2x 追赶每 5 秒才采样，容易越过同步点而永久倍速。
    if (Math.abs(diffMs) < 650 || this.seekInFlight_ || this.sk_2 || this.sliderDragging_ ||
      Date.now() - this.lastSyncSeekTime_ < this.syncSeekCooldownMs_) return;
    try {
      this.playbackResources_.audio.seek(videoPos);
      this.lastSyncSeekTime_ = Date.now();
    } catch (_) {}
  }

  /** 释放播放器与文件 fd（组件销毁时调用） */
  private releaseAll(): void {
    this.cancelSpeedSync();
    if (this.startTimer > 0) clearTimeout(this.startTimer);
    this.startTimer = -1;
    this.pendingSeekMs_ = -1;
    this.seekInFlight_ = false;
    this.changingPlayback = false;
    this.cancelSeek_?.();
    this.startupDeadline_?.cancel();
    this.startupDeadline_ = null;
    this.playbackResources_.release();
  }

  /** 设置系统媒体音量（档位动态获取，与 VideoPlayerPage.setSystemVolume 一致） */
  private setSystemVolume(vol: number): void {
    try {
      const v: number = Math.round(vol * this.maxVol_);
      audio.getAudioManager().setVolume(audio.AudioVolumeType.MEDIA, v);
    } catch (e) { }
  }

  /** 手势提示（与完整播放器 sGH 一致，800ms 自动隐藏） */
  private showGestureHint(text: string, progress: number): void {
    this.ghText = text;
    this.ghProgress = progress;
    this.ghShow = true;
    if (this.ghTimer_ !== -1) {
      clearTimeout(this.ghTimer_);
      this.ghTimer_ = -1;
    }
    this.ghTimer_ = setTimeout(() => {
      this.ghShow = false;
      this.ghTimer_ = -1;
    }, 800);
  }

  /** 触摸入口：Down 记录起点；Move 判定并调节（点击类交给 TapGesture） */
  private onVT = (e: TouchEvent): void => {
    if (this.locked) return;
    switch (e.type) {
      case TouchType.Down:
        this.onTD(e);
        break;
      case TouchType.Move:
        if (this.topAreaTouch_) return;
        this.onTM(e);
        break;
      case TouchType.Up:
        if (this.topAreaTouch_) { this.topAreaTouch_ = false; return; }
        this.onTU(e);
        break;
      case TouchType.Cancel:
        if (this.topAreaTouch_) { this.topAreaTouch_ = false; return; }
        this.onTC();
        break;
    }
  }

  private onTD(e: TouchEvent): void {
    this.topAreaTouch_ = false;
    if (this.loading || this.err || this.sliderDragging_) { this.topAreaTouch_ = true; return; }
    if (e.touches.length === 0) return;
    const t = e.touches[0];
    if (t.windowY < this.safeTop || (this.screenH_ > 0 && t.windowY > this.screenH_ - this.safeBottom) ||
      t.windowX < this.safeLeft || (this.containerW_ > 0 && t.windowX > this.containerW_ - this.safeRight)) {
      this.topAreaTouch_ = true;
      return;
    }
    this.sx_ = t.windowX;
    this.sy_ = t.windowY;
    this.st_ = this.currentTime;
    this.sv_ = this.vol;
    this.sb_ = this.bri;
    this.ml_ = false;
    this.gm_ = '';
    // 惰性获取屏幕尺寸（手势灵敏度）
    if (this.containerW_ <= 0) {
      try {
        const d = display.getDefaultDisplaySync();
        this.containerW_ = this.getUIContext().px2vp(d.width);
        this.screenH_ = this.getUIContext().px2vp(d.height);
      } catch (e) { }
    }
  }

  private onTM(e: TouchEvent): void {
    if (e.touches.length === 0) return;
    const t = e.touches[0];
    const dx = t.windowX - this.sx_;
    const dy = this.sy_ - t.windowY;
    const adx = Math.abs(dx);
    const ady = Math.abs(dy);
    if (adx > 10 || ady > 10) {
      this.ml_ = true;
    }
    if (!this.ml_) return;
    if (this.gm_ === '') {
      // 全屏：水平主导 → seek；垂直主导 → 左半屏亮度 / 右半屏音量
      if (adx >= ady * 0.8) {
        this.gm_ = 'seek';
        this.lastSeekHapticPct_ = -1;   // 进入 seek 手势时重置档位，首个 10% 档位立刻有反馈
      } else {
        if (t.windowX < this.containerW_ / 2) {
          this.gm_ = 'brightness';
        } else {
          this.gm_ = 'volume';
        }
      }
    }
    if (this.gm_ === 'seek') {

      //   却照样弹手势提示，看起来"拖了没反应"
      if (this.duration <= 0) return;

      //   1vp ≈ 0.9 秒，想微调 2 秒物理上做不到；2 小时视频整屏滑 = 36 分钟更失控。

      const secPerScreen = this.duration <= 600 ? this.duration * 0.5
        : (this.duration <= 3600 ? this.duration * 0.3 : Math.max(this.duration * 0.12, 600));
      const baseW = Math.max(1, this.containerW_);
      let nt = this.st_ + (dx / baseW) * secPerScreen;
      nt = Math.min(Math.max(nt, 0), this.duration);
      this.currentTime = nt;
      this.sk_2 = true;

      const seekPct = Math.round(nt / this.duration * 100);
      if (this.lastSeekHapticPct_ === -1 || Math.abs(seekPct - this.lastSeekHapticPct_) >= 10) {
        this.fireHaptic_(10);
        this.lastSeekHapticPct_ = seekPct;
      }
      this.showGestureHint(offlineTime(Math.round(nt)), nt / this.duration);
    } else if (this.gm_ === 'volume') {
      const volSensitivity = this.screenH_ > 0 ? this.screenH_ * 0.7 : 700;
      let v = this.sv_ + dy / volSensitivity;
      v = Math.min(1, Math.max(0, v));
      this.vol = v;
      this.setSystemVolume(v);
      this.mute = (v === 0);
      AppStorage.setOrCreate('globalVolume', this.vol);
      AppStorage.setOrCreate('globalMuted', this.mute);
      this.showGestureHint(`${Math.round(v * 100)}%`, v);
    } else if (this.gm_ === 'brightness') {
      const briSensitivity = this.screenH_ > 0 ? this.screenH_ * 0.7 : 700;
      let b = this.sb_ + dy / briSensitivity;
      b = Math.min(1, Math.max(0, b));
      this.bri = b;
      try {
        if (this.mw) {
          this.changedBrightness = true;
          this.mw.setWindowBrightness(b).catch(() => {});
        }
      } catch (e) { }
      this.showGestureHint(`${Math.round(b * 100)}%`, b);
    }
  }

  private onTU(_e: TouchEvent): void {
    // 滑动 seek 结束：提交真实 seek（等待双 seekDone 对齐）
    if (this.sk_2) {
      this.sk_2 = false;

      this.seekTo(this.currentTime);
    }
    this.gm_ = '';
    this.ml_ = false;
    this.lastSeekHapticPct_ = -1;
  }

  private onTC(): void {
    this.gm_ = '';
    this.ml_ = false;
    this.sk_2 = false;
    if (this.ghTimer_ !== -1) {
      clearTimeout(this.ghTimer_);
      this.ghTimer_ = -1;
    }
    this.ghShow = false;
  }

  @Builder
  playerControls() {
    Column() {
      Row({ space: 8 }) {
        Button({ type: ButtonType.Circle }) {
          Image($r('app.media.ref_back')).width(23).height(23).fillColor(Color.White)
        }.id('offline-player-back').width(44).height(44).backgroundColor('#55000000')
          .accessibilityText('返回离线缓存').onClick(() => this.onClose())
        Text(this.title).id('offline-player-title').maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          .fontSize(16).fontWeight(FontWeight.Medium).fontColor(Color.White).layoutWeight(1)
      }.width('100%').padding({ left: this.safeLeft + 12, right: this.safeRight + 16,
        top: this.safeTop + 12, bottom: 20 })
        .linearGradient({ direction: GradientDirection.Bottom, colors: [['#B3000000', 0], ['#00000000', 1]] })
      Blank().hitTestBehavior(HitTestMode.None)
      if (!this.loading && !this.err) {
        Column() {
          Slider({ value: this.currentTime, min: 0, max: this.duration > 0 ? this.duration : 100,
            step: 0.1, style: SliderStyle.OutSet })
            .id('offline-player-seek').height(36).blockColor(Color.White)
            .selectedColor('#FB7299').trackColor('#66FFFFFF')
            .onChange((v: number, mode: SliderChangeMode) => this.onSeekBarChange_(v, mode))
            .onTouch((e: TouchEvent) => this.onSeekBarTouch_(e))
          Row({ space: 8 }) {
            Button({ type: ButtonType.Circle }) {
              Image(this.playing ? $r('app.media.ic_public_pause') : $r('app.media.ic_public_play'))
                .width(22).height(22).fillColor(Color.White)
            }.width(40).height(40).backgroundColor(Color.Transparent)
              .id('offline-player-toggle').accessibilityText(this.playing ? '暂停' : '播放')
              .onClick(() => { this.toggleFromTouch(); })
            Text(`${offlineTime(this.currentTime)} / ${offlineTime(this.duration)}`)
              .id('offline-player-time').fontSize(13).fontColor(Color.White).maxLines(1)
              .layoutWeight(1).minFontSize(10).maxFontSize(13)
            Text(this.scaleModeLabel()).fontSize(14).fontColor(Color.White).height(40)
              .onClick(() => this.cycleScaleMode())
            Button({ type: ButtonType.Circle }) {
              Image($r('app.media.rectangle_rotate')).width(22).height(22).fillColor(Color.White)
            }.width(40).height(40).backgroundColor(Color.Transparent)
              .accessibilityText('旋转屏幕').id('offline-player-rotate').onClick(() => this.rotateScreen())
          }.width('100%')
        }.width('100%').padding({ left: this.safeLeft + 14, right: this.safeRight + 14,
          top: 16, bottom: this.safeBottom + 12 })
          .hitTestBehavior(HitTestMode.BLOCK_HIERARCHY)
          .linearGradient({ direction: GradientDirection.Bottom, colors: [['#00000000', 0], ['#B3000000', 1]] })
      }
    }.width('100%').height('100%').hitTestBehavior(HitTestMode.Transparent)
  }

  build() {
    Stack() {
      XComponent({ id: 'offline_inline_xc', type: XComponentType.SURFACE, controller: this.xc })
        .onLoad(() => { this.initPlayer(); })
        .width('100%').height('100%').backgroundColor(Color.Black).clip(true)
        .onTouch(this.onVT)
        .gesture(GestureGroup(GestureMode.Exclusive,
          TapGesture({ count: 2 }).onAction(() => { this.toggleFromTouch(); }),
          TapGesture({ count: 1 }).onAction(() => this.toggleControls())
        ))
      if (!this.locked && (this.controlsVisible || this.err)) {
        this.playerControls()
      }
      Stack() {
        if (this.loading) {
          LoadingProgress().width(40).height(40).color(Color.White).hitTestBehavior(HitTestMode.None)
        }
        if (this.ghShow && !this.locked) {
          Column({ space: 8 }) {
            Text(this.ghText).id('offline-player-hint').fontSize(26).fontWeight(FontWeight.Bold).fontColor(Color.White)
            if (this.ghProgress >= 0) {
              Progress({ value: this.ghProgress, total: 1, type: ProgressType.Linear })
                .width(150).height(4).color('#FB7299').backgroundColor('#66FFFFFF')
            }
          }.padding(14).borderRadius(12).backgroundColor('#66000000').hitTestBehavior(HitTestMode.None)
        }
        if (this.err) {
          Column({ space: 16 }) {
            Text(this.err).id('offline-player-error').fontSize(15).fontColor(Color.White).textAlign(TextAlign.Center)
            Button('重试').backgroundColor('#D74772').onClick(() => { this.initPlayer(); })
          }.padding(16)
        }
        if (this.locked ? this.lockButtonVisible : (!this.loading && !this.err && this.controlsVisible)) {
          Row() {
            Button({ type: ButtonType.Circle }) {
              Image(this.locked ? $r('app.media.ref_apk_player_lock') : $r('app.media.ref_apk_player_unlock'))
                .width(22).height(22).fillColor(Color.White).hitTestBehavior(HitTestMode.None)
            }.id('offline-player-lock').width(44).height(44).backgroundColor('#66000000')
              .accessibilityText(this.locked ? '解锁播放控件' : '锁定播放控件')
              .hitTestBehavior(HitTestMode.BLOCK_HIERARCHY)
              .onClick(() => { this.locked = !this.locked; })
          }.width('100%').justifyContent(FlexAlign.End).padding({ right: 16 }).hitTestBehavior(HitTestMode.Transparent)
        }
      }.width('100%').height('100%').id('offline-player-overlays').hitTestBehavior(HitTestMode.Transparent)
        .padding({ left: this.safeLeft, right: this.safeRight, top: this.safeTop, bottom: this.safeBottom })
    }.width('100%').height('100%').backgroundColor(Color.Black).id('offline-player')
      .onSizeChange((old: SizeOptions, size: SizeOptions) => {
        this.containerW_ = Number(size.width);
        this.screenH_ = Number(size.height);
        this.updateControlInsets();
        // 首页的窗口监听会在旋转时恢复系统栏；仅在方向翻转时重申本页原有的沉浸模式。
        if (this.active_ && this.mw && Number(old.width) > 0 && Number(old.height) > 0 &&
          (Number(old.width) > Number(old.height)) !== (this.containerW_ > this.screenH_)) {
          StatusBarUtils.setSystemBars(this.mw, false, false);
        }
      })
  }
}
