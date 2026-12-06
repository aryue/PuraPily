/**
 * 弹幕Canvas渲染引擎
 * 高性能批量绘制弹幕
 */
import { DanmakuItem, DanmakuConfig, DanmakuType } from '../model/DanmakuItem'
import { videoTimestampSegments, videoTimestampInRange } from '../utils/VideoTimestamp'

interface DanmakuTextRun {
  text: string
  offset: number
  seconds?: number
}

export class DanmakuRenderer {
  private drawnItems: DanmakuItem[] = []
  private timestampDuration: number = 0
  private timestampRuns: Map<string, DanmakuTextRun[]> = new Map()

  /** 时间片段用固定链接色；分段和测量结果按内容/字号缓存，不逐帧解析。 */
  private drawTimestampText(item: DanmakuItem): void {
    if (!this.context) return
    if (!(this.timestampDuration > 0) || (!item.content.includes(':') && !item.content.includes('：'))) {
      this.context.fillText(item.content, item.x, item.y)
      return
    }
    const size = item.fontSize || this.config.fontSize
    const key = `${size}|${item.content}`
    let runs = this.timestampRuns.get(key)
    if (runs === undefined) {
      runs = []
      const parts = videoTimestampSegments(item.content)
      if (parts.some(part => part.seconds !== undefined)) {
        for (const part of parts) {
          runs.push({ text: part.text, seconds: part.seconds,
            offset: part.start === 0 ? 0 : this.measureWidth(item.content.substring(0, part.start), size) })
        }
      }
      if (this.timestampRuns.size >= 1000) this.timestampRuns.clear()
      this.timestampRuns.set(key, runs)
    }
    if (!runs.length) {
      this.context.fillText(item.content, item.x, item.y)
      return
    }
    for (const run of runs) {
      this.applyFillStyle(run.seconds !== undefined && videoTimestampInRange(run.seconds, this.timestampDuration)
        ? '#4FA9DD' : item.getColorString())
      this.context.fillText(run.text, item.x + run.offset, item.y)
    }
  }

  /** 与最后一次实际绘制的位置、字体共用坐标，不把整条弹幕当作跳转按钮。 */
  hitTestTimestamp(x: number, y: number, duration: number): number {
    if (!this.context || !this.config.enable || this.config.opacity <= 0) return -1
    for (let i = this.drawnItems.length - 1; i >= 0; i--) {
      const item = this.drawnItems[i]
      const size = item.fontSize || this.config.fontSize
      if (!item.visible || item.dropped || y < item.y - size || y > item.y + size * 0.25 ||
        x < item.x || x > item.x + this.measureWidth(item.content, size)) continue
      for (const part of videoTimestampSegments(item.content)) {
        if (part.seconds === undefined || !videoTimestampInRange(part.seconds, duration)) continue
        const left = item.x + this.measureWidth(item.content.substring(0, part.start), size)
        const right = item.x + this.measureWidth(item.content.substring(0, part.start + part.text.length), size)
        if (x >= left && x <= right) return part.seconds
      }
      // 上层文字挡住下层弹幕时，不穿透跳转。
      return -1
    }
    return -1
  }
  private config: DanmakuConfig
  /** 逻辑视口（几何口径）：出屏判定 / 静止弹幕居中 / 速度兜底都按它算 */
  private canvasWidth: number = 0
  private canvasHeight: number = 0
  /** 画布像素（surface）：只用于清屏；0 = 同逻辑视口（见 setSurfaceSize） */
  private surfaceWidth: number = 0
  private surfaceHeight: number = 0
  
  // 渲染上下文（由外部设置）
  private context: CanvasRenderingContext2D | null = null
  
  // 性能统计
  private frameCount: number = 0
  private lastFpsTime: number = 0
  private currentFps: number = 0
  private renderTime: number = 0

  // ⭐ 字体字符串缓存：key=fontSize，避免每帧重复拼接（PiliPlus paragraph 缓存思路）
  private fontCache: Map<number, string> = new Map()

