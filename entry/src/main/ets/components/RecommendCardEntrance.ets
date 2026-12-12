import { HomeEntranceRows, HomeEntranceCell } from '../utils/HomeEntranceRows';
import { RecommendItem } from '../model/RecommendItem';
import { VideoCardFeedback } from '../services/VideoCardFeedback';
import { AppNavigation } from '../services/AppNavigation';
import { CoverFlight } from './HomeCoverNode';
import { VideoCardComponent } from './VideoCardComponent';
import { NativeCardGlass } from './NativeCardGlass';
import { HomeCardMorph } from '../services/HomeCardMorph';
import { recommendCoverRatio } from '../utils/RecommendLayout';

const ENTRANCE_FALLBACK_MS: number = 750;
const ENTRANCE_COMPLETION_MS: number = 520;
const ENTRANCE_SETTLE_RESTORE_MS: number = 16;

// 由 LazyForEach 的视频键管理。入场状态和承载缩放的节点都随列表项销毁。
@Component
export struct RecommendCardEntrance {
  entranceRows?: HomeEntranceRows;
  @Prop cellIndex: number = 0;
  @Prop rowColumns: number = 1;
  private rowCell: HomeEntranceCell = new HomeEntranceCell(() => this.cellIndex, (delay: number) => this.startEntrance(delay));
  @Prop item: RecommendItem = new RecommendItem();
  /** 封面目标像素宽：卡片实际占宽，由页面按列宽换算后传入（避免直接解码原图） */
  @Prop coverWidth: number = 640;
  @Prop layoutWidth: number = 0;
  @Prop waterfall: boolean = false;
  @StorageProp('recommendLayout') recommendLayout: string = 'grid';
  @StorageProp('videoCardEdgeLight') videoCardEdgeLight: boolean = false;
  @StorageProp('homeMorphFlyingCard') flyingCard: string = '';
  @State private measuredWidth: number = 0;
  @State private measuredHeight: number = 0;
  @Prop entranceCenterX: number = 0;
  revealedCardIds?: Set<string>;
  onCardClick?: (item: RecommendItem, flight?: CoverFlight) => void;
  onLongPress?: (item: RecommendItem) => void;
  onHalfVisible?: (visible: boolean) => void;
  @State private entranceScale: number = 0.2;
  private entranceTimer: number = -1;
  private entranceCompletionTimer: number = -1;
  private entranceSettleTimer: number = -1;
  private entranceRevision: number = 0;
  private entranceRunning: boolean = false;
  private pendingOpen?: () => void;
  @StorageLink('cardFeedbackRevision') feedbackRevision: number = 0;
  @StorageProp('homeNavCovered') @Watch('onNavCoveredChanged') navCovered: boolean = false;
  @StorageProp('homeEntranceSettleRevision') @Watch('settleEntrance') settleRevision: number = 0;

  aboutToAppear(): void {
    this.entranceRows?.mount(this.rowCell);
    this.prepareEntrance();
  }

  aboutToDisappear(): void {
    this.entranceRows?.unmount(this.rowCell);
    this.clearEntranceTimers();
    this.entranceRevision++;
    this.entranceRunning = false;
    this.pendingOpen = undefined;
  }

  private clearEntranceTimers(): void {
    if (this.entranceTimer >= 0) clearTimeout(this.entranceTimer);
    if (this.entranceCompletionTimer >= 0) clearTimeout(this.entranceCompletionTimer);
    if (this.entranceSettleTimer >= 0) clearTimeout(this.entranceSettleTimer);
    this.entranceTimer = -1;
    this.entranceCompletionTimer = -1;
    this.entranceSettleTimer = -1;
  }

  private prepareEntrance(): void {
    this.entranceRunning = false;
    this.pendingOpen = undefined;
    this.entranceScale = this.revealedCardIds && !this.navCovered && !this.revealedCardIds.has(this.item.id) ? 0.2 : 1;
    if (this.entranceScale === 1) return;
    // 布局切换期间可能错过首次可见回调。
    this.entranceTimer = setTimeout(() => {
      this.entranceTimer = -1;
      this.revealEntrance();
    }, ENTRANCE_FALLBACK_MS);
  }

