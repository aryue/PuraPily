import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { LengthMetrics } from '@kit.ArkUI';
import { NativeComposerSurface } from '../components/NativeComposerSurface';
import { GlassMaterial } from '../utils/GlassMaterial';
import { HeaderBackButton } from '../components/HeaderBackButton';
import { HeaderGlassControl } from '../components/HeaderGlassControl';
import { ChannelCardSurface } from '../components/ChannelCardSurface';
import { PageHeader } from '../components/PageHeader';
import { PageWallpaper } from '../components/PageWallpaper';
import { OfflineInlinePlayer } from '../components/OfflineInlinePlayer';
import { OfflineCacheItem, CacheStatus } from '../model/OfflineCacheItem';
import { AppNavigation, NavPageHost } from '../services/AppNavigation';
import { OfflineCacheService } from '../services/OfflineCacheService';
import { ordinaryCardColor, pageBackgroundColor } from '../utils/SurfaceColors';
import { offlineAction, offlineKey, offlineMatches, offlineQuality, offlineResume, offlineSize,
  offlineTime } from '../utils/OfflineCachePresentation';
import { logWarn } from '../utils/Logger';

const ACCENT: string = '#FB7299';
const ACTION_HEIGHT: number = 52;
const SUMMARY_HEIGHT: number = 38;
const BAR_GAP: number = 8;
const EDIT_SHIFT: number = 32;

// 每个分 P 有自己的状态。进度只更新该行，列表 key 不依赖状态或下载字节数。
class OfflineRow {
  key: string;
  item: OfflineCacheItem;
  position: number;
  duration: number;
  constructor(item: OfflineCacheItem, pref: preferences.Preferences | null) {
    this.key = offlineKey(item);
    this.item = item;
    this.position = 0;
    this.duration = item.duration || 0;
    if (pref) {
      try {
        this.position = Number(pref.getSync('offline_progress_' + this.key, 0)) || 0;
        this.duration = Number(pref.getSync('offline_duration_' + this.key, 0)) || this.duration;
      } catch (_) {}
    }
  }
}

@Component
struct OfflineRowCard {
  @Prop row: OfflineRow;
  @Prop editing: boolean = false;
  @Prop selected: boolean = false;
  @StorageProp('isDarkMode') dark: boolean = false;
  @StorageProp('videoCardEdgeLight') glass: boolean = false;
  @State widthVp: number = 360;
  @StorageProp('da') disableAnimation: boolean = false;
  activate: (restart: boolean) => void = () => {};
  selectItem: () => void = () => {};
  remove: () => void = () => {};

  private complete(): boolean { return this.row.item.status === CacheStatus.COMPLETED; }

  private actionText(): string {
    if (this.editing) return this.selected ? '取消选择' : '选择';
    if (this.complete() && offlineResume(this.row.position, this.row.duration)) return '继续播放';
    return offlineAction(this.row.item.status);
  }

  private coverTime(): string {
    const d = this.row.duration;
    const t = this.row.position;
    if (d > 0 && t > 5 && t >= d - 5) return '已看完';
    if (t > 5) return d > 0 ? `${offlineTime(t)} / ${offlineTime(d)}` : `已看 ${offlineTime(t)}`;
    return d > 0 ? offlineTime(d) : '';
  }

  private meta(): string {
    const item = this.row.item;
    const quality = offlineQuality(item);
    const size = offlineSize(item.downloadedBytes || (this.complete() ? item.totalBytes : 0));
    const left = quality ? quality + ' · ' : '';
    return left + size + (!this.complete() && item.totalBytes > 0 ? ' / ' + offlineSize(item.totalBytes) : '');
  }

  private transferLabel(): string {
    if (this.row.item.status === CacheStatus.PAUSED) return '已暂停';
    if (this.row.item.status === CacheStatus.FAILED) return '缓存失败';
    const total = this.row.item.totalBytes;
    const percent = total > 0 ? Math.max(0, Math.floor(100 * this.row.item.downloadedBytes / total)) : 0;
    return total > 0 ? `缓存中 ${Math.min(99, percent)}%` : (this.row.item.downloadedBytes > 0 ? '缓存中' : '准备中');
  }

