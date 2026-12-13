import { PreviewImageActions } from './PreviewImageActions';
import { StatusBarUtils } from '../utils/StatusBarUtils';
// FullImagePreview.ets — 通用全屏图片预览组件（抽取自 CommentContentRenderer）
// 未缩放：Swiper 左右滑动 + PinchGesture 双指缩放 + TapGesture 单击关闭
// 缩放中：Tap(Exclusive) 关闭 + Pan/Pinch(Parallel) 平移/缩放，左上角 minimap 缩略图导航 + 视口指示器
// 用法：
//   FullImagePreview({ isShow: $showPreview, previewUrls: this.previewImageUrls, initialIndex: this.previewIndex })
import { curves, window, display } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { logWarn } from '../utils/Logger';

/**
 * 通用全屏图片预览
 * @param isShow 是否显示（@Link 双向绑定，父组件用 $xxx 传入）
 * @param previewUrls 预览图片 URL 列表（原图）
 * @param initialIndex 打开时初始显示第几张（0 起）
 */
@Component
export struct FullImagePreview {
  /** @Watch 必须叠加在状态变量上（不能装饰方法）：打开时回调 onShowChange 重置状态 */
  @Link @Watch('onShowChange') isShow: boolean;
  @Prop previewUrls: string[];
  /** 与原图按索引对齐；未传缩略图的入口（如私聊）仍为纯浏览。 */
  @Prop thumbnailUrls: string[] = [];
  onPreviewDisappear?: () => void;
  @State private actionsUrl: string = '';
  @State private decodedOriginals: number[] = [];
  @State private failedIndex: number = -1;
  @State private gallerySession: number = 0;
  private readonly swiperController: SwiperController = new SwiperController();
  /** ⭐ 每张预览图对应的缩略图组件 id（与 previewUrls 对齐）：滑动切图后关闭时按当前 previewIndex 重新捕获飞回矩形 */
  @Prop thumbIds: string[] = [];
  /** ⭐ initialIndex 变化时回调 onInitialIndexChange：预览已开（isShow=true）时同步索引，避免快速连续点击显示旧图 */
  @Prop @Watch('onInitialIndexChange') initialIndex: number = 0;
  /** ⭐ 起点矩形（缩略图相对窗口的 vp 坐标与尺寸，用于一镜到底飞入飞回；全 0 时退化为中心缩放）
   *    ⚠️ 用 @Link 而非 @Prop：@Watch('isShow') 回调触发时 @Prop 可能尚未更新到新值（读到上一次的矩形），
   *      @Link 为引用传递，回调中读到的是父组件最新值 */
  @Link originX: number;
  @Link originY: number;
  @Link originW: number;
  @Link originH: number;

  /** ⭐ 沉浸式全屏页面（横屏/全屏布局，状态栏应一直隐藏）：true 时预览关闭不恢复状态栏（保持隐藏） */
  @Prop immersiveMode: boolean = false;