  /**
   * ⭐⭐ 字体像素比：Canvas 的 `font` 字符串里 **`px` 是设备像素**，而画布坐标（x / y / 线宽 /
   *   measureText 的返回值）都是 **vp** —— 两者差一个屏幕密度。
   *
   *   不校正的后果（真机实测）：440vp 宽的画布上，`22px` 的字实际只画出 ~7vp 高（22 设备像素），
   *   而轨道高、首行基线仍按 22vp 计算 ⇒ 用户看到的是"字特别小、行距特别宽、第一行下面一片空白"。
   *   同一数值用 `measureText` 量出来也是 7.3（vp），所以碰撞/居中看起来"自洽"，
   *   只有跟真实字形比才暴露 —— 这也是它藏得这么深的原因。
   *
   *   ⚠️ 不能写死屏幕密度：不同设备/不同编译目标下 `font` 的单位解释可能一致（= vp）。
   *   这里在拿到渲染上下文时**实测标定**一次：用 `100px` 量一个全角汉字（CJK 恒为 1em 宽），
   *   量到 ~100 说明本来就是 vp（比例 1，不做任何改动）；量到 ~33 说明是设备像素（比例 3）。
   */
  private fontPixelRatio: number = 0

  // ⭐ 文本真实宽度缓存：key = `${fontSize}|${text}`。
  //    刷屏弹幕内容高度重复，命中率很高；measureText 不便宜，只在首次 / 字号变化时真正测量。
  private widthCache: Map<string, number> = new Map()

  // ⭐ 大量弹幕模式是否激活（可见弹幕数超过 massiveThreshold 时跳过描边/阴影）
  private massiveModeActive: boolean = false

  // ⭐ 绘制状态去重缓存：记录"当前画布上实际生效"的字体/颜色/描边。
  //   为什么重要：Canvas 的 `font` 赋值需要重新解析字体串并查找字体族，是这里最贵的
  //   一次调用；`fillStyle` 会解析颜色串。原先每条弹幕每帧都无条件重设一次，
  //   100 条弹幕 60fps 就是每秒 1.8 万次无效赋值。大部分弹幕颜色/字号相同（默认全白），
  //   去重后绝大多数赋值都能跳过。
  //   ⚠️ 仅对【不经过 save/restore】的滚动弹幕路径有效；静止弹幕原先每条都 save/restore，
  //   会把这里的缓存状态一起回滚 → 已改为用 globalAlpha 手工还原，不再用状态栈。
  private lastFontSize: number = -1
  private lastFillStyle: string = ''
  private lastStrokeStyle: string = ''
  private lastLineWidth: number = -1

  // ⭐ 画布内容是否"脏"（上一帧画过东西）。空列表时据此跳过整屏 clearRect：
  //   低频轮询模式（250ms）下静止画面每 250ms 白清一次全画布是纯浪费。
  private needsClear: boolean = false
  
  constructor(config: DanmakuConfig) {
    this.config = config
  }
  
  /**
   * 设置渲染上下文
   */
  setContext(context: CanvasRenderingContext2D): void {
    this.timestampRuns.clear()
    this.context = context
    this.invalidateStateCache()
    // ⭐ 换了上下文就重新标定字体单位（画布重建 / 换设备密度后比例可能变）
    this.fontCache.clear()
    this.widthCache.clear()
    this.fontPixelRatio = this.calibrateFontPixelRatio()
  }

  /**
   * 实测「font 字符串里的 1px 相当于画布坐标系里的多少」。
   *
   * 做法：把字体设成 100px，量一个全角汉字（CJK 字形宽度恒等于 1em）；在 vp 语义下应得 ~100，
   * 在设备像素语义下应得 ~100 / 屏幕密度。比例只接受 [1.25, 4) 这一档，其余（字体缺字、
   * 度量异常、返回 0）一律按 1 处理 —— 宁可维持旧行为，也不要靠一个离谱的比例把字撑爆。
   */
  private calibrateFontPixelRatio(): number {
    if (!this.context) {
      return 1
    }
    let ratio = 1
    try {
      const previous = this.context.font
      this.context.font = '100px sans-serif'
      const measured = this.context.measureText('国').width
      this.context.font = previous
      if (measured > 0) {
        const raw = 100 / measured
        if (raw > 1.25 && raw < 4) {
          ratio = raw
        }
      }
    } catch (err) {
      ratio = 1
    }
    // 标定时临时改过字体，applyFont 的状态缓存必须作废（否则会以为字体已经设好而跳过赋值）
    this.invalidateStateCache()
    return ratio
  }

