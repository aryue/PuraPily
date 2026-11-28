import { FrameNode, NodeController, Size, UIContext, typeNode } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';

const TAG: string = 'PlayerSurfaceNode';

/**
 * 一个播放页自己持有的持久 XComponent/Surface。
 *
 * ⚠️ 不能在所有播放页之间共用一条 Surface：相关推荐会 push 出**另一个**
 * `pages/VideoPlayerPage`，两个 AVPlayer 同时绑一条 Surface 时，返回后旧页
 * 只剩声音、画面停在上一页的末帧或直接全黑。每个页面各持一条，页面隐藏时
 * 画面只是被上层盖住，返回时 Surface 和绑定关系都还在。
 *
 * 小窗仍只迁移“当前活动页”的这一条 Surface（见 PlayerSurfaceNode.active）。
 */
export class PlayerSurface {
  readonly controller: XComponentController = new XComponentController();
  private root_: typeNode.Stack | null = null;
  private surface_: typeNode.XComponent | null = null;
  private owner_: typeNode.Stack | null = null;
  private globalHost_: typeNode.Stack | null = null;
  private width_: number = 640;
  private height_: number = 360;

  setGlobalHost(root: typeNode.Stack | null): void {
    this.globalHost_ = root;
  }

  ensure(ui: UIContext, width: number = 640, height: number = 360): void {
    if (!this.surface_) {
      const surface = typeNode.createNode(ui, 'XComponent', {
        type: XComponentType.SURFACE,
        controller: this.controller
      });
      surface.attribute.width(width).height(height);
      this.surface_ = surface;
      hilog.info(0x0000, TAG, '%{public}s', `create XComponent node ${width}x${height}`);
    }
    if (!this.root_) {
      const root = typeNode.createNode(ui, 'Stack');
      root.attribute.width(width).height(height);
      root.appendChild(this.surface_);
      this.root_ = root;
      this.owner_ = root;
      hilog.info(0x0000, TAG, '%{public}s', 'create Stack root and attach surface');
    }
    this.resize(width, height);
  }

  resize(width: number, height: number): void {
    this.width_ = Math.max(1, width);
    this.height_ = Math.max(1, height);
    this.root_?.attribute.width(this.width_).height(this.height_);
    this.surface_?.attribute.width(this.width_).height(this.height_);
  }

  root(): typeNode.Stack | null { return this.root_; }
  surface(): typeNode.XComponent | null { return this.surface_; }
  surfaceId(): string { return this.controller.getXComponentSurfaceId(); }
  isOnPage(): boolean { return this.owner_ !== null && this.owner_ === this.root_; }

  ownerIs(root: typeNode.Stack | null): boolean {
    return root !== null && this.owner_ === root;
  }

  moveToGlobalHost(): boolean {
    if (!this.globalHost_) return false;
    return this.attachToRoot(this.globalHost_);
  }

  moveToPageHost(root: typeNode.Stack | null = null): boolean {
    return this.attachToRoot(root || this.root_);
  }

  waitSurface(timeoutMs: number = 3000): Promise<string> {
    return new Promise<string>((resolve: (id: string) => void) => {
      const start = Date.now();
      const tick = (): void => {
        const id = this.surfaceId();
        if (id && id.length > 0) { resolve(id); return; }
        if (Date.now() - start >= timeoutMs) { resolve(''); return; }
        setTimeout(tick, 16);
      };
      tick();
    });
  }

  attachToRoot(root: typeNode.Stack | null): boolean {
    const surface = this.surface_;
    if (!root || !surface) return false;
    try {
      if (this.owner_ && this.owner_ !== root) {
        this.owner_.removeChild(surface);
      }
      if (this.owner_ !== root) {
        root.appendChild(surface);
        this.owner_ = root;
      }
      hilog.info(0x0000, TAG, '%{public}s', `move surface id=${this.surfaceId()}`);
      return true;
    } catch (error) {
      hilog.error(0x0000, TAG, '%{public}s', `move failed: ${error}`);
      return false;
    }
  }

  detachFromPage(): typeNode.XComponent | null {
    const root = this.root_;
    const surface = this.surface_;
    if (!root || !surface || !this.ownerIs(root)) return null;
    try {
      root.removeChild(surface);
      this.owner_ = null;
      hilog.info(0x0000, TAG, '%{public}s', `detach surface id=${this.surfaceId()}`);
    } catch (error) {
      hilog.warn(0x0000, TAG, '%{public}s', `detach failed: ${error}`);
    }
    return surface;
  }

  attachToPage(): boolean {
    const root = this.root_;
    const surface = this.surface_;
    if (!root || !surface) return false;
    try {
      root.appendChild(surface);
      this.owner_ = root;
      hilog.info(0x0000, TAG, '%{public}s', `attach surface id=${this.surfaceId()}`);
      return true;
    } catch (error) {
      hilog.error(0x0000, TAG, '%{public}s', `attach failed: ${error}`);
      return false;
    }
  }

  /** 页面销毁前只摘走自己名下的 Surface，避免 NodeContainer 连带回收。 */
  detachIfOwnedBy(root: typeNode.Stack | null): void {
    if (!this.ownerIs(root) || !this.owner_ || !this.surface_) return;
    try {
      this.owner_.removeChild(this.surface_);
      this.owner_ = null;
      hilog.info(0x0000, TAG, '%{public}s',
        `detach surface from closing page id=${this.surfaceId()}`);
    } catch (error) {
      hilog.warn(0x0000, TAG, '%{public}s', `detach from closing page failed: ${error}`);
    }
  }
}

