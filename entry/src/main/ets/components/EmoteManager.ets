import { ChatEmoteItem, EmoteEntry, getEmoteCatalog, previewEmotes, setReplyEmoteAdded } from '../api/EmoteApi';
import { GenericDataSource } from '../model/GenericDataSource';
import { ChatEmote } from '../utils/ChatEmote';
import { loginCredentialRevision } from '../utils/CredentialStore';
import { primaryTextColor, secondaryTextColor } from '../utils/SurfaceColors';
import { HOME_CHANNEL_ROW_HEIGHT } from '../utils/HomeHeaderLayout';
import { HOME_CHANNEL_CURVE, HOME_CHANNEL_DURATION } from '../utils/HomeChannelMotion';
import { tabIndicatorCenter } from '../utils/TabIndicatorGeometry';
import { playbackControlMaterial } from '../utils/PlaybackMenuStyle';

@Component
export struct EmoteManager {
  @Prop viewportHeight: number = 0;
  @Prop editorHeight: number = 0;
  @StorageLink('isDarkMode') dark: boolean = false;
  @Link previewId: number;
  @Link busyId: number;
  onClose: () => void = () => {};
  onUpdated: (preferredId: number) => void = () => {};
  private revision: number = loginCredentialRevision();
  private active: boolean = false;
  private entries: EmoteEntry[] = [];
  private rows: GenericDataSource<EmoteEntry> = new GenericDataSource<EmoteEntry>();
  private addedRows: GenericDataSource<EmoteEntry> = new GenericDataSource<EmoteEntry>();
  private scroller: Scroller = new Scroller();
  private addedScroller: Scroller = new Scroller();
  private pager: SwiperController = new SwiperController();
  @State private progress: number = 0;
  @State private stripWidth: number = 0;
  @State private added: number[] = [];
  @State private addedCount: number = 0;
  @State private query: string = '';
  @State private count: number = 0;
  @State private loading: boolean = true;
  @State private error: string = '';
  @State private preview: ChatEmoteItem[] = [];
  @State private previewLoading: boolean = false;
  @State private previewError: string = '';
  private selected: EmoteEntry = { id: 0, name: '', url: '', locked: false };

  aboutToAppear(): void {
    this.active = true;
    this.load();
  }

  aboutToDisappear(): void {
    this.active = false;
  }

  private async load(): Promise<void> {
    this.loading = true;
    this.error = '';
    try {
      const catalog = await getEmoteCatalog(this.revision);
      if (!this.active) return;
      this.entries = catalog.entries;
      this.added = catalog.added;
      this.filterRows();
    } catch (e) {
      if (this.active) this.error = (e as Error).message;
    } finally {
      if (this.active) this.loading = false;
    }
  }

  private filterRows(): void {
    const term = this.query.trim().toLowerCase();
    const results = term ? this.entries.filter((p: EmoteEntry) => p.name.toLowerCase().includes(term)) : this.entries;
    if (this.count && results.length) this.scroller.scrollEdge(Edge.Top);
    this.count = results.length;
    this.rows.reloadItems(results);
    this.updateAddedRows(true);
  }

  private updateAddedRows(reset: boolean): void {
    const ids = new Set<number>(this.added);
    const results = this.rows.getRawItems().filter((p: EmoteEntry) => ids.has(p.id));
    if (reset && this.addedCount && results.length) this.addedScroller.scrollEdge(Edge.Top);
    this.addedCount = results.length;
    this.addedRows.reloadItems(results);
  }

  private async openPreview(pkg: EmoteEntry): Promise<void> {
    this.getUIContext().getFocusController().clearFocus();
    this.selected = pkg;
    this.previewId = pkg.id;
    this.preview = [];
    this.previewError = '';
    this.previewLoading = true;
    try {
      const items = await previewEmotes(pkg.id, this.revision);
      if (this.active && this.previewId === pkg.id) this.preview = items;
    } catch (e) {
      if (this.active && this.previewId === pkg.id) this.previewError = (e as Error).message;
    } finally {
      if (this.active && this.previewId === pkg.id) this.previewLoading = false;
    }
  }

  private async toggle(pkg: EmoteEntry): Promise<void> {
    if (this.busyId) return;
    const add = !this.added.includes(pkg.id);
    if (add && pkg.locked) return;
    const prompt = this.getUIContext().getPromptAction();
    if (!add) {
      try {
        const choice = await prompt.showDialog({
          title: '移除表情包', message: '从评论表情面板移除「' + pkg.name + '」？',
          buttons: [{ text: '取消', color: '#80858B' }, { text: '移除', color: '#E64B58' }]
        });
        if (choice.index !== 1 || !this.active || this.busyId) return;
      } catch (_) { return; }
    }
    this.busyId = pkg.id;
    try {
      await setReplyEmoteAdded(pkg.id, add, this.revision);
      const fresh = await ChatEmote.refresh();
      if (!this.active || this.revision !== loginCredentialRevision()) return;
      this.added = add ? this.added.concat([pkg.id]) : this.added.filter((id: number) => id !== pkg.id);
      this.updateAddedRows(false);
      this.onUpdated(add ? pkg.id : 0);
      const updated = fresh && ChatEmote.getPackages().some((p) => p.id === pkg.id) === add;
      prompt.showToast({ message: (add ? '已添加' : '已移除') + (updated ? '' : '，请重新打开评论框刷新') });
    } catch (e) {
      if (this.active) prompt.showToast({ message: (e as Error).message });
    } finally {
      if (this.active) this.busyId = 0;
    }
  }

