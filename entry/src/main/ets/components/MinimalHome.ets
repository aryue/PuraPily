import { getPgcSeasonInfoByEpId, getVideoDetail } from '../api/BilibiliApi';
import { AppNavigation } from '../services/AppNavigation';
import { ContinueWatchingItem, PlaybackProgress } from '../utils/PlaybackProgress';
import { resizeImageUrl } from '../utils/ImageUrl';
import { VideoListItem, videoListDuration } from './VideoListItem';
import { HeaderGlassControl } from './HeaderGlassControl';
import { SearchHistoryPanel } from './SearchHistoryPanel';
import { NativeGlassInput } from './NativeGlassInput';
import { SearchSuggestions } from './SearchSuggestions';
import { primaryTextColor, tertiaryTextColor } from '../utils/SurfaceColors';
import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { window } from '@kit.ArkUI';
import { fetchSearchSuggestions } from '../api/HotSearchService';
import { BiliLinkParser } from '../utils/BiliLinkParser';
import { readSearchHistory, rememberSearchWord } from '../utils/SearchHistory';

const SEARCH_BAR_HEIGHT: number = 48;
const CONTENT_GAP: number = 8;

@Component
export struct MinimalHome {
  @Prop @Watch('onVisibilityChanged') visible: boolean = true;
  @State private query: string = '';
  @State private editing: boolean = false;
  @State private panelsChanging: boolean = false;
  private panelRevision: number = 0;
  @State private history: string[] = [];
  @State private suggestions: string[] = [];
  @State private viewportHeight: number = 0;
  @State private keyboardTop: number = 0;
  private mainWindow?: window.Window;
  private onKeyboardHeight = (height: number): void => {
    const top = this.visible && height > 0 && this.mainWindow
      ? this.getUIContext().px2vp(this.mainWindow.getWindowProperties().windowRect.height - height) : 0;
    if (top === this.keyboardTop) return;
    this.getUIContext().animateTo({ duration: 250, curve: Curve.FastOutSlowIn,
      expectedFrameRateRange: { min: 60, max: 120, expected: 120 } }, () => { this.keyboardTop = top; });
  };
  private input: TextInputController = new TextInputController();
  private suggestTimer: number = -1;
  private searchGeneration: number = 0;
  @StorageProp('isDarkMode') dark: boolean = true;
  @StorageProp('statusBarHeight') topInset: number = 0;
  @StorageProp('navIndicatorHeight') bottomInset: number = 0;
  @StorageProp('floatingBottomBar') floatingBottomBar: boolean = true;
  @StorageProp('biliCookie') @Watch('refresh') cookie: string = '';
  @StorageProp('playbackProgressV1') @Watch('refresh') progress: string = '[]';
  @State private item: ContinueWatchingItem | null = null;
  private revision: number = 0;
  private opening: boolean = false;

  aboutToAppear(): void {
    this.refresh();
    this.mainWindow = (this.getUIContext().getHostContext() as common.UIAbilityContext).windowStage.getMainWindowSync();
    this.mainWindow.on('keyboardHeightChange', this.onKeyboardHeight);
  }
  aboutToDisappear(): void {
    this.mainWindow?.off('keyboardHeightChange', this.onKeyboardHeight);
    this.panelRevision++;
    this.revision++;
    this.cancelSearch();
  }

  private onVisibilityChanged(): void {
    this.refresh();
    if (!this.visible) {
      this.keyboardTop = 0;
      this.panelRevision++;
      this.panelsChanging = false;
      this.cancelSearch();
      this.input.stopEditing();
      this.editing = false;
    }
  }

  private settings(): preferences.Preferences {
    return preferences.getPreferencesSync(this.getUIContext().getHostContext() as common.Context,
      { name: 'my_app_settings' });
  }