  private menuOptions(): MenuOptions {
    if (GlassMaterial.supported()) {
      return { placement: Placement.BottomRight, enableArrow: false, borderRadius: 24,
        systemMaterial: GlassMaterial.create('menu', this.dark) };
    }
    return { placement: Placement.BottomRight, enableArrow: false, borderRadius: 24,
      backgroundBlurStyle: GlassMaterial.fallbackBlur('menu'),
      backgroundColor: GlassMaterial.fallbackColor('headerRegular', this.dark) };
  }

  @Builder
  moreMenu() {
    Menu() {
      MenuItem({ content: this.actionText() }).height(48)
        .contentFontColor(this.dark ? '#F2F4F8' : '#18191C').onClick(() => this.activate(false))
      if (this.complete() && offlineResume(this.row.position, this.row.duration) > 0) {
        MenuItem({ content: '从头播放' }).height(48)
          .contentFontColor(this.dark ? '#F2F4F8' : '#18191C').onClick(() => this.activate(true))
      }
      MenuItem({ content: '选择' }).height(48)
        .contentFontColor(this.dark ? '#F2F4F8' : '#18191C').onClick(() => this.selectItem())
      MenuItem({ content: '删除' }).height(48)
        .contentFontColor(this.dark ? '#FF7885' : '#C43144').onClick(() => this.remove())
    }.width(184).radius(24).font({ size: 15 })
      .menuItemDivider({ strokeWidth: LengthMetrics.vp(0.5), color: this.dark ? '#24FFFFFF' : '#18000000',
        startMargin: LengthMetrics.vp(16), endMargin: LengthMetrics.vp(16) })
  }

  @Builder
  cover() {
    Stack({ alignContent: Alignment.BottomEnd }) {
      if (this.row.item.cover) {
        Image(this.row.item.cover).width('100%').height('100%').objectFit(ImageFit.Cover)
          .draggable(false).autoResize(true)
      } else {
        Image($r('app.media.ref_cache')).width(26).height(26).fillColor(this.dark ? '#777F87' : '#B0B7BF')
          .position({ x: '50%', y: '50%' }).markAnchor({ x: 13, y: 13 })
      }
      if (this.complete() && this.coverTime()) {
        Text(this.coverTime()).fontSize(10).maxFontScale(1.2).fontColor(Color.White)
          .maxLines(1).padding({ left: 4, right: 4, top: 2, bottom: 2 }).margin(4)
          .backgroundColor('#90000000').borderRadius(4)
      }
      if (this.complete() && this.row.duration > 0 && this.row.position > 5) {
        Progress({ value: Math.min(this.row.duration, this.row.position), total: this.row.duration, type: ProgressType.Linear })
          .height(3).width('100%').color(ACCENT).backgroundColor('#55000000')
      }
    }.width(Math.min(184, Math.max(68, this.widthVp * 0.38))).id('offline-cover-' + this.row.key)
      .aspectRatio(16 / 9).borderRadius(8).clip(true).backgroundColor(this.dark ? '#2E3033' : '#E7EAEC')
  }

