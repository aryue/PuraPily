import { FullImagePreview } from './FullImagePreview';
import { originalImageUrl, previewThumbnailUrl } from '../utils/ImageUrl';
import { CommentContent, CommentMember, CommentPicture, searchByType } from '../api/BilibiliApi';
import { commentTextSegments, CommentTextSegment } from '../utils/CommentText';
import { videoTimestampInRange } from '../utils/VideoTimestamp';
import { AppNavigation } from '../services/AppNavigation';
import { logWarn } from '../utils/Logger';

let commentPictureDragOwner: CommentContentRenderer | undefined;

export function isCommentImagePreviewVisible(): boolean {
  return AppStorage.get<boolean>('commentImagePreviewVisible') === true;
}

export function isCommentPictureDragAutoScroll(source: ScrollSource): boolean {
  // ArkUI 的拖拽边缘滚动以轴输入上报。
  return commentPictureDragOwner !== undefined && source === ScrollSource.OTHER_USER_INPUT;
}

/**
 * 评论内容渲染组件
 * 支持：
 * 1. 表情图片渲染（替换 [doge] 等表情文本）
 * 2. 评论配图渲染（点击图片全屏预览）
 */
@Component
export struct CommentContentRenderer {
  @Prop content: CommentContent | null = null;
  @Prop fontSize: number = 13;
  @Prop textColor: ResourceColor = Color.White;
  @Prop maxLines: number = 999;
  @Prop isCenter: boolean = false;
  /** 回复预览使用同一个富文本段落，换行从内容区左侧开始。 */
  @Prop textPrefix: string = '';
  @Prop textPrefixSuffix: string = '';
  @Prop prefixIsUp: boolean = false;
  @Prop prefixColor: ResourceColor = '#00A1D6';
  @Prop showPictures: boolean = true;
  onPrefixTap?: () => void;
  resolveReplyParent?: () => Promise<CommentMember | null>;
  onTextTap?: () => void;
  onTimestampTap?: (seconds: number) => void;
  @Prop timestampDuration: number = 0;
  onTextLongPress?: () => void;
  @StorageProp('isDarkMode') isDarkMode: boolean = false;
  private mentionRequest: number = 0;
  /** ⭐ 缩略图组件 id 唯一前缀（评论 rpid 等）：多评论实例下避免 getRectangleById 取错缩略图矩形 */
  @Prop thumbIdPrefix: string = '';
  /**
   * ⭐ 单图的"适配框"（内容可用宽 / 高度上限，vp）。任一为 0 = 不启用（默认；动态页/详情页不变）。
   *
   * 语义是**按比例缩进框里**，不是裁切：
   *   高度(按原比例) ≤ 上限 → 原样铺满整宽，小图/横图完全不变；
   *   超过上限            → 高度取上限、宽度按比例缩并居中，**整张图仍完整可见**，不裁切、不加胶囊。
   *
   * 为什么要它：判定"超长图"的阈值是 h/w > 16/9，于是 1:1 / 4:5 / 3:4 这些最常见的手机照片全落在
   * "普通图"档、按原比例铺满整宽 —— 1:1 就约一个屏宽高，3:4 接近 480vp。
   *
   * ⚠️ 实现取巧：本组件图片尺寸由 `.aspectRatio(原图比例)` 决定，高度 = 宽 ÷ 比例，
   *    所以"限制高度"只需限制**宽度**（高度会自动跟着缩），不必写两套尺寸表达式。
   */
  @Prop picBoxW: number = 0;
  /** 单图高度上限（vp）；与 picBoxW 同时 > 0 才生效 */
  @Prop picBoxH: number = 0;
  @StorageLink('cardBorderRadius') cardBorderRadius: number = 20;

  @State showPreview: boolean = false;
  private ownsPreviewPlayback: boolean = false;
  @State previewImageUrls: string[] = [];
  @State previewThumbnails: string[] = [];
  @State previewIndex: number = 0;
  /** 一镜到底起点矩形（点击的缩略图相对窗口的 vp 坐标/尺寸；点击时由 getRectangleById 填充） */
  @State previewOriginX: number = 0;
  @State previewOriginY: number = 0;
  @State previewOriginW: number = 0;
  @State previewOriginH: number = 0;
  /** ⭐ 每张预览图对应的缩略图组件 id（与 previewImageUrls 对齐）：滑动切图后关闭时按当前 previewIndex 重新捕获飞回矩形 */
  @State previewThumbIds: string[] = [];

