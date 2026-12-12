import { HOME_CHANNEL_ROW_HEIGHT } from '../utils/HomeHeaderLayout';
import { PageHeader } from './PageHeader';

/** 首页和动态共用渐变模糊和状态栏避让，入口和分页进度由各页自己管理。 */
@Component
export struct BlurChannelHeader {
  @BuilderParam content: () => void;
  @StorageProp('isDarkMode') dark: boolean = true;
  @StorageProp('statusBarHeight') statusBarHeight: number = 0;
  @StorageProp('hideStatusBar') hideStatusBar: boolean = false;

  build() {
    // HDS MINI 默认覆盖状态栏下方 56vp，渐隐末端对齐频道行底边。
    PageHeader({ blurOffsetY: HOME_CHANNEL_ROW_HEIGHT - 56 }) {
      Row() {
        this.content()
      }.width('100%').justifyContent(FlexAlign.Center)
        .padding({ top: this.hideStatusBar ? 0 : Math.max(0, this.statusBarHeight) })
        .linearGradient({ direction: GradientDirection.Bottom, colors: [
          [this.dark ? '#80000000' : '#99FFFFFF', 0],
          [this.dark ? '#55000000' : '#77FFFFFF', 0.7],
          [this.dark ? '#00000000' : '#00FFFFFF', 1]
        ] })
    }
  }
}