  build() {
    ChannelCardSurface() {
      Stack({ alignContent: Alignment.End }) {
        // 选择框复用右侧操作区的留白。手势层不动，只平移封面和文案，避免重排、折行和列表跳动。
        Stack({ alignContent: Alignment.Start }) {
          Row({ space: 10 }) {
            this.cover()
            Column({ space: 4 }) {
              Text(this.row.item.title || '未命名视频').fontSize(14).fontWeight(FontWeight.Medium)
                .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
                .fontColor(this.dark ? '#F2F4F8' : '#18191C').width('100%')
              if (this.complete() && this.row.item.ownerName) {
                Row({ space: 4 }) {
                  Image($r('app.media.ref_up')).width(14).height(14).fillColor(this.dark ? '#BBC0C5' : '#686E75')
                  Text(this.row.item.ownerName).fontSize(12).fontColor(this.dark ? '#BBC0C5' : '#686E75')
                    .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
                }.width('100%')
              }
              if (!this.complete()) {
                Text(this.transferLabel()).fontSize(12).maxLines(1)
                  .fontColor(this.row.item.status === CacheStatus.FAILED ? '#EB5265' : (this.dark ? '#D5DAE0' : '#61666D'))
                Progress({ value: this.row.item.downloadedBytes, total: Math.max(1, this.row.item.totalBytes), type: ProgressType.Linear })
                  .color(this.row.item.status === CacheStatus.DOWNLOADING ? ACCENT : '#9399A0')
                  .width('100%').height(3).backgroundColor(this.dark ? '#393C40' : '#E3E5E7')
              }
              Text(this.meta()).fontSize(12).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
                .fontColor(this.complete() ? (this.dark ? '#FF94B3' : '#C03664') : (this.dark ? '#BCC3CB' : '#666E76'))
            }.layoutWeight(1).alignItems(HorizontalAlign.Start)
          }.width('100%').constraintSize({ minHeight: 76 })
            .padding({ top: 8, bottom: 8, left: 8, right: this.complete() ? 42 : 48 })
            .translate({ x: this.editing ? EDIT_SHIFT : 0 })
            .animation({ duration: this.disableAnimation ? 0 : 220, curve: Curve.FastOutSlowIn,
              expectedFrameRateRange: { min: 60, max: 120, expected: 120 } })
          Stack() {
            if (this.selected) {
              Image($r('app.media.ref_check')).width(15).height(15).fillColor(Color.White)
            }
          }.width(21).height(21).borderRadius(11).margin({ left: 8 })
            .border({ width: 1, color: this.selected ? ACCENT : (this.dark ? '#C0C6CE' : '#777D85') })
            .backgroundColor(this.selected ? ACCENT : Color.Transparent)
            .translate({ x: this.editing ? 0 : -EDIT_SHIFT }).opacity(this.editing ? 1 : 0)
            .animation({ duration: this.disableAnimation ? 0 : 220, curve: Curve.FastOutSlowIn,
              expectedFrameRateRange: { min: 60, max: 120, expected: 120 } })
            .hitTestBehavior(HitTestMode.None).accessibilityLevel('no-hide-descendants')
        }.width('100%')
          .id('offline-open-' + this.row.key).accessibilityGroup(true)
          .accessibilityText(`${this.row.item.title}，${this.actionText()}，${this.meta()}`)
          .accessibilitySelected(this.selected)
          .gesture(GestureGroup(GestureMode.Exclusive,
            LongPressGesture().onAction(() => this.selectItem()),
            TapGesture().onAction(() => this.activate(false))))
        if (!this.editing) {
          Column() {
            if (!this.complete()) {
              Text(this.actionText()).fontSize(13).maxFontScale(1.25)
                .fontColor(this.dark ? '#FF94B3' : '#C03664').height(36).width(44).textAlign(TextAlign.Center)
                .onClick(() => this.activate(false))
            }
            Button({ type: ButtonType.Normal }) {
              Image($r('app.media.ref_more')).width(16).height(19).fillColor(this.dark ? '#C6CCD3' : '#61666D')
            }.backgroundColor(Color.Transparent).padding(0).width(40).height(40)
              .accessibilityText('更多操作').id('offline-more-' + this.row.key)
              .bindMenu(this.moreMenu(), this.menuOptions())
          }.width(this.complete() ? 40 : 46)
            .transition(TransitionEffect.opacity(0).animation({ duration: this.disableAnimation ? 0 : 120,
              curve: Curve.EaseOut, expectedFrameRateRange: { min: 60, max: 120, expected: 120 } }))
        }
      }.width('100%').backgroundColor(this.glass ? Color.Transparent : ordinaryCardColor(this.dark))
        .onSizeChange((_old: SizeOptions, next: SizeOptions) => { this.widthVp = Number(next.width); })
    }
  }
}