  /** 当前生效的字体像素比（尚未标定时按 1 处理，不会阻塞绘制） */
  private get fontRatio(): number {
    return this.fontPixelRatio > 0 ? this.fontPixelRatio : 1
  }
  
  /**
   * 设置**逻辑视口**尺寸（几何口径：出屏判定、静止弹幕居中都按它）。
   *
   * ⚠️ 它不一定等于画布像素尺寸：横屏分栏拖动时视口宽随分隔线逐帧变，而画布（surface）
   *    刻意保持窗口宽不变（见 `setSurfaceSize` 注释）。这时 `canvasWidth` 是"能看到多宽"，
   *    不是"画布有多宽"—— 两者混用会让居中弹幕偏到可见区外面去。
   */
  setSize(width: number, height: number): void {
    // ⭐ 尺寸变化通常伴随 Canvas 重建，上下文状态会一起重置 → 缓存必须失效，
    //   否则会以为"字体/颜色已设置过"而跳过赋值，导致弹幕用默认字体绘制。
    if (this.canvasWidth !== width || this.canvasHeight !== height) {
      this.invalidateStateCache()
    }
    this.canvasWidth = width
    this.canvasHeight = height
  }

  /**
   * 设置画布**像素**尺寸（surface），只用于清屏。
   *
   * 为什么必须单独一份：横屏分栏里画布宽 = 窗口宽（常量，拖动零重建），而逻辑视口宽
   * 可能只有窗口宽的 6 成。清屏若只清逻辑视口那一块，视口再被拖宽时**旧内容还留在
   * 右边没被清掉**，新露出来的区域会闪出上一帧的字（比闪一下更难查）。
   * 0 = 与逻辑视口相同（绝大多数场景）。
   */
  setSurfaceSize(width: number, height: number): void {
    this.surfaceWidth = width
    this.surfaceHeight = height
  }

  /** 清屏范围：覆盖整块 surface，与逻辑视口无关 */
  private clearWidth(): number {
    return this.surfaceWidth > 0 ? this.surfaceWidth : this.canvasWidth
  }

  private clearHeight(): number {
    return this.surfaceHeight > 0 ? this.surfaceHeight : this.canvasHeight
  }

  /**
   * 使绘制状态缓存失效（上下文重建 / 配置变更 / 尺寸变化时调用）
   */
  private invalidateStateCache(): void {
    this.lastFontSize = -1
    this.lastFillStyle = ''
    this.lastStrokeStyle = ''
    this.lastLineWidth = -1
  }