  private openPicture(index: number): void {
    const pics = this.content?.pictures ?? [];
    if (this.showPreview || !pics[index]?.img_src) return;
    this.previewImageUrls = pics.map(pic => originalImageUrl(pic.img_src));
    this.previewThumbnails = pics.map(pic => previewThumbnailUrl(pic.img_src, 512));
    this.previewThumbIds = pics.map((_: CommentPicture, i: number) => 'comment_thumb_' + this.thumbIdPrefix + '_' + i);
    this.previewIndex = index;
    this.captureThumbRect(this.previewThumbIds[index]);
    this.ownsPreviewPlayback = true;
    AppStorage.setOrCreate('commentImagePreviewVisible', true);
    this.showPreview = true;
  }

  /** 通过组件 id 获取缩略图相对窗口矩形并转 vp；失败时置 0（退回中心缩放） */
  private captureThumbRect(thumbId: string): void {
    try {
      const info = this.getUIContext().getComponentUtils().getRectangleById(thumbId);
      this.previewOriginX = this.getUIContext().px2vp(info.windowOffset.x);
      this.previewOriginY = this.getUIContext().px2vp(info.windowOffset.y);
      this.previewOriginW = this.getUIContext().px2vp(info.size.width);
      this.previewOriginH = this.getUIContext().px2vp(info.size.height);
    } catch (e) {
      this.previewOriginX = 0;
      this.previewOriginY = 0;
      this.previewOriginW = 0;
      this.previewOriginH = 0;
    }
  }

  aboutToDisappear(): void {
    this.mentionRequest++;
    this.endPictureDrag();
    this.finishPreviewPlayback();
  }

  private finishPreviewPlayback(): void {
    if (!this.ownsPreviewPlayback) return;
    this.ownsPreviewPlayback = false;
    AppStorage.setOrCreate('commentImagePreviewVisible', false);
  }

  private onPicturePreDrag(status: PreDragStatus): void {
    if (status === PreDragStatus.READY_TO_TRIGGER_DRAG_ACTION || status === PreDragStatus.PREVIEW_LIFT_STARTED) {
      commentPictureDragOwner = this;
    } else if (status === PreDragStatus.ACTION_CANCELED_BEFORE_DRAG ||
      status === PreDragStatus.PREVIEW_LANDING_FINISHED) {
      this.endPictureDrag();
    }
  }

  private endPictureDrag(): void {
    if (commentPictureDragOwner === this) commentPictureDragOwner = undefined;
  }

  build() {
    Column() {
      if (this.textPrefix || this.content?.message) {
        this.renderMessageWithEmotes()
      }

      // 渲染评论配图
      if (this.showPictures && this.content?.pictures && this.content.pictures.length > 0) {
        this.renderPictures()
        FullImagePreview({
          isShow: $showPreview,
          previewUrls: this.previewImageUrls,
          thumbnailUrls: this.previewThumbnails,
          thumbIds: this.previewThumbIds,
          initialIndex: this.previewIndex,
          originX: $previewOriginX,
          originY: $previewOriginY,
          originW: $previewOriginW,
          originH: $previewOriginH,
          // 影片应保持播放直到封面彻底退场（含系统返回）。
          onPreviewDisappear: () => { this.finishPreviewPlayback(); }
        })
      }
    }
    .width('100%')
    .alignItems(this.isCenter ? HorizontalAlign.Center : HorizontalAlign.Start)
  }