@Component({ freezeWhenInactive: true })
export struct OfflineCachePage {
  @StorageProp('isDarkMode') dark: boolean = false;
  @StorageProp('statusBarHeight') topInset: number = 0;
  @StorageProp('navIndicatorHeight') bottomInset: number = 0;
  @StorageProp('pageWallpaperEnabled') wallpaper: boolean = false;
  private readonly immersiveBar: boolean = GlassMaterial.supported();
  @State private completed: OfflineRow[] = [];
  @State private pending: OfflineRow[] = [];
  // ForEach 对同 key 不再执行构造；显式分发新快照，避免后台播放返回后封面停在旧进度。
  @State private display: Map<string, OfflineRow> = new Map<string, OfflineRow>();
  @State private selected: Set<string> = new Set<string>();
  @State private editing: boolean = false;
  @State private searching: boolean = false;
  @State private query: string = '';
  @State private mediaBytes: number = 0;
  @State private columns: number = 1;
  @State private current: OfflineRow | null = null;
  @State private resumeAt: number = 0;
  @State private playerLocked: boolean = false;
  navHost: NavPageHost | null = null;
  private all: OfflineRow[] = [];
  private svc: OfflineCacheService = OfflineCacheService.getInstance();
  private pref: preferences.Preferences | null = null;
  private timer: number = -1;
  private lastRevision: number = -1;
  private alive: boolean = false;
  private confirming: boolean = false;
  private listScroller: ListScroller = new ListScroller();
  private queryInput: TextInputController = new TextInputController();
  private focusOnSearchOpen: boolean = false;

  aboutToAppear(): void {
    const ctx = this.getUIContext().getHostContext() as common.Context;
    this.svc.init(ctx);
    try { this.pref = preferences.getPreferencesSync(ctx, { name: 'VPS' }); } catch (_) {}
    this.alive = true;
    this.navHost?.attach(() => this.startRefresh(), () => this.stopRefresh(), () => this.consumeBack());
    this.startRefresh();
  }

  aboutToDisappear(): void {
    this.alive = false;
    this.navHost?.detach();
    this.stopRefresh();
  }

  private startRefresh(): void {
    this.refresh();
    if (this.timer !== -1) return;
    this.timer = setInterval(() => {
      if (!this.current && this.svc.revision !== this.lastRevision) this.refresh();
    }, 800);
  }

  private stopRefresh(): void {
    if (this.timer !== -1) clearInterval(this.timer);
    this.timer = -1;
  }

  private toast(text: string): void {
    if (this.alive) this.getUIContext().getPromptAction().showToast({ message: text, duration: 1600 });
  }

  private consumeBack(): boolean {
    if (this.current && this.playerLocked) { this.playerLocked = false; return true; }
    if (this.current) { this.current = null; return true; }
    if (this.editing) { this.finishEdit(); return true; }
    if (this.searching) { this.toggleSearch(); return true; }
    return false;
  }

  private refresh(): void {
    const byKey = new Map<string, OfflineRow>();
    this.all.forEach((row: OfflineRow) => { byKey.set(row.key, row); });
    const items = this.svc.listCached();
    this.lastRevision = this.svc.revision;
    let bytes = 0;
    this.all = items.map((item: OfflineCacheItem): OfflineRow => {
      bytes += Math.max(0, item.downloadedBytes || 0);
      const row = byKey.get(offlineKey(item));
      if (!row || row.item.createTime !== item.createTime) {
        this.display.delete(offlineKey(item));
        return new OfflineRow(item, this.pref);
      }
      if (row.item.updateTime !== item.updateTime || row.item.status !== item.status ||
        row.item.downloadedBytes !== item.downloadedBytes || row.item.totalBytes !== item.totalBytes) {
        row.item = item;
        this.updateDisplay(row);
      }
      return row;
    });
    const currentKeys = new Set<string>(this.all.map((row: OfflineRow) => row.key));
    this.display.forEach((_row: OfflineRow, key: string) => { if (!currentKeys.has(key)) this.display.delete(key); });
    this.mediaBytes = bytes;
    this.filter();
    if (this.all.length === 0) this.finishEdit();
  }