  /**
   * 渲染所有可见弹幕（优化版）
   * @param items 待渲染的弹幕列表
   * @param currentTime 当前播放时间（毫秒，用于静止弹幕淡入淡出和可见性判断）
   * @param dt 帧间增量时间（毫秒，用于滚动弹幕位置推进）
   * @returns 是否还有在画布内或正在进场的弹幕。
   */
  render(items: DanmakuItem[], currentTime: number, dt: number, duration: number = 0): boolean {
    this.timestampDuration = duration
    this.drawnItems.length = 0
    if (!this.context || !this.config.enable) {
      return items.length > 0
    }

    const ctx = this.context

    // 没有可见弹幕时跳过绘制。⭐ 只有上一帧真的画过东西才需要清屏（脏标记），
    // 否则低频轮询模式下每 250ms 都会白清一次全屏画布。
    if (items.length === 0) {
      if (this.needsClear) {
        ctx.clearRect(0, 0, this.clearWidth(), this.clearHeight())
        this.needsClear = false
      }
      return false
    }

    const startTime = Date.now()

    // 清空画布
    ctx.clearRect(0, 0, this.clearWidth(), this.clearHeight())
    this.needsClear = false

    // 设置全局透明度
    ctx.globalAlpha = this.config.opacity

    // ⭐ 大量弹幕模式：可见弹幕数超过阈值时跳过描边/阴影，降低绘制开销
    this.massiveModeActive = this.config.massiveMode && items.length > this.config.massiveThreshold

    // ⭐ 描边样式整帧只需设置一次（原先在每条弹幕里重复设置三行）。
    //   由 applyStrokeStyle() 统一走缓存，滚动/静止两条路径共用。
    if (this.config.borderWidth > 0 && !this.massiveModeActive) {
      this.applyStrokeStyle()
    }
    if (this.config.shadowBlur > 0 && !this.massiveModeActive) {
      ctx.shadowColor = 'rgba(0, 0, 0, 0.5)'
      ctx.shadowBlur = this.config.shadowBlur
      ctx.shadowOffsetX = 1
      ctx.shadowOffsetY = 1
    }

    // 优化：单次遍历，根据类型分流渲染
    //   ⭐ 用 for 循环而不是 forEach：render 每帧都跑，forEach 每帧都会新建一个闭包。
    let hasActiveDanmaku = false

    for (let i = 0; i < items.length; i++) {
      const item = items[i]

      // ⭐ dropped：轨道分配失败（顶/底轨道满员，或滚动轨道全部放不下）。
      //   必须拦在这里 —— 否则它的 x/y 还停在默认值 0，会被画到画布左上角，
      //   表现就是"弹幕跑到边角上、居中的弹幕没对齐"。
      if (!item.visible || item.dropped) {
        continue
      }

      if (item.isScrolling()) {
        // 滚动弹幕：使用增量时间(dt)每帧推进位置
        this.advanceScrollingPosition(item, dt)
        if (this.isInViewport(item)) {
          this.drawDanmakuOptimized(item)
          hasActiveDanmaku = true
          this.needsClear = true
        } else if (item.x + item.width < 0) {
          // ⭐ 只有【真正出屏】（尾巴越过左边界）才冻结。
          //   右侧（x > canvasWidth）不能冻结：画布变窄 / 刚分配时它还在右边界外，
          //   一旦置 visible=false，渲染循环会连"推进位置"一起跳过，它就永久卡在那里
          //   （控制器虽然把它保留在可见列表里，也只能等下一次时间回调才把 visible 复位）。
          item.visible = false
        } else {
          // 窗口收窄后尚在右侧的弹幕仍要逐帧向画布内移动。
          hasActiveDanmaku = true
        }
      } else {
        // 静止弹幕（顶部、底部）：使用currentTime计算淡入淡出
        const elapsed = currentTime - item.time
        if (elapsed >= 0 && elapsed < item.duration) {
          const fadeInDuration = 200
          const fadeOutDuration = 200
          let alpha = 1.0
          if (elapsed < fadeInDuration) {
            alpha = elapsed / fadeInDuration
          } else if (elapsed > item.duration - fadeOutDuration) {
            alpha = (item.duration - elapsed) / fadeOutDuration
          }
          this.drawDanmaku(item, alpha)
          hasActiveDanmaku = true
          this.needsClear = true
        } else {
          item.visible = false
        }
      }
    }

    // 更新性能统计
    this.renderTime = Date.now() - startTime
    this.updateFps()
    return hasActiveDanmaku
  }
  
