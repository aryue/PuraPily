import { GlassMaterial } from '../utils/GlassMaterial';
import { NativeGlassSurface } from './NativeGlassSurface';
import { uiMaterial } from '@kit.ArkUI';

/** Header actions share the unified glass surface without reading content-card preferences. */
@Component
export struct HeaderGlassControl {
  @Prop controlWidth: number = 40;
  @Prop controlHeight: number = 40;
  @Prop controlId: string = 'header-action-glass';
  @Prop label: string = '';
  @Prop actionEnabled: boolean = true;
  @Prop onGlassHeader: boolean = false;
  @Prop scrolling: boolean = false;
  @Prop untinted: boolean = false;
  /** false = 不画玻璃底板（连刷顶部控件关材质时），只保留图标与点击热区。 */
  @Prop material: boolean = true;
  @State private held: boolean = false;
  @BuilderParam content: () => void;
  onActivate: () => void = () => {};
  @StorageLink('isDarkMode') dark: boolean = true;
  @State private supported: boolean = false;
  private headerUsesFilter: boolean = false;

  aboutToAppear(): void {
    this.supported = GlassMaterial.supported();
    if (this.onGlassHeader && this.supported) {
      try {
        this.headerUsesFilter = uiMaterial.getGlobalMaterialLevel() !== uiMaterial.MaterialLevel.SMOOTH;
      } catch (_) {}
    }
  }

  @Builder
  private glassButton(insideScope: boolean) {
    NativeGlassSurface({
      surfaceWidth: this.controlWidth, surfaceHeight: this.controlHeight,
      radius: this.controlHeight / 2, kind: 'control', dark: this.dark,
      supported: insideScope, useTint: this.untinted, tintColor: Color.Transparent, attachPress: true,
      insetX: insideScope ? 16 : 0, insetY: insideScope ? 16 : 0,
      onActivate: () => { if (this.actionEnabled) this.onActivate(); }
    }) { this.content() }
  }

  private useHeaderBackdrop(): boolean {
    return this.scrolling && !this.held;
  }

  @Builder
  private headerButton() {
    Stack() {
      // The native hit target stays mounted while the feed moves behind the header.
      Stack({ alignContent: Alignment.TopStart }) {
        NativeGlassSurface({ surfaceWidth: this.controlWidth, surfaceHeight: this.controlHeight,
          radius: this.controlHeight / 2, kind: 'control', dark: this.dark, supported: true, attachPress: true,
          useTint: this.untinted, tintColor: Color.Transparent,
          onActivate: () => { if (this.actionEnabled) this.onActivate(); } }) {
          // 原生按压形变只作用于材质子树，前景必须和玻璃一起移动。
          if (!this.useHeaderBackdrop()) {
            this.content()
          }
        }
      }.width(this.controlWidth).height(this.controlHeight).opacity(this.useHeaderBackdrop() ? 0 : 1)
      if (this.useHeaderBackdrop()) {
        Row().width(this.controlWidth).height(this.controlHeight).borderRadius(this.controlHeight / 2)
          // The regular header supplies the live blur. This translucent fill and hairline outline the dark capsule.
          .backgroundColor('#40404345')
          .border({ width: '1px', color: { top: '#59FFFFFF', bottom: '#30FFFFFF', left: '#40FFFFFF', right: '#40FFFFFF' } })
          .hitTestBehavior(HitTestMode.None).accessibilityLevel('no')
        Stack() { this.content() }.width(this.controlWidth).height(this.controlHeight)
          .hitTestBehavior(HitTestMode.None)
      }
    }.width(this.controlWidth).height(this.controlHeight).position({ x: 16, y: 16 })
      .onTouch((event: TouchEvent) => {
        if (event.type === TouchType.Down) this.held = true;
        if (event.type === TouchType.Up || event.type === TouchType.Cancel) this.held = false;
      })
  }

  @Builder
  private nativeButton() {
    Stack({ alignContent: Alignment.TopStart }) {
      if (this.headerUsesFilter && this.dark) {
        this.headerButton()
      } else {
        this.glassButton(true)
      }
    }.width(this.controlWidth + 32).height(this.controlHeight + 32)
  }

  @Builder
  private plainButton() {
    Stack({ alignContent: Alignment.Center }) {
      this.content()
    }.width(this.controlWidth).height(this.controlHeight).borderRadius(this.controlHeight / 2)
      .onClick(() => { if (this.actionEnabled) this.onActivate(); })
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      if (!this.material) {
        this.plainButton()
      } else if (this.supported) {
        Navigation() { Column().height(0) }
          .width(this.controlWidth + 32).height(this.controlHeight + 32).position({ x: -16, y: -16 }).mode(NavigationMode.Stack)
          .title({ builder: this.nativeButton, height: this.controlHeight + 32 }, {
            barStyle: BarStyle.STACK, backgroundColor: Color.Transparent, backgroundBlurStyle: BlurStyle.NONE
          })
          .hideBackButton(true).hideToolBar(true).backgroundColor(Color.Transparent).clip(false)
      } else {
        this.glassButton(false)
      }
    }.width(this.controlWidth).height(this.controlHeight).clip(false).id(this.controlId)
      .opacity(this.actionEnabled ? 1 : 0.4)
      .accessibilityText(this.label).accessibilityLevel('yes')
  }
}