  /**
   * 首页一旦被 Navigation 覆盖，入场动画就属于不可见表面：立刻收尾。
   * 否则 tween 会在底层继续跑，随后全屏进出的窗口旋转会取消它，
   * 冻结帧就停在 0.2（与重新排版无关，是动画生命周期和表面可见性没解耦）。
   */
  private onNavCoveredChanged(): void {
    if (this.navCovered) {
      this.clearEntranceTimers();
      if (!this.entranceRunning) return;
      this.entranceRevision++;
      this.revealedCardIds?.add(this.item.id);
      this.entranceRunning = false;
      this.pendingOpen = undefined;
      this.entranceScale = 1.0001;
      this.entranceSettleTimer = setTimeout(() => {
        this.entranceSettleTimer = -1;
        this.entranceScale = 1;
      }, ENTRANCE_SETTLE_RESTORE_MS);
      return;
    }
    // 回到首页：0.2 的卡片补发一次 reveal 机会（visible 回调可能已在覆盖期间发生）。
    if (this.entranceScale !== 1 && this.entranceTimer < 0 && this.entranceCompletionTimer < 0) {
      this.entranceTimer = setTimeout(() => {
        this.entranceTimer = -1;
        this.revealEntrance();
      }, ENTRANCE_FALLBACK_MS);
    }
  }

  private revealEntrance(): void {
    if (this.entranceScale === 1) return;
    if (this.entranceRows) this.entranceRows.request(this.rowCell, this.rowColumns);
    else this.startEntrance(0);
  }

  private startEntrance(delay: number): void {
    if (this.navCovered) return;
    const revealed = this.revealedCardIds;
    if (this.entranceScale === 1 || !revealed) return;
    this.clearEntranceTimers();
    if (AppNavigation.isChannelReturnScrolling(2) || revealed.has(this.item.id)) {
      revealed.add(this.item.id);
      this.entranceScale = 1;
      return;
    }
    revealed.add(this.item.id);
    const revision = ++this.entranceRevision;
    this.entranceRunning = true;
    this.getUIContext().animateToImmediately({
      duration: 450, delay: delay,
      curve: Curve.EaseOut,
      expectedFrameRateRange: { min: 60, max: 120, expected: 120 },
      onFinish: () => {
        this.completeEntrance(revision);
      }
    }, () => {
      this.entranceScale = 1;
    });
    // ArkUI can cancel the tween while a lazy row is being rebuilt. Completion must still be final.
    this.entranceCompletionTimer = setTimeout(() => {
      this.entranceCompletionTimer = -1;
      this.completeEntrance(revision, true);
    }, ENTRANCE_COMPLETION_MS + delay);
  }

  private completeEntrance(revision: number, forceSettle: boolean = false): void {
    if (revision !== this.entranceRevision) return;
    this.clearEntranceTimers();
    if (forceSettle) {
      // The state target is already 1 during the tween. Change it once to invalidate a frozen frame.
      this.entranceScale = 1.0001;
      this.entranceSettleTimer = setTimeout(() => {
        this.entranceSettleTimer = -1;
        if (revision === this.entranceRevision) this.entranceScale = 1;
      }, ENTRANCE_SETTLE_RESTORE_MS);
    } else {
      this.entranceScale = 1;
    }
    this.entranceRunning = false;
    const open = this.pendingOpen;
    this.pendingOpen = undefined;
    open?.();
  }

  /** Navigation 返回首页时强制结束被冻结/取消的入场，避免卡片停在 0.2 缩放。 */
  private settleEntrance(): void {
    this.clearEntranceTimers();
    this.entranceRevision++;
    this.revealedCardIds?.add(this.item.id);
    this.entranceRunning = false;
    this.pendingOpen = undefined;
    // ⚠️ 旋转/转场取消 tween 时目标值通常已是 1，直接赋 1 不会重绘。
    //    先跳 1.0001 强制失效，再落回 1（与 completeEntrance 的 forceSettle 一致）。
    this.entranceScale = 1.0001;
    this.entranceSettleTimer = setTimeout(() => {
      this.entranceSettleTimer = -1;
      this.entranceScale = 1;
    }, ENTRANCE_SETTLE_RESTORE_MS);
  }

