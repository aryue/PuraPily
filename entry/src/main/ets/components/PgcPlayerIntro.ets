import type { PgcEpisode, PgcSeasonInfo } from '../api/BilibiliApi';
import { SeasonFollowButton } from './SeasonFollowButton';
import { pgcWatchingNow } from '../api/PgcApi';
import { videoListCount } from './VideoListItem';
import { ReferenceIntroStat } from './PlayerEngagementControls';

function seasonTypeName(type: number): string {
  const types: string[] = ['', '番剧', '电影', '纪录片', '国创', '电视剧', '其他', '综艺'];
  return types[type] || '';
}

@Component
export struct PgcPlayerIntro {
  @StorageProp('pgcFollowRevision') private followRevision: number = 0;
  @Prop season: PgcSeasonInfo | null = null;
  @Prop @Watch('loadWatching') cid: number = 0;
  @Prop badge: string = '';
  @Prop dark: boolean = false;
  onDetails: () => void = () => {};
  @State private watching: string = '';
  private watchRequest: number = 0;

  aboutToAppear(): void { this.loadWatching(); }
  aboutToDisappear(): void { this.watchRequest++; }

  private async loadWatching(): Promise<void> {
    const request = ++this.watchRequest;
    this.watching = '';
    const episode = this.season?.episodes.find((ep: PgcEpisode) => ep.cid === this.cid);
    const watching = await pgcWatchingNow(episode?.aid || 0, this.cid);
    if (request === this.watchRequest) this.watching = watching;
  }

  build() {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        if (seasonTypeName(this.season?.type || 0)) {
          Text(seasonTypeName(this.season?.type || 0)).fontSize(11).fontColor('#D34E7E')
            .padding({ left: 6, right: 6, top: 3, bottom: 3 }).borderRadius(6)
            .backgroundColor(this.dark ? '#30232A' : '#FCEAF1')
        }
        Row({ space: 4 }) {
          Text(this.season?.title || '').fontSize(17).fontWeight(FontWeight.Bold)
            .fontColor(this.dark ? '#E7E9EB' : '#18191C').maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis }).flexShrink(1)
          if (this.badge) {
            Text(this.badge).fontSize(10).fontColor('#D34E7E').maxLines(1)
              .padding({ left: 4, right: 4 }).borderRadius(3).backgroundColor(this.dark ? '#30232A' : '#FCEAF1')
          }
        }.layoutWeight(1).onClick(this.onDetails)
        SeasonFollowButton({ seasonId: this.season?.seasonId || 0, type: this.season?.type || 0, dark: this.dark, revision: this.followRevision })
      }.width('100%')
      Row({ space: 6 }) {
        Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center }) {
          ReferenceIntroStat({ icon: $r('app.media.ref_play'), value: videoListCount(this.season?.stat.view || 0) })
            .margin({ right: 8 })
          if (this.season?.stat.followText) {
            Text(this.season.stat.followText).fontSize(11).fontColor('#858990').margin({ right: 8 })
          }
          if (this.watching) {
            Text(this.watching + '人在看').fontSize(11).fontColor('#858990').margin({ right: 8 })
          }
          if (this.season?.score) {
            Text(this.season.score.toFixed(1) + '分').fontSize(12).fontWeight(FontWeight.Bold).fontColor('#E48035')
          }
        }.layoutWeight(1)
        Row({ space: 3 }) {
          Text('详情').fontSize(12).fontColor('#858990')
          Image($r('app.media.ref_chevron_right')).width(14).height(14).fillColor('#858990')
        }.height(32).id('pgc-open-details').onClick(this.onDetails)
      }.width('100%')
    }.width('100%').padding({ top: 16, bottom: 10 })
  }
}

@Component
export struct PgcPlayerDetails {
  @Prop season: PgcSeasonInfo | null = null;
  @Prop episodeId: number = 0;
  @Prop badge: string = '';
  @Prop dark: boolean = false;
  @State private compact: boolean = false;
  onClose: () => void = () => {};
  onSelectText: (value: string) => void = () => {};

  private releaseInfo(): string {
    const update = this.season?.updateText || '';
    if (!this.season?.pubdate || /\d{4}年/.test(update)) return update;
    const date = new Date(this.season.pubdate * 1000);
    const published = `${date.getUTCFullYear()}年${date.getUTCMonth() + 1}月${date.getUTCDate()}日上线`;
    return update ? published + '\n' + update : published;
  }