  private filter(): void {
    const visible = this.all.filter((row: OfflineRow) => offlineMatches(row.item, this.query));
    this.completed = visible.filter((row: OfflineRow) => row.item.status === CacheStatus.COMPLETED);
    this.pending = visible.filter((row: OfflineRow) => row.item.status !== CacheStatus.COMPLETED);
    if (this.selected.size) {
      const kept = visible.filter((row: OfflineRow) => this.selected.has(row.key)).map((row: OfflineRow) => row.key);
      if (kept.length !== this.selected.size) this.selected = new Set<string>(kept);
    }
  }

  private visibleRows(): OfflineRow[] { return this.completed.concat(this.pending); }

  private dismissQueryInput(): void {
    if (!this.searching || this.editing) return;
    this.focusOnSearchOpen = false;
    this.queryInput.stopEditing();
    this.getUIContext().getFocusController().clearFocus();
  }

  private enterEdit(): void {
    this.dismissQueryInput();
    this.editing = true;
  }

  private toggleSearch(): void {
    this.dismissQueryInput();
    this.focusOnSearchOpen = !this.searching;
    this.searching = !this.searching;
    this.query = '';
    this.filter();
  }

  private finishEdit(): void {
    this.editing = false;
    this.selected = new Set<string>();
  }

  private toggleSelection(row: OfflineRow): void {
    if (this.current) return;
    const next = new Set<string>(this.selected);
    if (next.has(row.key)) next.delete(row.key);
    else next.add(row.key);
    this.enterEdit();
    this.selected = next;
  }

  private allSelected(): boolean {
    return this.selected.size > 0 && this.selected.size === this.completed.length + this.pending.length;
  }

  private selectAll(): void {
    this.selected = this.allSelected() ? new Set<string>() :
      new Set<string>(this.visibleRows().map((row: OfflineRow) => row.key));
  }

  private chosen(): OfflineRow[] {
    return this.visibleRows().filter((row: OfflineRow) => this.selected.has(row.key));
  }

  private updateDisplay(row: OfflineRow): void {
    const view = new OfflineRow(row.item, null);
    view.duration = row.duration;
    view.position = row.position;
    this.display.set(row.key, view);
  }

  private savePosition(row: OfflineRow, seconds: number, duration: number): void {
    row.position = seconds;
    row.duration = duration;
    this.updateDisplay(row);
    try {
      if (!this.pref) return;
      this.pref.putSync('offline_progress_' + row.key, seconds);
      this.pref.putSync('offline_duration_' + row.key, duration);
      this.pref.flush().catch(() => {});
    } catch (e) { logWarn('[Offline] 保存进度失败', e); }
  }

  private activate(row: OfflineRow, restart: boolean): void {
    if (this.current || this.confirming) return;
    if (this.editing) { this.toggleSelection(row); return; }
    const item = this.svc.getCachedItem(row.item.bvid, row.item.cid);
    if (!item || item.createTime !== row.item.createTime || item.status !== row.item.status) {
      this.refresh();
      return;
    }
    if (item.status !== CacheStatus.COMPLETED) {
      this.changeTransfer([row], item.status === CacheStatus.DOWNLOADING);
      return;
    }
    if (!this.svc.playable(item)) {
      this.toast('缓存文件不完整，请重新缓存');
      return;
    }
    this.dismissQueryInput();
    this.resumeAt = restart ? 0 : offlineResume(row.position, row.duration);
    this.playerLocked = false;
    this.current = row;
  }

  private changeTransfer(rows: OfflineRow[], pause: boolean): void {
    let affected = 0;
    for (const row of rows) {
      const item = this.svc.getCachedItem(row.item.bvid, row.item.cid);
      if (!item || item.createTime !== row.item.createTime || item.status === CacheStatus.COMPLETED) continue;
      if (pause && item.status === CacheStatus.DOWNLOADING) {
        this.svc.pause(item.bvid, item.cid);
        affected++;
      } else if (!pause && item.status !== CacheStatus.DOWNLOADING && this.svc.resume(item.bvid, item.cid)) {
        affected++;
      }
    }
    this.refresh();
    if (affected) this.toast((pause ? '已暂停 ' : '已开始缓存 ') + affected + ' 项');
    else this.toast('缓存状态已变化，请重试');
  }

