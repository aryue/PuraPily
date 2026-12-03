import { HomeBarScrollTracker } from './HomeBarScrollTracker';

/** Home feeds decide during the drag and discard any unfinished travel on release. */
export class HomeFeedBarScrollTracker extends HomeBarScrollTracker {
  private touching: boolean = false;

  private anchorX: number = 0;
  private anchorY: number | undefined = undefined;
  private readonly revealThreshold: number;

  constructor(threshold: number = 10) {
    super(threshold);
    this.revealThreshold = threshold;
  }

  onTouch(event: TouchEvent): boolean | undefined {
    const type = event.type;
    if (type === TouchType.Down || type === TouchType.Up || type === TouchType.Cancel) {
      this.touching = type === TouchType.Down;
      this.resetDistance();
      this.anchorY = undefined;
    }
    if (!this.touching || event.touches.length !== 1) return undefined;
    const touch = event.touches[0];
    if (this.anchorY === undefined || touch.windowY < this.anchorY) {
      this.anchorX = touch.windowX;
      this.anchorY = touch.windowY;
      return undefined;
    }
    const distance = touch.windowY - this.anchorY;
    // Refresh may take over the downward drag when the list reaches its start.
    if (distance >= this.revealThreshold && distance > Math.abs(touch.windowX - this.anchorX)) {
      this.anchorY = touch.windowY;
      this.anchorX = touch.windowX;
      return false;
    }
    return undefined;
  }

  update(offset: number, source: ScrollSource): boolean | undefined {
    if ((source === ScrollSource.DRAG && !this.touching) ||
      source === ScrollSource.FLING || source === ScrollSource.SCROLL_BAR_FLING) {
      return undefined;
    }
    return super.update(offset, source);
  }
}