  /**
   * 增量推进滚动弹幕位置（每帧调用）
   * 使用帧间增量时间(dt)推进，不依赖currentTime，实现60fps流畅滚动
   * 注意：不在此处标记 visible=false，统一由 render 循环的 isInViewport 判定
   */
  private advanceScrollingPosition(item: DanmakuItem, dt: number): void {
    // 如果宽度未设置，使用估算值（避免measureText）
    if (item.width === 0) {
      const fontSize = item.fontSize || this.config.fontSize
      let width = 0
      for (let i = 0; i < item.content.length; i++) {
        const char = item.content.charAt(i)
        if (char.charCodeAt(0) > 255) {
          width += fontSize
        } else {
          width += fontSize * 0.6
        }
      }
      item.width = width
      item.height = fontSize
    }
    
    // 计算speed（如果TrackManager没有设置）
    // 7000 = 官方滚动穿越时长默认 7 秒（与 DanmakuTrackManager.DANMAKU_SCROLL_DURATION 一致）
    if (item.speed === 0) {
      const base = (typeof this.config.scrollDuration === 'number' && this.config.scrollDuration >= 1000)
        ? this.config.scrollDuration : 7000
      const rate = this.config.speed > 0 ? this.config.speed : 1
      // duration 走的是"墙钟毫秒"口径（speed 已含倍速），这里的兜底也换算成墙钟
      const duration = item.duration > 0 ? item.duration : base / rate
      item.speed = (this.canvasWidth + item.width) / duration
    }
    
    // 每帧按固定像素量推进位置
    if (item.type === DanmakuType.ROLL || item.type === DanmakuType.ADVANCED || item.type === DanmakuType.SCRIPT) {
      item.x -= item.speed * dt
    } else if (item.type === DanmakuType.REVERSE) {
      item.x += item.speed * dt
    }
    // 不再在此处设置 item.visible = false，交由 render 循环统一判定
  }
  
  /**
   * 检查弹幕是否在视口内
   */
  private isInViewport(item: DanmakuItem): boolean {
    // X坐标范围：[-item.width, canvasWidth]
    // Y坐标范围：[0, canvasHeight]
    return item.x >= -item.width && 
           item.x <= this.canvasWidth &&
           item.y >= 0 && 
           item.y <= this.canvasHeight
  }
  
  /**
   * 获取字体字符串（带缓存，key=fontSize）
   * 避免每条弹幕每帧重复拼接 `${fontWeight} ${size}px ${family}`
   *
   * ⚠️ 这里的 `px` 是**设备像素**，所以字号必须先乘 `fontRatio` 换成设备像素再写进字符串，
   *    否则字只有设定值的 1/屏幕密度 大（详见 fontPixelRatio 注释）。
   *    坐标（x / y）不需要换算 —— 画布坐标本身就是 vp。
   */
  private getFontString(fontSize: number): string {
    let font = this.fontCache.get(fontSize)
    if (font === undefined) {
      const px = Math.round(fontSize * this.fontRatio * 100) / 100
      font = `${this.config.fontWeight} ${px}px ${this.config.fontFamily}`
      this.fontCache.set(fontSize, font)
    }
    return font
  }

  /**
   * ⭐ 只在字体真的变化时才赋值（Canvas 的 font 赋值需要重新解析字体串，是这里最贵的调用）
   */
  private applyFont(fontSize: number): void {
    if (!this.context || this.lastFontSize === fontSize) {
      return
    }
    this.context.font = this.getFontString(fontSize)
    this.lastFontSize = fontSize
  }

  /**
   * ⭐ 只在颜色真的变化时才赋值（大部分弹幕是默认白色，可跳过绝大多数赋值）
   */
  private applyFillStyle(color: string): void {
    if (!this.context || this.lastFillStyle === color) {
      return
    }
    this.context.fillStyle = color
    this.lastFillStyle = color
  }

  /**
   * ⭐ 描边样式（颜色/线宽/接合）整帧只需生效一次，走缓存避免每条弹幕重复设置
   */
  private applyStrokeStyle(): void {
    if (!this.context) {
      return
    }
    const width = this.config.borderWidth
    if (this.lastStrokeStyle !== '#000000') {
      this.context.strokeStyle = '#000000'
      this.lastStrokeStyle = '#000000'
    }
    if (this.lastLineWidth !== width) {
      this.context.lineWidth = width
      this.context.lineJoin = 'round'
      this.lastLineWidth = width
    }
  }