/**
 * App 级注册表：记住当前最上层播放页的 Surface（小窗迁移、恢复只操作这一条），
 * 以及离屏全局宿主。每个页面自己的 Surface 实例由 PlayerSurface 持有。
 */
export class PlayerSurfaceNode {
  private static active_: PlayerSurface | null = null;
  private static globalHost_: typeNode.Stack | null = null;
  private static uiContext_: UIContext | null = null;

  static setUIContext(ui: UIContext): void { PlayerSurfaceNode.uiContext_ = ui; }
  static getUIContext(): UIContext | null { return PlayerSurfaceNode.uiContext_; }

  /** 由播放页在 aboutToAppear/onPageShow 登记：小窗与系统恢复只迁移这一条 Surface。 */
  static setActive(surface: PlayerSurface): void {
    PlayerSurfaceNode.active_ = surface;
    if (PlayerSurfaceNode.globalHost_) surface.setGlobalHost(PlayerSurfaceNode.globalHost_);
  }

  static active(): PlayerSurface | null { return PlayerSurfaceNode.active_; }

  /** 小窗 source 模式必须绑定当前活动页自己的 controller。 */
  static get controller(): XComponentController {
    return PlayerSurfaceNode.active_?.controller ?? new XComponentController();
  }

  static setGlobalHostRoot(root: typeNode.Stack | null): void {
    PlayerSurfaceNode.globalHost_ = root;
    PlayerSurfaceNode.active_?.setGlobalHost(root);
  }

  static moveToGlobalHost(): boolean {
    return PlayerSurfaceNode.active_?.moveToGlobalHost() ?? false;
  }

  static moveToPageHost(root: typeNode.Stack | null = null): boolean {
    return PlayerSurfaceNode.active_?.moveToPageHost(root) ?? false;
  }

  static ensure(ui: UIContext, width: number = 640, height: number = 360): void {
    PlayerSurfaceNode.active_?.ensure(ui, width, height);
  }

  static resize(width: number, height: number): void {
    PlayerSurfaceNode.active_?.resize(width, height);
  }

  static root(): typeNode.Stack | null { return PlayerSurfaceNode.active_?.root() ?? null; }
  static surface(): typeNode.XComponent | null { return PlayerSurfaceNode.active_?.surface() ?? null; }
  static surfaceId(): string { return PlayerSurfaceNode.active_?.surfaceId() ?? ''; }
  static isOnPage(): boolean { return PlayerSurfaceNode.active_?.isOnPage() ?? false; }
  static ownerIs(root: typeNode.Stack | null): boolean { return PlayerSurfaceNode.active_?.ownerIs(root) ?? false; }
  static attachToRoot(root: typeNode.Stack | null): boolean {
    return PlayerSurfaceNode.active_?.attachToRoot(root) ?? false;
  }
  static detachFromPage(): typeNode.XComponent | null {
    return PlayerSurfaceNode.active_?.detachFromPage() ?? null;
  }
  static attachToPage(): boolean { return PlayerSurfaceNode.active_?.attachToPage() ?? false; }
  static detachIfOwnedBy(root: typeNode.Stack | null): void {
    PlayerSurfaceNode.active_?.detachIfOwnedBy(root);
  }
  static waitSurface(timeoutMs: number = 3000): Promise<string> {
    return PlayerSurfaceNode.active_?.waitSurface(timeoutMs) ?? Promise.resolve('');
  }
}

/** 每个播放页一个 NodeController，mount 自己那条 PlayerSurface 的根节点。 */
export class PlayerSurfaceHost extends NodeController {
  private node: PlayerSurface;

  constructor(node: PlayerSurface) {
    super();
    this.node = node;
  }

  makeNode(ui: UIContext): FrameNode | null {
    this.node.ensure(ui, 640, 360);
    this.node.moveToPageHost();
    return this.node.root();
  }

  root(): typeNode.Stack | null { return this.node.root(); }

  /** 首次挂载/复用时先把 Surface 同步到 NodeContainer 的实际尺寸，不等 onAreaChange。 */
  aboutToResize(size: Size): void {
    this.node.resize(Number(size.width) || 1, Number(size.height) || 1);
  }

  /**
   * 播放页销毁前先把自己的 Surface 摘下来，避免 NodeContainer 连带回收；
   * 其他播放页各自的 Surface 不受影响。
   */
  aboutToDisappear(): void {
    this.node.detachIfOwnedBy(this.node.root());
  }
}

/** Independent NodeContainer used as the global host while the page is popped. */
export class PlayerSurfaceAuxHost extends NodeController {
  private root_: typeNode.Stack | null = null;

  makeNode(ui: UIContext): FrameNode | null {
    if (!this.root_) {
      const root = typeNode.createNode(ui, 'Stack');
      root.attribute.width(360).height(220);
      this.root_ = root;
    }
    return this.root_;
  }

  root(): typeNode.Stack | null { return this.root_; }
}

/**
 * App-level persistent host mounted in Index (offscreen). Holds the active
 * player page's persistent surface while the page is popped (PiP minimize /
 * card return), so the same Surface keeps producing frames.
 */
export class PlayerSurfaceGlobalHost extends NodeController {
  private root_: typeNode.Stack | null = null;

  makeNode(ui: UIContext): FrameNode | null {
    if (!this.root_) {
      const root = typeNode.createNode(ui, 'Stack');
      root.attribute.width(1080).height(1920);
      this.root_ = root;
      PlayerSurfaceNode.setGlobalHostRoot(root);
      hilog.info(0x0000, TAG, '%{public}s', 'global host root ready');
    }
    return this.root_;
  }

  root(): typeNode.Stack | null { return this.root_; }
}
