import { VideoPageItem } from '../api/BilibiliApi';
import { GenericDataSource } from '../model/GenericDataSource';
import { videoListDuration } from './VideoListItem';

@Component
struct EpisodePlayingBars {
  @Prop @Watch('updatePulse') playing: boolean = true;
  @State private pulse: boolean = false;
  private inViewport: boolean = false;

  private updatePulse(): void {
    this.pulse = this.playing && this.inViewport;
  }

  @Builder
  bar(rest: number, peak: number, duration: number, delay: number) {
    Column().width(2).height(14).borderRadius(1).backgroundColor('#D34E7E')
      .scale({ x: 1, y: this.pulse ? peak : rest })
      .animation({ expectedFrameRateRange: { min: 60, max: 120, expected: 120 },
        duration: this.pulse ? duration : 0, delay: this.pulse ? delay : 0,
        curve: Curve.EaseInOut, iterations: this.pulse ? -1 : 1, playMode: PlayMode.Alternate })
  }

  build() {
    Row({ space: 2 }) {
      this.bar(0.4, 1, 340, 0)
      this.bar(1, 0.3, 460, 100)
      this.bar(0.5, 0.95, 390, 210)
    }.width(10).height(16).hitTestBehavior(HitTestMode.None)
      .onAppear(() => { this.inViewport = true; this.updatePulse(); })
      .onVisibleAreaChange([0], (visible: boolean) => { this.inViewport = visible; this.updatePulse(); })
      .onDisAppear(() => { this.inViewport = false; this.updatePulse(); })
  }
}

/** 分P/番剧选集，与 ugc_season 合集独立。选中变化不重新装载条目。 */
@Component
export struct ReferenceEpisodeStrip {
  @Prop @Watch('syncPages') pages: VideoPageItem[] = [];
  @Prop @Watch('followSelection') selectedIndex: number = 0;
  @Prop playing: boolean = true;
  @Prop isDarkMode: boolean = true;
  @Prop posters: boolean = false;
  onSelect: (index: number) => void = () => {};
  onShowAll: () => void = () => {};
  private items: GenericDataSource<VideoPageItem> = new GenericDataSource<VideoPageItem>();
  private scroller: ListScroller = new ListScroller();
  @State availableWidth: number = 360;
  /** 首次布局完成前 initialIndex 已经定位过，别再补一次滚动（否则会多跳一格） */
  private laidOut: boolean = false;

  aboutToAppear(): void {
    this.syncPages();
  }

  private syncPages(): void {
    const old = this.items.getRawItems();
    if (old.length === this.pages.length && old.every((item: VideoPageItem, i: number) =>
      item.cid === this.pages[i].cid && item.page === this.pages[i].page && item.part === this.pages[i].part &&
      item.cover === this.pages[i].cover && item.badge === this.pages[i].badge && item.duration === this.pages[i].duration)) return;
    this.items.reloadItems(this.pages.slice());
    // 换了一条视频（或分集数组整体刷新）时列表停在旧偏移，重新对齐到当前集
    if (this.laidOut) this.scrollToSelected(false);
  }

  /** 选中项变化（自动连播 / 选集面板跳转）后让列表跟上，否则选中项会停在屏幕外 */
  private followSelection(): void {
    this.scrollToSelected(true);
  }

  private scrollToSelected(smooth: boolean): void {
    // 首帧布局尚未完成时 scrollToIndex 会被忽略；延后一帧，读到的是最新选中项
    setTimeout(() => {
      const index = this.selectedIndex;
      if (index < 0) return;
      try {
        // AUTO：已完整可见就不动（点选可见项时列表保持原位），只把跑出屏外的选中项拉回来
        this.scroller.scrollToIndex(index, smooth, ScrollAlign.AUTO);
      } catch (_e) {
        // 列表还没挂上（首次布局中/组件已销毁）时忽略
      }
    }, 0);
  }

  private itemWidth(): number {
    return Math.max(104, (this.availableWidth - 28 - 24) / 3);
  }

  build() {
    Column() {
      if (this.posters) {
        Row() {
          Text('选集').fontSize(16).fontWeight(FontWeight.Bold).fontColor(this.isDarkMode ? '#E7E9EB' : '#18191C')
          Blank()
          Text(this.pages.length + '集').fontSize(12).fontColor('#757A81')
          Image($r('app.media.ref_chevron_right')).width(16).height(16).fillColor('#757A81')
        }.width('100%').height(38).id('reference-intro-episodes').accessibilityText('全部选集')
          .onClick(() => { this.onShowAll(); })
      }
      Row({ space: 8 }) {
        this.episodeList()
        if (!this.posters) {
          Button({ type: ButtonType.Normal }) {
            Image($r('app.media.ref_chevron_right')).width(20).height(20).fillColor('#757A81')
          }.width(28).height(56).padding(0).backgroundColor(Color.Transparent)
            .id('reference-intro-episodes').accessibilityText('全部选集')
            .onClick(() => { this.onShowAll(); })
        }
      }.width('100%').height(this.posters ? 100 : 56)
    }.width('100%')
      .onAreaChange((_old: Area, area: Area) => { this.availableWidth = Number(area.width); this.laidOut = true; })
  }

  @Builder
  episodeList() {
    List({ space: 8, scroller: this.scroller, initialIndex: Math.max(0, this.selectedIndex - 1) }) {
      LazyForEach(this.items, (page: VideoPageItem, index: number) => {
        ListItem() {
          Column() {
            if (this.posters) {
              Stack({ alignContent: Alignment.BottomEnd }) {
                if (page.cover) {
                  Image(page.cover).width('100%').height('100%').objectFit(ImageFit.Cover)
                }
                if (page.badge) {
                  Text(page.badge).fontSize(10).fontColor(Color.White).backgroundColor('#D34E7E')
                    .padding({ left: 4, right: 4 }).position({ top: 2, right: 2 }).borderRadius(3)
                }
                if (page.duration > 0) {
                  Text(videoListDuration(page.duration)).fontSize(10).fontColor(Color.White)
                    .padding({ left: 4, right: 4 }).backgroundColor('#99000000').borderRadius(3).margin(3)
                }
              }.width('100%').height(72).borderRadius(5).clip(true)
                .backgroundColor(this.isDarkMode ? '#2D3034' : '#ECEEF0')
            }
            Row({ space: 8 }) {
              if (index === this.selectedIndex) {
                Row() {
                  EpisodePlayingBars({ playing: this.playing })
                }.height(16).id(`reference-episode-playing-${index}`)
              }
              Text(page.part || `P${page.page}`).fontSize(14)
                .fontColor(index === this.selectedIndex ? '#D34E7E' : (this.isDarkMode ? '#E7E9EB' : '#18191C'))
                .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
            }.width('100%').height(this.posters ? 28 : 56)
              .padding({ left: this.posters ? 0 : 12, right: this.posters ? 0 : 12 })
          }.width(this.posters ? 128 : this.itemWidth()).borderRadius(this.posters ? 0 : 8)
            .backgroundColor(this.posters ? Color.Transparent : (this.isDarkMode ? '#202224' : '#F1F2F3'))
            .id(`reference-episode-${index}`)
            .accessibilityText(`${page.part || `P${page.page}`}${index === this.selectedIndex ? '，正在播放' : ''}`)
            .onClick(() => { this.onSelect(index); })
        }
      }, (page: VideoPageItem) => `${page.cid}:${page.page}`)
    }.listDirection(Axis.Horizontal).layoutWeight(1).height(this.posters ? 100 : 56).scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring).cachedCount(3).id('reference-intro-episode-strip')
  }
}