  private async confirmDelete(rows: OfflineRow[]): Promise<void> {
    if (!rows.length || this.confirming || this.current) return;
    this.confirming = true;
    try { this.listScroller.closeAllSwipeActions(); } catch (_) {}
    // 对话框等待期间状态可能改变。冻结目标身份，绝不重读当前全选集合。
    const targets = rows.map((row: OfflineRow) => row.item);
    const single = targets[0];
    try {
      const answer = await this.getUIContext().getPromptAction().showDialog({
        title: '删除缓存',
        message: targets.length === 1 ? `确定删除「${single.title}」的缓存吗？` :
          `确定删除选中的 ${targets.length} 项缓存吗？下载中的任务也会停止。`,
        buttons: [{ text: '取消', color: '#858B92' }, { text: '删除', color: '#E44654' }]
      });
      if (answer.index !== 1 || !this.alive) return;
      const failed = new Set<string>();
      for (const item of targets) {
        const fresh = this.svc.getCachedItem(item.bvid, item.cid);
        if (fresh && (fresh.createTime !== item.createTime || !this.svc.removeCache(item.bvid, item.cid))) {
          failed.add(offlineKey(item));
        } else if (!fresh) {
          failed.add(offlineKey(item));
        } else {
          this.pref?.deleteSync('offline_progress_' + offlineKey(item));
          this.pref?.deleteSync('offline_duration_' + offlineKey(item));
        }
      }
      this.pref?.flush().catch(() => {});
      this.refresh();
      if (this.editing && failed.size === 0) this.finishEdit();
      else if (this.editing) this.selected = failed;
      this.toast(failed.size ? `${failed.size} 项未删除，请重试` : `已删除 ${targets.length} 项缓存`);
    } catch (e) {
      logWarn('[Offline] 删除取消或失败', e);
    } finally { this.confirming = false; }
  }

  @Builder
  swipeDelete(row: OfflineRow) {
    Row() {
      Image($r('app.media.trash')).width(23).height(23).fillColor(Color.White)
    }.width(72).height('100%').backgroundColor('#E44654').borderRadius(8).justifyContent(FlexAlign.Center)
      .accessibilityText('删除').id('offline-swipe-' + row.key)
      .onClick(() => { if (!this.editing) this.confirmDelete([row]); })
  }

  @Builder
  itemRows(completed: boolean) {
    ForEach(completed ? this.completed : this.pending, (row: OfflineRow) => {
      ListItem() {
        OfflineRowCard({ row: this.display.get(row.key) ?? row, editing: this.editing, selected: this.selected.has(row.key),
          activate: (restart: boolean) => this.activate(row, restart),
          selectItem: () => this.toggleSelection(row),
          remove: () => { this.confirmDelete([row]); } })
      }.swipeAction({ end: this.editing ? undefined : () => { this.swipeDelete(row); } })
    }, (row: OfflineRow) => row.key + ':' + row.item.createTime)
  }

