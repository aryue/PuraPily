import { restoreBackgroundPlayback } from '../services/BackgroundPlaybackPreference';
/**
 * EntryAbility.ets
 * 主 Ability — 按官方 MusicCard 模式重写
 *
 * 新增功能：
 * 1. callee.on('playByAction') — 接收卡片播放/暂停控制命令
 * 2. callee.on('requestUpdatePlayCard') — 接收卡片数据拉取请求
 * 3. 播放状态变化时 → FormUtils.updatePlayControlCards() 批量推送
 * 4. AppStorage 共享播放状态（供卡片 call 响应时读取）
 */
import { AbilityConstant, UIAbility, Want, wantConstant, Configuration } from '@kit.AbilityKit';
import { AppContinuation, ContinuationSnapshot, CONTINUATION_KEY, CONTINUATION_MIN_VERSION } from '../services/AppContinuation';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { window } from '@kit.ArkUI';
import { AppNavigation, AppRouteListener, EMPTY_ROUTE_PARAMS } from '../services/AppNavigation';
import { preferences } from '@kit.ArkData';
import { rpc } from '@kit.IPCKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { systemShare } from '@kit.ShareKit';
import FormUtils from '../utils/FormUtils';
import { PlayerService } from '../services/PlayerService';
import { FloatingPiP } from '../services/FloatingPiP';
import { AppScaleService } from '../services/AppScaleService';
import { OfflineCacheService } from '../services/OfflineCacheService';
import { HighRefreshService } from '../services/HighRefreshService';
import { QualityPreferenceService } from '../services/QualityPreferenceService';
import { errMsg, setVerboseLog } from '../utils/Logger';
import { redactPrivateLog } from '../utils/PrivacyLog';
import { syncThemeConfiguration } from '../utils/ReferenceAppearance';
import { initializeLoginCredentials } from '../utils/CredentialStore';
import { StatusBarUtils } from '../utils/StatusBarUtils';
import { BiliLinkParser, BiliLinkResult } from '../utils/BiliLinkParser';
import { checkForUpdate, UpdateCheckStatus } from '../services/UpdateChecker';
import { RecommendFilterSettings } from '../services/RecommendFilterSettings';

const DOMAIN = 0x0000;
const TAG = 'EntryAbility';

export default class EntryAbility extends UIAbility {
  private pendingLinkWant: Want | null = null;
  private linkWindowReady: boolean = false;
  private linkGeneration: number = 0;
  private pendingIjkLab: boolean = false;
  private pendingAudioLab: boolean = false;
  private pendingSurfaceLab: string = '';
  private pendingContinuation: ContinuationSnapshot | null = null;
  private continuationRejected: boolean = false;
  private windowLoadGeneration: number = 0;
  /** --ps cellularPrefetch 只覆盖本次启动，不写偏好文件；设置页里的开关才是持久值。 */
  private cellularPrefetchLaunchOverride: boolean | null = null;
  private continuationPage: string = '';
  private continuationObserverRegistered: boolean = false;
  private continuationRouteChanged: AppRouteListener = (path: string): void => {
    const page = AppContinuation.normalizePage(path);
    this.continuationPage = page;
    this.setContinuationAvailable(AppContinuation.isPlaybackPage(page) && !AppStorage.get<boolean>('floatingPiPActive'));
  };

