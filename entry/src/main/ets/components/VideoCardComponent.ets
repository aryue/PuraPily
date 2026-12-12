import { CoverArtwork, CoverFlight, CoverHomeHost } from './HomeCoverNode';
import { ordinaryCardColor } from '../utils/SurfaceColors';
import { NativeCardGlass } from './NativeCardGlass';
import { RecommendItem } from '../model/RecommendItem';
import { fmtCount } from '../utils/NumberFormat';
import { VideoCardMoreButton } from './VideoCardMoreButton';
import { resizeImageUrl } from '../utils/ImageUrl';
import { homeArtworkRetained } from '../utils/HomeArtwork';
import { HomeCardMorph } from '../services/HomeCardMorph';
import { recommendCoverRatio, recommendCoverUrl } from '../utils/RecommendLayout';

@Reusable
@Component
export struct VideoCardComponent {
  @Prop item: RecommendItem = new RecommendItem();
  @Prop coverWidth: number = 640;
  @Prop layoutWidth: number = 0;
  @Prop waterfall: boolean = false;
  @State private artworkWidth: number = 640;
  onActivate?: (resolveFlight: () => CoverFlight | undefined) => void;
  onLongPress?: (item: RecommendItem) => void;
  @StorageProp('homeArtworkMask') @Watch('syncCoverArtwork') artworkMask: number = 63;
  @StorageLink('isDarkMode') isDarkMode: boolean = true;
  @State private detailHeight: number = 88;
  @StorageProp('videoCardEdgeLight') videoCardEdgeLight: boolean = false;
  @StorageProp('homeMorphFlyingCard') flyingCard: string = '';
  @StorageProp('homeCardMorph') liveMorph: boolean = false;
  private liveHost?: CoverHomeHost;
  private artworkIdentity: string = '';

  private coverArtwork(): CoverArtwork {
    return { id: this.item.id, url: resizeImageUrl(recommendCoverUrl(this.item, this.waterfall), this.artworkWidth),
      count: this.item.playCount, duration: this.durationLabel() };
  }

  private hostFor(art: CoverArtwork): CoverHomeHost {
    const host = new CoverHomeHost(art, homeArtworkRetained(AppStorage.get<number>('homeArtworkMask') ?? 63, 2));
    this.liveHost = host;
    return host;
  }

  private syncCoverArtwork(): void {
    this.liveHost?.setArtworkRetained(homeArtworkRetained(this.artworkMask, 2));
  }

  aboutToAppear(): void {
    this.bindCoverArtwork();
  }

  private bindCoverArtwork(): void {
    const identity = `${this.item.id}:${recommendCoverUrl(this.item, this.waterfall)}`;
    if (identity === this.artworkIdentity) return;
    // 同一张卡片换列/重新挂载时保留缩略图；绑定另一条视频或封面时才更新。
    this.artworkIdentity = identity;
    this.artworkWidth = this.coverWidth;
  }

  aboutToReuse(params: Record<string, Object>): void {
    this.item = params.item as RecommendItem;
    this.coverWidth = Number(params.coverWidth);
    this.layoutWidth = Number(params.layoutWidth) || 0;
    this.waterfall = params.waterfall === true;
    this.bindCoverArtwork();
    this.onActivate = params.onActivate as (resolveFlight: () => CoverFlight | undefined) => void;
    this.onLongPress = params.onLongPress as (item: RecommendItem) => void;
  }

  aboutToRecycle(): void {
    // 入池时释放列表项的回调，避免池中的内容组件持有已经销毁的入场层。
    this.onActivate = undefined;
    this.onLongPress = undefined;
  }

  /** 转场取矩形用：封面节点稳定 id */
  private coverMorphId(): string {
    return HomeCardMorph.cardCoverId(this.item.id);
  }

  /** 快照只截封面图本身，角标/遮罩仍由播放页 overlay 单独画。 */
  private coverMorphImageId(): string {
    return `home-card-cover-image-${this.item.id}`;
  }

  private durationLabel(): string {
    const seconds = Math.max(0, Math.floor(this.item.duration));
    return `${Math.floor(seconds / 60)}:${(seconds % 60).toString().padStart(2, '0')}`;
  }

  private secondaryColor(): string {
    return this.isDarkMode ? (this.videoCardEdgeLight ? '#D0D4DA' : '#A6ADB7') :
      (this.videoCardEdgeLight ? '#363B43' : '#61666D');
  }

  private materialCoverHeight(): number {
    return this.layoutWidth / recommendCoverRatio(this.item, this.waterfall);
  }