  /** 当前预览的图片索引（@Watch：页码变化时播放淡入上移动画） */
  @State @Watch('onPreviewIndexChange') previewIndex: number = 0;
  /** 图片缩放倍数（1.0=原始，8.0=最大） */
  @State zoomScale: number = 1.0;
  /** 手势开始时保存的缩放倍数 */
  private zoomScaleStart: number = 1.0;
  /** 图片平移偏移量（缩放后拖动用） */
  @State offsetX: number = 0;
  @State offsetY: number = 0;
  /** 手势开始时保存的偏移量 */
  private panStartX: number = 0;
  private panStartY: number = 0;
  // 预加载会先回调相邻图，按 URL 缓存宽高比，只有当前图参与边界计算。
  private readonly imageAspects: Map<string, number> = new Map<string, number>();
  @State private imageAspect: number = 0;
  private pinching: boolean = false;
  private rebasePan: boolean = false;
  private pinchAnchorX: number = 0;
  private pinchAnchorY: number = 0;
  /** 预览区域实际尺寸（用于计算拖动边界） */
  @State viewWidth: number = 360;
  @State viewHeight: number = 780;
  /** 一镜到底：飞入/飞回 X 偏移（起点矩形中心 → 全屏中心） */
  @State flyOffsetX: number = 0;
  /** 一镜到底：飞入/飞回 Y 偏移 */
  @State flyOffsetY: number = 0;
  /** 一镜到底：飞入/飞回缩放（起点尺寸 → 全屏） */
  @State flyScale: number = 1.0;
  /** 一镜到底：图片是否已启动飞入（防多 Image onComplete 重复触发；每次打开重置） */
  @State flyInStarted: boolean = false;
  /** 预览图片是否已解码完成（未完成时显示加载指示器，避免解码期间空白像卡住） */
  @State previewImgLoaded: boolean = false;
  /** 滚轮计数器：上一页码（用于旧数字滚出） */
  @State lastPageIndex: number = 0;
  /** 滚轮计数器：新数字滚入偏移（20→0） */
  @State newNumOffsetY: number = 0;
  /** 滚轮计数器：新数字不透明度（0→1） */
  @State newNumOpacity: number = 1.0;
  /** 滚轮计数器：旧数字滚出偏移（0→-20） */
  @State oldNumOffsetY: number = 0;
  /** 滚轮计数器：旧数字不透明度（1→0） */
  @State oldNumOpacity: number = 0;

  /** 页码变化时播放滚轮动画：新数字从下方滚入 + 旧数字向上滚出 */
  onPreviewIndexChange(_propName: string): void {
    this.newNumOffsetY = 20;
    this.newNumOpacity = 0;
    this.oldNumOffsetY = 0;
    this.oldNumOpacity = 1;
    animateTo({
      expectedFrameRateRange: { min: 60, max: 120, expected: 120 },
      duration: 250,
      curve: Curve.EaseInOut,
      onFinish: () => {
        // 动画结束才更新旧值，避免旧数字中途变新值造成重影
        this.lastPageIndex = this.previewIndex;
        this.oldNumOpacity = 0;
      }
    }, () => {
      this.newNumOffsetY = 0;
      this.newNumOpacity = 1;
      this.oldNumOffsetY = -20;
      this.oldNumOpacity = 0;
    });
  }

  /** 打开时重置状态（同步初始索引；由 @Link @Watch 在 isShow 变化时调用） */
  onShowChange(_propName: string): void {
    this.actionsUrl = '';
    if (this.isShow) {
      this.gallerySession++;
      this.decodedOriginals = [];
      this.failedIndex = -1;
      // ⭐ 预览打开：隐藏状态栏（沉浸式全屏），关闭时恢复
      this.setSystemBarsVisible(false);
      this.imageAspects.clear();
      this.previewIndex = this.initialIndex;
      this.resetPose();
      // ⭐ 一镜到底飞入动画在图片 onComplete（解码完成、可显示）时启动：
      //   原图解码可能慢于动画（日志实证 ~400ms vs 动画 ~300ms），若动画先跑完，
      //   图片解码完成后以全屏突然出现；onComplete 保证图片可见时才开始飞入
      this.flyInStarted = false;
      this.previewImgLoaded = false;
      // @Link 先于 @Prop 通知，等本帧的新图列表/初始索引到齐后同步复用的 Swiper。
      const session = this.gallerySession;
      setTimeout(() => {
        if (this.isShow && session === this.gallerySession && this.previewUrls.length > 0) {
          this.swiperController.changeIndex(this.initialIndex, false);
        }
      }, 0);
    } else {
      // ⭐ 预览关闭：沉浸式页面重新隐藏状态栏（setSystemBarsVisible(false)——防旋转/系统重置后状态栏显示，
      //   ⚠️ 仅"不恢复"不够，旋转后系统会把状态栏重置为显示）；非沉浸式恢复状态栏
      this.setSystemBarsVisible(!this.immersiveMode);
      this.flyInStarted = false;
      // 收起：图片从全屏（0/0/1.0）飞回缩略图矩形起点（配合 contentCover 淡出）
      const o = this.calcFlyOrigin();
      animateTo({ expectedFrameRateRange: { min: 60, max: 120, expected: 120 }, curve: curves.interpolatingSpring(0, 1, 228, 22) }, () => {
        this.flyOffsetX = o[0];
        this.flyOffsetY = o[1];
        this.flyScale = o[2];
      });
    }
  }

