import { HomeEntranceRows, HomeEntranceCell } from '../utils/HomeEntranceRows';
import { HomeChannelReadingPosition } from '../utils/HomeChannelReadingPosition';
import { AppNavigation } from '../services/AppNavigation';
const ENTRANCE_FALLBACK_MS: number = 750;
const ENTRANCE_COMPLETION_MS: number = 520;
const ENTRANCE_SETTLE_RESTORE_MS: number = 16;

@Component
export struct HomeChannelCardEntrance {
  entranceRows?: HomeEntranceRows;
  readingPosition?: HomeChannelReadingPosition;
  @Prop cellIndex: number = 0;
  @Prop rowColumns: number = 1;
  @Prop rowWidth: number = 0;
  @Prop columnGap: number = 0;
  private rowCell: HomeEntranceCell = new HomeEntranceCell(() => this.cellIndex, (delay: number) => this.startReveal(delay));
  @Prop cardKey: string = '';
  @Prop gridId: string = '';
  @Prop channelIndex: number = -1;
  @Prop @Watch('updateEntrance') paneActive: boolean = true;
  @BuilderParam content: () => void;
  revealedCardIds: Set<string> = new Set<string>();
  @StorageProp('homeFeedActive') @Watch('updateEntrance') homeActive: boolean = false;
  @StorageProp('homeChannelIndex') @Watch('updateEntrance') activeChannel: number = -1;
  @StorageProp('homeArtworkMask') @Watch('updateEntrance') artworkMask: number = 0;
  @StorageProp('homeNavCovered') @Watch('updateEntrance') navCovered: boolean = false;
  @StorageProp('homeEntranceSettleRevision') @Watch('settleEntrance') settleRevision: number = 0;
  @State private entranceScale: number = 0.2;
  @State private entranceLayer: boolean = false;
  private visible: boolean = false;
  private entranceTimer: number = -1;
  private entranceCompletionTimer: number = -1;
  private entranceSettleTimer: number = -1;
  private entranceAnimating: boolean = false;
  private entranceRevision: number = 0;

  aboutToAppear(): void {
    this.entranceRows?.mount(this.rowCell);
    this.readingPosition?.mount(this.anchorId(), () => this.visible ? this.cellIndex : -1);
    this.entranceScale = this.revealedCardIds.has(this.cardKey) || this.navCovered ? 1 : 0.2;
    this.entranceLayer = false;
    this.updateEntrance();
  }

  aboutToDisappear(): void {
    this.entranceRows?.unmount(this.rowCell);
    this.readingPosition?.unmount(this.anchorId());
    this.clearEntranceTimers();
  }

  private clearEntranceTimers(): void {
    if (this.entranceTimer >= 0) clearTimeout(this.entranceTimer);
    if (this.entranceCompletionTimer >= 0) clearTimeout(this.entranceCompletionTimer);
    if (this.entranceSettleTimer >= 0) clearTimeout(this.entranceSettleTimer);
    this.entranceTimer = -1;
    this.entranceCompletionTimer = -1;
    this.entranceSettleTimer = -1;
  }

  private clearEntranceFallback(): void {
    if (this.entranceTimer >= 0) clearTimeout(this.entranceTimer);
    this.entranceTimer = -1;
  }

  private updateEntrance(): void {
    if (!this.paneActive || !this.homeActive || this.navCovered) {
      // 首页被其它页面/全屏旋转掩盖：正在跑的入场 tween 必须在失去可见性这一刻收尾，
      // 不能留到旋转过程中被框架取消（会停在 renderGroup 的冻结帧）。
      this.clearEntranceFallback();
      this.finalizeSurfaceEntrance();
      return;
    }
    const selected = this.activeChannel === this.channelIndex;
    // 横滑时邻页先露出，选中频道稍后才更新。只提前播放已可见的卡片。
    const previewVisible = this.visible && (this.artworkMask & (1 << this.channelIndex)) !== 0;
    if (this.entranceScale === 1 || (!selected && !previewVisible)) {
      this.clearEntranceFallback();
    } else if (this.visible) {
      this.reveal();
    } else if (this.entranceTimer < 0) {
      // Bound the time spent at the initial scale if the visibility callback is missed.
      this.entranceTimer = setTimeout(() => {
        this.entranceTimer = -1;
        this.reveal();
      }, ENTRANCE_FALLBACK_MS);
    }
  }