  @Builder
  renderMessageWithEmotes() {
    Row() {
    Text() {
      if (this.textPrefix) {
        Span(this.textPrefix).fontColor(this.prefixColor)
          .onClick(() => { this.onPrefixTap?.(); })
        if (this.prefixIsUp) {
          Span(' ')
          ImageSpan($r('app.media.comment_up_badge'))
            .width(this.fontSize * 1.25).height(this.fontSize * 0.85)
            .verticalAlign(ImageSpanAlignment.CENTER).objectFit(ImageFit.Contain)
        }
        Span(this.textPrefixSuffix).fontColor(this.prefixColor)
          .onClick(() => { this.onTextTap?.(); })
      }
      ForEach(commentTextSegments(this.content, !!this.onTimestampTap), (seg: CommentTextSegment) => {
        if (seg.emoteUrl) {
          ImageSpan(seg.emoteUrl)
            .width(this.fontSize * 1.35)
            .height(this.fontSize * 1.35)
            .verticalAlign(ImageSpanAlignment.CENTER)
            .objectFit(ImageFit.Contain)
            .onClick(() => { this.onTextTap?.(); })
        } else if (seg.mention) {
          Span(seg.text).fontColor(this.isDarkMode ? '#4FA9DD' : '#008AC5')
            .onClick(() => { this.openMention(seg); })
        } else if (seg.seconds !== undefined && videoTimestampInRange(seg.seconds, this.timestampDuration)) {
          Span(seg.text).fontColor(this.isDarkMode ? '#4FA9DD' : '#008AC5')
            .onClick(() => { if (seg.seconds !== undefined) this.onTimestampTap?.(seg.seconds); })
        } else {
          Span(seg.text).fontColor(this.textColor)
            .onClick(() => { this.onTextTap?.(); })
        }
      }, (seg: CommentTextSegment, index: number) => `${index}_${seg.text}_${seg.emoteUrl ?? ''}_${seg.mid ?? 0}`)
    }
    .fontSize(this.fontSize)
    .fontColor(this.textColor)
    .lineHeight(this.fontSize * 1.6)
    .textAlign(this.isCenter ? TextAlign.Center : TextAlign.Start)
    .maxLines(this.maxLines)
    .textOverflow({ overflow: TextOverflow.Ellipsis })
    .width('100%')
    }.width('100%')
      .onClick(() => { this.onTextTap?.(); })
      .gesture(LongPressGesture().onAction(() => { this.onTextLongPress?.(); }))
  }

  /** 是否为超长图（高/宽 > 16:9）：单图时用 3:4 竖版展示并显示「长图」标识 */
  private isTallPicture(pic: CommentPicture): boolean {
    return pic.img_width > 0 && pic.img_height > 0 && pic.img_height / pic.img_width > 16 / 9;
  }

  /** 原图宽高比（宽/高）：超长图按原比例撑高后，由外层容器裁剪出顶部区域 */
  private originalPictureRatio(pic: CommentPicture): number {
    if (pic.img_width > 0 && pic.img_height > 0) return pic.img_width / pic.img_height;
    return 1;
  }

  /** 单图宽高比：普通图按原比例完整显示；超长图（高/宽 > 16:9）用 3:4 竖版展示 */
  private singlePictureRatio(pic: CommentPicture): number {
    if (this.isTallPicture(pic)) return 3 / 4;
    if (pic.img_width > 0 && pic.img_height > 0) return pic.img_width / pic.img_height;
    return 16 / 9;
  }
  /**
   * ⭐ 单图宽度：启用适配框时取 `min(可用宽, 高度上限 × 原图比例)`（高度由 aspectRatio 自动跟着缩），
   * 未启用时维持原来的铺满整宽。
   */
  private singlePicWidth(pic: CommentPicture): number | string {
    if (this.picBoxW <= 0 || this.picBoxH <= 0) return '100%';
    const r = this.originalPictureRatio(pic);
    const raw = (pic.img_width > 0 && pic.img_height > 0) ? Math.max(0.05, r) : 16 / 9;
    return Math.min(this.picBoxW, this.picBoxH * raw);
  }


  /**
   * 单图（动态页同款）：普通图按原比例完整显示；超长图用 3:4 竖版 + 顶部对齐裁剪 + 底部「长图」胶囊
   * 顶部对齐实现：内层 Image 按原图比例撑高，外层 Stack 固定 3:4 并 clip + alignContent(Top) 裁剪出顶部
   */
  @Builder
  renderSinglePicture(pic: CommentPicture) {
    Stack() {
      // 缩略图（按原图比例撑高）
      Image(previewThumbnailUrl(pic.img_src, 512))
        .dragPreviewOptions({}, { enableEdgeAutoScroll: false })
        .onPreDrag((status: PreDragStatus) => this.onPicturePreDrag(status))
        .onDragEnd(() => this.endPictureDrag())
        .width('100%')
        .aspectRatio(this.originalPictureRatio(pic))
        .objectFit(ImageFit.Cover)
      // 超长图底部「长图」胶囊（点击穿透，不拦截图片点击）
      if (this.isTallPicture(pic)) {
        Column() {
          Blank()
          Text('长图')
            .fontSize(13)
            .fontColor(Color.White)
            .fontWeight(FontWeight.Medium)
            .padding({ left: 16, right: 16, top: 6, bottom: 6 })
            .borderRadius(14)
            .backgroundColor('rgba(0, 0, 0, 0.45)')
            .margin({ bottom: 10 })
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.End)
        .alignItems(HorizontalAlign.Center)
        .hitTestBehavior(HitTestMode.None)
      }
    }
    // ⭐ 播放页竖屏评论区：按适配框缩（见 picBoxW 注释）；未启用时仍是铺满整宽
    .width(this.singlePicWidth(pic))
    .aspectRatio(this.singlePictureRatio(pic))
    .alignContent(Alignment.Top)
    .margin({ top: 8 })
    .clip(true)
    .borderRadius(Math.round(this.cardBorderRadius * 0.4))
    // 点击图片全屏预览（一镜到底从该缩略图矩形飞入）
    .id(`comment_thumb_${this.thumbIdPrefix}_0`)
    .onClick(() => { this.openPicture(0); })
  }