  /**
   * 绘制单条弹幕（静止弹幕：顶部/底部，带淡入淡出）
   *
   * ⚠️ 这里**不再使用 save/restore**：原先每条都 save+restore，会把 applyFont/applyFillStyle
   *    维护的状态缓存一起回滚掉，导致缓存永远失效（等于没优化）。
   *    淡入淡出只需要改 globalAlpha，手工还原即可，代价远低于状态栈操作。
   */
  private drawDanmaku(item: DanmakuItem, alpha: number = 1.0): void {
    if (!this.context) {
      return
    }

    // ⭐ 居中弹幕（顶部/底部）：用 measureText 的真实宽度重算水平位置。
    //   为什么不能信 TrackManager 里用 estimateTextWidth 算的 x：那个估算把
    //   charCodeAt>255 的字符一律按 1 个 fontSize 计宽，而 emoji 是代理对（两个码元
    //   都 >255）会被当成 2 倍宽，中英混排与全角标点的实际宽度也对不上 →
    //   (canvasWidth - width)/2 偏左，视觉上就是"居中的弹幕没有对齐"。
    if (item.centerAligned) {
      this.applyCenteredX(item)
    }

    const ctx = this.context
    if (item.isSelf) alpha = 1.0
    const faded = alpha < 1.0
    if (faded) {
      ctx.globalAlpha = this.config.opacity * alpha
    }

    this.applyFont(item.fontSize || this.config.fontSize)
    this.applyFillStyle(item.getColorString())

    this.drawSelfFrame(item)
    // 绘制描边（黑色，大量弹幕模式跳过）
    if (this.config.borderWidth > 0 && !this.massiveModeActive) {
      ctx.strokeText(item.content, item.x, item.y)
    }

    // 绘制文本
    this.drawTimestampText(item)
    if (alpha > 0.05) this.drawnItems.push(item)

    // 还原透明度（不用 restore，见方法注释）
    if (faded) {
      ctx.globalAlpha = this.config.opacity
    }
  }

  /**
   * 用【真实测量宽度】把静止弹幕水平居中
   * 测量结果按字号缓存在 item 上，避免每帧 measureText 的开销
   */
  private applyCenteredX(item: DanmakuItem): void {
    if (!this.context) {
      return
    }
    const fontSize = item.fontSize || this.config.fontSize
    if (item.measuredFontSize !== fontSize) {
      // 测量前必须先把字体设成实际绘制用的字体，否则量到的是默认字体的宽度
      this.context.font = this.getFontString(fontSize)
      // ⭐ 同步状态缓存：字体已被改成这个字号，避免 applyFont 又设一次（或误判为已设置）
      this.lastFontSize = fontSize
      item.measuredWidth = this.context.measureText(item.content).width
      item.measuredFontSize = fontSize
    }
    item.x = (this.canvasWidth - item.measuredWidth) / 2
  }

  /**
   * 测量文本真实宽度（带缓存）。轨道分配前由控制器调用，用来替代估算宽度。
   *
   * 为什么要真实宽度：估算值只按"全角=1em、半角=0.6em"累加，与真实排版宽度有系统性偏差。
   * 偏小 → 弹幕尾巴还在屏幕内就被判定"已出屏"（视觉上"滚到一半消失"）；
   * 偏大 → 碰撞检测误判"放不下"（密集时段白白丢弹幕）。
   *
   * @returns 真实宽度；**返回 0 表示当前没有渲染上下文**，调用方应退回估算值
   */
  measureWidth(text: string, fontSize: number): number {
    if (!this.context) {
      return 0
    }
    const key = `${fontSize}|${text}`
    let w = this.widthCache.get(key)
    if (w !== undefined) {
      return w
    }
    // 测量前必须把字体设成实际绘制用的字体，否则量到的是默认字体的宽度
    this.context.font = this.getFontString(fontSize)
    // ⭐ 同步绘制状态缓存：字体已被改成这个字号，避免 applyFont 重复设置或误判
    this.lastFontSize = fontSize
    w = this.context.measureText(text).width
    // 缓存无界会吃内存（长视频几十万条），超过上限整体清空即可（刷屏内容很快重新命中）
    if (this.widthCache.size > 3000) {
      this.widthCache.clear()
    }
    this.widthCache.set(key, w)
    return w
  }

