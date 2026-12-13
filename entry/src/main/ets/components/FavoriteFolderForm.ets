import { createFavoriteFolder, FavFolderItem } from '../api/FavoritesApi';

/** 收藏夹列表和视频收藏面板共用。创建文件夹与把视频写入其中是两次独立操作。 */
@Component
export struct FavoriteFolderForm {
  @StorageProp('isDarkMode') dark: boolean = false;
  @StorageProp('navIndicatorHeight') bottom: number = 0;
  @State private title: string = '';
  @State private isPrivate: boolean = true;
  @State private saving: boolean = false;
  @State private errorText: string = '';
  private account: string = '';
  private active: boolean = false;
  onCancel: () => void = () => {};
  onCreated: (folder: FavFolderItem) => void = () => {};
  onBusy: (busy: boolean) => void = () => {};
  canSubmit: () => boolean = () => true;

  aboutToAppear(): void {
    this.active = true;
    this.account = AppStorage.get<string>('biliCookie') ?? '';
  }

  aboutToDisappear(): void {
    this.active = false;
    this.account = '';
  }

  private async submit(): Promise<void> {
    if (this.saving || !this.active || !this.title.trim()) return;
    if (!this.canSubmit() || this.account !== AppStorage.get<string>('biliCookie')) {
      this.errorText = '页面或登录状态已变化，请重新打开';
      return;
    }
    this.saving = true;
    this.onBusy(true);
    this.errorText = '';
    try {
      const folder = await createFavoriteFolder(this.title, this.isPrivate, this.account);
      if (!this.active) return;
      if (!this.canSubmit() || this.account !== AppStorage.get<string>('biliCookie')) {
        this.errorText = '页面已变化，请重新打开确认结果';
        return;
      }
      this.onCreated(folder);
    } catch (e) {
      if (this.active) this.errorText = (e as Error).message || '未能创建，请刷新后重试';
    } finally {
      if (this.active) {
        this.saving = false;
        this.onBusy(false);
      }
    }
  }

  build() {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        Text('新建收藏夹').fontSize(18).fontWeight(FontWeight.Medium).layoutWeight(1).maxLines(1)
          .fontColor(this.dark ? '#F2F4F8' : '#18191C')
        Button('取消').fontSize(14).fontColor(this.dark ? '#DDDDDD' : '#61666D')
          .backgroundColor(Color.Transparent).enabled(!this.saving).onClick(() => this.onCancel())
        Button(this.saving ? '创建中' : '创建').id('fav-folder-submit').fontSize(14)
          .fontColor(Color.White).backgroundColor('#D34E7E')
          .enabled(!this.saving && this.title.trim().length > 0)
          .onClick(() => { this.submit(); })
      }.width('100%').height(44)
      TextInput({ placeholder: '收藏夹名称（最多 20 个字符）', text: this.title })
        .id('fav-folder-title').maxLength(20).fontSize(15).height(48).width('100%')
        .fontColor(this.dark ? '#F2F4F8' : '#18191C')
        .backgroundColor(this.dark ? '#19FFFFFF' : '#0D000000').enabled(!this.saving)
        .onChange((text: string) => { this.title = text; this.errorText = ''; })
        .onSubmit(() => { this.submit(); })
      Row({ space: 10 }) {
        Text(this.isPrivate ? '私密，仅自己可见' : '公开，其他人可见').fontSize(14)
          .fontColor(this.dark ? '#F2F4F8' : '#18191C').layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.isPrivate }).id('fav-folder-private')
          .accessibilityText('设为私密收藏夹').selectedColor('#D34E7E').enabled(!this.saving)
          .onChange((privacy: boolean) => { this.isPrivate = privacy; })
      }.width('100%').height(46)
      if (this.errorText) {
        Text(this.errorText).fontSize(13).fontColor(this.dark ? '#FFBAC5' : '#BE3252')
          .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
      }
    }.width('100%').padding({ left: 18, right: 18, top: 12, bottom: 14 + this.bottom })
  }
}