  private materialHeight(): number {
    return this.materialCoverHeight() + this.detailHeight;
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      // 底板不参与内容测量：复用后的旧高度不能撑开卡片、触发瀑布流二次排版。
      Stack({ alignContent: Alignment.TopStart }) {
      if (this.videoCardEdgeLight && this.layoutWidth > 0) {
        NativeCardGlass({ surfaceWidth: this.layoutWidth, surfaceHeight: this.materialHeight(),
          opaqueCoverHeight: this.flyingCard === this.coverMorphId() ? 0 : this.materialCoverHeight(),
          radius: HomeCardMorph.CARD_RADIUS })
          .position({ x: 0, y: 0 })
      }
      }.width('100%').height(0).clip(false).hitTestBehavior(HitTestMode.None)
    Column() {
      Stack({ alignContent: Alignment.Bottom }) {
        if (this.liveMorph) {
          ForEach([this.coverArtwork()], (art: CoverArtwork) => {
            NodeContainer(this.hostFor(art)).width('100%').height('100%')
          }, (art: CoverArtwork) => JSON.stringify(art))
        } else {
          if (homeArtworkRetained(this.artworkMask, 2)) {
            Image(resizeImageUrl(recommendCoverUrl(this.item, this.waterfall), this.artworkWidth)).width('100%').height('100%').objectFit(ImageFit.Cover)
              .autoResize(true)
              .draggable(false)
              .id(this.coverMorphImageId())
          }
          Column().width('100%').height(36)
            .linearGradient({ angle: 180, colors: [['#00000000', 0], ['#99000000', 1]] })
          Row({ space: 8 }) {
            VideoCoverStat({ icon: $r('app.media.ref_play'), count: this.item.playCount })
            Blank()
            Text(this.durationLabel()).fontSize(10).fontColor('#FFFFFF')
          }.width('100%').padding({ left: 6, right: 6, bottom: 6 })
        }
      }
      .width('100%').aspectRatio(recommendCoverRatio(this.item, this.waterfall))
      .clip(true)
      // 封面是转场动画的起点：点击时按这个 id 取窗口矩形，播放页再按实际视频区插值过来。
      // ⚠️ 不用 sharedTransition —— 播放页的目标矩形依赖布局/画幅，页面创建时还是 1x1。
      .id(this.coverMorphId())
      .visibility(this.flyingCard === this.coverMorphId() ? Visibility.Hidden : Visibility.Visible)
      .backgroundColor(this.isDarkMode ? '#242628' : '#E3E5E7')
      Column({ space: 8 }) {
        Text(this.item.title).fontSize(14).lineHeight(20).maxLines(2).height(this.waterfall ? undefined : 40)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .fontColor(this.isDarkMode ? '#F2F4F8' : '#18191C').width('100%')
        Row({ space: 4 }) {
          Image($r('app.media.ref_up')).width(14).height(14).fillColor(this.secondaryColor())
          Text(this.item.ownerName).fontSize(11).fontColor(this.secondaryColor()).maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
          VideoCardMoreButton({ title: this.item.title,
            videoId: this.item.pgcSeasonId > 0 ? '' : this.item.id,
            ownerMid: this.item.ownerMid, ownerName: this.item.ownerName })
        // No uploader/menu still reserves the normal 24vp metadata row.
        }.width('100%').constraintSize({ minHeight: 24 })
      }.width('100%').padding(8).alignItems(HorizontalAlign.Start)
      .onSizeChange((_old: SizeOptions, size: SizeOptions) => {
        const height = Number(size.height);
        if (height > 0 && Math.abs(height - this.detailHeight) > 0.5) this.detailHeight = height;
      })
    }
    .width('100%').height(LayoutPolicy.fixAtIdealSize)
    }.width('100%').height(LayoutPolicy.fixAtIdealSize).borderRadius(HomeCardMorph.CARD_RADIUS).clip(true)
    .backgroundColor(this.videoCardEdgeLight ? Color.Transparent : ordinaryCardColor(this.isDarkMode))
    .clickEffect({ level: 0, scale: 0.9 })
    .onClick(() => {
      const id = this.item.id;
      this.onActivate?.(() => this.liveHost?.flight(id));
    })
    .gesture(LongPressGesture({ repeat: false }).onAction(() => {
      if (this.onLongPress) this.onLongPress(this.item);
    }))
  }

}

@Component
struct VideoCoverStat {
  @Prop icon: Resource = $r('app.media.ref_play');
  @Prop count: number = 0;

  build() {
    Row({ space: 3 }) {
      Image(this.icon).width(14).height(14).fillColor('#FFFFFF')
      Text(fmtCount(this.count)).fontSize(10).fontColor('#FFFFFF')
    }
  }
}
