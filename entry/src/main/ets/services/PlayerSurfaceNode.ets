import { FrameNode, NodeController, UIContext, typeNode } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';

const TAG: string = 'PlayerSurfaceNode';

/**
 * Persistent XComponent/Surface used by both the in-app player and the PiP
 * window. The node is reparented, never recreated, so the Surface id survives:
 *   NodeContainer root -> PiP content node -> NodeContainer root
 *
 * This is the probe primitive for Huawei-style node migration. The player must
 * bind once to this controller's Surface and never rebind on minimize/restore.
 */
export class PlayerSurfaceNode {
  static readonly controller: XComponentController = new XComponentController();
  private static root_: typeNode.Stack | null = null;
  private static surface_: typeNode.XComponent | null = null;
  private static owner_: typeNode.Stack | null = null;
  private static globalHost_: typeNode.Stack | null = null;
  private static uiContext_: UIContext | null = null;
  private static width_: number = 640;
  private static height_: number = 360;

  /** App-level UIContext (from Index) — valid after the player page pops, for PiP create. */
  static setUIContext(ui: UIContext): void { PlayerSurfaceNode.uiContext_ = ui; }
  static getUIContext(): UIContext | null { return PlayerSurfaceNode.uiContext_; }

  static ensure(ui: UIContext, width: number = 640, height: number = 360): void {
    if (!PlayerSurfaceNode.surface_) {
      const surface = typeNode.createNode(ui, 'XComponent', {
        type: XComponentType.SURFACE,
        controller: PlayerSurfaceNode.controller
      });
      surface.attribute.width(width).height(height);
      PlayerSurfaceNode.surface_ = surface;
      hilog.info(0x0000, TAG, '%{public}s', `create XComponent node ${width}x${height}`);
    }
    if (!PlayerSurfaceNode.root_) {
      const root = typeNode.createNode(ui, 'Stack');
      root.attribute.width(width).height(height);
      root.appendChild(PlayerSurfaceNode.surface_);
      PlayerSurfaceNode.root_ = root;
      PlayerSurfaceNode.owner_ = root;
      hilog.info(0x0000, TAG, '%{public}s', 'create Stack root and attach surface');
    }
    PlayerSurfaceNode.resize(width, height);
  }

  static resize(width: number, height: number): void {
    PlayerSurfaceNode.width_ = Math.max(1, width);
    PlayerSurfaceNode.height_ = Math.max(1, height);
    PlayerSurfaceNode.root_?.attribute.width(PlayerSurfaceNode.width_).height(PlayerSurfaceNode.height_);
    PlayerSurfaceNode.surface_?.attribute.width(PlayerSurfaceNode.width_).height(PlayerSurfaceNode.height_);
  }

  static root(): typeNode.Stack | null { return PlayerSurfaceNode.root_; }
  static surface(): typeNode.XComponent | null { return PlayerSurfaceNode.surface_; }
  static surfaceId(): string { return PlayerSurfaceNode.controller.getXComponentSurfaceId(); }
  static isOnPage(): boolean { return PlayerSurfaceNode.owner_ === PlayerSurfaceNode.root_ && PlayerSurfaceNode.owner_ !== null; }

  /** Register the app-level persistent host (mounted in Index, survives page pop). */
  static setGlobalHostRoot(root: typeNode.Stack | null): void {
    PlayerSurfaceNode.globalHost_ = root;
  }

  /** Park the persistent surface in the global host before the player page pops. */
  static moveToGlobalHost(): boolean {
    if (!PlayerSurfaceNode.globalHost_) return false;
    return PlayerSurfaceNode.attachToRoot(PlayerSurfaceNode.globalHost_);
  }

  /** Move the persistent surface back into the player page's NodeContainer. */
  static moveToPageHost(): boolean {
    return PlayerSurfaceNode.attachToRoot(PlayerSurfaceNode.root_);
  }

  /**
   * The typeNode XComponent has no onLoad callback, so "loaded" == the
   * controller has a non-empty surface id. Poll until it appears.
   */
  static waitSurface(timeoutMs: number = 3000): Promise<string> {
    return new Promise<string>((resolve: (id: string) => void) => {
      const start = Date.now();
      const tick = (): void => {
        const id = PlayerSurfaceNode.surfaceId();
        if (id && id.length > 0) { resolve(id); return; }
        if (Date.now() - start >= timeoutMs) { resolve(''); return; }
        setTimeout(tick, 16);
      };
      tick();
    });
  }

  /** Move the persistent XComponent to another NodeContainer root. */
  static attachToRoot(root: typeNode.Stack | null): boolean {
    const surface = PlayerSurfaceNode.surface_;
    if (!root || !surface) return false;
    try {
      if (PlayerSurfaceNode.owner_ && PlayerSurfaceNode.owner_ !== root) {
        PlayerSurfaceNode.owner_.removeChild(surface);
      }
      if (PlayerSurfaceNode.owner_ !== root) {
        root.appendChild(surface);
        PlayerSurfaceNode.owner_ = root;
      }
      hilog.info(0x0000, TAG, '%{public}s', `move surface id=${PlayerSurfaceNode.surfaceId()}`);
      return true;
    } catch (error) {
      hilog.error(0x0000, TAG, '%{public}s', `move failed: ${error}`);
      return false;
    }
  }

  /** Detach from the page NodeContainer before handing it to a PiP window. */
  static detachFromPage(): typeNode.XComponent | null {
    const root = PlayerSurfaceNode.root_;
    const surface = PlayerSurfaceNode.surface_;
    if (!root || !surface) return null;
    try {
      root.removeChild(surface);
      PlayerSurfaceNode.owner_ = null;
      hilog.info(0x0000, TAG, '%{public}s', `detach surface id=${PlayerSurfaceNode.surfaceId()}`);
    } catch (error) {
      hilog.warn(0x0000, TAG, '%{public}s', `detach failed: ${error}`);
    }
    return surface;
  }

  /** Reattach to the page NodeContainer after the PiP window stops. */
  static attachToPage(): boolean {
    const root = PlayerSurfaceNode.root_;
    const surface = PlayerSurfaceNode.surface_;
    if (!root || !surface) return false;
    try {
      root.appendChild(surface);
      PlayerSurfaceNode.owner_ = root;
      hilog.info(0x0000, TAG, '%{public}s', `attach surface id=${PlayerSurfaceNode.surfaceId()}`);
      return true;
    } catch (error) {
      hilog.error(0x0000, TAG, '%{public}s', `attach failed: ${error}`);
      return false;
    }
  }
}

export class PlayerSurfaceHost extends NodeController {
  makeNode(ui: UIContext): FrameNode | null {
    PlayerSurfaceNode.ensure(ui, 640, 360);
    return PlayerSurfaceNode.root();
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
 * App-level persistent host mounted in Index (offscreen). Holds the player's
 * persistent surface while the player page is popped (PiP minimize / card
 * return), so the same Surface keeps producing frames. Registers itself so
 * PlayerSurfaceNode.moveToGlobalHost() can find it.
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
