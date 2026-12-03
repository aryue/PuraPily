import { HomeEntranceRows, HomeEntranceCell } from '../utils/HomeEntranceRows';

const ENTRANCE_FALLBACK_MS: number = 750;
const ENTRANCE_COMPLETION_MS: number = 520;
const ENTRANCE_SETTLE_RESTORE_MS: number = 16;

/**
 * 搜索结果卡片入场：与首页「热门」频道同款（0.2→1 缩放 + 淡入、同排错峰）。
 *
 * 热门页的 HomeChannelCardEntrance 绑定了一整套首页 AppStorage（homeFeedActive /
 * homeChannelIndex / homeNavCovered …），搜索页不在首页频道容器下，这套信号全部为
 * 关闭态，直接复用会永远停在 0.2。这里保留同一套视觉与节奏，只保留搜索页需要的
 * 「可见即入场 + 已出现过就不再重播」逻辑。
 */
@Component
export struct SearchCardEntrance {
  entranceRows?: HomeEntranceRows;
  @Prop cellIndex: number = 0;
  @Prop rowColumns: number = 1;
  private rowCell: HomeEntranceCell = new HomeEntranceCell(() => this.cellIndex, (delay: number) => this.startReveal(delay));
  @Prop cardKey: string = '';
  revealedCardIds: Set<string> = new Set<string>();
  @BuilderParam content: () => void;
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
    this.entranceScale = this.revealedCardIds.has(this.cardKey) ? 1 : 0.2;
    this.entranceLayer = false;
    // 布局切换/列表换页时首帧可见回调可能被漏掉，用兜底定时器补一次。
    if (this.entranceScale !== 1) this.armFallback();
  }

  aboutToDisappear(): void {
    this.entranceRows?.unmount(this.rowCell);
    this.clearEntranceTimers();
    this.entranceRevision++;
    this.entranceAnimating = false;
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

  private armFallback(): void {
    if (this.entranceTimer >= 0) return;
    this.entranceTimer = setTimeout(() => {
      this.entranceTimer = -1;
      this.reveal();
    }, ENTRANCE_FALLBACK_MS);
  }

  private onVisibilityChanged(visible: boolean): void {
    this.visible = visible;
    if (visible) this.reveal();
  }

  private reveal(): void {
    if (this.entranceScale === 1) {
      this.clearEntranceFallback();
      return;
    }
    if (!this.entranceRows) {
      this.startReveal(0);
      return;
    }
    this.entranceRows.request(this.rowCell, this.rowColumns);
  }

  private startReveal(delay: number): void {
    if (this.entranceScale === 1) return;
    this.clearEntranceTimers();
    if (this.revealedCardIds.has(this.cardKey)) {
      this.entranceScale = 1;
      return;
    }
    this.revealedCardIds.add(this.cardKey);
    this.entranceLayer = true;
    this.entranceAnimating = true;
    const revision = ++this.entranceRevision;
    this.getUIContext().animateToImmediately({
      duration: 450,
      delay: delay,
      curve: Curve.EaseOut,
      expectedFrameRateRange: { min: 60, max: 120, expected: 120 },
      onFinish: () => {
        this.completeEntrance(revision);
      }
    }, () => {
      this.entranceScale = 1;
    });
    // 惰性列表重建时框架可能取消补间，完成态仍必须落定。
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
      // 补间被取消时目标值往往已是 1，直接赋 1 不会重绘，会停在冻结的 0.2。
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

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      Stack({ alignContent: Alignment.TopStart }) {
        this.content()
      }.width('100%').height(LayoutPolicy.fixAtIdealSize)
      // 入场时把整张卡片合成为一层，避免为同一个字形缓存多档缩放结果。
      .renderGroup(this.entranceLayer)
      .opacity(this.entranceScale <= 0.2 ? 0 : 1)
      .scale({ x: this.entranceScale, y: this.entranceScale, centerX: '50%', centerY: '50%' })
    }.width('100%').height(LayoutPolicy.fixAtIdealSize)
    .onVisibleAreaChange([0], (visible: boolean, _ratio: number) => {
      this.onVisibilityChanged(visible);
    })
  }
}