  private editSearch(editing: boolean): void {
    if (this.editing === editing || !this.visible) return;
    if (editing) {
      try {
        const pref = this.settings();
        this.history = pref.getSync('showSearchHistory', true) ? readSearchHistory(pref) : [];
      } catch (_) { this.history = []; }
      this.changeQuery(this.query);
    }
    const revision = ++this.panelRevision;
    this.panelsChanging = true;
    this.getUIContext().animateTo({ duration: 210, curve: Curve.EaseInOut,
      expectedFrameRateRange: { min: 60, max: 120, expected: 120 },
      onFinish: () => { if (revision === this.panelRevision) this.panelsChanging = false; }
    }, () => { this.editing = editing; });
  }

  private cancelSearch(): void {
    this.searchGeneration++;
    if (this.suggestTimer !== -1) clearTimeout(this.suggestTimer);
    this.suggestTimer = -1;
  }

  private changeQuery(value: string): void {
    this.cancelSearch();
    this.query = value;
    this.suggestions = [];
    const keyword = value.trim();
    if (!keyword || BiliLinkParser.searchVideo(keyword)) return;
    const generation = this.searchGeneration;
    this.suggestTimer = setTimeout(async () => {
      this.suggestTimer = -1;
      const words = await fetchSearchSuggestions(keyword);
      if (generation === this.searchGeneration && this.editing) this.suggestions = words.slice(0, 6);
    }, 250);
  }

  private async submit(value: string): Promise<void> {
    const keyword = value.trim();
    if (!keyword) return;
    this.cancelSearch();
    this.query = keyword;
    const generation = this.searchGeneration;
    const current = (): boolean => this.visible && generation === this.searchGeneration;
    const video = BiliLinkParser.searchVideo(keyword);
    try {
      if (!video) {
        this.input.stopEditing();
        await AppNavigation.pushUrl({ url: 'pages/SearchPage', params: { keyword } });
        return;
      }
      const target = await BiliLinkParser.resolveShortLinks(video, current);
      if (!current()) return;
      if (target?.page !== 'pages/VideoPlayerPage') {
        this.getUIContext().getPromptAction().showToast({ message: '未识别到视频链接' });
        return;
      }
      try {
        rememberSearchWord(this.settings(), keyword);
      } catch (_) { /* Opening the video is independent of keeping its search history. */ }
      this.input.stopEditing();
      await AppNavigation.pushUrl({ url: target.page, params: target.params });
    } catch (_) {
      if (current()) this.getUIContext().getPromptAction().showToast({ message: '打开失败，请重试' });
    }
  }

  private async refresh(): Promise<void> {
    const revision = ++this.revision;
    if (!this.visible) return;
    const item = PlaybackProgress.latestUnfinished(this.progress);
    this.item = item;
    if (!item || (item.title && item.cover)) return;
    // Progress written by older versions only contains the playback identity and time.
    let title = item.title;
    let cover = item.cover;
    try {
      if (item.epId > 0) {
        const season = await getPgcSeasonInfoByEpId(item.epId);
        const episode = season?.episodes.find(ep => ep.id === item.epId);
        title = title || [season?.title, episode?.long_title || episode?.title].filter(value => !!value).join(' · ');
        cover = cover || episode?.cover || season?.cover || '';
      } else {
        const detail = await getVideoDetail(item.bvid || String(item.aid));
        title = title || detail?.title || '';
        cover = cover || detail?.pic || '';
      }
      if (revision === this.revision) this.item = {
        bvid: item.bvid, aid: item.aid, cid: item.cid, epId: item.epId, position: item.position, title, cover
      };
    } catch (_) { /* The saved position and route also work without a preview. */ }
  }

  private async resume(): Promise<void> {
    const item = this.item;
    if (this.opening || !item) return;
    this.opening = true;
    try {
      await AppNavigation.pushUrl({ url: 'pages/VideoPlayerPage', params: {
        bvid: item.bvid, aid: item.aid, cid: item.cid, epId: item.epId,
        title: item.title, coverUrl: item.cover, initialProgress: item.position
      } });
    } catch (_) {
      this.getUIContext().getPromptAction().showToast({ message: '打开视频失败，请重试' });
    } finally {
      this.opening = false;
    }
  }

