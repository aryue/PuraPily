import { followedCollectionTarget, followedShowTarget, FollowPlaybackTarget } from '../services/FollowPlayback';
import { VideoListItem } from './VideoListItem';
import { FavFolderItem, getFollowedCollections } from '../api/FavoritesApi';
import { DynamicFollowShow, getDynamicFollowShows } from '../api/DynamicFollowApi';
import { AppNavigation } from '../services/AppNavigation';
import { resizeImageUrl } from '../utils/ImageUrl';

@Component
export struct FavoriteFollowPane {
  @Prop @Watch('resetAccount') cookie: string;
  @Prop @Watch('invalidateOpen') managing: boolean = false;
  @Prop removing: boolean = false;
  @StorageProp('navIndicatorHeight') bottomInset: number = 0;
  @Prop selectedKeys: string[] = [];
  @Prop columns: number = 1;
  @Prop @Watch('load') refreshToken: number = 0;
  onSelect: (key: string) => void = () => {};
  onKeys: (keys: string[]) => void = () => {};
  scroller: Scroller = new Scroller();
  @Prop @Watch('invalidateOpen') active: boolean = false;
  private openGeneration: number = 0;

  private invalidateOpen(): void { this.openGeneration++; }

  private async openTarget(request: Promise<FollowPlaybackTarget>): Promise<void> {
    const token = ++this.openGeneration;
    const cookie = this.cookie;
    try {
      const params = await request;
      if (token !== this.openGeneration || !this.active || this.managing || cookie !== AppStorage.get<string>('biliCookie')) return;
      await AppNavigation.pushUrl({ url: 'pages/VideoPlayerPage', params: params });
    } catch (error) {
      if (token === this.openGeneration && this.active) {
        this.getUIContext().getPromptAction().showToast({ message: (error as Error).message || '播放页面暂不可用' });
      }
    }
  }
  onScrollTopChange: (visible: boolean) => void = () => {};
  @StorageProp('pgcFollowRevision') @Watch('load') revision: number = 0;
  @StorageProp('collectionFavoriteRevision') @Watch('load') collectionRevision: number = 0;
  @StorageProp('statusBarHeight') inset: number = 0;
  @StorageProp('isDarkMode') dark: boolean = false;
  @StorageProp('customThemeColor') accent: string = '#007DFF';
  @State private shows: DynamicFollowShow[] = [];
  @State private collections: FavFolderItem[] = [];
  @State private collectionFailed: boolean = false;
  @State private filter: number = 0;
  @State private loading: boolean = true;
  @State private refreshing: boolean = false;
  @State private failed: boolean = false;
  private generation: number = 0;

  aboutToAppear(): void { this.load(); }
  aboutToDisappear(): void { this.generation++; this.invalidateOpen(); }

  private resetAccount(): void {
    this.shows = [];
    this.collections = [];
    this.filter = 0;
    this.onKeys([]);
    this.load();
  }

  private async load(): Promise<void> {
    // 批量取消追更会逐项发布 revision，收尾仅刷新一次。
    if (this.removing) return;
    const generation = ++this.generation;
    this.loading = true;
    this.failed = false;
    this.collectionFailed = false;
    const collections = getFollowedCollections(this.cookie).then((items: FavFolderItem[]) => {
      if (generation === this.generation) this.collections = items;
    }).catch(() => {
      if (generation === this.generation) this.collectionFailed = true;
    });
    try {
      const shows = await getDynamicFollowShows(this.cookie, true, true);
      if (generation === this.generation) this.shows = shows;
    } catch (_) {
      if (generation === this.generation) this.failed = true;
    } finally {
      await collections;
      if (generation === this.generation) {
        this.loading = false;
        this.refreshing = false;
        this.publishKeys();
      }
    }
  }

  private visibleShows(): DynamicFollowShow[] {
    return this.filter === 0 ? this.shows : this.shows.filter((item: DynamicFollowShow) => item.followType === this.filter);
  }

