import { FeedAvatarImage } from './FeedAvatarImage';
import { FollowGlassButton } from './FollowGlassButton';
import { getCachedPixelMap } from '../utils/ImageCache';

@Component
export struct PlayerCreatorRow {
  @Prop compact: boolean = false;
  @Prop videoId: string = '';
  @Prop face: string = '';
  @Prop name: string = '';
  @Prop stats: string = '';
  @Prop followed: boolean = false;
  onOpenProfile: () => void = () => {};
  onToggleFollow: () => void = () => {};

  build() {
    Row({ space: 10 }) {
      // In feed mode, leave the blank part of the row to the page's tap gesture.
      // Only the avatar and nickname Text open the creator's profile.
      Row({ space: 10 }) {
        if (this.compact) {
          // 连刷模式不占一行关注按钮：把关注角标压到头像底部中央，
          // 未关注＝粉底白色「＋」、已关注＝白底红勾，点击切换关注，头像其余区域仍进 UP 主页。
          Stack({ alignContent: Alignment.Bottom }) {
            FeedAvatarImage({ videoId: this.videoId, face: this.face })
              .onClick(() => this.onOpenProfile())
            Stack({ alignContent: Alignment.Center }) {
              // 加号与对勾统一为 ~1.6vp 的圆头线条，粗细一致。
              if (this.followed) {
                Image($r('app.media.feed_follow_check')).width(10).height(10)
              } else {
                Rect().width(7).height(1.6).borderRadius(1).fill('#FFFFFF')
                Rect().width(1.6).height(7).borderRadius(1).fill('#FFFFFF')
              }
            }
            .width(15).height(15).borderRadius(7.5)
            .backgroundColor(this.followed ? '#FFFFFF' : '#D34E7E')
            .translate({ y: 7 })
            .responseRegion({ x: -8, y: -8, width: 31, height: 31 })
            .onClick(() => this.onToggleFollow())
            .accessibilityText(this.followed ? '取消关注' : '关注')
            .id('feed-avatar-follow-badge')
          }.width(34).height(34)
        } else {
          // 详情页简介头部仍按原来的 URL 渲染，不参与连刷的位图交接。
          Image(getCachedPixelMap(this.face) ?? this.face)
            .width(28).height(28).borderRadius(20).objectFit(ImageFit.Cover)
        }
        Column({ space: 3 }) {
          Text(this.name).fontSize(this.compact ? 14 : 13)
            .fontColor(this.compact ? '#FFFFFF' : '#D34E7E').maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .onClick(() => this.onOpenProfile())
          if (!this.compact && this.stats) {
            Text(this.stats)
              .fontSize(10).fontColor('#757A81').maxLines(1)
          }
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      }.layoutWeight(1).height(this.compact ? 34 : 28)
        .onClick(() => this.onOpenProfile())
        .hitTestBehavior(this.compact ? HitTestMode.None : HitTestMode.Default)
      if (!this.compact) {
        FollowGlassButton({ followed: this.followed, buttonWidth: 72, buttonHeight: 26, fontSize: 12,
          accent: this.followed ? '#45494F' : '#D34E7E', fill: this.followed ? '#45494F' : '#D34E7E',
          onActivate: () => this.onToggleFollow() })
      }
    }.width('100%').height(this.compact ? 54 : 62)
  }
}