  /** 图片解码完成（可显示）后调用：隐藏加载指示器、从缩略图矩形起点飞入全屏；防重复触发 */
  private playFlyIn(): void {
    if (this.flyInStarted) return;
    this.flyInStarted = true;
    this.previewImgLoaded = true;
    const o = this.calcFlyOrigin();
    this.flyOffsetX = o[0];
    this.flyOffsetY = o[1];
    this.flyScale = o[2];
    animateTo({ expectedFrameRateRange: { min: 60, max: 120, expected: 120 }, curve: curves.interpolatingSpring(0, 1, 228, 22) }, () => {
      this.flyOffsetX = 0;
      this.flyOffsetY = 0;
      this.flyScale = 1.0;
    });
  }

  /** 计算图片起点（缩略图矩形中心→全屏中心偏移 + 尺寸缩放）；返回 [offX, offY, scale]，无起点矩形时退化为 0.6 中心缩放 */
  private calcFlyOrigin(): number[] {
    const vw = this.viewWidth - 32;
    const vh = this.viewHeight - 32;
    // ⭐ 滑动切图后按当前 previewIndex 重新捕获对应缩略图矩形（飞回当前显示图的位置，而非点击时那张）
    let ox = this.originX;
    let oy = this.originY;
    let ow = this.originW;
    let oh = this.originH;
    const thumbId = this.thumbIds.length > 0 ? this.thumbIds[this.previewIndex] : '';
    if (thumbId) {
      try {
        const info = this.getUIContext().getComponentUtils().getRectangleById(thumbId);
        ox = this.getUIContext().px2vp(info.windowOffset.x);
        oy = this.getUIContext().px2vp(info.windowOffset.y);
        ow = this.getUIContext().px2vp(info.size.width);
        oh = this.getUIContext().px2vp(info.size.height);
      } catch (e) {
        // 捕获失败时回退点击时记录的起点矩形
      }
    }
    let offX = 0;
    let offY = 0;
    let scale = 0.6;
    if (ow > 0 && oh > 0) {
      scale = Math.min(ow / vw, oh / vh);
      offX = (ox + ow / 2) - this.viewWidth / 2;
      offY = (oy + oh / 2) - this.viewHeight / 2;
    }
    return [offX, offY, scale];
  }

  /** 预览打开/关闭时隐藏/恢复系统状态栏（仿 VideoPlayerPage.manageSB） */
  private async setSystemBarsVisible(visible: boolean): Promise<void> {
    try {
      const context = this.getUIContext().getHostContext() as common.Context;
      const win: window.Window = await window.getLastWindow(context);
      // ⭐ 横屏时状态栏本就应隐藏：即使请求恢复也保持隐藏，避免横屏布局显示状态栏
      const d = display.getDefaultDisplaySync();
      const isLandscape = d.width > d.height;
      await StatusBarUtils.setSystemBars(win, visible && !isLandscape, visible && !isLandscape);
    } catch (e) {
      logWarn(`[FullImagePreview] 设置状态栏失败: ${e}`);
    }
  }

  /** initialIndex 变化（快速连续点击不同图）且预览已开时同步索引与缩放状态 */
  onInitialIndexChange(_propName: string): void {
    if (this.isShow) {
      this.previewIndex = this.initialIndex;
      this.resetPose();
    }
  }

