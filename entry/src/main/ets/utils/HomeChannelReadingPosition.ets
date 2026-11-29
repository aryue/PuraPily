import { UIContext } from '@kit.ArkUI';
import { PlaybackViewportFrameCallback } from './PlaybackViewportFrameCallback';

export class HomeChannelReadingPosition {
  private mounted: Map<string, () => number> = new Map();
  private anchorId: string = '';
  private anchorIndex: number = 0;
  private anchorTop: number = 0;
  private revision: number = 0;
  private settleTimer: number = -1;

  mount(id: string, index: () => number): void { this.mounted.set(id, index); }
  unmount(id: string): void { this.mounted.delete(id); }

  reset(): void {
    clearTimeout(this.settleTimer);
    this.settleTimer = -1;
    this.revision++;
    this.anchorId = '';
  }

  onScroll(source: ScrollSource): void {
    if (this.anchorId && (source === ScrollSource.DRAG || source === ScrollSource.FLING ||
      source === ScrollSource.SCROLL_BAR || source === ScrollSource.SCROLL_BAR_FLING ||
      source === ScrollSource.OTHER_USER_INPUT)) this.reset();
  }

  remember(ui: UIContext, scroll: Scroller, header: number): void {
    if (this.anchorId || !this.mounted.size || scroll.currentOffset().yOffset <= 0) return;
    // 记录标题栏下第一张完整露出顶部的卡片，也保留被标题栏截断的那一行作为后备。
    let best = Infinity;
    let hasCompleteTop = false;
    this.mounted.forEach((index: () => number, id: string) => {
      const visibleIndex = index();
      if (visibleIndex < 0) return;
      const node = ui.getFrameNodeById(id);
      if (!node) return;
      const y = node.getPositionToWindow().y;
      const h = ui.px2vp(node.getMeasuredSize().height);
      if (h <= 0 || y + h <= header) return;
      const completeTop = y >= header;
      const score = Math.abs(y - header);
      if (hasCompleteTop && !completeTop) return;
      if (completeTop === hasCompleteTop &&
        (score > best || (score === best && visibleIndex >= this.anchorIndex))) return;
      best = score;
      hasCompleteTop = completeTop;
      this.anchorId = id;
      this.anchorIndex = visibleIndex;
      this.anchorTop = y;
    });
  }

  resize(ui: UIContext, scroll: Scroller, header: number, columns: number, cellWidth: number, rowGap: number): void {
    clearTimeout(this.settleTimer);
    const revision = ++this.revision;
    this.remember(ui, scroll, header);
    if (!this.anchorId) return;
    let attempts = 0;
    const restore = (): void => {
      if (revision !== this.revision || !this.mounted.size) return;
      const target = this.mounted.has(this.anchorId) ? ui.getFrameNodeById(this.anchorId) : undefined;
      let y: number | undefined;
      if (target && Math.abs(ui.px2vp(target.getMeasuredSize().width) - cellWidth) <= 1) {
        y = target.getPositionToWindow().y;
      } else {
        // 换列后原卡片可能已在懒加载范围外。用最近一行的实测高度把它带回视口。
        let nearest = Infinity;
        this.mounted.forEach((index: () => number, id: string) => {
          const visibleIndex = index();
          if (visibleIndex < 0) return;
          const rows = Math.floor(this.anchorIndex / columns) - Math.floor(visibleIndex / columns);
          if (Math.abs(rows) >= nearest) return;
          const node = ui.getFrameNodeById(id);
          if (!node || Math.abs(ui.px2vp(node.getMeasuredSize().width) - cellWidth) > 1) return;
          nearest = Math.abs(rows);
          y = node.getPositionToWindow().y + rows * (ui.px2vp(node.getMeasuredSize().height) + rowGap);
        });
      }
      const error = y === undefined ? 0 : y - this.anchorTop;
      if (Math.abs(error) > 0.5) scroll.scrollBy(0, error);
      if (++attempts < 8 && (attempts < 3 || !target || y === undefined || Math.abs(error) > 0.5))
        ui.postFrameCallback(new PlaybackViewportFrameCallback(restore));
    };
    ui.postFrameCallback(new PlaybackViewportFrameCallback(restore));
    // 转屏结束时懒布局可能再修正一行高度，用屏幕上的实测位置收尾。
    this.settleTimer = setTimeout(() => {
      this.settleTimer = -1;
      if (revision !== this.revision || !this.mounted.has(this.anchorId)) return;
      const node = ui.getFrameNodeById(this.anchorId);
      if (!node || Math.abs(ui.px2vp(node.getMeasuredSize().width) - cellWidth) > 1) return;
      const error = node.getPositionToWindow().y - this.anchorTop;
      if (Math.abs(error) > 0.5) scroll.scrollBy(0, error);
    }, 500);
  }
}
