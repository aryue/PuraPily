import { UIContext, window } from '@kit.ArkUI';

/** Window notifications own rotation geometry; layout callbacks only provide a fallback. */
export class WindowViewport {
  private mainWindow: window.Window | null = null;
  private sizeListener: ((size: window.Size) => void) | null = null;
  private layoutTimer: number = -1;
  private revision: number = 0;
  private closed: boolean = false;
  private width: number = 0;
  private height: number = 0;
  private ui: () => UIContext;
  private apply: (width: number, height: number) => void;

  constructor(ui: () => UIContext, apply: (width: number, height: number) => void) {
    this.ui = ui;
    this.apply = apply;
  }

  bind(mainWindow: window.Window): void {
    if (this.mainWindow === mainWindow) {
      this.refresh();
      return;
    }
    this.unbind();
    this.closed = false;
    this.mainWindow = mainWindow;
    const listener = (size: window.Size): void => {
      if (this.closed || this.mainWindow !== mainWindow || this.sizeListener !== listener) return;
      this.publishPixels(size.width, size.height);
    };
    this.sizeListener = listener;
    mainWindow.on('windowSizeChange', listener);
    this.refresh();
  }

  refresh(): void {
    if (!this.mainWindow || this.closed) return;
    const rect = this.mainWindow.getWindowProperties().windowRect;
    this.publishPixels(rect.width, rect.height);
  }

  updateFromLayout(width: number, height: number): void {
    if (this.closed || !this.valid(width, height)) return;
    this.cancelLayout();
    if (Math.abs(width - this.width) < 0.5 && Math.abs(height - this.height) < 0.5) return;
    const revision = ++this.revision;
    // onAreaChange runs during layout. Never mutate state there, and never replay
    // its old size after a newer native window notification or page disposal.
    this.layoutTimer = setTimeout(() => {
      if (this.closed || revision !== this.revision) return;
      this.layoutTimer = -1;
      if (this.mainWindow) this.refresh();
      else this.publish(width, height);
    }, 0);
  }

  unbind(): void {
    this.closed = true;
    this.revision++;
    this.cancelLayout();
    if (this.mainWindow && this.sizeListener) {
      this.mainWindow.off('windowSizeChange', this.sizeListener);
    }
    this.mainWindow = null;
    this.sizeListener = null;
    this.width = 0;
    this.height = 0;
  }

  private cancelLayout(): void {
    if (this.layoutTimer !== -1) clearTimeout(this.layoutTimer);
    this.layoutTimer = -1;
  }

  private valid(width: number, height: number): boolean {
    return Number.isFinite(width) && Number.isFinite(height) && width > 0 && height > 0;
  }

  private publishPixels(width: number, height: number): void {
    const ui = this.ui();
    this.publish(ui.px2vp(width), ui.px2vp(height));
  }

  private publish(width: number, height: number): void {
    if (this.closed || !this.valid(width, height)) return;
    this.revision++;
    this.cancelLayout();
    if (Math.abs(width - this.width) < 0.5 && Math.abs(height - this.height) < 0.5) return;
    this.width = width;
    this.height = height;
    // Commit direction and dependent geometry before returning to the native
    // rotation transaction. The system continues to animate the window itself.
    this.ui().animateToImmediately({ duration: 0 }, () => this.apply(width, height));
  }
}