  private resetPose(): void {
    this.pinching = false;
    this.zoomScale = 1;
    this.offsetX = 0;
    this.offsetY = 0;
    this.imageAspect = this.imageAspects.get(this.previewUrls[this.previewIndex]) ?? 0;
  }

  private onImageReady(session: number, index: number, url: string, original: boolean,
    width: number, height: number): void {
    if (!this.isShow || session !== this.gallerySession || this.previewUrls[index] !== url ||
      this.decodedOriginals.includes(index)) return;
    if (original) {
      // 当前页才发起大图请求；切走后到达的旧回调不能改变当前图，也不能再次挂载旧原图。
      if (this.thumbnailUrls.length > 0 && index !== this.previewIndex) return;
      this.decodedOriginals = this.decodedOriginals.concat(index);
      if (index === this.previewIndex) this.failedIndex = -1;
    }
    if (width > 0 && height > 0) this.imageAspects.set(url, width / height);
    if (index !== this.previewIndex) return;
    this.imageAspect = this.imageAspects.get(url) ?? 0;
    this.clampPan(this.offsetX, this.offsetY);
    this.playFlyIn();
  }

  private showActions(index: number): void {
    if (!this.isShow || this.actionsUrl || index !== this.previewIndex || !this.thumbnailUrls[index]) return;
    // 保存/分享只使用长按时的原图，不跟随之后的 Swiper 事件，也不等缩略图替换。
    this.actionsUrl = this.previewUrls[index];
  }

  // 图片 Contain 在带 16vp 内边距的视口里。只有实际画面超出屏幕才可移动，黑边不算。
  private fittedWidth(): number {
    const w = Math.max(1, this.viewWidth - 32);
    return this.imageAspect > 0 ? Math.min(w, Math.max(1, this.viewHeight - 32) * this.imageAspect) : w;
  }

  private fittedHeight(): number {
    return this.imageAspect > 0 ? this.fittedWidth() / this.imageAspect : Math.max(1, this.viewHeight - 32);
  }

  private clampPan(x: number, y: number): void {
    const maxX = Math.max(0, (this.fittedWidth() * this.zoomScale - this.viewWidth) / 2);
    const maxY = Math.max(0, (this.fittedHeight() * this.zoomScale - this.viewHeight) / 2);
    this.offsetX = maxX === 0 ? 0 : Math.max(-maxX, Math.min(maxX, x));
    this.offsetY = maxY === 0 ? 0 : Math.max(-maxY, Math.min(maxY, y));
  }

  private beginPinch(event: PinchGestureEvent): void {
    this.pinching = true;
    this.rebasePan = true;
    this.zoomScaleStart = this.zoomScale;
    this.pinchAnchorX = (event.pinchCenterX - this.viewWidth / 2 - this.offsetX) / this.zoomScale;
    this.pinchAnchorY = (event.pinchCenterY - this.viewHeight / 2 - this.offsetY) / this.zoomScale;
  }

  private updatePinch(event: PinchGestureEvent): void {
    if (!this.pinching) return;
    this.zoomScale = Math.min(8, Math.max(1, this.zoomScaleStart * event.scale));
    this.clampPan(event.pinchCenterX - this.viewWidth / 2 - this.pinchAnchorX * this.zoomScale,
      event.pinchCenterY - this.viewHeight / 2 - this.pinchAnchorY * this.zoomScale);
  }

  private finishPinch(): void {
    this.pinching = false;
    if (this.zoomScale <= 1.05) this.resetPose();
  }

  // 100vp 的缩略图与白色视口框使用相同的 Contain 比例。
  private miniScale(): number {
    return 100 / (Math.max(this.fittedWidth(), this.fittedHeight()) * this.zoomScale);
  }

  private miniRectW(): number { return Math.min(this.viewWidth, this.fittedWidth() * this.zoomScale) * this.miniScale(); }
  private miniRectH(): number { return Math.min(this.viewHeight, this.fittedHeight() * this.zoomScale) * this.miniScale(); }