  /**
   * 绘制单条弹幕（滚动弹幕热路径，减少save/restore调用）
   */
  private drawDanmakuOptimized(item: DanmakuItem): void {
    if (!this.context) {
      return
    }

    // 设置字体（带状态缓存，字号未变则跳过）
    this.applyFont(item.fontSize || this.config.fontSize)

    // 设置颜色（带状态缓存，颜色未变则跳过）
    this.applyFillStyle(item.getColorString())

    this.drawSelfFrame(item)
    // 描边（大量弹幕模式跳过）
    if (this.config.borderWidth > 0 && !this.massiveModeActive) {
      this.context.strokeText(item.content, item.x, item.y)
    }

    // 绘制文本
    this.drawTimestampText(item)
    this.drawnItems.push(item)
  }

  /** 自发弹幕用金色外框和深色底衬，亮色视频与海量弹幕模式下也能辨认。 */
  private drawSelfFrame(item: DanmakuItem): void {
    if (!item.isSelf || !this.context) return
    const ctx = this.context
    const size = item.fontSize || this.config.fontSize
    const x = item.x - 4
    const y = item.y - size * 0.85 - 2
    const width = item.width + 8
    const height = size * 1.1 + 4
    // 仅自发项使用状态栈，恢复后不影响正文绘制的样式缓存。
    ctx.save()
    ctx.shadowBlur = 0
    // ctx.fillStyle = 'rgba(0, 0, 0, 0.72)'
    ctx.fillRect(x, y, width, height)
    ctx.strokeStyle = '#000000'
    ctx.lineWidth = 4
    ctx.strokeRect(x, y, width, height)
    ctx.strokeStyle = '#FFD54F'
    ctx.lineWidth = 2
    ctx.strokeRect(x, y, width, height)
    ctx.restore()
  }
  
  /**
   * 更新帧率统计
   */
  private updateFps(): void {
    this.frameCount++
    const now = Date.now()
    const elapsed = now - this.lastFpsTime
    
    if (elapsed >= 1000) {
      this.currentFps = Math.round(this.frameCount * 1000 / elapsed)
      this.frameCount = 0
      this.lastFpsTime = now
    }
  }
  
  /**
   * 获取性能统计信息
   */
  getPerformanceStats(): PerformanceStats {
    return {
      fps: this.currentFps,
      renderTime: this.renderTime,
      canvasWidth: this.canvasWidth,
      canvasHeight: this.canvasHeight
    }
  }
  
  /**
   * 当前标定出的字体像素比（1 = 该设备上 font 的 px 本来就是 vp，多数平台如此；
   * 3 = 设备像素语义，已自动补偿）。仅用于排查 / 日志，不参与绘制逻辑。
   */
  getFontPixelRatio(): number {
    return this.fontRatio
  }

  /**
   * 更新配置
   */
  updateConfig(config: DanmakuConfig): void {
    this.timestampRuns.clear()
    this.config = config
    this.fontCache.clear()  // 字体配置可能变化，缓存失效
    this.widthCache.clear()  // 字号/字体变了，之前测出来的宽度全部作废
    this.invalidateStateCache()  // 字号/描边等样式可能变化，绘制状态缓存一并失效
  }
  
  /**
   * 清空画布
   */
  clear(): void {
    this.drawnItems.length = 0
    if (this.context) {
      this.context.clearRect(0, 0, this.clearWidth(), this.clearHeight())
      this.needsClear = false
    }
  }
}

// 性能统计接口
interface PerformanceStats {
  fps: number
  renderTime: number
  canvasWidth: number
  canvasHeight: number
}