  @Builder
  groupLabel(label: string, count: number) {
    Row({ space: 8 }) {
      Text(label).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.dark ? '#F2F4F8' : '#18191C')
      Text(String(count)).fontSize(13).fontColor(this.dark ? '#BCC3CA' : '#696F77')
    }.width('100%').padding({ left: 4, right: 4, top: 6, bottom: 10 })
  }

  @Builder
  pendingHeader() { this.groupLabel('缓存任务', this.pending.length) }

  @Builder
  completedHeader() { this.groupLabel('已缓存视频', this.completed.length) }

  @Builder
  header() {
    PageHeader({ withTabs: false }) {
      Row({ space: 10 }) {
        HeaderBackButton({ onBack: () => { if (!this.consumeBack()) AppNavigation.back(); } })
        if (this.searching && !this.editing) {
          TextInput({ text: this.query, controller: this.queryInput, placeholder: '标题、UP 主或 BV 号' }).height(38).fontSize(14)
            .layoutWeight(1).id('offline-query').defaultFocus(this.focusOnSearchOpen)
            .onChange((value: string) => { this.query = value; this.filter(); })
        } else {
          Text(this.editing ? `已选择 ${this.selected.size} 项` : '离线缓存').fontSize(18)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            .fontWeight(FontWeight.Bold).fontColor(this.dark ? '#F2F4F8' : '#18191C').layoutWeight(1)
        }
        if (!this.editing && !this.searching && this.completed.length + this.pending.length > 0) {
          HeaderGlassControl({ label: '搜索缓存', controlId: 'offline-search',
            onActivate: () => this.toggleSearch() }) {
            Image($r('app.media.ref_search')).width(20).height(20)
              .fillColor(this.dark ? '#F2F4F8' : '#18191C').hitTestBehavior(HitTestMode.None)
          }
        }
        if (this.editing || this.completed.length + this.pending.length > 0) {
          HeaderGlassControl({ label: this.editing ? '完成' : '管理', controlWidth: 60, controlId: 'offline-manage',
            onActivate: () => { if (this.editing) this.finishEdit(); else this.enterEdit(); } }) {
            Text(this.editing ? '完成' : '管理').fontSize(14).maxFontScale(1.35)
              .fontColor(this.editing ? (this.dark ? '#FF94B3' : '#C03664') : (this.dark ? '#F2F4F8' : '#18191C'))
              .hitTestBehavior(HitTestMode.None)
          }
        }
      }.width('100%').height(56 + this.topInset)
        .padding({ left: 12, right: 12, top: this.topInset })
    }
  }

  @Builder
  bottomBar() {
    // 悬浮而非挤压列表，进出管理时首行位置和末尾可滚动范围相同。
    Column() {
      NativeComposerSurface({ allCorners: true, rounding: this.editing ? ACTION_HEIGHT / 2 : SUMMARY_HEIGHT / 2,
        active: this.immersiveBar }) {
        Row({ space: 4 }) {
          if (this.editing) {
            Row({ space: 6 }) {
              Stack() {
                if (this.allSelected()) {
                  Image($r('app.media.ref_check')).width(14).height(14).fillColor(Color.White)
                }
              }.width(20).height(20).borderRadius(10).backgroundColor(this.allSelected() ? ACCENT : Color.Transparent)
                .border({ width: 1, color: this.allSelected() ? ACCENT : '#979DA5' })
              Text(this.allSelected() ? '取消全选' : '全选').fontSize(14).maxFontScale(1.2).maxLines(1)
                .fontColor(this.dark ? '#F2F4F8' : '#18191C')
            }.id('offline-select-all').height(46).flexShrink(1)
              .accessibilityGroup(true).accessibilitySelected(this.allSelected()).onClick(() => this.selectAll())
            Blank()
            if (this.hasTransfer(true)) {
              Text('暂停').fontSize(14).maxFontScale(1.2).height(46).width(44).textAlign(TextAlign.Center)
                .fontColor(this.dark ? '#F2F4F8' : '#18191C').id('offline-pause')
                .onClick(() => this.changeTransfer(this.chosen(), true))
            }
            if (this.hasTransfer(false)) {
              Text('继续').fontSize(14).maxFontScale(1.2).height(46).width(44).textAlign(TextAlign.Center)
                .fontColor(this.dark ? '#F2F4F8' : '#18191C').id('offline-resume')
                .onClick(() => this.changeTransfer(this.chosen(), false))
            }
            Text('删除').fontSize(14).maxFontScale(1.2).height(46).width(44).textAlign(TextAlign.Center)
              .fontColor(this.dark ? '#FF7885' : '#C43144').opacity(this.selected.size ? 1 : 0.4).enabled(this.selected.size > 0)
              .id('offline-delete').onClick(() => { this.confirmDelete(this.chosen()); })
          } else {
            Text(`已缓存 ${this.completed.length} 项 · 视频占用 ${offlineSize(this.mediaBytes)}`)
              .fontSize(12).maxFontScale(1.3).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
              .fontColor(this.dark ? '#E1E5EB' : '#444B52')
          }
        }.width('100%').height(this.editing ? ACTION_HEIGHT : SUMMARY_HEIGHT)
          .padding({ left: 16, right: 12 }).justifyContent(FlexAlign.Center)
          .borderRadius(this.editing ? ACTION_HEIGHT / 2 : SUMMARY_HEIGHT / 2)
          .backgroundBlurStyle(this.immersiveBar ? BlurStyle.NONE : GlassMaterial.fallbackBlur('headerRegular'))
          .backgroundColor(this.immersiveBar ? Color.Transparent : GlassMaterial.fallbackColor('headerRegular', this.dark))
          .hitTestBehavior(this.editing ? HitTestMode.BLOCK_HIERARCHY : HitTestMode.Block)
      }
    }.width('100%').constraintSize({ maxWidth: this.editing ? 496 : 284 })
      .padding({ left: 12, right: 12 }).margin({ bottom: this.bottomInset + BAR_GAP })
      .id('offline-bottom-bar')
  }

  private hasTransfer(pause: boolean): boolean {
    return this.pending.some((row: OfflineRow) => this.selected.has(row.key) &&
      (row.item.status === CacheStatus.DOWNLOADING) === pause);
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      PageWallpaper()
      Stack({ alignContent: Alignment.Bottom }) {
        if (this.completed.length + this.pending.length > 0) {
          List({ space: 10, scroller: this.listScroller }) {
            if (this.pending.length > 0) {
              ListItemGroup({ header: this.pendingHeader, space: 10 }) {
                this.itemRows(false)
              }
            }
            if (this.completed.length > 0) {
              ListItemGroup({ header: this.completedHeader, space: 10 }) {
                this.itemRows(true)
              }
            }
          }.id('offline-cache-list').width('100%').height('100%').lanes(this.columns, 12)
            .contentStartOffset(this.topInset + 64)
            .contentEndOffset(this.bottomInset + BAR_GAP + ACTION_HEIGHT + 12).scrollBar(BarState.Off)
            .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
            .padding({ left: 12, right: 12 })
          this.bottomBar()
        } else {
          Column({ space: 12 }) {
            Image(this.searching ? $r('app.media.ref_search') : $r('app.media.ref_cache')).width(54).height(54)
              .fillColor(this.dark ? '#858C95' : '#A9B0B7')
            Text(this.searching ? '没有匹配的缓存' : '暂无缓存视频')
              .fontSize(16).fontColor(this.dark ? '#E3E5E7' : '#404449')
            Text(this.searching ? '试试其他标题、UP 主或 BV 号' : '在视频播放页点「更多 → 缓存」，下载后可离线观看')
              .fontSize(13).textAlign(TextAlign.Center).fontColor(this.dark ? '#AEB6BF' : '#6E747D')
          }.padding({ left: 24, right: 24, top: this.topInset + 56, bottom: this.bottomInset })
            .width('100%').height('100%').justifyContent(FlexAlign.Center)
        }
      }.width('100%').height('100%').enabled(!this.current)
        .accessibilityLevel(this.current ? 'no-hide-descendants' : 'auto')
      if (this.current) {
        this.playback(this.current)
      } else {
        this.header()
      }
    }.width('100%').height('100%')
      .backgroundColor(this.wallpaper ? Color.Transparent : pageBackgroundColor(this.dark))
      .onSizeChange((_old: SizeOptions, next: SizeOptions) => { this.columns = Number(next.width) >= 720 ? 2 : 1; })
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }

  @Builder
  playback(row: OfflineRow) {
    OfflineInlinePlayer({
      videoPath: row.item.videoPath, audioPath: row.item.audioPath || '', title: row.item.title,
      resumeAt: this.resumeAt, locked: $playerLocked, onClose: () => { this.consumeBack(); },
      onPosition: (seconds: number, duration: number) => { this.savePosition(row, seconds, duration); }
    }).width('100%').height('100%').zIndex(10)
  }
}