  build() {
    // ⚠️ 主体必须是零尺寸且不拦截触摸（HitTestMode.None）：
    // 此前 width('100%')/height('100%') 的全屏透明占位会拦截动态页点击/滑动（点击图片无效、滑动滑出动态页）。
    // bindContentCover 是全屏覆盖层，与宿主尺寸无关，零尺寸宿主不影响预览显示。
    Stack() {
      Column()
        .width(0)
        .height(0)
        .hitTestBehavior(HitTestMode.None)
    }
    .width(0)
    .height(0)
    .hitTestBehavior(HitTestMode.None)
    // ⭐ 背景保持全屏静止（transition 仅 opacity 淡入淡出），图片层单独缩放
    .bindContentCover($$this.isShow, this.previewBuilder(), {
      onDisappear: () => {
        if (!this.isShow) this.onPreviewDisappear?.();
      },
      transition: TransitionEffect.asymmetric(
        TransitionEffect.opacity(0)
          .animation({ expectedFrameRateRange: { min: 60, max: 120, expected: 120 }, curve: curves.interpolatingSpring(0, 1, 228, 22) }),
        TransitionEffect.opacity(0)
          .animation({ expectedFrameRateRange: { min: 60, max: 120, expected: 120 }, curve: curves.interpolatingSpring(0, 1, 228, 22) })
      )
    })
  }



  /** 当前页同时挂缩略图和原图。0 只表示数据已到，1 才是已解码：不能提前撤掉底图。
   * 预热相邻缩略图，保留刚离开的已解码原图；不为九宫格每张图同时发起大图请求。 */
  @Builder
  imageLayers(url: string, index: number, session: number) {
    Stack() {
      if (!this.decodedOriginals.includes(index) && this.thumbnailUrls[index] &&
        this.thumbnailUrls[index] !== url && Math.abs(index - this.previewIndex) <= 1) {
        Image(this.thumbnailUrls[index])
          .id('preview-thumb-' + index)
          .width('100%').height('100%').objectFit(ImageFit.Contain).padding(16)
          .draggable(false)
          .onComplete((event) => {
            if (event?.loadingStatus !== 1) return;
            const w = event.width;
            const h = event.height;
            // 图片命中缓存时可能正在 build，不能在该帧直接更改 @State。
            setTimeout(() => this.onImageReady(session, index, url, false, w, h), 0);
          })
      }
      if (this.thumbnailUrls.length === 0 || index === this.previewIndex || this.decodedOriginals.includes(index)) {
        Image(url)
          .id('preview-original-' + index)
          .width('100%').height('100%').objectFit(ImageFit.Contain).padding(16)
          .draggable(false)
          .onComplete((event) => {
            if (event?.loadingStatus !== 1) return;
            const w = event.width;
            const h = event.height;
            setTimeout(() => this.onImageReady(session, index, url, true, w, h), 0);
          })
          .onError(() => {
            setTimeout(() => {
              if (this.isShow && session === this.gallerySession && this.previewUrls[index] === url &&
                this.previewIndex === index && !this.decodedOriginals.includes(index)) {
                this.failedIndex = index;
              }
            }, 0);
          })
      }
    }
    .width('100%').height('100%').clip(true).borderRadius(12)
    .scale({ x: this.zoomScale * this.flyScale, y: this.zoomScale * this.flyScale })
    .offset({ x: this.offsetX + this.flyOffsetX, y: this.offsetY + this.flyOffsetY })
    .hitTestBehavior(HitTestMode.None)
  }

