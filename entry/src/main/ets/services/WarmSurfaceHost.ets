/** 预热播放器共用的 Surface；首次按需挂载时共同等待创建回调。 */
export class WarmSurfaceHost {
  private static surfaceId: string = '';
  private static readyAt: number = 0;
  private static pending: Promise<string> | null = null;
  private static resolvePending: ((id: string) => void) | null = null;
  private static timer: number = -1;

  static request(): Promise<string> {
    if (WarmSurfaceHost.ready()) return Promise.resolve(WarmSurfaceHost.surfaceId);
    if (WarmSurfaceHost.pending) return WarmSurfaceHost.pending;
    const pending = new Promise<string>((resolve: (id: string) => void) => {
      WarmSurfaceHost.resolvePending = resolve;
    });
    WarmSurfaceHost.pending = pending;
    WarmSurfaceHost.timer = setTimeout(() => WarmSurfaceHost.resetRequest(), 750);
    AppStorage.setOrCreate('warmSurfaceRequested', true);
    return pending;
  }

  static resetRequest(): void {
    AppStorage.setOrCreate('warmSurfaceRequested', false);
    WarmSurfaceHost.finish('');
  }

  private static finish(id: string): void {
    if (WarmSurfaceHost.timer !== -1) clearTimeout(WarmSurfaceHost.timer);
    WarmSurfaceHost.timer = -1;
    WarmSurfaceHost.resolvePending?.(id);
    WarmSurfaceHost.resolvePending = null;
    WarmSurfaceHost.pending = null;
  }

  static set(id: string): void {
    if (id.length === 0) {
      return;
    }
    WarmSurfaceHost.surfaceId = id;
    WarmSurfaceHost.readyAt = Date.now();
    WarmSurfaceHost.finish(id);
  }

  static clear(id: string): void {
    if (id !== WarmSurfaceHost.surfaceId) return;
    WarmSurfaceHost.surfaceId = '';
    WarmSurfaceHost.readyAt = 0;
  }

  static get(): string {
    return WarmSurfaceHost.surfaceId;
  }

  static ready(): boolean {
    return WarmSurfaceHost.surfaceId.length > 0;
  }

  static ageMs(): number {
    return WarmSurfaceHost.readyAt > 0 ? Date.now() - WarmSurfaceHost.readyAt : -1;
  }
}

export class WarmSurfaceController extends XComponentController {
  onSurfaceCreated(surfaceId: string): void { WarmSurfaceHost.set(surfaceId); }
  onSurfaceDestroyed(surfaceId: string): void { WarmSurfaceHost.clear(surfaceId); }
}
