import { batchDealFavResource, FavFolderItem, getVideoFavoriteFolders } from '../api/FavoritesApi';
import { FavoriteFolderForm } from './FavoriteFolderForm';

/** 每次打开都按当前稿件读取归属，只有确认后才写入勾选差异。 */
@Component
export struct FavoriteFolderPicker {
  aid: number = 0;
  canSubmit: () => boolean = () => true;
  onBusy: (busy: boolean) => void = () => {};
  onClose: () => void = () => {};
  onSaved: (wasFavorite: boolean, isFavorite: boolean) => void = () => {};
  @StorageProp('isDarkMode') dark: boolean = false;
  @StorageProp('navIndicatorHeight') bottom: number = 0;
  @State private folders: FavFolderItem[] = [];
  @State private selected: number[] = [];
  @State private loading: boolean = false;
  @State private ready: boolean = false;
  @State private creating: boolean = false;
  @State private saving: boolean = false;
  @State private errorText: string = '';
  private account: string = '';
  private active: boolean = false;

  aboutToAppear(): void {
    this.active = true;
    this.account = AppStorage.get<string>('biliCookie') ?? '';
    this.load();
  }

  aboutToDisappear(): void {
    this.active = false;
    this.account = '';
  }

  private current(): boolean {
    return this.active && this.canSubmit() && this.account === AppStorage.get<string>('biliCookie');
  }

  private async load(): Promise<void> {
    if (this.loading || this.saving) return;
    if (!this.current()) { this.onClose(); return; }
    this.loading = true;
    this.errorText = '';
    try {
      const items = await getVideoFavoriteFolders(this.aid, this.account);
      if (!this.current()) return;
      this.folders = items;
      this.selected = items.filter((item: FavFolderItem) => item.fav_state === 1).map((item: FavFolderItem) => item.id);
      this.ready = true;
    } catch (e) {
      if (this.current()) this.errorText = (e as Error).message || '读取收藏夹失败';
    } finally {
      if (this.active) {
        this.loading = false;
        if (!this.current()) this.onClose();
      }
    }
  }

  private toggle(id: number): void {
    if (this.saving || !this.ready || this.creating) return;
    this.errorText = '';
    this.selected = this.selected.includes(id) ? this.selected.filter((value: number) => value !== id) :
      this.selected.concat([id]);
  }

  private created(item: FavFolderItem): void {
    if (!this.current()) return;
    this.creating = false;
    this.errorText = '';
    if (!this.folders.some((folder: FavFolderItem) => folder.id === item.id)) {
      this.folders = [item].concat(this.folders);
    }
    if (!this.selected.includes(item.id)) this.selected = this.selected.concat([item.id]);
  }

  private changed(): boolean {
    return this.folders.some((item: FavFolderItem) => (item.fav_state === 1) !== this.selected.includes(item.id));
  }

  private async save(): Promise<void> {
    if (!this.ready || this.saving || this.creating || !this.changed()) return;
    if (!this.current()) { this.onClose(); return; }
    const add: number[] = [];
    const remove: number[] = [];
    let wasFavorite = false;
    for (const folder of this.folders) {
      const checked = this.selected.includes(folder.id);
      if (folder.fav_state === 1) {
        wasFavorite = true;
        if (!checked) remove.push(folder.id);
      } else if (checked) add.push(folder.id);
    }
    this.saving = true;
    this.onBusy(true);
    this.errorText = '';
    try {
      const ok = await batchDealFavResource(this.aid, 2, add.join(','), remove.join(','), this.account);
      if (!this.current()) return;
      if (ok) this.onSaved(wasFavorite, this.selected.length > 0);
      else this.errorText = '收藏未确认，请重试或重新打开核对';
    } finally {
      if (this.active) {
        this.saving = false;
        this.onBusy(false);
        if (!this.current()) this.onClose();
      }
    }
  }

