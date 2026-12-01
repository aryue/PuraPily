import { BuilderNode, FrameNode, NodeController, UIContext } from '@kit.ArkUI';
import { fmtCount } from '../utils/NumberFormat';

export interface CoverArtwork {
  id: string;
  url: string;
  count: number;
  duration: string;
}

interface CoverParams {
  art: CoverArtwork;
  badge: number;
  loadState: CoverLoadState;
}

class CoverLoadState {
  ready: boolean = false;
  retained: boolean;

  constructor(retained: boolean = true) { this.retained = retained; }
}

@Builder
function coverContent($$: CoverParams) {
  Stack({ alignContent: Alignment.Bottom }) {
    if ($$.loadState.retained) {
      Image($$.art.url).width('100%').height('100%').objectFit(ImageFit.Cover)
        .autoResize(true).draggable(false).id('home-card-cover-image-' + $$.art.id)
        .onComplete(() => { $$.loadState.ready = true; })
    }
    if ($$.art.count >= 0) {
      Stack({ alignContent: Alignment.Bottom }) {
        Column().width('100%').height(36)
          .linearGradient({ angle: 180, colors: [['#00000000', 0], ['#99000000', 1]] })
        Row({ space: 8 }) {
          Row({ space: 3 }) {
            Image($r('app.media.ref_play')).width(14).height(14).fillColor('#FFFFFF')
            Text(fmtCount($$.art.count)).fontSize(10).fontColor('#FFFFFF')
          }
          Blank()
          Text($$.art.duration).fontSize(10).fontColor('#FFFFFF')
        }.width('100%').padding({ left: 6, right: 6, bottom: 6 })
      }.width('100%').height('100%').opacity($$.badge)
    }
  }.width('100%').height('100%').clip(true)
}

// Each flight keeps the original artwork even if the WaterFlow reuses its cell.
export class CoverFlight extends NodeController {
  private away: boolean = false;
  private detaching: boolean = false;
  private loadState: CoverLoadState;
  private homeArtworkRetained: boolean;
  private badge: number = 1;
  private node?: BuilderNode<[CoverParams]>;
  private home?: CoverHomeHost;
  private playbackOwners: number = 0;
  readonly art: CoverArtwork;

  constructor(ui: UIContext, home: CoverHomeHost, art: CoverArtwork, retained: boolean = true) {
    super();
    this.home = home;
    this.art = art;
    this.homeArtworkRetained = retained;
    this.loadState = new CoverLoadState(retained);
    this.node = new BuilderNode<[CoverParams]>(ui);
    this.node.build(wrapBuilder(coverContent), this.params());
  }

  private params(): CoverParams {
    return { art: this.art, badge: this.badge, loadState: this.loadState };
  }

  retainForPlayback(): void { this.playbackOwners++; }

  releaseFromPlayback(): void {
    this.playbackOwners--;
    this.disposeIfUnused();
    this.syncArtwork();
  }

  setHomeArtworkRetained(retained: boolean): void {
    this.homeArtworkRetained = retained;
    this.syncArtwork();
  }

  private syncArtwork(): void {
    const retained = this.homeArtworkRetained || this.away || this.playbackOwners > 0;
    if (!this.node || this.loadState.retained === retained) return;
    // Release the decoded image while the channel is hidden. The cover and its badges keep their nodes.
    this.loadState = new CoverLoadState(retained);
    this.node.update(this.params());
  }

  detachHome(): void {
    this.home = undefined;
    this.disposeIfUnused();
  }

  private disposeIfUnused(): void {
    if (this.home || this.playbackOwners > 0) return;
    this.node?.dispose();
    this.node = undefined;
  }

  setBadge(value: number): void {
    if (this.art.count < 0 || value === this.badge) return;
    this.badge = value;
    this.node?.update(this.params());
  }

  available(id: string): boolean { return this.loadState.retained && this.loadState.ready && !this.away && this.art.id === id; }

  homeNode(): FrameNode | null { return this.away ? null : this.node?.getFrameNode() ?? null; }

  makeNode(_ui: UIContext): FrameNode | null {
    if (this.detaching) return null;
    if (!this.away) {
      this.away = true;
      this.home?.refresh(this);
    }
    return this.node?.getFrameNode() ?? null;
  }

  restore(): void {
    if (!this.away) return;
    this.away = false;
    // Detach this container before rebuilding the source container.
    this.detaching = true;
    this.rebuild();
    this.detaching = false;
    this.setBadge(1);
    this.syncArtwork();
    this.home?.refresh(this);
  }

}

export class CoverHomeHost extends NodeController {
  private artwork: CoverArtwork;
  private retained: boolean;
  private current?: CoverFlight;
  private mounted: boolean = false;

  constructor(artwork: CoverArtwork, retained: boolean = true) {
    super();
    this.artwork = artwork;
    this.retained = retained;
  }

  makeNode(ui: UIContext): FrameNode | null {
    if (!ui) return null;
    this.mounted = true;
    if (!this.current) this.current = new CoverFlight(ui, this, this.artwork, this.retained);
    return this.current?.homeNode() ?? null;
  }

  setArtworkRetained(retained: boolean): void {
    this.retained = retained;
    this.current?.setHomeArtworkRetained(retained);
  }

  aboutToDisappear(): void {
    this.mounted = false;
    this.current?.detachHome();
    this.current = undefined;
  }

  refresh(expected?: CoverFlight): void {
    if (this.mounted && (!expected || this.current === expected)) this.rebuild();
  }

  flight(id: string): CoverFlight | undefined {
    return this.mounted && this.current?.available(id) ? this.current : undefined;
  }
}
