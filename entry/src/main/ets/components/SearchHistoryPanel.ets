import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { readSearchHistory } from '../utils/SearchHistory';
import { HistoryDustChip } from './HistoryDustChip';
import { PageSurface } from './PageSurface';

@Component
export struct SearchHistoryPanel {
  @Link words: string[];
  @Prop dark: boolean = true;
  @Prop limit: number = 6;
  @Prop expanded: boolean = false;
  @Prop bottomMargin: number = 0;
  onToggleExpanded?: () => void;
  onSelect: (word: string) => void = () => {};
  @State private heldWords: string[] = [];
  private heldLimit: number = 0;
  @State private dissolving: string[] = [];
  private remaining: Set<string> = new Set();

  private displayed(): string[] {
    if (this.heldWords.length) return this.heldWords.slice(0, this.heldLimit);
    return this.expanded ? this.words : this.words.slice(0, this.limit);
  }

  private remove(word?: string): void {
    if (this.dissolving.length || !this.words.length) return;
    const visible = this.displayed().filter(item => word === undefined || item === word);
    const before = this.words.slice();
    try {
      const pref = preferences.getPreferencesSync(this.getUIContext().getHostContext() as common.Context,
        { name: 'my_app_settings' });
      const next = word === undefined ? [] : readSearchHistory(pref).filter(item => item !== word);
      pref.putSync('searchHistory', JSON.stringify(next));
      pref.flushSync();
      // Commit immediately, but keep the visible layout until the last snapshot has dissolved.
      if (visible.length) {
        this.heldLimit = this.expanded ? before.length : this.limit;
        this.heldWords = before;
        this.dissolving = visible;
        this.remaining = new Set(visible);
      }
      this.words = next;
    } catch (_) {
      this.getUIContext().getPromptAction().showToast({ message: '删除搜索历史失败' });
    }
  }

  private finish(word: string): void {
    if (!this.remaining.delete(word) || this.remaining.size > 0) return;
    this.getUIContext().animateTo({ duration: 220, curve: Curve.EaseOut,
      expectedFrameRateRange: { min: 60, max: 120, expected: 120 } }, () => {
      this.heldWords = [];
      this.dissolving = [];
    });
  }

  private confirmClear(): void {
    if (this.dissolving.length) return;
    this.getUIContext().getPromptAction().showDialog({
      title: '确认清空', message: '确定要清空所有搜索历史吗？',
      buttons: [{ text: '取消', color: '#666666' }, { text: '清空', color: '#FB7299' }]
    }).then(result => { if (result.index === 1) this.remove(); }).catch(() => {});
  }

  build() {
    Column() {
      if (this.words.length || this.heldWords.length) {
        Column() {
          PageSurface({ radius: 20, forceGlass: true }) {
            Column() {
              Row() {
                Text('搜索历史').fontSize(16).fontWeight(FontWeight.Medium)
                  .fontColor(this.dark ? '#E6E7E8' : '#18191C')
                Blank()
                Row() {
                  Image($r('app.media.trash')).width(18).height(18).fillColor(this.dark ? '#85898E' : '#9499A0')
                }.width(32).height(32).justifyContent(FlexAlign.End)
                  .id('search-history-clear').accessibilityText('清空搜索历史').onClick(() => this.confirmClear())
              }.width('100%').margin({ bottom: 4 })
              Flex({ wrap: FlexWrap.Wrap }) {
                ForEach(this.displayed(), (word: string, index: number) => {
                  HistoryDustChip({ word, dark: this.dark, dissolving: this.dissolving.includes(word),
                    staggerMs: (index % 7) * 22,
                    onActivate: () => { if (!this.dissolving.length) this.onSelect(word); },
                    onDelete: () => this.remove(word), onGone: () => this.finish(word) })
                    .margin({ right: 6, bottom: 6 })
                }, (word: string) => word)
                if (this.onToggleExpanded && (this.heldWords.length || this.words.length) > this.limit) {
                  Text(this.expanded ? '收起' : '展开').fontSize(13).fontColor('#9499A0').height(30)
                    .padding({ left: 12, right: 12 })
                    .onClick(() => { if (!this.dissolving.length) this.onToggleExpanded?.(); })
                }
              }.width('100%')
            }.width('100%').padding({ left: 12, right: 12, top: 8, bottom: 4 })
          }
        }.width('100%').id('search-history-surface').margin({ bottom: this.bottomMargin })
      }
    }.width('100%')
  }
}