  private publishKeys(): void {
    const keys = this.visibleShows().map(show => `show:${show.season_id}`);
    if (this.filter === 0 || this.filter === 3) {
      for (const item of this.collections) keys.push(`collection:${item.id}`);
    }
    this.onKeys(keys);
  }

  @Builder
  private ShowRow(show: DynamicFollowShow) {
    VideoListItem({
      title: show.title, cover: resizeImageUrl(show.horizontal_cover_16_9 || show.new_ep?.cover || show.cover, 640),
      tag: show.season_type_name || '', updateText: show.new_ep?.index_show || '', detailText: show.progress || '',
      managed: true, selectable: this.managing, selected: this.selectedKeys.includes(`show:${show.season_id}`),
      primaryActionText: this.managing ? '选择作品' : '播放作品',
      onHold: () => { if (!this.managing) this.onSelect(`show:${show.season_id}`); },
      onActivate: () => {
        if (this.managing) this.onSelect(`show:${show.season_id}`);
        else this.openTarget(followedShowTarget(show, this.cookie));
      }
    })
  }

  build() {
    Column() {
      Row({ space: 8 }) {
        ForEach(['全部', '追番', '追剧', '合集'], (label: string, index: number) => {
          Button(label).fontSize(14).height(32)
            .backgroundColor(this.filter === index ? this.accent : Color.Transparent)
            .fontColor(this.filter === index || this.dark ? Color.White : Color.Black)
            .enabled(!this.managing).onClick(() => {
              this.filter = index;
              this.publishKeys();
              this.scroller.scrollEdge(Edge.Top);
            })
        })
      }.width('100%').padding({ left: 12 }).height(48)
      Refresh({ refreshing: $$this.refreshing }) {
        List({ scroller: this.scroller }) {
          if ((this.filter !== 3 && this.failed) || ((this.filter === 0 || this.filter === 3) && this.collectionFailed)) {
            ListItem() { Button('加载追更失败，点击重试').onClick(() => this.load()) }
          } else if (this.visibleShows().length === 0 && ((this.filter === 1 || this.filter === 2) || this.collections.length === 0)) {
            ListItem() {
              Text(this.loading ? '正在加载追更…' : ['还没有追更的作品', '还没有追番', '还没有追剧', '还没有追更的合集'][this.filter])
                .fontColor(this.dark ? '#BBBBBB' : '#555555').width('100%').height(100).textAlign(TextAlign.Center)
            }
          }
          ForEach(this.visibleShows(), (show: DynamicFollowShow) => {
            ListItem() { this.ShowRow(show) }
          }, (show: DynamicFollowShow) => JSON.stringify(show))
          if (this.filter === 0 || this.filter === 3) {
            ForEach(this.collections, (item: FavFolderItem) => {
              ListItem() {
                VideoListItem({
                  title: item.title, cover: resizeImageUrl(item.cover || '', 640), tag: '合集',
                  detailText: `${item.media_count} 个视频`, managed: true, selectable: this.managing,
                  selected: this.selectedKeys.includes(`collection:${item.id}`),
                  primaryActionText: this.managing ? '选择合集' : '播放合集',
                  onHold: () => { if (!this.managing) this.onSelect(`collection:${item.id}`); },
                  onActivate: () => {
                    if (this.managing) this.onSelect(`collection:${item.id}`);
                    else this.openTarget(followedCollectionTarget(item, this.cookie));
                  }
                })
              }
            }, (item: FavFolderItem) => JSON.stringify(item))
          }
        }.lanes(this.columns, 20).width('100%').height('100%').padding({ left: 12, right: 12 })
          .contentEndOffset(this.bottomInset + 72)
          .onDidScroll(() => { this.onScrollTopChange(Math.abs(this.scroller.currentOffset()?.yOffset ?? 0) > 300); })
      }.layoutWeight(1).pullToRefresh(!this.managing).onRefreshing(() => this.load())
    }.width('100%').height('100%').padding({ top: this.inset + 48 })
  }
}
