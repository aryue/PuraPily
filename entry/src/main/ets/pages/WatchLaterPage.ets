import { BilibiliHistoryApi } from '../api/BilibiliHistoryApi';
import { HeaderBackButton } from '../components/HeaderBackButton';
import { PageHeader } from '../components/PageHeader';
import { PageWallpaper } from '../components/PageWallpaper';
import { VideoListItem } from '../components/VideoListItem';
import { GenericDataSource } from '../model/GenericDataSource';
import { WatchHistoryItem } from '../model/WatchHistoryItem';
import { AppNavigation } from '../services/AppNavigation';
import { pageBackgroundColor, primaryTextColor, secondaryTextColor } from '../utils/SurfaceColors';

@Component
export struct WatchLaterPage {
  @StorageProp('biliCookie') @Watch('reload') cookie: string = '';
  @StorageProp('isDarkMode') dark: boolean = true;
  @StorageProp('customThemeColor') accent: string = '#007DFF';
  @StorageProp('pageWallpaperEnabled') wallpaper: boolean = false;
  @StorageProp('statusBarHeight') topInset: number = 0;
  @StorageProp('navIndicatorHeight') bottomInset: number = 0;
  @State private state: string = 'loading';
  private items: GenericDataSource<WatchHistoryItem> = new GenericDataSource<WatchHistoryItem>();
  private revision: number = 0;

  aboutToAppear(): void { this.reload(); }
  aboutToDisappear(): void { this.revision++; }

  private async reload(): Promise<void> {
    const revision = ++this.revision;
    this.items.reloadItems([]);
    if (!this.cookie.includes('SESSDATA=')) {
      this.state = 'guest';
      return;
    }
    this.state = 'loading';
    try {
      const items = await BilibiliHistoryApi.getInstance().getWatchLater(this.cookie);
      if (this.revision !== revision) return;
      this.items.reloadItems(items);
      this.state = items.length ? 'ready' : 'empty';
    } catch (_) {
      if (this.revision === revision) this.state = 'error';
    }
  }

  private open(item: WatchHistoryItem): void {
    AppNavigation.pushUrl({ url: 'pages/VideoPlayerPage', params: {
      bvid: item.bvid, aid: item.aid, cid: item.cid, epId: item.epId, seasonId: item.seasonId,
      title: item.title, coverUrl: item.coverUrl, initialProgress: item.playProgress
    } }).catch(() => this.getUIContext().getPromptAction().showToast({ message: '打开视频失败' }));
  }

  build() {
    Stack() {
      PageWallpaper()
      Column() {
        PageHeader({ withTabs: false }) {
          Row({ space: 10 }) {
            HeaderBackButton({ onBack: () => AppNavigation.back() })
            Text('稍后再看').fontSize(18).fontWeight(FontWeight.Medium).fontColor(primaryTextColor(this.dark))
          }.width('100%').padding({ left: 8, top: this.topInset }).height(44 + this.topInset)
        }
        if (this.state === 'ready') {
          List({ space: 8 }) {
            LazyForEach(this.items, (item: WatchHistoryItem) => {
              ListItem() {
                VideoListItem({ title: item.title, cover: item.coverUrl, duration: item.totalDuration,
                  owner: item.ownerName, onActivate: () => this.open(item) })
              }
            }, (item: WatchHistoryItem) => item.bvid || String(item.aid))
          }.layoutWeight(1).width('100%').constraintSize({ maxWidth: 680 }).padding({ left: 12, right: 12 })
        } else {
          Column({ space: 16 }) {
            if (this.state === 'loading') {
              LoadingProgress().width(28).height(28).color(this.accent)
            } else {
              Text(this.state === 'guest' ? '登录后查看稍后再看' :
                this.state === 'empty' ? '还没有稍后再看的视频' : '稍后再看加载失败')
                .fontSize(16).fontColor(secondaryTextColor(this.dark))
              if (this.state === 'guest') {
                Button('去登录').type(ButtonType.Capsule).backgroundColor('#FB7299').fontColor(Color.White)
                  .onClick(() => AppNavigation.pushUrl({ url: 'pages/QrCodeLoginPage' }))
              } else if (this.state === 'error') {
                Button('重试').type(ButtonType.Capsule).backgroundColor('#FB7299').fontColor(Color.White)
                  .onClick(() => this.reload())
              }
            }
          }.layoutWeight(1).justifyContent(FlexAlign.Center)
        }
      }.width('100%').height('100%').padding({ bottom: this.bottomInset })
        .backgroundColor(this.wallpaper ? Color.Transparent : pageBackgroundColor(this.dark))
    }.width('100%').height('100%').expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }
}
