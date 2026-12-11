import { FrameCallback } from '@ohos.arkui.UIContext';
import { IReusableInfo, UIContext } from '@kit.ArkUI';

const QUIET_MS: number = 1500;
const BATCH_SIZE: number = 3;
const BATCH_INTERVAL_MS: number = 80;
const IDLE_BUDGET_NS: number = 5_000_000;

class RefreshPoolState {
  pool: IReusableInfo;
  capacity: number;
  pending: boolean = false;

  constructor(pool: IReusableInfo) {
    this.pool = pool;
    this.capacity = pool.maxCount;
  }
}

class RefreshPoolIdleFrame extends FrameCallback {
  private run: (timeLeftInNano: number) => void;

  constructor(run: (timeLeftInNano: number) => void) {
    super();
    this.run = run;
  }

  onIdle(timeLeftInNano: number): void { this.run(timeLeftInNano); }
}

/** Flush only recycled cards after a refresh. Mounted cards and the normal scroll cache stay intact. */
export class HomeRefreshReusePools {
  private static instances: Set<HomeRefreshReusePools> = new Set();

  /** Navigation can freeze the home subtree and defer its @Watch handlers. Notify timers directly. */
  static notifyActivityChanged(): void {
    HomeRefreshReusePools.instances.forEach((cleaner: HomeRefreshReusePools) => {
      cleaner.interrupt();
      cleaner.schedule();
    });
  }

  private pools: Map<number, RefreshPoolState> = new Map();
  private timer: number = -1;
  private revision: number = 0;
  private waitingForIdle: boolean = false;
  private ui: () => UIContext;
  private canTrim: () => boolean;

  constructor(ui: () => UIContext, canTrim: () => boolean) {
    this.ui = ui;
    this.canTrim = canTrim;
    HomeRefreshReusePools.instances.add(this);
  }

  register(channel: number, pool?: IReusableInfo): void {
    this.interrupt();
    if (pool) this.pools.set(channel, new RefreshPoolState(pool));
    else this.pools.delete(channel);
    this.schedule();
  }

  hasPending(channel: number): boolean { return this.pools.get(channel)?.pending ?? false; }

  request(channel: number): void {
    const state = this.pools.get(channel);
    if (!state) return; // Live/popular/region cards are not @Reusable.
    this.interrupt();
    state.pending = true;
    this.schedule();
  }

  /** Also invalidate idle callbacks already handed to ArkUI, and restore capacity before scrolling. */
  interrupt(): void {
    this.revision++;
    if (this.timer !== -1) clearTimeout(this.timer);
    this.timer = -1;
    this.waitingForIdle = false;
    this.pools.forEach((state: RefreshPoolState) => {
      if (state.pending) state.pool.maxCount = state.capacity;
    });
  }

  schedule(delay: number = QUIET_MS): void {
    if (this.timer !== -1 || this.waitingForIdle || !this.canTrim()) return;
    const pending = Array.from(this.pools.values()).some((state: RefreshPoolState) => state.pending);
    if (!pending) return;
    const revision = this.revision;
    this.timer = setTimeout(() => {
      this.timer = -1;
      if (revision !== this.revision || !this.canTrim()) return;
      this.waitingForIdle = true;
      this.ui().postFrameCallback(new RefreshPoolIdleFrame((budget: number) => {
        if (revision !== this.revision) return;
        this.waitingForIdle = false;
        if (!this.canTrim()) return;
        if (budget >= IDLE_BUDGET_NS) this.trimBatch();
        this.schedule(BATCH_INTERVAL_MS);
      }));
    }, delay);
  }

  private trimBatch(): void {
    for (const state of this.pools.values()) {
      if (!state.pending) continue;
      const pool = state.pool;
      // ArkUI can apply a smaller maxCount asynchronously. Do not restore it until count reaches zero.
      if (pool.count === 0) {
        state.pending = false;
        pool.maxCount = state.capacity;
        continue;
      }
      if (pool.count <= pool.maxCount) pool.maxCount = Math.max(0, pool.count - BATCH_SIZE);
      return; // At most one batch across all channels per idle frame.
    }
  }

  dispose(): void {
    HomeRefreshReusePools.instances.delete(this);
    this.interrupt();
    this.pools.clear();
  }
}
