import { getSeasonFollowed, setSeasonFollowed } from '../api/DynamicFollowApi';
import { getCollectionFavorited, setCollectionFavorited } from '../api/FavoritesApi';

@Component
export struct SeasonFollowButton {
  @Prop @Watch('load') seasonId: number = 0;
  @Prop collection: boolean = false;
  @Prop type: number = 0;
  @Prop dark: boolean = false;
  @StorageProp('biliCookie') @Watch('load') cookie: string = '';
  @Prop @Watch('followChanged') revision: number = 0;
  @State private followed: boolean | null = null;
  @State private busy: boolean = false;
  private version: number = 0;
  private saving: boolean = false;
  private active: boolean = false;

  aboutToAppear(): void {
    this.active = true;
    this.load();
  }

  aboutToDisappear(): void {
    this.active = false;
    this.version++;
  }

  private followChanged(): void {
    if (!this.saving) this.load();
  }

  private async load(reportError: boolean = false): Promise<void> {
    const version = ++this.version;
    this.saving = false;
    this.busy = false;
    this.followed = null;
    if (!this.active || !this.seasonId || !this.cookie.includes('SESSDATA=')) return;
    this.busy = true;
    try {
      const followed = this.collection ? await getCollectionFavorited(this.seasonId, this.cookie) :
        await getSeasonFollowed(this.seasonId, this.cookie);
      if (this.version === version) this.followed = followed;
    } catch (error) {
      if (reportError === true && this.version === version) {
        this.getUIContext().getPromptAction().showToast({ message: (error as Error).message || '状态读取失败，请重试' });
      }
    } finally {
      if (this.version === version) this.busy = false;
    }
  }

  private label(): string {
    if (this.busy && this.followed === null) return '读取中';
    if (this.followed === null && this.cookie.includes('SESSDATA=')) return '重试';
    if (this.collection) return this.followed ? '已收藏' : '收藏';
    const action = this.type === 1 || this.type === 4 ? '追番' : (this.type ? '追剧' : '追看');
    return this.followed ? '已' + action : action;
  }

  private async toggle(): Promise<void> {
    if (this.busy) return;
    if (!this.cookie.includes('SESSDATA=')) {
      this.getUIContext().getPromptAction().showToast({ message: '请先登录' });
      return;
    }
    if (this.followed === null) {
      await this.load(true);
      return;
    }
    const version = ++this.version;
    const next = !this.followed;
    this.busy = true;
    this.saving = true;
    try {
      if (this.collection) await setCollectionFavorited(this.seasonId, next, this.cookie);
      else await setSeasonFollowed(this.seasonId, next, this.cookie);
      if (this.version === version) this.followed = next;
    } catch (error) {
      if (this.version !== version) return;
      this.getUIContext().getPromptAction().showToast({ message: (error as Error).message || '操作失败，请重试' });
      await this.load();
    } finally {
      if (this.version === version) {
        this.busy = false;
        this.saving = false;
      }
    }
  }

  build() {
    Button({ type: ButtonType.Capsule }) {
      Row({ space: 4 }) {
        if (this.collection) {
          SymbolGlyph(this.followed ? $r('sys.symbol.star_fill') : $r('sys.symbol.star'))
            .fontSize(15).fontColor([this.followed ? '#D34E7E' : Color.White])
        } else {
          Image(this.followed ? $r('app.media.heart_fill') : $r('app.media.heart'))
            .width(14).height(14).fillColor(this.followed ? '#D34E7E' : Color.White)
        }
        Text(this.label()).fontSize(12).fontWeight(FontWeight.Medium)
          .fontColor(this.followed ? '#D34E7E' : Color.White)
      }
    }.height(30).padding({ left: 11, right: 11 })
      .backgroundColor(this.followed ? (this.dark ? '#36232B' : '#FCEAF1') : '#D34E7E')
      .enabled(!this.busy && this.seasonId > 0).id(this.collection ? 'ugc-collection-favorite' : 'pgc-season-follow')
      .accessibilityText(this.collection ? (this.followed ? '取消收藏合集' :
        (this.followed === null && this.cookie.includes('SESSDATA=') ? this.label() + '收藏状态' : '收藏合集')) :
        (this.followed ? '取消' + this.label().slice(1) : this.label()))
      .onClick(() => this.toggle())
  }
}