  @Builder
  action(pkg: EmoteEntry, prefix: string) {
    if (pkg.locked && !this.added.includes(pkg.id)) {
      Text('暂无权限').fontSize(13).fontColor(secondaryTextColor(this.dark))
        .width(76).textAlign(TextAlign.Center)
    } else {
      Button(this.busyId === pkg.id ? '处理中' : (this.added.includes(pkg.id) ? '移除' : '添加'))
        .id(prefix + 'emote-action-' + pkg.id).accessibilityText((this.added.includes(pkg.id) ? '移除' : '添加') + pkg.name)
        .width(76).height(34).padding(0).fontSize(14)
        .backgroundColor(Color.Transparent).systemMaterial(playbackControlMaterial(this.dark))
        .fontColor(this.added.includes(pkg.id) ? secondaryTextColor(this.dark) : (this.dark ? '#FF95B4' : '#BE3461'))
        .enabled(!this.busyId).onClick(() => this.toggle(pkg))
    }
  }

  @Builder
  tab(index: number) {
    Column() {
      Text(index === 0 ? '全部' : '已添加 ' + this.added.length).fontSize(16).maxLines(1).flexShrink(0)
        .fontWeight(Math.round(this.progress) === index ? FontWeight.Bold : FontWeight.Medium)
        .fontColor(Math.round(this.progress) === index ? '#FB7299' : (this.dark ? '#A2A7AE' : '#757A81'))
    }.layoutWeight(1).height(HOME_CHANNEL_ROW_HEIGHT).justifyContent(FlexAlign.End).padding({ bottom: 8 })
      .id(index === 1 ? 'emote-added' : 'emote-all')
      .onClick(() => this.pager.changeIndex(index, true))
  }

  @Builder
  tabs() {
    Stack({ alignContent: Alignment.BottomStart }) {
      Row() {
        this.tab(0)
        this.tab(1)
      }.width('100%')
      Row().width(16).height(3).borderRadius(2).backgroundColor('#FB7299')
        .translate({ x: tabIndicatorCenter([this.stripWidth / 4, this.stripWidth * 3 / 4], this.progress) - 8, y: -3 })
        .hitTestBehavior(HitTestMode.None).id('emote-indicator')
    }.width('100%').height(HOME_CHANNEL_ROW_HEIGHT)
      .onSizeChange((_old: SizeOptions, size: SizeOptions) => { this.stripWidth = Number(size.width); })
  }

  @Builder
  status(details: boolean) {
    Column({ space: 14 }) {
      if (details ? this.previewLoading : this.loading) {
        LoadingProgress().width(32).height(32).color('#FB7299')
      } else {
        Text(details ? (this.previewError || '暂无可预览的表情') :
          (this.error || (this.query.trim() ? '没有找到相关表情包' : '暂无表情包')))
          .fontSize(14).fontColor(secondaryTextColor(this.dark))
        if (details ? this.previewError : this.error) {
          Button('重试').height(36).backgroundColor('#FB7299').fontColor(Color.White)
            .onClick(() => {
              if (this.previewId) this.openPreview(this.selected);
              else this.load();
            })
        }
      }
    }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
  }

  @Builder
  catalog() {
    Column({ space: 6 }) {
      Row({ space: 12 }) {
        TextInput({ text: this.query, placeholder: '搜索表情包' })
          .id('emote-search').layoutWeight(1).height(36).fontSize(15).fontColor(primaryTextColor(this.dark))
          .backgroundColor(Color.Transparent).borderRadius(18).systemMaterial(playbackControlMaterial(this.dark))
          .cancelButton({ style: CancelButtonStyle.INPUT }).enterKeyType(EnterKeyType.Search)
          .onChange((s: string) => { this.query = s; this.filterRows(); })
          .onSubmit(() => this.getUIContext().getFocusController().clearFocus())
        Button('完成').id('emote-done').height(36).fontSize(15).fontColor(this.dark ? '#FF95B4' : '#BE3461')
          .backgroundColor(Color.Transparent).systemMaterial(playbackControlMaterial(this.dark))
          .enabled(!this.busyId).onClick(() => this.onClose())
      }.width('100%')
      this.tabs()
      Swiper(this.pager) {
        this.listPage(false, this.rows, this.scroller)
        this.listPage(true, this.addedRows, this.addedScroller)
      }.loop(false).indicator(false).cachedCount(1).effectMode(EdgeEffect.Spring)
        .duration(HOME_CHANNEL_DURATION).curve(HOME_CHANNEL_CURVE)
        .width('100%').layoutWeight(1).id('emote-pager')
        .onContentDidScroll((_selected: number, index: number, position: number, _length: number) => {
          this.progress = Math.max(0, Math.min(1, index - position));
        })
        .onAnimationEnd((index: number) => { this.progress = index; })
    }.width('100%').height('100%')
  }