  @Builder
  renderPictures() {
    if ((this.content?.pictures?.length ?? 0) === 1) {
      this.renderSinglePicture((this.content?.pictures ?? [])[0])
    } else {
      Row() {
        ForEach(this.content?.pictures?.slice(0, 3) ?? [], (pic: CommentPicture, index: number) => {
          Stack() {
            // 缩略图
            Image(previewThumbnailUrl(pic.img_src, 512))
              .dragPreviewOptions({}, { enableEdgeAutoScroll: false })
              .onPreDrag((status: PreDragStatus) => this.onPicturePreDrag(status))
              .onDragEnd(() => this.endPictureDrag())
              .width('100%')
              .height('100%')
              .objectFit(ImageFit.Cover)
              .borderRadius(Math.round(this.cardBorderRadius * 0.4))

            // 第3张 + 还有更多 → 灰色蒙层 + plus图标
            if (index === 2 && (this.content?.pictures?.length ?? 0) > 3) {
              Column() {
                Image($r('app.media.plus'))
                  .width(24)
                  .height(24)
                  .fillColor(Color.White)
                Text(`+${(this.content?.pictures?.length ?? 0) - 3}`)
                  .fontSize(13)
                  .fontColor(Color.White)
                  .fontWeight(FontWeight.Bold)
                  .margin({ top: 2 })
              }
              .width('100%')
              .height('100%')
              .justifyContent(FlexAlign.Center)
              .alignItems(HorizontalAlign.Center)
              .backgroundColor('rgba(0, 0, 0, 0.55)')
              .borderRadius(Math.round(this.cardBorderRadius * 0.4))
            }
          }
          .layoutWeight(1)
          .aspectRatio(1)
          .margin({
            right: index < 2 ? 6 : 0,
            top: 8
          })
          .clip(true)
          .borderRadius(Math.round(this.cardBorderRadius * 0.4))
          // 点击图片全屏预览（左右滑动切换；一镜到底从该缩略图矩形飞入）
          .id(`comment_thumb_${this.thumbIdPrefix}_${index}`)
          .onClick(() => { this.openPicture(index); })
        }, (pic: CommentPicture, index: number) => `thumb_${this.thumbIdPrefix}_${index}_${previewThumbnailUrl(pic.img_src, 512)}`)
      }
      .width('100%')
    }
  }

  private async openMention(segment: CommentTextSegment): Promise<void> {
    const request = ++this.mentionRequest;
    let name = segment.text.substring(1);
    let mid = segment.mid ?? 0;
    try {
      if (!(mid > 0) && segment.replyPrefix && this.resolveReplyParent) {
        const parent = await this.resolveReplyParent();
        if (request !== this.mentionRequest) return;
        if (parent && Number(parent.mid) > 0) {
          mid = Number(parent.mid);
          name = parent.uname;
        }
      }
      if (!(mid > 0)) {
        const users = await searchByType(name, 'bili_user');
        if (request !== this.mentionRequest) return;
        const exact = users.find(user => user.ownerName.replace(/<\/?em\b[^>]*>/gi, '') === name);
        mid = Number(exact?.ownerMid ?? 0);
      }
      if (Number.isSafeInteger(mid) && mid > 0) {
        await AppNavigation.pushUrl({ url: 'pages/UpSpacePage', params: { mid, upName: name } });
        return;
      }
    } catch (err) { logWarn(`[CommentContentRenderer] 打开被提及用户失败: ${err}`); }
    if (request === this.mentionRequest) this.getUIContext().getPromptAction().showToast({ message: '暂时无法打开该用户空间' });
  }
}
