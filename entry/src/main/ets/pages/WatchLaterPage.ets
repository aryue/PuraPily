import { BilibiliHistoryApi } from '../api/BilibiliHistoryApi';
import { HeaderGlassControl } from '../components/HeaderGlassControl';
import { SelectionDock, SwipeDelete } from '../components/SelectionDock';
import { removeWatchEntries } from '../services/WatchListRemoval';
import { HeaderBackButton } from '../components/HeaderBackButton';
import { PageHeader } from '../components/PageHeader';
import { PageWallpaper } from '../components/PageWallpaper';
import { VideoListItem } from '../components/VideoListItem';
import { GenericDataSource } from '../model/GenericDataSource';
import { WatchHistoryItem } from '../model/WatchHistoryItem';
import { AppNavigation, NavPageHost } from '../services/AppNavigation';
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

  navHost: NavPageHost | null = null;
  private scroller: ListScroller = new ListScroller();
  @State private editing: boolean = false;
  @State private selected: Set<string> = new Set<string>();
  @State private busy: boolean = false;

  aboutToAppear(): void {
    this.navHost?.attach(() => {}, () => {}, () => this.consumeBack());
    this.reload();
  }

  aboutToDisappear(): void {
    this.navHost?.detach();
    this.revision++;
  }

  private async reload(): Promise<void> {
    const revision = ++this.revision;
    this.busy = false;
    this.finishEdit();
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

  private consumeBack(): boolean {
    if (!this.editing || this.busy) return false;
    this.finishEdit();
    return true;
  }

  private finishEdit(): void {
    this.editing = false;
    this.selected = new Set<string>();
  }

  private enterEdit(): void {
    if (this.busy || this.editing) return;
    try { this.scroller.closeAllSwipeActions(); } catch (_) {}
    this.editing = true;
  }

  private toggle(item: WatchHistoryItem): void {
    if (this.busy || item.aid <= 0) return;
    this.enterEdit();
    const key = String(item.aid);
    const next = new Set<string>(this.selected);
    if (next.has(key)) next.delete(key);
    else next.add(key);
    this.selected = next;
  }

  private selectableKeys(): Set<string> {
    return new Set<string>(this.items.getRawItems().filter(item => item.aid > 0).map(item => String(item.aid)));
  }

  private allSelected(): boolean {
    return this.selected.size > 0 && this.selected.size === this.selectableKeys().size;
  }

  private selectAll(): void {
    if (!this.editing || this.busy) return;
    this.selected = this.allSelected() ? new Set<string>() : this.selectableKeys();
  }

  private async confirmRemove(rows: WatchHistoryItem[]): Promise<void> {
    if (!rows.length || this.busy || this.state !== 'ready') return;
    const revision = this.revision;
    const cookie = this.cookie;
    const current = (): boolean => revision === this.revision && cookie === this.cookie &&
      cookie === AppStorage.get<string>('biliCookie');
    this.busy = true;
    try { this.scroller.closeAllSwipeActions(); } catch (_) {}
    try {
      const removed = await removeWatchEntries(this.getUIContext(), rows, false, current,
        (key: string) => BilibiliHistoryApi.getInstance().removeWatchLater(Number(key), cookie));
      if (!current() || !removed.size) return;
      const remaining = this.items.getRawItems().filter(item => !removed.has(String(item.aid)));
      this.items.reloadItems(remaining);
      if (!remaining.length) this.state = 'empty';
      if (this.editing) {
        this.selected = new Set<string>(Array.from(this.selected).filter(key => !removed.has(key)));
        if (!this.selected.size) this.finishEdit();
      }
    } finally {
      if (revision === this.revision) this.busy = false;
    }
  }

  private open(item: WatchHistoryItem): void {
    if (this.busy) return;
    if (this.editing) { this.toggle(item); return; }
    AppNavigation.pushUrl({ url: 'pages/VideoPlayerPage', params: {
      bvid: item.bvid, aid: item.aid, cid: item.cid, epId: item.epId, seasonId: item.seasonId,
      title: item.title, coverUrl: item.coverUrl, initialProgress: item.playProgress
    } }).catch(() => this.getUIContext().getPromptAction().showToast({ message: '打开视频失败' }));
  }

  @Builder
  swipeDelete(item: WatchHistoryItem) {
    SwipeDelete({ label: '移除', onConfirm: () => { if (!this.editing) this.confirmRemove([item]); } })
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      PageWallpaper()
      Column() {
        PageHeader({ withTabs: false }) {
          Row({ space: 10 }) {
            HeaderBackButton({ onBack: () => { if (!this.consumeBack()) AppNavigation.back(); } })
            Text(this.editing ? '已选择 ' + this.selected.size + ' 项' : '稍后再看')
              .fontSize(18).fontWeight(FontWeight.Medium).fontColor(primaryTextColor(this.dark))
              .layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            if (this.state === 'ready') {
              HeaderGlassControl({ label: this.editing ? '完成' : '管理', controlWidth: 60, controlId: 'later-manage',
                actionEnabled: !this.busy, onActivate: () => { if (this.editing) this.finishEdit(); else this.enterEdit(); } }) {
                Text(this.editing ? '完成' : '管理').fontSize(14).maxFontScale(1.35)
                  .fontColor(this.editing ? (this.dark ? '#FF94B3' : '#C03664') : primaryTextColor(this.dark))
                  .hitTestBehavior(HitTestMode.None)
              }
            }
          }.width('100%').padding({ left: 12, right: 12, top: this.topInset }).height(56 + this.topInset)
        }
        if (this.state === 'ready') {
          List({ scroller: this.scroller }) {
            LazyForEach(this.items, (item: WatchHistoryItem) => {
              ListItem() {
                VideoListItem({ title: item.title, cover: item.coverUrl, duration: item.totalDuration,
                  owner: item.ownerName, managed: true, selectable: this.editing, selected: this.selected.has(String(item.aid)),
                  progress: item.totalDuration > 0 && item.playProgress > 0 ? item.playProgress / item.totalDuration * 100 : -1,
                  onActivate: () => this.open(item), onHold: () => { if (!this.editing) this.toggle(item); } })
              }.swipeAction({ end: this.editing || this.busy || item.aid <= 0 ? undefined : () => { this.swipeDelete(item); } })
            }, (item: WatchHistoryItem) => item.bvid || String(item.aid))
          }.id('later-list').layoutWeight(1).width('100%').constraintSize({ maxWidth: 680 })
            .padding({ left: 12, right: 12 }).contentEndOffset(72)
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
      if (this.editing) {
        SelectionDock({ allSelected: this.allSelected(), selectedCount: this.selected.size,
          busy: this.busy, label: '移除', onSelectAll: () => this.selectAll(),
          onConfirm: () => this.confirmRemove(this.items.getRawItems().filter(item => this.selected.has(String(item.aid)))) })
      }
    }.width('100%').height('100%').expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }
}
