import { GlassMaterial } from '../utils/GlassMaterial';
import { primaryTextColor, tertiaryTextColor } from '../utils/SurfaceColors';

@Component
export struct SearchSuggestions {
  @Prop words: string[] = [];
  @StorageProp('isDarkMode') dark: boolean = true;
  onSelect: (word: string) => void = () => {};

  build() {
    Column() {
      ForEach(this.words, (word: string) => {
        Row({ space: 10 }) {
          Image($r('app.media.ic_public_search_filled')).width(14).height(14).fillColor(tertiaryTextColor(this.dark))
          Text(word).fontSize(14).fontColor(primaryTextColor(this.dark))
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }.width('100%').height(40).padding({ left: 12, right: 12 }).justifyContent(FlexAlign.Center)
          .onClick(() => this.onSelect(word))
      }, (word: string) => word)
    }.width('100%').borderRadius(20).backgroundBlurStyle(GlassMaterial.fallbackBlur('panel')).clip(true)
  }
}
