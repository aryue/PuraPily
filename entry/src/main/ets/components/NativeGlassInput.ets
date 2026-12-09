import { NativeGlassCapsule } from './NativeGlassCapsule';

/** Measured capsule for flexible input fields and their existing controls. */
@Component
export struct NativeGlassInput {
  @Prop inputHeight: number = 36;
  @Prop cornerRadius: number = -1;
  @Prop refractive: boolean = true;
  @Prop colorInvert: boolean = true;
  @Prop applyShadow: boolean = true;
  /** 关闭态：无模糊的极淡半透明底（连刷关材质时的弹幕输入胶囊用），不挂任何玻璃/模糊。 */
  @Prop clearGlass: boolean = false;
  @BuilderParam content: () => void;
  @State private inputWidth: number = 0;

  build() {
    Row() {
      if (this.clearGlass) {
        Row() { this.content() }
          .width('100%').height(this.inputHeight)
          .borderRadius(this.cornerRadius >= 0 ? this.cornerRadius : this.inputHeight / 2)
          .backgroundColor('#1F000000')
      } else if (!this.refractive) {
        Row() { this.content() }
          .width('100%').height(this.inputHeight)
          .borderRadius(this.cornerRadius >= 0 ? this.cornerRadius : this.inputHeight / 2)
          .backgroundColor('#4D000000')
          .hitTestBehavior(HitTestMode.BLOCK_HIERARCHY)
      } else if (this.inputWidth > 0) {
        NativeGlassCapsule({ capsuleWidth: this.inputWidth, capsuleHeight: this.inputHeight,
          cornerRadius: this.cornerRadius, colorInvert: this.colorInvert, applyShadow: this.applyShadow }) {
          this.content()
        }
      }
    }.width('100%').height(this.inputHeight)
      .onAreaChange((_old: Area, area: Area) => {
        const width = Number(area.width);
        if (width > 0 && Math.abs(width - this.inputWidth) > 0.5) this.inputWidth = width;
      })
  }
}
