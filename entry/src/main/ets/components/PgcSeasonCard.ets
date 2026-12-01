import { PgcSeason } from '../api/PgcApi';
import { homeArtworkRetained } from '../utils/HomeArtwork';
import { cardItemBg, cardItemBorder } from '../utils/CardStyle';
import { CHANNEL_CARD_RADIUS } from './ChannelCardSurface';
import { CoverArtwork, CoverFlight, CoverHomeHost } from './HomeCoverNode';
import { HomeChannelCover } from './HomeChannelCover';
import { PgcCoverBadges } from './PgcCoverBadges';
import { NativeCardGlass } from './NativeCardGlass';

@Reusable
@Component
export struct PgcSeasonCard {
  @Prop item: PgcSeason;
  @Prop posterUrl: string = '';
  @Prop channelIndex: number = 4;
  @Prop coverElementId: string = '';
  onActivate?: (item: PgcSeason, flight?: CoverFlight) => void;
  @StorageProp('videoCardEdgeLight') videoCardEdgeLight: boolean = false;
  @StorageProp('isDarkMode') isDarkMode: boolean = false;
  @StorageProp('customThemeColor') customThemeColor: string = '#007DFF';
  @StorageProp('cardListBorderRadius') cardListBorderRadius: number = 12;
  @StorageProp('cardTransparentStyle') cardTransparentStyle: boolean = false;
  @StorageProp('cardBgOpacity') cardBgOpacity: number = 30;
  @StorageProp('cardBorderWidth') cardBorderWidth: number = 1;
  @StorageProp('cardBorderOpacity') cardBorderOpacity: number = 15;
  @StorageProp('cardBorderFollowTheme') cardBorderFollowTheme: boolean = true;
  @StorageProp('pageWallpaperEnabled') pageWallpaperEnabled: boolean = false;
  @StorageProp('homeArtworkMask') @Watch('syncCoverArtwork') artworkMask: number = 63;
  @StorageProp('homeMorphFlyingCard') flyingCard: string = '';
  @StorageProp('homeCardMorph') liveMorph: boolean = false;

  @State private surfaceWidth: number = 0;
  @State private surfaceHeight: number = 0;
  private liveHost?: CoverHomeHost;

  aboutToReuse(params: Record<string, Object>): void {
    this.item = params.item as PgcSeason;
    this.posterUrl = params.posterUrl as string;
    this.channelIndex = Number(params.channelIndex);
    this.coverElementId = params.coverElementId as string;
    this.onActivate = params.onActivate as (item: PgcSeason, flight?: CoverFlight) => void;
  }

  aboutToRecycle(): void {
    this.onActivate = undefined;
  }

  private posterArtwork(): CoverArtwork {
    return { id: this.coverElementId, url: this.posterUrl, count: -1, duration: '' };
  }

  private hostFor(art: CoverArtwork): CoverHomeHost {
    const retained = homeArtworkRetained(AppStorage.get<number>('homeArtworkMask') ?? 63, this.channelIndex);
    const host = new CoverHomeHost(art, retained);
    this.liveHost = host;
    return host;
  }

  private syncCoverArtwork(): void {
    this.liveHost?.setArtworkRetained(homeArtworkRetained(this.artworkMask, this.channelIndex));
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      if (this.videoCardEdgeLight) {
        NativeCardGlass({ surfaceWidth: this.surfaceWidth, surfaceHeight: this.surfaceHeight, radius: CHANNEL_CARD_RADIUS })
          .position({ x: 0, y: 0 })
      }
      Column() {
        // ---- 封面区 ----
        Stack({ alignContent: Alignment.BottomStart }) {
          if (this.liveMorph) {
            ForEach([this.posterArtwork()], (art: CoverArtwork) => {
              NodeContainer(this.hostFor(art)).width('100%').aspectRatio(2 / 3)
            }, (art: CoverArtwork) => art.id + art.url)
          } else {
            HomeChannelCover({ source: this.posterUrl, channel: this.channelIndex, aspect: 2 / 3,
              placeholder: this.isDarkMode ? '#333333' : '#E8E8E8' })
          }

          PgcCoverBadges(this.item.badge, this.item.indexShow, this.item.score)
        }
        .width('100%').aspectRatio(2 / 3)
        .id(this.coverElementId)
        .visibility(this.flyingCard === this.coverElementId ? Visibility.Hidden : Visibility.Visible)
        .renderGroup(this.videoCardEdgeLight && this.flyingCard !== this.coverElementId)
        .borderRadius(CHANNEL_CARD_RADIUS)
        .clip(true)
        .backgroundColor(this.isDarkMode ? '#333333' : '#F0F0F0')

        // ---- 标题（居中） ----
        Text(this.item.title)
          .fontSize(14)
          .fontColor(this.isDarkMode ? Color.White : Color.Black)
          .maxLines(1)
          .height(20)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .textAlign(TextAlign.Center)
          .margin({ top: 8, left: 2, right: 2 })
          .width('100%')

        // ---- 简介（评分已移入封面内；文字居中） ----
        Text(this.item.subTitle || this.item.indexShow)
          .fontSize(12)
          .fontColor(this.isDarkMode ? '#AAAAAA' : '#666666')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .textAlign(TextAlign.Center)
          .width('100%').margin({ top: 4, left: 2, right: 2 })
      }.width('100%').padding(8).height(LayoutPolicy.fixAtIdealSize)
        .onSizeChange((_old: SizeOptions, size: SizeOptions) => {
          const w = Number(size.width);
          const h = Number(size.height);
          if (w > 0 && Math.abs(w - this.surfaceWidth) > 0.5) this.surfaceWidth = w;
          if (h > 0 && Math.abs(h - this.surfaceHeight) > 0.5) this.surfaceHeight = h;
        })
    }.width('100%').height(LayoutPolicy.fixAtIdealSize)
    // ⚠️ 背景跟随卡片样式（透明样式 → 主题色+透明度；实心 → 深/浅灰）
    .backgroundColor(this.videoCardEdgeLight ? Color.Transparent :
      cardItemBg(this.isDarkMode, this.cardTransparentStyle, this.cardBgOpacity, this.pageWallpaperEnabled))
    .borderRadius(this.cardListBorderRadius)
    // ⚠️ 边框跟随卡片样式（宽度/透明度/跟随主题色）
    .border({ width: this.videoCardEdgeLight ? 0 : this.cardBorderWidth,
      color: cardItemBorder(this.isDarkMode, this.cardTransparentStyle, this.cardBorderOpacity,
        this.cardBorderFollowTheme, this.customThemeColor) })
    .clip(true)
    .shadow({ radius: 4, color: '#10000000', offsetY: 2 })
    .clickEffect({ level: 0, scale: 0.9 })
    .onClick(() => this.onActivate?.(this.item, this.liveHost?.flight(this.coverElementId)))
  }
}
