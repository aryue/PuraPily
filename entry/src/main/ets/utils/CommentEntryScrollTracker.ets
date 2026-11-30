import { HomeBarScrollTracker } from './HomeBarScrollTracker';

/** Refresh can consume the downward drag at the top before List emits a scroll offset. */
export class CommentEntryScrollTracker extends HomeBarScrollTracker {
  private anchorY: number | undefined = undefined;
  private anchorX: number = 0;

  shouldReveal(event: TouchEvent): boolean {
    if (event.touches.length !== 1 || event.type === TouchType.Up || event.type === TouchType.Cancel) {
      this.anchorY = undefined;
      return false;
    }
    const touch = event.touches[0];
    if (event.type === TouchType.Down || this.anchorY === undefined || touch.windowY < this.anchorY) {
      this.anchorX = touch.windowX;
      this.anchorY = touch.windowY;
      return false;
    }
    const down = touch.windowY - this.anchorY;
    return down >= 10 && down > Math.abs(touch.windowX - this.anchorX);
  }
}