  @Builder
  listPage(mine: boolean, source: GenericDataSource<EmoteEntry>, scroller: Scroller) {
    Column() {
      if (this.loading || this.error || !(mine ? this.addedCount : this.count)) {
        this.status(false)
      } else {
        List({ scroller: scroller }) {
          LazyForEach(source, (pkg: EmoteEntry) => {
            ListItem() {
              Row({ space: 12 }) {
                Row({ space: 14 }) {
                  Image(pkg.url).width(48).height(48).objectFit(ImageFit.Contain)
                  Text(pkg.name).layoutWeight(1).fontSize(16).fontColor(primaryTextColor(this.dark))
                    .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
                }.layoutWeight(1).height(68).id((mine ? 'added-' : '') + 'emote-preview-' + pkg.id)
                  .accessibilityText('预览' + pkg.name).onClick(() => this.openPreview(pkg))
                this.action(pkg, mine ? 'added-' : '')
              }.width('100%')
            }
          }, (pkg: EmoteEntry) => String(pkg.id))
        }.width('100%').layoutWeight(1).cachedCount(3).id(mine ? 'emote-mine-list' : 'emote-catalog')
          .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
          .divider({ strokeWidth: 0.5, startMargin: 62, color: this.dark ? '#18FFFFFF' : '#12000000' })
          .onScrollStart(() => this.getUIContext().getFocusController().clearFocus())
      }
    }.width('100%').height('100%')
  }

  @Builder
  details() {
    Column({ space: 12 }) {
      Row({ space: 10 }) {
        Button('返回').id('emote-back').fontSize(15).height(40).padding({ left: 14, right: 14 })
          .fontColor(secondaryTextColor(this.dark)).backgroundColor(Color.Transparent)
          .systemMaterial(playbackControlMaterial(this.dark)).onClick(() => { this.previewId = 0; })
        Text(this.selected.name).fontSize(18).fontWeight(FontWeight.Bold).fontColor(primaryTextColor(this.dark))
          .layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        this.action(this.selected, 'detail-')
      }.width('100%')
      if (this.previewLoading || this.previewError || !this.preview.length) {
        this.status(true)
      } else {
        Grid() {
          ForEach(this.preview, (item: ChatEmoteItem) => {
            GridItem() {
              Column({ space: 4 }) {
                if (item.url) {
                  Image(item.url).width(48).height(48).objectFit(ImageFit.Contain)
                    .accessibilityText(item.text)
                  Text(item.text.replace(/^\[([^_\]]+_)?|\]$/g, '')).fontSize(12)
                    .fontColor(secondaryTextColor(this.dark)).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                } else {
                  Text(item.text).fontSize(13).fontColor(primaryTextColor(this.dark)).textAlign(TextAlign.Center)
                }
              }.width('100%')
            }.height(78)
          }, (item: ChatEmoteItem) => item.text)
        }.columnsTemplate('1fr 1fr 1fr 1fr').columnsGap(8).rowsGap(8).width('100%').layoutWeight(1).id('emote-detail-grid')
      }
    }.width('100%').height('100%')
  }

  @Builder
  private controls() {
    Stack() {
      Column() { this.catalog() }
        .width('100%').height('100%').visibility(this.previewId ? Visibility.Hidden : Visibility.Visible)
      if (this.previewId) {
        this.details()
      }
    }.width('100%').height(this.viewportHeight)
      .padding({ left: 12, right: 12, top: 10, bottom: this.viewportHeight < 250 ? 0 : 12 })
  }

  build() {
    // 标题栏高度变化会重建搜索框。固定光感作用域，只调整内容和裁剪视口。
    Stack({ alignContent: Alignment.TopStart }) {
      Navigation() { Column().height(0) }
        .width('100%').height(this.editorHeight).mode(NavigationMode.Stack)
        .title({ builder: this.controls, height: this.editorHeight }, {
          barStyle: BarStyle.STACK, backgroundColor: Color.Transparent, backgroundBlurStyle: BlurStyle.NONE
        })
        .hideBackButton(true).hideToolBar(true).backgroundColor(Color.Transparent)
    }.width('100%').height(this.viewportHeight).clip(true).id('emote-manager')
  }
}