  private setContinuationAvailable(available: boolean): void {
    hilog.info(DOMAIN, TAG, 'Continuation available=%{public}s page=%{public}s', String(available), this.continuationPage);
    try {
      this.context.setMissionContinueState(available ? AbilityConstant.ContinueState.ACTIVE : AbilityConstant.ContinueState.INACTIVE)
        .catch((error: BusinessError) => {
          hilog.error(DOMAIN, TAG, 'setMissionContinueState failed: %{public}s', errMsg(error));
        });
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'setMissionContinueState failed: %{public}s', errMsg(error));
    }
  }

  // ==================== Callee 处理器 ====================

  /** 播放控制（卡片发来的播放/暂停命令） */
  private playByActionCall(data: rpc.MessageSequence): MyParcelable {
    try {
      const params: Record<string, string> = JSON.parse(data.readString());
      const playActionType = params['playActionType'] as string;
      const formId = params['formId'] as string;
      const ps = PlayerService.getInstance();

      if (playActionType === '0') {
        // 暂停
        if (ps.hasActivePlayer) {
          ps.pause();
        }
      } else if (playActionType === '1') {
        // 播放
        if (ps.hasActivePlayer) {
          ps.play();
        }
      }
      // 更新后推送状态到该卡片
      if (formId) {
        FormUtils.updateSingleCard(this.context, formId);
      }
    } catch (e) {
      hilog.error(DOMAIN, TAG, 'playByActionCall error: %{public}s', JSON.stringify(e));
    }
    return new MyParcelable(0);
  }

  /** 卡片请求数据更新（卡片首次加载或刷新时触发） */
  private requestUpdatePlayCard(data: rpc.MessageSequence): MyParcelable {
    try {
      const params: Record<string, string> = JSON.parse(data.readString());
      const formId = params['formId'] as string;
      if (formId) {
        FormUtils.updateSingleCard(this.context, formId);
      }
    } catch (e) {
      hilog.error(DOMAIN, TAG, 'requestUpdatePlayCard error: %{public}s', JSON.stringify(e));
    }
    return new MyParcelable(0);
  }

  // ==================== 生命周期 ====================

  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(DOMAIN, TAG, 'Ability onCreate reason=%{public}d continuationPayload=%{public}s',
      launchParam.launchReason, String(want.parameters?.[CONTINUATION_KEY] !== undefined));
    // 联调日志开关：只有显式 `--ps verboseLog on` 才把 logInfo 放出来。
    if (want.parameters?.['verboseLog'] !== undefined) {
      setVerboseLog(String(want.parameters['verboseLog']) === 'on');
    }
    AppStorage.setOrCreate('appContext', this.context);
    initializeLoginCredentials(this.context).catch((error: Error) => {
      hilog.warn(DOMAIN, TAG, 'Startup credential restore failed: %{public}s', errMsg(error));
    });
    // 启动静默更新检查：12h 节流（见 UpdateChecker），失败无感不打扰；
    // 结果写 AppStorage('hasNewVersion') 供设置、关于和检查更新入口共享。
    checkForUpdate(this.context, false).then((result) => {
      if (result.status === UpdateCheckStatus.UPDATE_AVAILABLE) {
        hilog.info(DOMAIN, TAG, 'startup update check: new version %{public}s available', result.latestVersion);
      }
    }).catch((error: Error) => {
      hilog.warn(DOMAIN, TAG, 'startup update check failed: %{public}s', error.message);
    });
    PlayerService.setAppContext(this.context);
    HighRefreshService.getInstance().initialize(this.context);
    // 联调开关：--ps qualityNetwork hotspot|cellular|wifi|ethernet 强制按该链路解析画质档位
    // （模拟器没有蜂窝/热点，用来验证两档偏好与设置页「当前网络」文案）。只覆盖本次启动。
    if (want.parameters?.['qualityNetwork'] !== undefined) {
      AppStorage.setOrCreate('qualityNetworkOverride', String(want.parameters['qualityNetwork']));
    }
    // 画质偏好：Wi-Fi 与移动网络各一档，这里按当前链路同步解析出生效值（写入 AppStorage
    // 的 defaultVideoQn）并开始监听换网。必须在首屏列表预取之前完成，否则冷启缓存键会按旧档生成。
    QualityPreferenceService.getInstance().initialize(this.context);
    try {
      const pref = preferences.getPreferencesSync(this.context, { name: 'my_app_settings' });
      AppStorage.setOrCreate('mixAudioWithOtherApps', pref.getSync('mixAudioWithOtherApps', false) === true);
      AppStorage.setOrCreate('startupCdnRace', pref.getSync('startupCdnRace', false) === true);
      // 首页卡片 → 播放页 封面共享元素转场（实验开关，默认关闭）。
      // Index 在 aboutToAppear 里落开关快照；该值必须在 loadContent 之前就位。
      AppStorage.setOrCreate('homeCardMorph', pref.getSync('homeCardMorph', false) === true);
      for (const key of ['ijkWarmSlotsWifi', 'ijkWarmSlotsCellular']) {
        const count = pref.getSync(key, 1);
        AppStorage.setOrCreate(key, typeof count === 'number' && Number.isInteger(count) &&
          count >= 1 && count <= 5 ? count : 1);
      }
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'Playback preferences restore failed: %{public}s', errMsg(error));
    }
    // 必须放在偏好恢复之后：否则会被持久化的旧值覆盖。
    // 联调开关：--ps homeCardMorph on 冷启动强制打开封面共享元素（只覆盖本次启动）。
    if (want.parameters?.['homeCardMorph'] !== undefined) {
      AppStorage.setOrCreate('homeCardMorph', String(want.parameters['homeCardMorph']) === 'on');
    }
    // 字体大小设置页在运行中切回「跟随系统」后要靠系统配置回调继续跟，注册一次即可（API 24+）。
    AppScaleService.watchSystemFontScale(this.context);
    // 恢复持久化开关时同时解析本次启动的命令行覆盖。
    if (want.parameters?.['cellularPrefetch'] !== undefined) {
      this.cellularPrefetchLaunchOverride = String(want.parameters['cellularPrefetch']) !== 'off';
    }
    restoreBackgroundPlayback(this.context);
    this.loadCardSettings();
    this.registerCalleeHandlers();
    PersistentStorage.persistProp('statusBarHeight', 40);
    this.setContinuationAvailable(false);
    AppNavigation.subscribeTopChanged(this.continuationRouteChanged);
    this.continuationObserverRegistered = true;

    if (launchParam.launchReason === AbilityConstant.LaunchReason.CONTINUATION) {
      this.receiveContinuation(want);
      return;
    }

    this.receiveLinkWant(want);
    if (want.parameters?.['surfaceLab'] !== undefined) {
      this.pendingSurfaceLab = String(want.parameters['surfaceLab']);
    }
    // 联调开关：--ps autoPipMs 3000 播放页起播后自动进入系统小窗，便于脚本化验证节点迁移。
    if (want.parameters?.['autoPipMs'] !== undefined) {
      AppStorage.setOrCreate('autoPipMs', Math.max(0, Math.round(Number(String(want.parameters['autoPipMs'])) || 0)));
    }
    if (want.parameters?.['ijkLab'] !== undefined) {
      this.pendingIjkLab = true;
    }
    // 联调入口：--ps audioLab true 冷启动直达音频输出测试页。aa start 传的是字符串，不能用 === true 判断。
    if (String(want.parameters?.['audioLab']) === 'true') {
      this.pendingAudioLab = true;
    }
    // 联调开关：aa start --ps prewarmSeek 30000 强制按该时间点预热，用于验证 sidx 段选择。
    if (want.parameters?.['prewarmSeek'] !== undefined) {
      const ms = Math.max(0, Math.round(Number(String(want.parameters['prewarmSeek'])) || 0));
      AppStorage.setOrCreate('prewarmSeekMs', ms);
    }
    // 联调开关：--ps feedStillHold 5000 让静帧→surface 的硬切前后各停 5s，
    // 便于逐帧截图对比两边的几何（默认 0，正常流程不受影响）。
    if (want.parameters?.['feedStillHold'] !== undefined) {
      const ms = Math.max(0, Math.round(Number(String(want.parameters['feedStillHold'])) || 0));
      AppStorage.setOrCreate('feedStillHoldMs', ms);
    }
    // 联调开关：aa start --ps noPrewarm true 可在不重新打包的情况下关掉连接预热。
    if (want.parameters?.['noPrewarm'] !== undefined) {
      AppStorage.setOrCreate('playbackPrewarmOff', String(want.parameters['noPrewarm']) === 'true');
    }
    // IJK 实例池开关：--ps ijkWarm off 关闭做 A/B。
    if (want.parameters?.['ijkWarm'] !== undefined) {
      // on = 强制开启，off = 强制关闭，不带参数时走默认（IJK 内核 + 非计费网络）。
      AppStorage.setOrCreate('ijkWarmPool', String(want.parameters['ijkWarm']) === 'on');
    }
    // 实例池槽数：--ps ijkWarmSlots 2 一次预热两张卡，用于对比命中率与内存代价。
    if (want.parameters?.['ijkWarmSlots'] !== undefined) {
      const slots = Number(String(want.parameters['ijkWarmSlots'])) || 1;
      AppStorage.setOrCreate('ijkWarmSlots', slots);
    }
    // 稀疏分段缓存默认开启；--ps diskCache off 可一键关闭做 A/B。
    if (want.parameters?.['diskCache'] !== undefined) {
      AppStorage.setOrCreate('playbackDiskCache', String(want.parameters['diskCache']) !== 'off');
    }
    if (want.parameters?.['startupBackupDelay'] !== undefined) {
      AppStorage.setOrCreate('startupBackupDelayMs', String(want.parameters['startupBackupDelay']) === '0' ? 0 : 350);
    }
    if (String(want.parameters?.['startupFromBeginning']) === 'true') {
      AppStorage.setOrCreate('startupFromBeginning', true);
    }
    // 点击瞬间首帧区间任务（官方 addTask 形态）默认关闭：实测赶不上首帧；
    // --ps headPrefetch on 开启做对照，待连接池补齐后再转正。
    if (want.parameters?.['headPrefetch'] !== undefined) {
      AppStorage.setOrCreate('headPrefetch', String(want.parameters['headPrefetch']) === 'on');
    }
    // 邻片预热对照开关：--ps neighborWarm on|off
    // 联调开关：--ps neighborWarm on 开启邻片预热原为省流量默认关闭；
    // 现在 Wi-Fi 默认恢复，on/off 只用于强制。
    if (want.parameters?.['neighborWarm'] !== undefined) {
      AppStorage.setOrCreate('playbackNeighborWarm', String(want.parameters['neighborWarm']) === 'on');
    }
    // 联调开关：--ps feedMode true 直接以连刷布局打开播放页（横屏视频也可复现切换流程）。
    if (want.parameters?.['feedMode'] !== undefined) {
      AppStorage.setOrCreate('forceFeedMode', String(want.parameters['feedMode']) === 'true');
    }
    // 蜂窝预热门控：设置页开关为持久值，--ps cellularPrefetch on|off 仅本次启动覆盖，
    // 二者在 loadCardSettings() 中合并后写入 AppStorage；只影响 NetworkGate 判定，不改字节预算。
  }

  /** 仅用于实验页：surface 改绑测量（不影响正式播放链路）。 */
  private openSurfaceLab(bvid: string): void {
    try {
      AppNavigation.pushUrl({ url: 'pages/SurfaceRebindLab', params: { bvid: bvid } })
        .catch((error: BusinessError) => {
          hilog.error(DOMAIN, TAG, 'surface lab navigation failed: %{public}s', errMsg(error));
        });
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'surface lab navigation threw: %{public}s', errMsg(error));
    }
  }


  /** 注册 callee 处理器（匹配 ActionUtils 中的 CallMethod） */
  private registerCalleeHandlers(): void {
    try {
      this.callee.on('playByAction', (data: rpc.MessageSequence): MyParcelable => {
        return this.playByActionCall(data);
      });
      this.callee.on('requestUpdatePlayCard', (data: rpc.MessageSequence): MyParcelable => {
        return this.requestUpdatePlayCard(data);
      });
      hilog.info(DOMAIN, TAG, 'callee handlers registered');
    } catch (e) {
      hilog.error(DOMAIN, TAG, 'register callee failed: %{public}s', JSON.stringify(e));
    }
  }

  onDestroy(): void {
    this.linkGeneration++;
    this.pendingLinkWant = null;
    if (this.continuationObserverRegistered) {
      AppNavigation.unsubscribeTopChanged(this.continuationRouteChanged);
      this.continuationObserverRegistered = false;
    }
    OfflineCacheService.getInstance().onAbilityDestroy();
    HighRefreshService.getInstance().destroy();
    // 应用退出前更新卡片为"无播放"状态
    this.updateCardsOnExit();
    try {
      this.callee.off('playByAction');
      this.callee.off('requestUpdatePlayCard');
    } catch (_e) {
      // ignore
    }
    hilog.info(DOMAIN, TAG, '%{public}s', 'Ability onDestroy');
  }

  /** 应用退出时通知所有卡片 */
  private updateCardsOnExit(): void {
    const isPlay = AppStorage.get<boolean>('cardIsPlay') ?? false;
    if (isPlay) {
      FormUtils.updateCardPlayStatus(this.context, false);
    }
  }

  onNewWant(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    if (want.parameters?.['verboseLog'] !== undefined) {
      setVerboseLog(String(want.parameters['verboseLog']) === 'on');
    }
    // 运行中临时切换蜂窝预热门控（不写偏好文件，设置页的持久值保持不变），方便同一台设备直接 A/B。
    if (want.parameters?.['cellularPrefetch'] !== undefined) {
      AppStorage.setOrCreate('cellularPrefetch', String(want.parameters['cellularPrefetch']) !== 'off');
    }
    if (want.parameters?.['levelBarLab'] === true) {
      AppNavigation.pushUrl({ url: 'pages/LevelBarLab' });
      return;
    }
    // 联调入口：aa start --ps audioLab true 直达音频输出测试页（路由与星闪/蓝牙设备对照）。
    if (String(want.parameters?.['audioLab']) === 'true') {
      AppNavigation.pushUrl({ url: 'pages/AudioOutputLab' });
      return;
    }
    if (want.parameters?.['surfaceLab'] !== undefined) {
      this.openSurfaceLab(String(want.parameters['surfaceLab']));
      return;
    }
    if (want.parameters?.['ijkLab'] !== undefined) {
      AppNavigation.pushUrl({ url: 'pages/IjkLab' })
        .catch((error: BusinessError) => {
          hilog.error(DOMAIN, TAG, 'ijk lab navigation failed: %{public}s', errMsg(error));
        });
      return;
    }
    hilog.info(DOMAIN, TAG, 'Ability onNewWant reason=%{public}d continuationPayload=%{public}s',
      launchParam.launchReason, String(want.parameters?.[CONTINUATION_KEY] !== undefined));
    if (launchParam.launchReason === AbilityConstant.LaunchReason.CONTINUATION) {
      this.receiveContinuation(want);
      return;
    }
    this.receiveLinkWant(want);
  }

  onContinue(wantParam: Record<string, Object>): AbilityConstant.OnContinueResult {
    hilog.info(DOMAIN, TAG, 'Continuation requested, targetVersion=%{public}s',
      typeof wantParam['version'] === 'number' ? String(wantParam['version']) : 'unknown');
    if (typeof wantParam['version'] === 'number' && wantParam['version'] < CONTINUATION_MIN_VERSION) {
      this.continuationToast('请先更新目标设备上的应用，再使用接续');
      return AbilityConstant.OnContinueResult.MISMATCH;
    }
    try {
      const path = AppNavigation.currentPath();
      if (!AppContinuation.isPlaybackPage(path) || AppStorage.get<boolean>('floatingPiPActive')) {
        hilog.warn(DOMAIN, TAG, 'Continuation rejected: page=%{public}s pip=%{public}s',
          path, String(AppStorage.get<boolean>('floatingPiPActive') === true));
        this.continuationToast('仅支持在在线播放页使用接续');
        return AbilityConstant.OnContinueResult.REJECT;
      }
      const snapshot = AppContinuation.snapshot(path, AppNavigation.getParams() ?? EMPTY_ROUTE_PARAMS);
      if (!snapshot) {
        hilog.warn(DOMAIN, TAG, 'Continuation rejected: no valid playback snapshot, page=%{public}s', path);
        this.continuationToast('当前内容暂不支持接续，请在在线播放页重试');
        return AbilityConstant.OnContinueResult.REJECT;
      }
      wantParam[CONTINUATION_KEY] = JSON.stringify(snapshot);
      wantParam[wantConstant.Params.SUPPORT_CONTINUE_PAGE_STACK_KEY] = false;
      wantParam[wantConstant.Params.SUPPORT_CONTINUE_SOURCE_EXIT_KEY] = true;
      hilog.info(DOMAIN, TAG, 'Continuation prepared: %{public}s length=%{public}d',
        snapshot.destination.page, (wantParam[CONTINUATION_KEY] as string).length);
      return AbilityConstant.OnContinueResult.AGREE;
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'Continuation preparation failed: %{public}s', errMsg(error));
      return AbilityConstant.OnContinueResult.REJECT;
    }
  }

  private continuationToast(message: string): void {
    try { this.context.windowStage.getMainWindowSync().getUIContext().getPromptAction().showToast({ message: message }); }
    catch (_error) {}
  }

  private receiveContinuation(want: Want): void {
    this.linkGeneration++;
    this.pendingLinkWant = null;
    this.linkWindowReady = false;
    const raw = want.parameters?.[CONTINUATION_KEY];
    this.pendingContinuation = AppContinuation.decode(raw);
    this.continuationRejected = this.pendingContinuation === null;
    if (this.continuationRejected) {
      hilog.warn(DOMAIN, TAG, 'Continuation payload missing or invalid, type=%{public}s length=%{public}d',
        typeof raw, typeof raw === 'string' ? raw.length : 0);
    } else {
      hilog.info(DOMAIN, TAG, 'Continuation payload accepted: %{public}s', this.pendingContinuation!.destination.page);
    }
    // Invalid/newer payloads land safely at the root, without loading arbitrary routes.
    const snapshot = this.pendingContinuation;
    AppStorage.setOrCreate('continuationMainTab', snapshot?.tab ?? 0);
    AppStorage.setOrCreate('homeChannelIndex', snapshot?.channel ?? 2);
    try {
      this.setContinuationAvailable(false);
      this.context.restoreWindowStage(new LocalStorage());
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'restoreWindowStage failed: %{public}s', errMsg(error));
    }
  }

  onWindowStageRestore(windowStage: window.WindowStage): void {
    hilog.info(DOMAIN, TAG, '%{public}s', 'Ability onWindowStageRestore');
    // Manual route reconstruction also handles hot continuation; always keep Index underneath.
    this.restoreContinuationWindow(windowStage);
  }

  private async restoreContinuationWindow(windowStage: window.WindowStage): Promise<void> {
    try {
      await FloatingPiP.getInstance().detach();
      PlayerService.getInstance().release();
      this.onWindowStageCreate(windowStage);
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'Continuation window restore failed: %{public}s', errMsg(error));
      this.onWindowStageCreate(windowStage);
    }
  }

  private receiveLinkWant(want: Want): void {
    if (want.action !== 'ohos.want.action.sendData' && !want.uri) return;
    this.linkGeneration++;
    if (this.linkWindowReady) {
      this.openLinkWant(want, this.linkGeneration);
    } else {
      this.pendingLinkWant = want;
    }
  }

  private async sharedLink(want: Want): Promise<BiliLinkResult | null> {
    try {
      const data = await systemShare.getSharedData(want);
      for (const record of data.getRecords()) {
        const result = BiliLinkParser.fromSharedText(record.content ?? '') ||
          BiliLinkParser.fromSharedText(record.uri ?? '');
        if (result) return result;
      }
    } catch (_error) {
      hilog.warn(DOMAIN, TAG, 'Could not read Share Kit records');
    }
    return BiliLinkParser.parse(want.uri ?? '');
  }

  private async openLinkWant(want: Want, generation: number): Promise<void> {
    const shared = want.action === 'ohos.want.action.sendData';
    try {
      const parsed = shared ? await this.sharedLink(want) : BiliLinkParser.parse(want.uri ?? '');
      const result = parsed?.page === '__shortlink__'
        ? await BiliLinkParser.resolveShortLinks(parsed, () => generation === this.linkGeneration) : parsed;
      if (generation !== this.linkGeneration) return;
      if (!result || result.page === '__shortlink__') {
        if (shared) this.continuationToast('未识别到可打开的哔哩哔哩链接');
        return;
      }
      hilog.info(DOMAIN, TAG, 'Opening external link: %{public}s', result.page);
      await AppNavigation.pushUrl({ url: result.page, params: result.params });
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'Failed to open external link: code=%{public}d', (error as BusinessError).code ?? 0);
      if (shared && generation === this.linkGeneration) this.continuationToast('打开分享链接失败，请重试');
    }
  }


  // ==================== 窗口/UI 配置 ====================

  private loadCardSettings(): void {
    try {
      // 首屏推荐请求前必须已恢复过滤设置；否则冷启动第一页会绕过所有本地规则。
      RecommendFilterSettings.loadSync(this.context);
      const pref = preferences.getPreferencesSync(this.context, { name: 'my_app_settings' });
      // 首屏和窗口显隐都使用启动时恢复的值。前后台切换只应用当前值。
      AppStorage.setOrCreate('hideNavigationIndicator', pref.getSync('hideNavigationIndicator', false) === true);
      AppStorage.setOrCreate('recommendApiSource', pref.getSync('recommendApiSource', 'App') === 'Web' ? 'Web' : 'App');
      AppStorage.setOrCreate('recommendLayout', pref.getSync('recommendLayout', 'grid') === 'waterfall' ? 'waterfall' : 'grid');
      AppStorage.setOrCreate('waterfallPortraitFeed', pref.getSync('waterfallPortraitFeed', false) === true);
      AppStorage.setOrCreate('danmakuApiSource', pref.getSync('danmakuApiSource', 'grpc') === 'xml' ? 'xml' : 'grpc');
      // 画质两档偏好的读取与「当前链路 → 生效档」解析已由 QualityPreferenceService 在 onCreate 里
      // 同步完成（必须早于首屏列表预取）；这里不再碰 defaultVideoQn，避免按旧档覆盖。
      const kernel = pref.getSync('playbackKernel', 'system');
      AppStorage.setOrCreate('playbackKernel', kernel === 'ijk' ? 'ijk' : 'system');
      const landscapeSide = pref.getSync('landscapePlaybackSide', 'left');
      AppStorage.setOrCreate('landscapePlaybackSide', landscapeSide === 'right' ? 'right' : 'left');
      const cardMargin = pref.getSync('cardMargin', 12) as number;
      AppStorage.setOrCreate('cardMargin', cardMargin);
      const cardBorderRadius = pref.getSync('cardBorderRadius', 20) as number;
      AppStorage.setOrCreate('cardBorderRadius', cardBorderRadius);
      const cardListBorderRadius = pref.getSync('cardListBorderRadius', 12) as number;
      AppStorage.setOrCreate('cardListBorderRadius', cardListBorderRadius);
      const cardListMargin = pref.getSync('cardListMargin', 12) as number;
      AppStorage.setOrCreate('cardListMargin', cardListMargin);
      // ⭐ 加载全局关闭动画开关（避免重启后失效）
      const disableAnimations = pref.getSync('da', false) as boolean;
      AppStorage.setOrCreate('da', disableAnimations);
      // ⭐ 加载屏幕旋转锁定（避免重启后视频页回退为自动旋转）
      const orientationLock = pref.getSync('screenOrientationLock', '跟随系统') as string;
      AppStorage.setOrCreate('screenOrientationLock', orientationLock);
      // ⭐ 加载震动反馈开关（避免重启后震动失效或无法关闭）
      const vibrateEnabled = pref.getSync('vibrateEnabled', true) as boolean;
      AppStorage.setOrCreate('vibrateEnabled', vibrateEnabled);
      // 蜂窝预热取流：设置页开关落盘，重启后必须恢复；--ps 只覆盖本次启动且不写偏好文件。
      const savedCellularPrefetch = pref.getSync('cellularPrefetch', false) as boolean;
      const launchOverride = this.cellularPrefetchLaunchOverride;
      const cellularPrefetch = launchOverride === null ? savedCellularPrefetch : launchOverride;
      AppStorage.setOrCreate('cellularPrefetch', cellularPrefetch);
      AppStorage.setOrCreate('sponsorBlockEnabled', pref.getSync('sponsorBlockEnabled', false) as boolean);
      AppStorage.setOrCreate('sponsorBlockPgcMode',
        pref.getSync('sponsorBlockPgcMode', 'skipOnce') as string);
      AppStorage.setOrCreate('sponsorBlockModes',
        pref.getSync('sponsorBlockModes', '111111111111') as string);
      AppStorage.setOrCreate('sponsorBlockToast', pref.getSync('sponsorBlockToast', true) as boolean);
      AppStorage.setOrCreate('sponsorBlockSeekInto',
        pref.getSync('sponsorBlockSeekInto', false) as boolean);
      AppStorage.setOrCreate('sponsorBlockLimitMs', pref.getSync('sponsorBlockLimitMs', 0) as number);
      AppStorage.setOrCreate('sponsorBlockServer',
        pref.getSync('sponsorBlockServer', 'https://www.bsbsb.top') as string);
      hilog.info(DOMAIN, TAG, 'cellularPrefetch saved=%{public}s override=%{public}s active=%{public}s',
        String(savedCellularPrefetch), String(launchOverride), String(cellularPrefetch));
    } catch (e) {
      hilog.error(DOMAIN, TAG, 'Failed to load card settings: %{public}s', JSON.stringify(e));
    }
  }

  private async setupImmersiveWindow(): Promise<void> {
    try {
      const windowClass = await window.getLastWindow(this.context);
      // ★ 在 loadContent 之前设置全屏布局，避免首帧渲染有 117px 避让区
      await windowClass.setWindowLayoutFullScreen(true);
      const historyStatusBarVisible: boolean = AppStorage.get<boolean>('historyStatusBarVisible') ?? false;
      const sysBarProps: window.SystemBarProperties = {
        statusBarColor: '#00000000',
        statusBarContentColor: historyStatusBarVisible && !(AppStorage.get<boolean>('isDarkMode') ?? false) ? '#000000' : '#FFFFFF',
        navigationBarColor: '#00000000',
        navigationBarContentColor: '#FFFFFF',
      };
      await windowClass.setWindowSystemBarProperties(sysBarProps);
      const navInset = windowClass.getUIContext().px2vp(
        windowClass.getWindowAvoidArea(window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR).bottomRect.height);
      StatusBarUtils.updateNavigationInset(navInset);
      // ★ 按用户偏好和全屏状态设置状态栏显隐
      const isFullscreen: boolean = AppStorage.get<boolean>('isFullscreen') ?? false;
      const hideStatusBar: boolean = AppStorage.get<boolean>('hideStatusBar') ?? false;
      if (!historyStatusBarVisible && (isFullscreen || hideStatusBar)) {
        await StatusBarUtils.setSystemBars(windowClass, false, true);
        // 隐藏系统栏时保留设备安全高度，避免其他页面恢复时使用 0。
      } else {
        await StatusBarUtils.setSystemBars(windowClass, true, true);
        // 竖屏显示状态栏时恢复高度
        AppStorage.set('statusBarHeight', StatusBarUtils.statusBarInset(windowClass));
      }
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'Failed to setup immersive: %{public}s', errMsg(err));
    }
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    HighRefreshService.getInstance().setMainWindow(windowStage.getMainWindowSync());
    hilog.info(DOMAIN, TAG, '%{public}s', 'Ability onWindowStageCreate');
    AppNavigation.prepareForWindowReload();
    // ★ 在 loadContent 之前设置全屏模式，避免首帧渲染时状态栏/胶囊闪烁
    // （首帧 statusBarHeight 由 onCreate 中持久化的默认值 40 兜底，不再依赖异步 getWindowAvoidArea）
    this.setupImmersiveWindow();
    this.loadContentWithScale(windowStage);
  }

  /**
   * 字号/显示密度必须在 loadContent 之前下发：setFontSizeScale 放到首帧之后，
   * 整屏文字会先按标准字号排一遍再跳档（自定义字号冷启动能看到一次抽动）。
   * 这里绝不能把 loadContent 堵死：读偏好失败也要照常起首页。
   */
  private async loadContentWithScale(windowStage: window.WindowStage): Promise<void> {
    const generation = ++this.windowLoadGeneration;
    try {
      await AppScaleService.applyFromPrefsAtStartup(this.context, windowStage);
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'apply scale before loadContent failed: %{public}s', errMsg(error));
    }
    if (generation !== this.windowLoadGeneration) return;
    windowStage.loadContent('pages/Index', (err, data) => {
      if (generation !== this.windowLoadGeneration) return;
      if (err.code) {
        hilog.error(DOMAIN, TAG, 'Failed to load the content. Cause: %{public}s', redactPrivateLog(errMsg(err) ?? ''));
        return;
      }
      hilog.info(DOMAIN, TAG, 'Succeeded in loading the content. Data: %{public}s', JSON.stringify(data) ?? '');
      this.applyOrientationLockFromPrefs();
      AppStorage.setOrCreate('appWindowStage', windowStage);

      const snapshot = this.pendingContinuation;
      this.pendingContinuation = null;
      if (snapshot && snapshot.destination.page !== 'pages/Index') {
        hilog.info(DOMAIN, TAG, 'Continuation route requested: %{public}s', snapshot.destination.page);
        AppNavigation.pushUrl({ url: snapshot.destination.page, params: snapshot.destination.params }).catch((error: BusinessError) => {
          hilog.error(DOMAIN, TAG, 'Continuation navigation failed: %{public}s', errMsg(error));
        });
      }
      if (this.continuationRejected) {
        this.continuationRejected = false;
        this.continuationToast('接续数据缺失或版本不兼容，请重试');
      }

      this.linkWindowReady = true;
      if (this.pendingLinkWant) {
        const want = this.pendingLinkWant;
        this.pendingLinkWant = null;
        this.openLinkWant(want, this.linkGeneration);
      }

      if (this.pendingIjkLab) {
        this.pendingIjkLab = false;
        setTimeout(() => {
          AppNavigation.pushUrl({ url: 'pages/IjkLab' })
            .catch((error: BusinessError) => {
              hilog.error(DOMAIN, TAG, 'ijk lab navigation failed: %{public}s', errMsg(error));
            });
        }, 700);
      }

      if (this.pendingSurfaceLab.length > 0) {
        const labBvid: string = this.pendingSurfaceLab;
        this.pendingSurfaceLab = '';
        setTimeout(() => { this.openSurfaceLab(labBvid); }, 700);
      }

      if (this.pendingAudioLab) {
        this.pendingAudioLab = false;
        setTimeout(() => {
          AppNavigation.pushUrl({ url: 'pages/AudioOutputLab' })
            .catch((error: BusinessError) => {
              hilog.error(DOMAIN, TAG, 'audio lab navigation failed: %{public}s', errMsg(error));
            });
        }, 700);
      }
    });
  }

  /** 将启动时恢复的旋转偏好应用到窗口。 */
  private async applyOrientationLockFromPrefs(): Promise<void> {
    try {
      const windowClass = await window.getLastWindow(this.context);
      const lock = AppStorage.get<string>('screenOrientationLock') ?? '跟随系统';
      let orientation: window.Orientation;
      switch (lock) {
        case '跟随系统':
          orientation = window.Orientation.AUTO_ROTATION_RESTRICTED;
          break;
        case '锁定竖屏':
          orientation = window.Orientation.PORTRAIT;
          break;
        case '锁定横屏':
          orientation = window.Orientation.AUTO_ROTATION_LANDSCAPE;
          break;
        default:
          orientation = window.Orientation.AUTO_ROTATION;
          break;
      }
      await windowClass.setPreferredOrientation(orientation);
      hilog.info(DOMAIN, TAG, 'Applied orientation lock: %{public}s', lock);
    } catch (e) {
      hilog.error(DOMAIN, TAG, 'Failed to apply orientation lock: %{public}s', JSON.stringify(e));
    }
  }

  onWindowStageDestroy(): void {
    this.linkWindowReady = false;
    this.linkGeneration++;
    this.continuationPage = '';
    this.setContinuationAvailable(false);
    HighRefreshService.getInstance().setForeground(false);
    hilog.info(DOMAIN, TAG, '%{public}s', 'Ability onWindowStageDestroy');
  }

  onConfigurationUpdate(newConfig: Configuration): void {
    syncThemeConfiguration(newConfig.colorMode);
    StatusBarUtils.updateStatusBarColor(this.context, AppStorage.get<boolean>('isDarkMode') ?? true);
  }

  onForeground(): void {
    OfflineCacheService.getInstance().onForeground();
    HighRefreshService.getInstance().setForeground(true);
    hilog.info(DOMAIN, TAG, '%{public}s', 'Ability onForeground');
    AppStorage.set('appInBackground', false);
    FloatingPiP.getInstance().foreground();
    this.setupImmersiveWindow();
  }

  onBackground(): void {
    HighRefreshService.getInstance().setForeground(false);
    hilog.info(DOMAIN, TAG, '%{public}s', 'Ability onBackground');
    AppStorage.set('appInBackground', true);
    // ⭐ 记录切后台那一刻的路由栈顶：播放页据此区分「播放页自己切后台」与
    //    「已跳到 UP 空间等页面后再切后台」，后者不允许恢复后台播放。
    let topPage = '';
    try {
      topPage = AppNavigation.currentPath();
    } catch (_e) {
      topPage = '';
    }
    AppStorage.set('appBackgroundTopPage', topPage);
    // 小窗在前台点击时已启动；退后台继续沿用同一系统窗口。
    // timestamp 必须最后写：播放页的 @Watch 依赖其余状态已就绪。
    AppStorage.set('appBackgroundTimestamp', Date.now());
  }
}

/** callee 返回类型 */
class MyParcelable implements rpc.Parcelable {
  num: number;

  constructor(num: number) {
    this.num = num;
  }

  marshalling(dataOut: rpc.MessageSequence): boolean {
    dataOut.writeInt(this.num);
    return true;
  }

  unmarshalling(dataIn: rpc.MessageSequence): boolean {
    this.num = dataIn.readInt();
    return true;
  }
}
