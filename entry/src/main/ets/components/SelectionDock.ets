import { NativeComposerSurface } from './NativeComposerSurface';
import { GlassMaterial } from '../utils/GlassMaterial';

const ACCENT: string = '#FB7299';
const DANGER: string = '#E44654';

/** Shared only by managed lists. The page owns selection, confirmation and mutations. */
@Component
export struct SelectionDock {
  @Prop allSelected: boolean = false;
  @Prop selectedCount: number = 0;
  @Prop busy: boolean = false;
  @Prop label: string = '删除';
  @StorageProp('isDarkMode') private dark: boolean = true;
  @StorageProp('navIndicatorHeight') private bottomInset: number = 0;
  private readonly immersiveBar: boolean = GlassMaterial.supported();
  onSelectAll: () => void = () => {};
  onConfirm: () => void = () => {};

  build() {
    Column() {
      NativeComposerSurface({ allCorners: true, rounding: 26, active: this.immersiveBar }) {
        Row({ space: 4 }) {
          Row({ space: 6 }) {
            Stack() {
              if (this.allSelected) {
                Image($r('app.media.ref_check')).width(14).height(14).fillColor(Color.White)
              }
            }.width(20).height(20).borderRadius(10)
              .border({ width: 1, color: this.allSelected ? ACCENT : '#969DA7' })
              .backgroundColor(this.allSelected ? ACCENT : Color.Transparent)
            Text(this.allSelected ? '取消全选' : '全选').fontSize(14).maxFontScale(1.35)
              .fontColor(this.dark ? '#F2F4F8' : '#18191C').maxLines(1).flexShrink(1)
          }.height(46).flexShrink(1).accessibilityGroup(true).accessibilitySelected(this.allSelected)
            .enabled(!this.busy).opacity(this.busy ? 0.45 : 1)
            .onClick(() => { if (!this.busy) this.onSelectAll(); })
          Blank()
          Text(this.busy ? '处理中…' : this.label).fontSize(14).maxFontScale(1.35).maxLines(1)
            .fontColor(this.dark ? '#FF7885' : '#C43144').fontWeight(FontWeight.Medium)
            .padding({ left: 12, right: 12 }).height(46)
            .enabled(!this.busy && this.selectedCount > 0)
            .opacity(!this.busy && this.selectedCount > 0 ? 1 : 0.45)
            .onClick(() => { if (!this.busy && this.selectedCount > 0) this.onConfirm(); })
        }.width('100%').height(52).padding({ left: 16, right: 12 }).borderRadius(26)
          .backgroundBlurStyle(this.immersiveBar ? BlurStyle.NONE : GlassMaterial.fallbackBlur('headerRegular'))
          .backgroundColor(this.immersiveBar ? Color.Transparent : GlassMaterial.fallbackColor('headerRegular', this.dark))
          .hitTestBehavior(HitTestMode.BLOCK_HIERARCHY)
      }
    }.width('100%').constraintSize({ maxWidth: 496 }).padding({ left: 12, right: 12 })
      .margin({ bottom: this.bottomInset + 8 })
  }
}

@Component
export struct SwipeDelete {
  @StorageProp('cardListMargin') private cardListMargin: number = 12;
  @Prop label: string = '删除';
  onConfirm: () => void = () => {};

  build() {
    // ListItem includes the half-gap above and below VideoListItem. Keep those gutters transparent and untappable.
    Column() {
      Row() {
        Image($r('app.media.trash')).width(23).height(23).fillColor(Color.White)
      }.width('100%').layoutWeight(1).backgroundColor(DANGER).borderRadius(8)
        .justifyContent(FlexAlign.Center).accessibilityText(this.label)
        .id('watch-list-swipe-delete').onClick(() => this.onConfirm())
    }.width(72).height('100%')
      .padding({ top: this.cardListMargin / 2, bottom: this.cardListMargin / 2 })
  }
}