  private openCard(resolveFlight?: () => CoverFlight | undefined): void {
    this.startEntrance(0);
    const open = (): void => this.onCardClick?.(this.item, resolveFlight?.());
    if (this.entranceRunning) this.pendingOpen = open;
    else open();
  }

  // 底板跟随当前列表项，不随可复用的视频内容入池。首次布局前才用预估列宽。
  private updateCardSize(size: SizeOptions): void {
    const width = Number(size.width);
    const height = Number(size.height);
    if (!(width > 0 && height > 0)) return;
    this.measuredWidth = width;
    this.measuredHeight = height;
  }

  private materialWidth(): number {
    return this.measuredWidth > 0 ? this.measuredWidth : this.layoutWidth;
  }

  private materialCoverHeight(): number {
    return this.materialWidth() / recommendCoverRatio(this.item, this.waterfall && this.recommendLayout === 'waterfall');
  }

  private materialHeight(): number {
    return this.measuredHeight > 0 ? this.measuredHeight : this.materialCoverHeight() + 88;
  }

  private opaqueCoverHeight(): number {
    return this.flyingCard === HomeCardMorph.cardCoverId(this.item.id) ? 0 : this.materialCoverHeight();
  }

  private materialGeometryKey(): string {
    return `${this.materialWidth().toFixed(2)}:${this.materialHeight().toFixed(2)}:${this.opaqueCoverHeight().toFixed(2)}`;
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      Stack({ alignContent: Alignment.TopStart }) {
        Stack({ alignContent: Alignment.TopStart }) {
          // 零高度隔离原生材质，避免旧底板撑开内容、触发瀑布流二次排版。
          Stack({ alignContent: Alignment.TopStart }) {
            if (this.videoCardEdgeLight && this.materialWidth() > 0) {
              ForEach([this.materialGeometryKey()], (key: string) => {
                NativeCardGlass({ surfaceWidth: this.materialWidth(), surfaceHeight: this.materialHeight(),
                  opaqueCoverHeight: this.opaqueCoverHeight(), radius: HomeCardMorph.CARD_RADIUS })
                  .position({ x: 0, y: 0 })
              }, (key: string) => key)
            }
          }.width('100%').height(0).clip(false).hitTestBehavior(HitTestMode.None)
          VideoCardComponent({
            item: this.item, coverWidth: this.coverWidth,
            waterfall: this.waterfall, onLongPress: this.onLongPress,
            onActivate: (resolveFlight: () => CoverFlight | undefined): void => this.openCard(resolveFlight)
          })
        }.width('100%').height(LayoutPolicy.fixAtIdealSize)
        .borderRadius(HomeCardMorph.CARD_RADIUS).clip(true)
        .onSizeChange((_old: SizeOptions, size: SizeOptions) => this.updateCardSize(size))
        .clickEffect({ level: 0, scale: 0.9 })
      }.width('100%').height(LayoutPolicy.fixAtIdealSize)
      .opacity(this.entranceScale <= 0.2 ? 0 : 1)
      .scale({ x: this.entranceScale, y: this.entranceScale, centerX: this.entranceCenterX, centerY: '50%' })
    }.width('100%').height(LayoutPolicy.fixAtIdealSize)
    .visibility(this.feedbackRevision >= 0 && VideoCardFeedback.isDismissed(this.item.id, this.item.ownerMid) ? Visibility.None : Visibility.Visible)
    .onVisibleAreaChange([0, 0.5], (visible: boolean, ratio: number) => {
      if (visible) this.revealEntrance();
      this.onHalfVisible?.(ratio > 0.5 || (ratio === 0.5 && visible));
    })
  }
}