  @Builder
  rating() {
    if (this.season?.score) {
      Column({ space: 2 }) {
        Text(this.season.score.toFixed(1)).fontSize(21).fontWeight(FontWeight.Bold).fontColor('#E48035')
        Rating({ rating: this.season.score / 2, indicator: true }).stars(5).stepSize(0.1).width(54).height(12)
        if (this.season.ratingCount) {
          Text(this.season.ratingCount + '人评分').fontSize(10).fontColor('#858990')
        }
      }.alignItems(HorizontalAlign.Start)
    }
  }

  @Builder
  section(heading: string, value: string) {
    if (value) {
      Column({ space: 8 }) {
        Text(heading).fontSize(16).fontWeight(FontWeight.Bold).fontColor(this.dark ? '#E7E9EB' : '#18191C')
        Text(value).fontSize(14).lineHeight(22).fontColor(this.dark ? '#B5B8BD' : '#555960')
          .gesture(LongPressGesture().onAction(() => this.onSelectText(value)))
      }.width('100%').alignItems(HorizontalAlign.Start)
    }
  }

  build() {
    Column() {
      Row() {
        Column({ space: 5 }) {
          Text('详情').fontSize(15).fontWeight(FontWeight.Bold).fontColor('#D34E7E')
          Row().width(20).height(3).borderRadius(2).backgroundColor('#D34E7E')
        }
        Blank()
        Button({ type: ButtonType.Circle }) {
          Image($r('app.media.ref_close')).width(19).height(19).fillColor('#858990')
        }.width(36).height(36).backgroundColor(Color.Transparent).id('pgc-close-details')
          .accessibilityText('关闭详情').onClick(this.onClose)
      }.width('100%').height(44).padding({ left: 16, right: 6 })
      Divider().color(this.dark ? '#303234' : '#E3E5E7')
      Scroll() {
        Column({ space: 18 }) {
          Row({ space: 12 }) {
            if (this.season?.cover) {
              Stack({ alignContent: Alignment.TopEnd }) {
                Image(this.season.cover).width('100%').height('100%').objectFit(ImageFit.Cover)
                if (this.badge) {
                  Text(this.badge).fontSize(10).fontColor(Color.White).backgroundColor('#D34E7E')
                    .padding({ left: 4, right: 4 }).borderRadius(3).margin(3)
                }
              }.width('22%').constraintSize({ maxWidth: 96 }).aspectRatio(0.75).borderRadius(5).clip(true)
            }
            Column({ space: 5 }) {
              Text(this.season?.title || '').fontSize(17).fontWeight(FontWeight.Bold)
                .fontColor(this.dark ? '#E7E9EB' : '#18191C')
              Text([seasonTypeName(this.season?.type || 0), this.season?.area || ''].filter((v: string) => !!v).join('  |  '))
                .fontSize(12).fontColor('#858990')
              if (this.releaseInfo()) { Text(this.releaseInfo()).fontSize(12).fontColor('#858990') }
              if (this.season?.episodes?.length === 1 && this.season.episodes[0].duration) {
                Text(Math.round((this.season.episodes[0].duration || 0) / 60000) + '分钟').fontSize(12).fontColor('#858990')
              }
              if (this.compact) { this.rating() }
            }.layoutWeight(1).alignItems(HorizontalAlign.Start)
            if (!this.compact && this.season?.score) {
              Divider().vertical(true).height(48).color(this.dark ? '#404245' : '#E3E5E7')
              this.rating()
            }
          }.width('100%')
          if (this.season?.styles.length) {
            Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center }) {
              Text('风格').fontSize(13).fontColor('#858990').margin({ right: 10, bottom: 5 })
              ForEach(this.season.styles, (style: string) => {
                Text(style).fontSize(12).fontColor(this.dark ? '#E7E9EB' : '#44474C')
                  .padding({ left: 10, right: 10, top: 4, bottom: 4 }).borderRadius(14)
                  .backgroundColor(this.dark ? '#303234' : '#F1F2F3').margin({ right: 6, bottom: 5 })
              }, (style: string) => style)
            }.width('100%')
          }
          this.section('演职人员', this.season?.actors || '')
          this.section('制作信息', this.season?.staff || '')
          this.section('剧情简介', this.season?.desc || '')
          if (this.episodeId > 0) { Text('ep' + this.episodeId).fontSize(11).fontColor('#858990') }
        }.width('100%').alignItems(HorizontalAlign.Start).padding({ top: 14, left: 12, right: 12, bottom: 24 })
      }.width('100%').layoutWeight(1).scrollBar(BarState.Off).align(Alignment.TopStart)
    }.width('100%').height('100%').backgroundColor(this.dark ? '#17181A' : '#FFFFFF')
      .id('pgc-player-details').onAreaChange((_old: Area, area: Area) => { this.compact = Number(area.width) < 300; })
  }
}