  /** 只在确有动画在跑时收尾；尚未开始的卡片保持 0.2，回到首页后再按可见性入场。 */
  private finalizeSurfaceEntrance(): void {
    if (!this.entranceAnimating && !this.entranceLayer) return;
    this.clearEntranceTimers();
    this.entranceRevision++;
    this.entranceAnimating = false;
    this.revealedCardIds.add(this.cardKey);
    this.entranceLayer = false;
    this.entranceScale = 1.0001;
    this.entranceSettleTimer = setTimeout(() => {
      this.entranceSettleTimer = -1;
      this.entranceScale = 1;
    }, ENTRANCE_SETTLE_RESTORE_MS);
  }

  private reveal(): void {
    if (!this.entranceRows) {
      this.startReveal(0);
      return;
    }
    this.entranceRows.request(this.rowCell, this.rowColumns);
  }

  private startReveal(delay: number): void {
    if (this.entranceScale === 1 || !this.paneActive || !this.homeActive || this.navCovered ||
      (this.activeChannel !== this.channelIndex && (this.artworkMask & (1 << this.channelIndex)) === 0)) return;
    this.clearEntranceTimers();
    if (AppNavigation.isChannelReturnScrolling(this.channelIndex) || this.revealedCardIds.has(this.cardKey)) {
      this.revealedCardIds.add(this.cardKey);
      this.entranceScale = 1;
      return;
    }
    const ui = this.getUIContext();
    this.revealedCardIds.add(this.cardKey);
    this.entranceLayer = true;
    this.entranceAnimating = true;
    const revision = ++this.entranceRevision;
    ui.animateToImmediately({
      duration: 450, delay: delay,
      curve: Curve.EaseOut,
      expectedFrameRateRange: { min: 60, max: 120, expected: 120 },
      onFinish: () => {
        this.completeEntrance(revision);
      }
    }, () => {
      this.entranceScale = 1;
    });
    this.entranceCompletionTimer = setTimeout(() => {
      this.entranceCompletionTimer = -1;
      this.completeEntrance(revision, true);
    }, ENTRANCE_COMPLETION_MS + delay);
  }

  private completeEntrance(revision: number, forceSettle: boolean = false): void {
    if (revision !== this.entranceRevision) return;
    this.clearEntranceTimers();
    this.entranceAnimating = false;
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
    this.entranceLayer = false;
  }

  /** Navigation 返回首页时，冻结/取消的入场动画必须一次性归位，不能停在缩小态。 */
  private settleEntrance(): void {
    this.clearEntranceTimers();
    this.entranceRevision++;
    this.entranceAnimating = false;
    this.revealedCardIds.add(this.cardKey);
    this.entranceLayer = false;
    // ⚠️ 动画被窗口旋转/返回转场取消时，state 的目标值往往已经是 1，
    //    再赋 1 不会触发重绘，画面会一直停在冻结的 0.2。先跳到一个不同的值强制失效，
    //    下一拍再落回 1（与 completeEntrance 的 forceSettle 同一做法）。
    this.entranceScale = 1.0001;
    this.entranceSettleTimer = setTimeout(() => {
      this.entranceSettleTimer = -1;
      this.entranceScale = 1;
    }, ENTRANCE_SETTLE_RESTORE_MS);
  }

  private anchorId(): string {
    return `${this.gridId}-entrance-${this.cardKey}`;
  }

  private entranceCenterX(): number | string {
    if (this.rowWidth <= 0 || this.rowColumns <= 1) return '50%';
    const pitch = (this.rowWidth + this.columnGap) / this.rowColumns;
    return this.rowWidth / 2 - (this.cellIndex % this.rowColumns) * pitch;
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      Stack({ alignContent: Alignment.TopStart }) {
        this.content()
      }.width('100%').height(LayoutPolicy.fixAtIdealSize)
      // 入场时合成整张卡片，避免为同一个字形缓存多档缩放结果。
      .renderGroup(this.entranceLayer)
      .opacity(this.entranceScale <= 0.2 ? 0 : 1)
      .scale({ x: this.entranceScale, y: this.entranceScale, centerX: this.entranceCenterX(), centerY: '50%' })
    }.width('100%').height(LayoutPolicy.fixAtIdealSize)
    .id(this.anchorId())
    .onVisibleAreaChange([0], (visible: boolean) => {
      this.visible = visible;
      this.updateEntrance();
    })
  }
}