  @Builder
  previewBuilder() {
    Stack() {
      // 深色半透明背景 + 轻微高斯模糊（backdropBlur 模糊背后页面，提升层次感）
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('rgba(0, 0, 0, 0.72)')
        .backdropBlur(20)

      // ⭐ 图片解码期间显示加载指示器（避免空白像卡住；解码完成 onComplete → playFlyIn 隐藏）
      if (!this.previewImgLoaded && this.failedIndex !== this.previewIndex) {
        LoadingProgress()
          .width(36)
          .height(36)
          .color(Color.White)
          .align(Alignment.Center)
      }

      // 图片层始终常驻：放大时只变换这一个容器，不再复制原图请求或切换解码节点。
      Swiper(this.swiperController) {
        ForEach(this.previewUrls, (url: string, index: number) => {
          Stack() {
            this.imageLayers(url, index, this.gallerySession)
          }.width('100%').height('100%')
            .priorityGesture(
              GestureGroup(GestureMode.Exclusive,
                TapGesture({ count: 1 }).onAction(() => {
                  if (!this.actionsUrl) this.isShow = false;
                }),
                LongPressGesture({ repeat: false }).onAction(() => { this.showActions(index); }),
                PinchGesture({ fingers: 2 })
                  .onActionStart((event: PinchGestureEvent) => { this.beginPinch(event); })
                  .onActionUpdate((event: PinchGestureEvent) => { this.updatePinch(event); })
                  .onActionEnd(() => { this.finishPinch(); })
                  .onActionCancel(() => { this.finishPinch(); })
              )
            )
        }, (url: string, index: number) => this.gallerySession + ':' + index + ':' + url)
      }
      .index(this.previewIndex)
      .cachedCount(1)
      .loop(this.thumbnailUrls.length === 0)
      .disableSwipe(this.zoomScale > 1 || !!this.actionsUrl)
      .onChange((index: number) => {
        if (!this.isShow || index === this.previewIndex || this.zoomScale > 1 || this.actionsUrl ||
          index < 0 || index >= this.previewUrls.length) return;
        this.failedIndex = -1;
        this.decodedOriginals = this.decodedOriginals.filter(i => Math.abs(i - index) <= 1);
        this.previewIndex = index;
        this.resetPose();
        if (!this.previewImgLoaded && this.imageAspect > 0) this.playFlyIn();
      })
      .indicator(false)
      .width('100%')
      .height('100%')

      // 手势固定在未变换的视口；平移量已经是 vp，不再乘缩放倍数。松手不切图、不重置。
      Stack().width('100%').height('100%')
        .priorityGesture(
          GestureGroup(GestureMode.Exclusive,
            TapGesture({ count: 1 }).onAction(() => { if (!this.actionsUrl) this.isShow = false; }),
            LongPressGesture({ repeat: false }).onAction(() => { this.showActions(this.previewIndex); }),
            GestureGroup(GestureMode.Parallel,
              PanGesture({ fingers: 1, distance: 1 })
                .onActionStart(() => {
                  this.rebasePan = this.pinching;
                  this.panStartX = this.offsetX;
                  this.panStartY = this.offsetY;
                })
                .onActionUpdate((event: GestureEvent) => {
                  if (this.pinching) return;
                  // 双指变单指时，仍在识别中的 Pan 累计量属于上一次缩放前，先重设原点。
                  if (this.rebasePan) {
                    this.panStartX = this.offsetX - event.offsetX;
                    this.panStartY = this.offsetY - event.offsetY;
                    this.rebasePan = false;
                  }
                  this.clampPan(this.panStartX + event.offsetX, this.panStartY + event.offsetY);
                }),
              PinchGesture({ fingers: 2 })
                .onActionStart((event: PinchGestureEvent) => { this.beginPinch(event); })
                .onActionUpdate((event: PinchGestureEvent) => { this.updatePinch(event); })
                .onActionEnd(() => { this.finishPinch(); })
                .onActionCancel(() => { this.finishPinch(); })
            )
          )
        )
        .visibility(this.zoomScale > 1.0 ? Visibility.Visible : Visibility.Hidden)

      // 放大时左上角显示缩略图导航 + 视口指示器（出现/隐藏带淡入缩放过渡）
      if (this.zoomScale > 1.0) {
        Stack() {
          Image(this.thumbnailUrls[this.previewIndex] || this.previewUrls[this.previewIndex])
            .draggable(false)
            .width(100)
            .height(100)
            .objectFit(ImageFit.Contain)
          // 视口指示器（白色边框）
          Stack()
            .width(this.miniRectW())
            .height(this.miniRectH())
            .position({
              x: (100 - this.miniRectW()) / 2 - this.offsetX * this.miniScale(),
              y: (100 - this.miniRectH()) / 2 - this.offsetY * this.miniScale()
            })
            .border({ width: 1, color: Color.White })
            .backgroundColor('rgba(255,255,255,0.08)')
        }
        .width(100)
        .height(100)
        .backgroundColor('rgba(0,0,0,0.65)')
        .borderRadius(6)
        .clip(true)
        .position({ top: 60, left: 10 })
        .hitTestBehavior(HitTestMode.None)
        .border({ width: 0.5, color: 'rgba(255,255,255,0.25)' })
        // ⭐ 出现/隐藏过渡：淡入 + 轻微放大（消失时反向）
        .transition(
          TransitionEffect.opacity(0)
            .combine(TransitionEffect.scale({ x: 0.8, y: 0.8 }))
            .animation({ expectedFrameRateRange: { min: 60, max: 120, expected: 120 }, duration: 200, curve: Curve.EaseOut })
        )
      }

      // 页码指示器（顶部居中，如 1/9；未缩放时显示；滚轮计数器：新数字滚入 + 旧数字滚出，/总数静态）
      if (this.previewUrls.length > 1 && this.zoomScale <= 1.0) {
        Row() {
          // ⭐ 固定高度窗口 + clip：滚轮效果（数字在窗口内上下滚动，超出裁剪）
          Stack() {
            // 新数字：从下方滚入 + 淡入
            Text(`${this.previewIndex + 1}`)
              .fontSize(14)
              .fontColor(Color.White)
              .textShadow({ radius: 2, color: '#99000000', offsetX: 0, offsetY: 1 })
              .opacity(this.newNumOpacity)
              .translate({ y: this.newNumOffsetY })
            // 旧数字：向上滚出 + 淡出（动画结束后隐藏）
            if (this.oldNumOpacity > 0) {
              Text(`${this.lastPageIndex + 1}`)
                .fontSize(14)
                .fontColor(Color.White)
                .textShadow({ radius: 2, color: '#99000000', offsetX: 0, offsetY: 1 })
                .opacity(this.oldNumOpacity)
                .translate({ y: this.oldNumOffsetY })
            }
          }
          .height(20)
          .clip(true)
          Text(`/${this.previewUrls.length}`)
            .fontSize(14)
            .fontColor(Color.White)
            .textShadow({ radius: 2, color: '#99000000', offsetX: 0, offsetY: 1 })
        }
        .width('100%')
        .justifyContent(FlexAlign.Center)
        .position({ top: 44 })
      }

      if (this.failedIndex === this.previewIndex) {
        Text('原图加载失败').fontSize(13).fontColor(Color.White)
          .padding({ top: 6, bottom: 6, left: 12, right: 12 }).borderRadius(16)
          .backgroundColor('#99000000').position({ bottom: 48 }).hitTestBehavior(HitTestMode.None)
      }

      if (this.actionsUrl) {
        PreviewImageActions({
          url: this.actionsUrl,
          onClose: () => { this.actionsUrl = ''; }
        })
      }
    }
    .width('100%')
    .height('100%')
    .onAreaChange((_oldValue: Area, newValue: Area) => {
      const w = Number(newValue.width);
      const h = Number(newValue.height);
      if (!(w > 0 && h > 0)) return;
      this.viewWidth = w;
      this.viewHeight = h;
      this.clampPan(this.offsetX, this.offsetY);
    })
  }
}