  build() {
    if (this.creating) {
      Scroll() {
        FavoriteFolderForm({
          canSubmit: () => this.current(),
          onBusy: (busy: boolean) => this.onBusy(busy),
          onCreated: (item: FavFolderItem) => this.created(item),
          onCancel: () => { this.creating = false; }
        })
      }.align(Alignment.Top).width('100%').height('100%')
    } else {
      Column({ space: 8 }) {
        Row({ space: 8 }) {
          Text('收藏到').fontSize(18).fontWeight(FontWeight.Medium).layoutWeight(1)
            .fontColor(this.dark ? '#F2F4F8' : '#18191C')
          if (this.ready) {
            Button('＋ 新建收藏夹').id('fav-picker-create').fontSize(14).height(36)
              .fontColor(this.dark ? '#FF9FBA' : '#BF3968')
              .backgroundColor(this.dark ? '#1FFFF2F6' : '#11D34E7E')
              .enabled(!this.saving).onClick(() => { this.creating = true; })
          }
        }.height(44).width('100%')
        if (this.loading) {
          LoadingProgress().width(32).layoutWeight(1)
        } else if (!this.ready) {
          Column({ space: 12 }) {
            Text(this.errorText).fontSize(14).fontColor(this.dark ? '#D0D0D0' : '#61666D').maxLines(2)
            Button('重试').fontSize(14).onClick(() => { this.load(); })
          }.layoutWeight(1).justifyContent(FlexAlign.Center)
        } else if (this.folders.length === 0) {
          Text('还没有收藏夹，先建一个吧').fontSize(14).fontColor(this.dark ? '#D0D0D0' : '#61666D')
            .layoutWeight(1)
        } else {
          List({ space: 4 }) {
            ForEach(this.folders, (item: FavFolderItem) => {
              ListItem() {
                Row({ space: 10 }) {
                  Column({ space: 3 }) {
                    Text(item.title).fontSize(15).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                      .fontColor(this.dark ? '#F2F4F8' : '#18191C')
                    Text(`${item.media_count ?? 0} 个内容${((item.attr ?? 0) & 1) === 1 ? ' · 私密' : ''}`)
                      .fontSize(12).fontColor(this.dark ? '#BFBFBF' : '#61666D')
                  }.layoutWeight(1).alignItems(HorizontalAlign.Start)
                  Text(this.selected.includes(item.id) ? '✓' : '').fontSize(15).fontWeight(FontWeight.Bold)
                    .fontColor(Color.White).width(22).height(22).textAlign(TextAlign.Center).borderRadius(11)
                    .backgroundColor(this.selected.includes(item.id) ? '#D34E7E' : Color.Transparent)
                    .border({ width: 1.2, color: this.selected.includes(item.id) ? '#D34E7E' : '#99888D94' })
                }.width('100%').height(58).padding({ left: 12, right: 12 }).borderRadius(14)
                .backgroundColor(this.selected.includes(item.id) ? '#1AD34E7E' : Color.Transparent)
                .id('fav-picker-folder-' + item.id)
                .accessibilityText(item.title + (this.selected.includes(item.id) ? '，已选中' : '，未选中'))
                .enabled(!this.saving).onClick(() => this.toggle(item.id))
              }
            }, (item: FavFolderItem) => String(item.id))
          }.layoutWeight(1).width('100%').scrollBar(BarState.Auto)
        }
        if (this.ready && this.errorText) {
          Text(this.errorText).fontSize(13).fontColor(this.dark ? '#FFBAC5' : '#BE3252').maxLines(2)
        }
        Row({ space: 12 }) {
          Button('取消').fontSize(15).layoutWeight(1).height(44).fontColor(this.dark ? '#F2F4F8' : '#18191C')
            .backgroundColor(this.dark ? '#19FFFFFF' : '#0D000000').enabled(!this.saving)
            .onClick(() => this.onClose())
          Button(this.saving ? '保存中' : (this.selected.length === 0 && this.changed() ? '取消收藏' : '确认'))
            .id('fav-picker-confirm').fontSize(15).height(44).layoutWeight(2).fontColor(Color.White)
            .backgroundColor('#D34E7E').enabled(this.ready && !this.saving && this.changed())
            .onClick(() => { this.save(); })
        }.width('100%')
      }.width('100%').height('100%').padding({ left: 18, right: 18, top: 6, bottom: 12 + this.bottom })
    }
  }
}