  @Builder
  SearchBar() {
    Row({ space: 10 }) {
      Column() {
        NativeGlassInput({ inputHeight: 40 }) {
          TextInput({ text: this.query, placeholder: '搜索视频、BV 号或链接', controller: this.input })
            .id('minimal-home-search').height('100%').width('100%')
            .padding({ left: 14, right: 14, top: 0, bottom: 0 })
            .backgroundColor(Color.Transparent).fontSize(15).fontColor(primaryTextColor(this.dark))
            .placeholderColor(tertiaryTextColor(this.dark)).caretColor('#FF6699')
            .enterKeyType(EnterKeyType.Search).enableKeyboardOnFocus(true)
            .onEditChange((editing: boolean) => this.editSearch(editing))
            .onChange((value: string) => this.changeQuery(value))
            .onSubmit(() => this.submit(this.query))
        }
      }.layoutWeight(1)
      HeaderGlassControl({ label: '搜索', controlId: 'minimal-home-submit', onActivate: () => {
        if (this.query.trim()) this.submit(this.query);
        else this.getUIContext().getFocusController().requestFocus('minimal-home-search');
      } }) {
        Image($r('app.media.ref_search')).width(22).height(22).fillColor(primaryTextColor(this.dark))
          .hitTestBehavior(HitTestMode.None)
      }
    }.width('100%').height(SEARCH_BAR_HEIGHT)
  }

  build() {
    Column() {
      RelativeContainer() {
        Column({ space: CONTENT_GAP }) {
          this.SearchBar()
          if (this.item) {
            VideoListItem({
              titleFontSize: 14,
              title: this.item.title || this.item.bvid || (this.item.epId ? 'ep' + this.item.epId : 'av' + this.item.aid),
              cover: resizeImageUrl(this.item.cover, 640), updateText: '继续观看',
              detailText: '上次看到 ' + videoListDuration(this.item.position),
              primaryActionText: '继续观看', onActivate: () => this.resume()
            }).id('minimal-home-resume').opacity(this.editing ? 0 : 1)
              .visibility(!this.editing || this.panelsChanging ? Visibility.Visible : Visibility.Hidden)
              .hitTestBehavior(this.editing ? HitTestMode.BLOCK_DESCENDANTS : HitTestMode.Default)
              .accessibilityLevel(this.editing ? 'no-hide-descendants' : 'auto')
          }
        }.width('100%').id('minimal-home-content')
          .alignRules({ middle: { anchor: '__container__', align: HorizontalAlign.Center },
            center: { anchor: '__container__', align: VerticalAlign.Center } })
        // The panel starts below the same input. Its contents never move the touch target.
        if (this.editing || this.panelsChanging) {
          Scroll() {
            Column() {
              if (!this.query.trim()) {
                SearchHistoryPanel({ words: $history, dark: this.dark, onSelect: word => this.submit(word) })
              } else if (this.suggestions.length > 0) {
                SearchSuggestions({ words: this.suggestions, onSelect: word => this.submit(word) })
              }
            }.width('100%')
          }.id('minimal-home-search-panel').width('100%').align(Alignment.Top).scrollBar(BarState.Off)
            .margin({ top: SEARCH_BAR_HEIGHT + CONTENT_GAP })
            .alignRules({ top: { anchor: 'minimal-home-content', align: VerticalAlign.Top },
              bottom: { anchor: '__container__', align: VerticalAlign.Bottom } })
            .opacity(this.editing ? 1 : 0)
            .hitTestBehavior(this.editing ? HitTestMode.Default : HitTestMode.BLOCK_DESCENDANTS)
            .accessibilityLevel(this.editing ? 'auto' : 'no-hide-descendants')
        }
      }.width('100%').height(this.keyboardTop > 0 ? Math.min(this.keyboardTop, this.viewportHeight) :
        (this.viewportHeight > 0 ? this.viewportHeight : '100%'))
        .constraintSize({ maxWidth: 760 })
        .padding({ top: this.topInset,
          bottom: this.keyboardTop === 0 && this.floatingBottomBar ? 56 + Math.max(8, this.bottomInset) : 0 })
    }.width('100%').height('100%').padding({ left: 14, right: 14 })
      .onSizeChange((_old: SizeOptions, size: SizeOptions) => { this.viewportHeight = Number(size.height); })
  }
}
