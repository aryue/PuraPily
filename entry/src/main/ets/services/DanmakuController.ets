/**
 * 弹幕控制器
 * 整合数据获取、过滤、轨道管理、渲染等所有模块
 */
import displaySync from '@ohos.graphics.displaySync'
import { DanmakuItem, DanmakuItemInit, DanmakuConfig, DanmakuSegment, DanmakuSegmentInit, DanmakuStats, DanmakuType } from '../model/DanmakuItem'
import { logInfo, logWarn, logError } from '../utils/Logger';
import { DanmakuService } from './DanmakuService'
import { DanmakuTrackManager } from './DanmakuTrackManager'
import { DanmakuFilter } from './DanmakuFilter'
import { DanmakuRenderer } from './DanmakuRenderer'

/**
 * 弹幕注入窗口容差（毫秒）：一条弹幕只有在"自己的时间点 ± 这个容差"内才会尝试上屏。
 * 对齐官方语义（见 updateVisibleDanmaku 内注释）；容差只为吸收分段数据晚到的网络延迟。
 */
const INJECT_GRACE_MS: number = 1000

export class DanmakuController {
  hitTestTimestamp(x: number, y: number, duration: number): number {
    return this.renderer.hitTestTimestamp(x, y, duration)
  }
  // 配置
  private config: DanmakuConfig

  // 各模块实例
  private service: DanmakuService
  private trackManager: DanmakuTrackManager
  private filter: DanmakuFilter
  private renderer: DanmakuRenderer

  // 弹幕数据
  private allDanmaku: DanmakuItem[] = []           // 所有弹幕
  private visibleDanmaku: DanmakuItem[] = []       // 当前可见弹幕
  private segments: DanmakuSegment[] = []          // 分段数据

  // ⭐ 0.1s 时间分桶索引（仿 PiliPlus _dmSegMap）：key = Math.floor(time/100)
  // 播放时按桶 O(1) 取档，替代二分查找 + 线性扫描
  private timeBuckets: Map<number, DanmakuItem[]> = new Map()

  // ⭐ 正在请求中的分段索引（in-flight 锁）。没有它时，网络往返期间 updateTime 的
  //   高频调用会让同一个分段被并发加载多次，同一批弹幕被重复追加进 allDanmaku。
  private loadingSegments: Set<number> = new Set()
  
  // 优化：缓存上次计算结果
  private lastUpdateTime: number = -1              // 上次更新时间
  private cachedCandidates: DanmakuItem[] = []     // 缓存的候选弹幕

  // 视频信息
  private cid: number = 0                          // 视频cid
  private aid: number = 0                          // 视频aid

  // ⭐ gRPC 回退标志：当 gRPC 分段返回空时，尝试加载 XML 全量弹幕作为补充
  private grpcFallbackLoaded: boolean = false

  // 播放状态
  private currentSegment: number = 0               // 当前分段索引
  private currentTime: number = 0                  // 当前播放时间（毫秒）
  private videoDuration: number = 0                // 视频总时长（毫秒）
  private isPlaying: boolean = false               // 是否播放中
  private canvasWidth: number = 0                  // 弹幕画布宽度（画布/轨道重算时同步；出屏判定已改为纯位置口径，见 scrollingGone）
  private canvasHeight: number = 0                 // 弹幕画布高度（仅用于把行数换算口径同步给设置面板）
  /**
   * ⭐ 轨道**可用高度**（vp，0 = 与画布同高）。
   *
   * 为什么与 `canvasHeight` 分开：竖屏半屏上推详情面板时，**画布（surface）必须保持静止态常量**
   * （逐帧改尺寸会让 ArkUI 每帧重建 surface + 防抖后再 initialize 清空轨道池 = 满屏叠字），
   * 但轨道如果还按整块画布分配，被面板遮住的下面几行会继续吃弹幕 —— 用户看到的就是
   * 「弹幕从已遮挡的区域出现 / 那几行白扔」。所以尺寸不变、可用高度跟着可见区域走。
   */
  private trackAreaHeight: number = 0

  // 帧间增量时间：每帧按真实时间差推进弹幕位置，独立于currentTime的更新频率
  private lastFrameTimestamp: number = 0

  // 空屏轮询与不支持 displaySync 时的帧回退共用一个定时器。
  private renderTimer: number = 0
  private renderTimerDelay: number = 0
  private renderActive: boolean = false

  // ⭐ vsync 帧驱动（取代原来的 setTimeout(16) 自调度链）。
  //   为什么必须换成它：16ms 只是"不早于"，实际触发会被主线程排队推后，而且 16ms ≈ 62.5Hz
  //   与设备 120Hz 的 8.33ms 帧**不同步** —— 每次推送要等 1~2 个显示帧才上屏，
  //   屏幕上就是滚动弹幕一顿一顿（节奏忽快忽慢）。displaySync 的回调与屏幕刷新对齐，
  //   位置推进仍按真实 dt，观感才是匀速。
  private frameSync: displaySync.DisplaySync | null = null
  // displaySync 不可用（老 SDK / 极端情况下 create 抛错）时退回定时器驱动，行为与改造前一致
  private frameSyncUnavailable: boolean = false
  private frameSyncRunning: boolean = false


  // 统计信息
  private stats: DanmakuStats = new DanmakuStats()
  private isMassiveMode: boolean = false  // 当前是否大量弹幕模式

  // 回调函数
  private onStatsUpdate: ((stats: DanmakuStats) => void) | null = null

  constructor(config: DanmakuConfig) {
    this.config = config

    // 初始化各模块
    this.service = new DanmakuService()
    this.trackManager = new DanmakuTrackManager(config)
    this.filter = new DanmakuFilter(config)
    this.renderer = new DanmakuRenderer(config)

    logInfo('[DanmakuController] 初始化完成')
  }

  /**
   * 初始化弹幕系统
   * @param cid 视频cid
   * @param aid 视频aid
   * @param duration 视频时长（毫秒）
   */
  async initialize(cid: number, aid: number, duration: number): Promise<void> {
    logInfo(`[DanmakuController] initialize被调用: cid=${cid}, aid=${aid}, duration=${duration}`)
    
    // 检查是否是同一个视频，如果是则跳过重复下载
    if (this.cid === cid && this.allDanmaku.length > 0) {
      // ⚠️ 这里**不能**只更新 videoDuration 就返回。
      //    初始化发生在播放器拿到真实时长之前，首帧 duration 往往是 0，
      //    而 calculateSegmentCount(0) = max(1, ceil(0/6min)) = 1 —— 于是只建了 1 个分段、
      //    只加载了【第 1 个 6 分钟】的弹幕。真实时长（如 20:13）随后到达时若在此直接 return，
      //    分段数会永久停留在 1：checkSegmentLoading 里 `segmentIndex < segments.length` 永不成立，
      //    第 2 段及以后永远不会加载 → 视频播过 6 分钟后弹幕彻底消失（用户反馈的"有些时候会没有弹幕"）。
      //    真实日志证据：duration=0 时 segments=1；随后 "duration更新，但cid相同，跳过重新加载"；
      //    播放到 t=671s 时可见弹幕数恒为 0（而该视频共有 15908 条弹幕）。
      //    修法：按时长对分段列表做一次【只扩容、不丢数据】的补齐，已加载的段原样保留、不重复下载。
      const before = this.segments.length
      const after = this.ensureSegments(duration)
      this.videoDuration = duration
      logInfo(`[DanmakuController] 相同cid=${cid}，弹幕已加载(${this.allDanmaku.length}条)，跳过重复下载；分段数 ${before} -> ${after}`)
      return
    }
    
    // 清空旧数据（新视频或首次加载）
    this.allDanmaku = []
    this.visibleDanmaku = []
    this.cachedCandidates = []
    this.timeBuckets.clear()
    this.lastUpdateTime = -1
    this.renderer.render(this.visibleDanmaku, this.currentTime, 0, this.videoDuration / 1000)
    this.reconcileFrameDriver()

    this.cid = cid
    this.aid = aid
    this.videoDuration = duration

    // 计算分段数量
    const segmentCount = this.service.calculateSegmentCount(duration)

    logInfo(`[DanmakuController] 初始化: cid=${cid}, aid=${aid}, duration=${duration}ms, segments=${segmentCount}`)

    // 创建分段对象
    this.segments = []
    for (let i = 1; i <= segmentCount; i++) {
      const init: DanmakuSegmentInit = {
        segmentIndex: i,
        startTime: (i - 1) * 360000,
        endTime: i * 360000
      }
      const segment = new DanmakuSegment(init)
      this.segments.push(segment)
    }

    // 预加载第一段弹幕
    if (this.segments.length > 0) {
      logInfo('[DanmakuController] 开始加载第一段弹幕...')
      await this.loadSegment(0)
    } else {
      logWarn('[DanmakuController] 没有创建任何分段')
    }
  }

  /**
   * 按时长【扩容】分段列表（已存在 / 已加载的分段原样保留，数据不丢、不重复下载）
   *
   * 为什么需要单独一个方法：分段数由时长决定，而时长是"稍后才知道"的 ——
   * 播放器页挂载时 duration 常为 0，只能建 1 个分段；真实时长到位后必须补齐，
   * 否则超过第一个 6 分钟分段的弹幕永远不会被请求。
   *
   * @param duration 视频真实时长（毫秒）
   * @returns 补齐后的分段总数
   */
  ensureSegments(duration: number): number {
    const need = this.service.calculateSegmentCount(duration)
    if (need <= this.segments.length) {
      return this.segments.length   // 已是够用（含 duration=0 退化成 1 段的情况），不动
    }

    for (let i = this.segments.length + 1; i <= need; i++) {
      const init: DanmakuSegmentInit = {
        segmentIndex: i,
        startTime: (i - 1) * 360000,
        endTime: i * 360000
      }
      this.segments.push(new DanmakuSegment(init))
    }
    return this.segments.length
  }

  /**
   * 播放器拿到真实时长后回填（只扩容分段，不触发任何下载）
   * 后续 updateTime → checkSegmentLoading 会在时间推进到对应分段时按需加载。
   */
  updateDuration(duration: number): void {
    if (duration <= 0) {
      return
    }
    const before = this.segments.length
    const after = this.ensureSegments(duration)
    this.videoDuration = duration
    if (after > before) {
      logInfo(`[DanmakuController] 时长补齐 ${duration}ms，分段数 ${before} -> ${after}`)
    }
  }

  /**
   * 加载指定分段
   */
  private async loadSegment(index: number): Promise<void> {
    if (index < 0 || index >= this.segments.length) {
      return
    }

    const segment = this.segments[index]
    if (segment.loaded || this.loadingSegments.has(index)) {
      return
    }

    // ⭐ 必须在发起请求【之前】打上"加载中"标记。
    //   原因：segment.loaded 要等 await 结束才置位，而 updateTime 每约 100ms 就会调一次
    //   checkSegmentLoading —— 网络往返期间（实测 1.7 万条要 ~4 秒）会有多次调用同时通过
    //   `!segment.loaded` 这个判定，于是各自发一次请求、各自把同一批弹幕 push 进 allDanmaku。
    //   实测后果：分段 2 被加载 4 次，总弹幕数从 3.2 万虚涨到 8.2 万，同一条弹幕被叠加绘制
    //   4 次（视觉上发粗发糊），并白白多跑 3 次 rebuildBuckets。这里用独立的 in-flight 集合兜住。
    this.loadingSegments.add(index)

    try {
    logInfo(`[DanmakuController] 加载分段 ${index + 1}/${this.segments.length}`)

    // 根据配置选择数据源（xml/grpc），传递 apiSource
    const loadedSegment = await this.service.loadDanmakuSegment(this.cid, index + 1, this.config.apiSource)

    // 如果是 XML 模式且第一段加载失败，回退到历史弹幕API
    const isXmlFallback = this.config.apiSource !== 'grpc' && loadedSegment.items.length === 0 && index === 0 && this.allDanmaku.length === 0
    if (isXmlFallback) {
      logInfo('[DanmakuController] 分段加载失败，尝试历史弹幕API')
      const historyItems = await this.service.loadHistoryDanmaku(this.cid, this.aid)
      if (historyItems.length > 0) {
        this.allDanmaku = this.preprocessItems(historyItems)
        this.rebuildBuckets()
        segment.loaded = true
        logInfo(`[DanmakuController] 历史弹幕加载完成，总弹幕数: ${this.allDanmaku.length}`)
        return
      }
    }

    // ⭐ gRPC 模式回退：如果分段返回空（B站API对后续分段可能返回空），尝试加载 XML 全量弹幕
    if (this.config.apiSource === 'grpc' && loadedSegment.items.length === 0 && !this.grpcFallbackLoaded) {
      logInfo('[DanmakuController] gRPC分段返回空，尝试XML全量弹幕回退')
      this.grpcFallbackLoaded = true
      try {
        const xmlItems = await this.service.loadXmlDanmaku(this.cid)
        if (xmlItems.length > 0) {
          this.allDanmaku.push(...this.preprocessItems(xmlItems))
          this.allDanmaku.sort((a: DanmakuItem, b: DanmakuItem) => a.time - b.time)
          this.rebuildBuckets()
          logInfo(`[DanmakuController] XML回退成功，补充 ${xmlItems.length} 条弹幕，总数: ${this.allDanmaku.length}`)
          segment.loaded = true
          return
        }
      } catch (err) {
        logError(`[DanmakuController] XML回退加载异常: ${err}`)
      }
    }

    // 合并到总弹幕列表（先过滤 + 同内容合并去重）
    this.allDanmaku.push(...this.preprocessItems(loadedSegment.items))
    this.allDanmaku.sort((a: DanmakuItem, b: DanmakuItem) => a.time - b.time)
    this.rebuildBuckets()

    segment.loaded = true

    logInfo(`[DanmakuController] 分段 ${index + 1} 加载完成，总弹幕数: ${this.allDanmaku.length}`)
    } finally {
      // 无论成功、失败还是走了回退分支，都必须摘掉"加载中"标记，
      // 否则该分段会被永久卡在 in-flight 状态、再也无法重试。
      this.loadingSegments.delete(index)
    }
  }

  /**
   * ⭐ 弹幕预处理（数据加载期一次性执行，避免渲染期每帧重复过滤）
   * 1) 屏蔽过滤：shouldFilter 的弹幕直接丢弃，不进渲染管线
   * 2) 同内容合并：相同 content 合并为一条，count 累加，渲染显示 ×N
   * @param items 原始弹幕列表
   * @returns 处理后的弹幕列表
   */
  private preprocessItems(items: DanmakuItem[]): DanmakuItem[] {
    if (items.length === 0) {
      return items
    }

    const result: DanmakuItem[] = []
    const merged: Map<string, DanmakuItem> = new Map()

    for (let i = 0; i < items.length; i++) {
      const item = items[i]
      item.originalContent = item.content

      // ① 屏蔽过滤（前置）：规则在数据加载时生效，丢弃即不再渲染
      if (this.filter.shouldFilter(item)) {
        continue
      }

      // ② 同内容合并：保留第一条，count 累加（热门弹幕合并后渲染压力骤降）
      // ⚠️ 合并键必须带上【时间桶】。原先只用 content 作键，而这里处理的是整整一个
      //    360 秒分段的弹幕 —— 等于说 6 分钟内所有相同内容的弹幕会被合并成一条，
      //    且只保留【第一条的时间】；第一个时间点之后所有相同的弹幕全部消失，
      //    用户看到的就是"某些时间段几乎没有弹幕"。
      //    改成同一秒（1024ms 桶）内才合并，既压掉真刷屏又不吞掉后续时间的弹幕。
      const mergeKey = `${item.time >> 10}#${item.content}`
      const existing = merged.get(mergeKey)
      if (existing) {
        existing.count++
      } else {
        merged.set(mergeKey, item)
        result.push(item)
      }
    }

    // 合并完成后，将 count>1 的条目内容更新为 "原文 ×N"，
    // 保证宽度估算、碰撞检测与绘制内容一致
    for (let i = 0; i < result.length; i++) {
      const item = result[i]
      if (item.count > 1) {
        item.content = `${item.content} ×${item.count}`
      }
    }

    return result
  }

  /**
   * ⭐ 重建 0.1s 时间分桶索引（在数据进入 allDanmaku 后调用）
   * key = Math.floor(item.time / 100)，播放时 O(桶数) 取档
   */
  private rebuildBuckets(): void {
    this.timeBuckets.clear()
    const lastContent: Map<string, number> = new Map()
    const ordered = this.allDanmaku.slice().sort((a: DanmakuItem, b: DanmakuItem) => a.time - b.time)
    for (let i = 0; i < ordered.length; i++) {
      const item = ordered[i]
      const text = item.originalContent || item.content
      const previous = lastContent.get(text)
      item.repeatedInWindow = previous !== undefined && item.time - previous <= 8000
      lastContent.set(text, item.time)
      const key = Math.floor(item.time / 100)
      let bucket = this.timeBuckets.get(key)
      if (bucket === undefined) {
        bucket = []
        this.timeBuckets.set(key, bucket)
      }
      bucket.push(item)
    }

    // 新分段可能包含当前位置的弹幕，即使播放时间暂时不变也要使候选缓存失效。
    this.cachedCandidates = []
    if (this.renderActive && this.config.enable && this.visibleDanmaku.length === 0) {
      this.updateVisibleDanmaku()
      this.reconcileFrameDriver()
    }
  }

  /**
   * 设置画布尺寸
   * @param fullscreen 是否全屏/横屏播放（决定字号是否 ×1.2；必须由页面显式下发，别用画布比例猜）
   */
  setCanvasSize(width: number, height: number, fullscreen: boolean = false): void {
    this.canvasWidth = width
    this.canvasHeight = height
    this.trackManager.setFullscreen(fullscreen)
    this.trackManager.initialize(width, this.geometryHeight(height))
    this.renderer.setSize(width, height)
    this.publishTrackGeometry()
    logInfo(`[DanmakuController] 画布尺寸: ${width}x${height}${fullscreen ? ' (全屏/横屏)' : ''}`)
  }

  /**
   * ⭐ 下发画布**像素**尺寸（surface），只用于清屏；0 = 同逻辑视口。
   *
   * 与 `canvasWidth/canvasHeight`（逻辑视口，几何口径）是两件事：
   * 横屏分栏里画布宽刻意恒为窗口宽（拖动零重建），而逻辑视口宽只有窗口宽的 6 成左右。
   * 清屏必须按画布像素清，否则视口被拖宽时右边露出来的区域里还留着上一帧的字。
   */
  setSurfaceSize(width: number, height: number): void {
    this.renderer.setSurfaceSize(width, height)
  }

  /**
   * ⭐ 逻辑视口变化（横屏分栏拖动分隔线，逐帧调用）。
   *
   * 只做三件事：更新几何口径、同步渲染器视口、必要时补一帧。
   * **不重排屏上弹幕**（`reflowVisibleDanmaku` 会逐条 measureText，逐帧做就是卡顿本身）：
   * 屏上弹幕的 x / speed 在分配时就已经算好，宽度变化只影响**新**弹幕从哪儿进场
   * （`trackManager.canvasWidth` → `item.x = canvasWidth`）。
   * 行数真的变了（高度变化）才重排，和 `setTrackAreaHeight` 同一套判据。
   */
  setViewport(width: number, height: number, fullscreen: boolean = false): void {
    if (!(width > 0) || !(height > 0)) {
      return
    }
    if (width === this.canvasWidth && height === this.canvasHeight) return
    const heightChanged = height !== this.canvasHeight
    this.canvasWidth = width
    this.canvasHeight = height
    this.trackManager.setFullscreen(fullscreen)
    this.renderer.setSize(width, height)
    const previousRows = this.trackManager.trackRows
    const previousFont = this.trackManager.currentFontSize
    const rows = this.trackManager.updateGeometry(width, this.geometryHeight(height))
    if (rows !== previousRows || previousFont !== this.trackManager.currentFontSize) {
      this.reflowVisibleDanmaku()
      this.publishTrackGeometry()
      return
    }
    if (heightChanged) this.publishTrackGeometry()
    // 宽度变化不动屏上弹幕；但暂停时渲染循环是停的，静止弹幕要按新视口重新居中就得补画一帧
    if (!this.isPlaying) {
      this.renderer.render(this.visibleDanmaku, this.currentTime, 0, this.videoDuration / 1000)
    }
  }

  /**
   * ⭐ 下发行「轨道可用高度」（= 当前**可见**播放区高度，竖屏半屏随详情面板实时变）。
   *
   * 只重算轨道几何并重排屏上弹幕，**不动画布尺寸** —— 画布 surface 保持静止态常量，
   * 因此拖动面板全程零重建、零白闪。
   *
   * ⚠️ 行数没变就直接返回：拖动面板时高度逐帧变，但 `floor(h × 区域 ÷ 轨道高)` 只在跨过
   *    行边界时才变化。逐帧重排（每条都要 measureText + 重绘一帧）纯属浪费。
   * @param height 可用高度（vp）；<= 0 表示"跟画布同高"（恢复默认）
   */
  setTrackAreaHeight(height: number): void {
    const next = Math.max(0, height)
    if (next === this.trackAreaHeight) {
      return
    }
    this.trackAreaHeight = next
    if (this.canvasWidth <= 0 || this.canvasHeight <= 0) {
      return
    }
    const basis = this.geometryHeight(this.canvasHeight)
    const previousRows = this.trackManager.trackRows
    const previousFont = this.trackManager.currentFontSize
    const rows = this.trackManager.updateGeometry(this.canvasWidth, basis)
    // 只在跨完整行边界或切换横屏字号时重排，拖动时不逐帧量字。
    if (rows !== previousRows || previousFont !== this.trackManager.currentFontSize) {
      this.reflowVisibleDanmaku()
      logInfo(`[DanmakuController] 轨道可用高度: ${basis} (画布 ${this.canvasHeight}), 行数${this.trackManager.trackRows}`)
    }
    this.publishTrackGeometry()
  }

  /**
   * 轨道几何实际使用的高度：下发了可用高度就用它（并夹到画布内），否则跟画布同高。
   * 夹到画布内是防"面板下拉把区域拉得比画布还高"时轨道越出 canvas 被裁掉。
   */
  private geometryHeight(canvasHeight: number): number {
    const area = this.trackAreaHeight
    // ⚠️ 用 `!(area > 0)` 而不是 `area <= 0`：单元测试里用 Object.create(prototype) 造替身，
    //    字段可能还是 undefined —— `undefined <= 0` 为 false，会一路算出 NaN 行数。
    if (!(area > 0)) {
      return canvasHeight
    }
    return Math.min(canvasHeight, Math.max(1, area))
  }

  /**
   * 把当前几何同步给设置面板：面板据此显示「10% · 1行」并实时预览拖动后的行数，
   * 避免"区域缩到 10% 为什么只有一行"这种只能靠猜的疑问。
   *   面板按相同字号和可见高度计算完整行数。
   */
  private publishTrackGeometry(): void {
    AppStorage.setOrCreate<number>('danmakuTrackRows', this.trackManager.trackRows)
    AppStorage.setOrCreate<number>('danmakuTrackHeight', this.trackManager.currentTrackHeight)
    AppStorage.setOrCreate<number>('danmakuTrackFont', this.trackManager.currentFontSize)
    // ⚠️ 这里必须发**轨道用高**而不是画布高：面板的「N%·M行」是按这个高度换算的，
    //    发画布高会让"面板上推后明明只有 7 行、面板还显示 11 行"。
    AppStorage.setOrCreate<number>('danmakuCanvasHeight', this.geometryHeight(this.canvasHeight))
  }

  /**
   * 设置渲染上下文
   */
  setRenderContext(context: CanvasRenderingContext2D): void {
    this.renderer.setContext(context)
  }

  /**
   * 设置Cookie
   */
  setCookie(cookie: string): void {
    this.service.setCookie(cookie)
  }

  /**
   * 更新播放时间
   * @param time 当前播放时间（毫秒）
   */
  async updateTime(time: number): Promise<void> {
    // ⭐ seek 检测：时间跳变超过 5 秒说明发生了跳转（拖进度条 / 切集 / 续播定位）。
    //   此时屏幕上遗留的滚动弹幕，位置是基于旧时间一帧帧推进出来的，与新时间点完全对不上，
    //   必须整体重置，否则会出现"弹幕停在半路不动""新旧弹幕挤在一起"这类错乱。
    //   阈值取 5 秒（而不是 2 秒）：正常播放的 timeUpdate 间隔通常 100ms~1s，
    //   但卡顿时可能拉长到数秒，阈值太小会把卡顿误判成 seek、把弹幕反复清空。
    const prev = this.currentTime
    this.currentTime = time
    if (prev > 0 && Math.abs(time - prev) > 5000) {
      this.resetScrollingState()
      this.renderer.render(this.visibleDanmaku, this.currentTime, 0, this.videoDuration / 1000)
      this.lastFrameTimestamp = 0
      this.runFrame(true)
    }

    // 检查是否需要加载新分段
    await this.checkSegmentLoading()
    if (time !== this.currentTime) return;

    // 更新轨道状态（释放过期轨道）
    this.trackManager.updateTracks(time)

    // ⭐ 渲染链自愈：播放中（isPlaying=true）但自调度链已经停掉时，重新拉起。
    //   为什么需要：链一旦中断（帧回调里抛异常、config.enable 短暂为 false 等），
    //   画面就永久静止在最后一帧 —— 位置不再推进，停在 x=canvasWidth 的弹幕滞留在右边缘，
    //   还把每条滚动轨道判成"放不下"，导致后续弹幕全部被丢弃。
    //   表现为"视频在播但弹幕不动 / 有时完全没有弹幕"，且无法自行恢复。
    //   有这一层兜底后，即使触发原因再出现，下一帧时间回调就会把渲染链救回来。
    if (this.isPlaying && this.config.enable && !this.renderActive) {
      logWarn('[DanmakuController] 渲染链已停止，自动重启')
      this.startRendering()
    }

    // 播放时钟变化立即检查新弹幕；250ms 轮询只补足没有时间回调的空屏间隔。
    this.updateVisibleDanmaku()
    this.reconcileFrameDriver()
  }

  /**
   * 重置滚动弹幕的运行时状态（seek / 切集后调用）
   * 把轨道分配和位置全部作废，让弹幕按新的时间点重新分配、从右侧重新进入
   */
  private resetScrollingState(): void {
    // ⚠️ 必须遍历【全量弹幕】而不是只遍历 visibleDanmaku。
    //    原因：滚动弹幕一旦移出屏幕就会被 visibleDanmaku 剔除，但它们仍留在 allDanmaku 里，
    //    且 track 仍是旧轨道号（>=0）、x 冻结在屏幕外。seek 回到之前看过的时间点后，
    //    这些弹幕重新落进时间窗口，却会被 updateVisibleDanmaku 的可见性判定读成
    //    "已分配轨道 + 位置在屏外" → 直接剔除；而分配轨道那一步只处理 track<0 的项，
    //    于是它们永远不会被重新分配 → 表现为"往回拖进度条后弹幕明显变少、甚至一条都没有"。
    //    这里统一作废全部项的运行时状态，让它们按新时间点重新分配、重新从右侧进入。
    for (let i = 0; i < this.allDanmaku.length; i++) {
      const item = this.allDanmaku[i]
      item.track = -1
      item.dropped = false
      item.visible = true
      // ⭐ missed 必须一起清：seek 到之前看过的时间点后，那些"当时被挤掉"的弹幕
      //   需要重新获得一次上屏机会，否则往回拖之后弹幕会明显变少。
      item.missed = false
    }
    this.visibleDanmaku = []
    this.cachedCandidates = []
    this.lastUpdateTime = -1          // 强制下次重算候选（跳过 <100ms 的缓存分支）
    this.trackManager.clearTracks()
    logInfo(`[DanmakuController] 检测到时间跳变，已重置弹幕滚动状态（全量 ${this.allDanmaku.length} 条）`)
  }

  /**
   * 检查是否需要加载新分段
   */
  private async checkSegmentLoading(): Promise<void> {
    // 计算当前时间对应的分段索引
    const segmentIndex = Math.floor(this.currentTime / 360000)

    // ⭐ 记录切段日志（不再以切换作为加载触发条件）
    if (segmentIndex !== this.currentSegment) {
      this.currentSegment = segmentIndex
      logInfo(`[DanmakuController] 切换到分段 ${segmentIndex + 1}`)
    }

    // ⭐ 每次时间更新都确保当前段+下一段已加载（loaded 幂等；加载失败可自然重试，
    // 修复长视频深位置（如25min）新挂载实例只预载第1段、当前段无任何请求导致空白的问题）
    if (segmentIndex < this.segments.length && !this.segments[segmentIndex].loaded) {
      await this.loadSegment(segmentIndex)
    }

    // 预加载下一段
    if (segmentIndex + 1 < this.segments.length) {
      await this.loadSegment(segmentIndex + 1)
    }
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // ⭐ 可见性判定的纯函数区（无状态、不碰 this，回归脚本直接切片执行：
  //    scripts/test-danmaku-exit-authority.cjs）
  //
  //    为什么要把它们抠出来：弹幕"提前消失"类 bug 的根因几乎都在口径上
  //    （播放时间 vs 墙钟时间、窗口 vs 生存期），必须能用数值断言锁死。
  // ═══════════════════════════════════════════════════════════════════════════

  /**
   * 候选窗口（播放时间轴毫秒）。
   *
   * 口径：滚动弹幕的**播放时间穿越时长恒等于 `scrollDuration`** ——
   *   speed(px/墙钟ms) = (画布宽 + 文字宽) / scrollDuration × 倍速
   *   ⇒ 墙钟穿越 = scrollDuration / 倍速，播放时间穿越 = scrollDuration。
   * 所以这里**不能**再除以 `config.speed`（旧实现就是除的，倍速越高窗口越小），
   * 也不能写死 7000（面板"弹幕速度"可选 3000~14000ms）。
   *
   * 下限 11s 保证"打卡后最晚 1s 才上屏 + 1s 时间回调抖动"也有富余；
   * 上限 30s 只是为了控制分桶扫描量（超过部分由 carryOver 兜住，见下）。
   */
  static trailWindowMs(scrollDuration: number): number {
    const dur = (typeof scrollDuration === 'number' && scrollDuration >= 1000) ? scrollDuration : 7000
    return Math.min(30000, Math.max(11000, Math.ceil(dur) + 3000))
  }

  /**
   * 已上屏的滚动弹幕是否应当从可见列表里移除。
   *
   * **唯一判据是位置**：整条尾巴（x + width）越过左边界才算真正出屏。
   * 右侧（x > canvasW）一律保留 —— 画布尺寸变化后它还要继续滚进来，
   * 此时把它剔除会让它的 x 永久冻结、再也回不来（旧实现就有这个洞）。
   *
   * `lifeMs` 是极宽松的时间兜底（≥60s 播放时间），只用来清理"位置真的不再推进"的
   * 幽灵项；锚点是 `shownAt`（真正上屏那一刻），不是 `time`（视频里的打卡时间）。
   */
  static scrollingGone(item: DanmakuItem, now: number, lifeMs: number): boolean {
    if (item.x + item.width > 0) {
      const anchor = item.shownAt > 0 ? item.shownAt : item.time
      return now > anchor + lifeMs
    }
    return true
  }

  /**
   * 从上一轮的可见列表里挑出"还需要续命"的弹幕：已经上屏、此刻仍在屏内，
   * 但打卡时间已经落在候选窗口之外。
   *
   * 这是候选窗口的安全阀：窗口只是取档手段，不能当生存期上限。
   * 返回项全部满足 `time < minTime`，拼到候选数组前面仍保持 time 升序。
   */
  static carryOver(prev: DanmakuItem[], minTime: number): DanmakuItem[] {
    const out: DanmakuItem[] = []
    for (let i = 0; i < prev.length; i++) {
      const it = prev[i]
      if (it.track >= 0 && it.x + it.width > 0 && it.time < minTime) {
        out.push(it)
      }
    }
    return out
  }

  /** 滚动弹幕穿越时长（播放时间轴毫秒；面板可调，非法值退回官方默认 7s） */
  private get scrollDurationMs(): number {
    const v = this.config.scrollDuration
    return (typeof v === 'number' && v >= 1000) ? v : 7000
  }

  /** 静止弹幕（顶部/底部）停留时长（播放时间轴毫秒；面板可调，非法值退回官方默认 4s） */
  private get staticDurationMs(): number {
    const v = this.config.staticDuration
    return (typeof v === 'number' && v >= 500) ? v : 4000
  }

  /**
   * 更新可见弹幕列表（优化版）
   */
  private updateVisibleDanmaku(): void {
    // 优化：如果时间变化小于100ms，使用缓存的候选弹幕
    const timeDiff = Math.abs(this.currentTime - this.lastUpdateTime)
    const useCache = timeDiff < 100 && this.cachedCandidates.length > 0

    // ⭐ 候选窗口（播放时间轴毫秒）：按**用户设置的穿越时长**推算，不能用固定常量。
    //   ① 口径要搞清楚：speed = (画布宽 + 文字宽) / scrollDuration × 倍速（px / 墙钟毫秒），
    //      ⇒ 墙钟穿越 = scrollDuration / 倍速，而【播放时间】穿越恒等于 scrollDuration
    //      （倍速越高墙钟越快、播放时间不变）。旧公式写成 `7000 / config.speed`，
    //      把墙钟口径当播放口径用，倍速越高窗口反而越小。
    //   ② 也不能写死 7000：面板里"弹幕速度"可选 3000~14000ms（极慢 = 14000）。
    //      写死 7000 时极慢档的弹幕滚到 ~78% 就被这个窗口丢出候选集 —— 见下方 filter 的注释。
    const trailWindow = DanmakuController.trailWindowMs(this.config.scrollDuration)
    // ⭐ 前向窗口只需要很小的容差：下面的可见性判定要求 currentTime >= item.time，
    //   任何"未来弹幕"都会被直接丢弃。原先也开 30 秒，等于每次白收集一半用不上的弹幕
    //   （分桶扫描量翻倍），纯浪费。
    const forwardWindow = 1000

    let candidates: DanmakuItem[]

    if (useCache) {
      // 使用缓存的候选弹幕
      candidates = this.cachedCandidates
    } else {
      // ⭐ 0.1s 时间分桶取档（仿 PiliPlus _dmSegMap）：直接按桶范围收集，替代二分+线性扫描
      const minTime = Math.max(0, this.currentTime - trailWindow)
      const maxTime = this.currentTime + forwardWindow
      const minBucket = Math.floor(minTime / 100)
      const maxBucket = Math.floor(maxTime / 100)

      candidates = []
      for (let b = minBucket; b <= maxBucket; b++) {
        const bucket = this.timeBuckets.get(b)
        if (bucket !== undefined) {
          for (let i = 0; i < bucket.length; i++) {
            candidates.push(bucket[i])
          }
        }
      }

      // ⭐ 续命：候选窗口只是**取档手段**，绝不能当生存期上限。
      //   已经上屏、此刻仍在屏内的弹幕，即使打卡时间早于 minTime 也必须留在候选里 ——
      //   否则"窗口 < 实际穿越时长"时它会被静默丢掉：位置还在屏幕中间，整条人就没了。
      //   窗口不够用的场景都是偶发的：极慢档（14000ms）、固定速度模式下的超宽弹幕、
      //   声画同步临时把视频拉到 2x 而弹幕仍按 1x 走、渲染链被卡住导致位置落后于播放时间。
      //   这也正是用户看到的"有时候第一个字离屏幕边缘还很远就消失"。
      const carried = DanmakuController.carryOver(this.visibleDanmaku, minTime)
      if (carried.length > 0) {
        // carried 里全是 time < minTime 的旧弹幕，拼在前面仍保持 time 升序（maxCount 依赖这个顺序）
        candidates = carried.concat(candidates)
      }

      // 更新缓存
      this.cachedCandidates = candidates
      this.lastUpdateTime = this.currentTime
    }

    // ⭐ 单次遍历同时完成「时间窗口筛选」和「出屏弹幕剔除」（原先分两趟 filter，
    //   候选集上千条时每 100ms 就要多走一趟，白白多一遍回调开销）。
    //
    //   为什么必须剔除出屏弹幕：候选里会残留大量早已滚出屏幕的弹幕，
    //   这些幽灵弹幕会占满 maxCount 配额，把真正该显示的新弹幕挤掉，
    //   表现为"密集时段新弹幕反而不出现"。
    const now = this.currentTime
    // ⭐ 已上屏弹幕的【时间兜底】故意取得极宽松（≥60s 播放时间），正常永远由位置判定收尾。
    //   它唯一的职责是清理"x 真的不再推进"的幽灵弹幕（渲染链停摆、画布重建后被遗忘的项），
    //   绝不能用来判"该出屏了"—— 原先这里是「窗口 = 11000ms 播放时间」，
    //   任何穿越时长比它长的弹幕都会在屏幕中间被整条抹掉（用户反馈的现象）。
    const scrollLifeMs = Math.max(this.scrollDurationMs * 4, 60000)
    const visible = candidates.filter((item: DanmakuItem) => {
      // 出现时间未到 → 一律不可见（顺带把未来弹幕挡在窗口外）
      if (now < item.time) {
        return false
      }

      // ⭐ 未分配过轨道的弹幕必须处在自己的【注入窗口】内，否则永久跳过。
      //   对齐官方/PiliPlus：一条弹幕只在它自己的时间点（100ms 桶）尝试上屏一次，
      //   轨道放不下就丢弃，**不会**在几秒后轨道空出来时再补显示。
      //   没有这条限制时，过去十几秒内所有分配失败的旧弹幕会持续重试，
      //   一旦轨道空出来就集体涌入 → 屏幕上冒出与当前画面无关的迟到弹幕。
      //   容差 1000ms 是留给"分段数据晚到"的（网络往返导致的几百毫秒延迟不算迟到）。
      if (item.track < 0 && (item.missed || now - item.time > INJECT_GRACE_MS)) {
        return false
      }

      if (item.isScrolling()) {
        // 未分配过轨道的还无从判断位置，保留（下一段会尝试分配轨道）
        if (item.track < 0) {
          return true
        }
        // ⭐ 已上屏的滚动弹幕：**唯一的出屏判据是位置**（整条尾巴越过左边界）。
        //   不能再用"时间窗口"参与判定 —— 视频倍速、弹幕速度档位（3000~14000ms）、
        //   音画同步临时 2x、渲染链落帧都会让"播放时间"与"实际走了多远"脱钩，
        //   一旦两者错配，窗口就会在弹幕还在屏幕中间时把它删掉。
        return !DanmakuController.scrollingGone(item, now, scrollLifeMs)
      }

      // 静止弹幕（顶部/底部）：按各自的停留时长判定（默认 4 秒，对齐官方 staticDuration）
      // 锚点用 shownAt（真正上屏那一刻），不能用 time —— 否则晚注入几百毫秒就少显示这么久。
      const anchor = item.shownAt > 0 ? item.shownAt : item.time
      const duration = item.duration > 0 ? item.duration : this.staticDurationMs
      return now <= anchor + duration
    })

    this.visibleDanmaku = visible

    // ⭐ 为新弹幕分配轨道；分配失败的标记 dropped 并在本帧列表里移除。
    //   为什么必须移除：顶/底弹幕轨道只有 5 条，满员时 assignTrack 返回 -1，而这些弹幕的
    //   x/y 还停在默认值 0，留在列表里就会被画到画布左上角（表现是"弹幕跑到边角、没对齐"）。
    //   移除后，等轨道空出来的下一帧它还会重新参与分配，相当于"让位后再显示"。
    const assigned: DanmakuItem[] = []
    for (let i = 0; i < this.visibleDanmaku.length; i++) {
      const item = this.visibleDanmaku[i]
      // ⭐ 播放途中被面板改过的屏蔽开关（按类型 / 彩色 / 云屏蔽等级）在这里即时生效。
      //   不能只靠加载期的 shouldFilter：那时候数据早就进管线了，
      //   而用户勾掉"顶部弹幕"时**上半屏正在显示的顶部弹幕必须当场消失**。
      if (!item.isSelf && this.filter.shouldFilterRuntime(item)) {
        item.visible = false
        continue
      }
      if (item.track < 0) {
        // ⭐ 分配轨道前先定好两件事，因为轨道碰撞检测与出屏判定都依赖它们：
        //   ① 绘制字号（B站原始字号 → 按 config 归一化，大小号收敛到 0.8~1.15 倍）
        //   ② 真实宽度（measureText，带缓存；拿不到上下文时 assignTrack 内部退回估算值）
        this.trackManager.normalizeFontSize(item)
        const measured = this.renderer.measureWidth(item.content, item.fontSize)
        if (measured > 0) {
          item.width = measured
          item.widthFontSize = item.fontSize
        }
        const track = this.trackManager.assignTrack(item, this.currentTime)
        if (track < 0) {
          item.dropped = true
          // ⭐ 对齐官方：这一时刻放不下就【永久丢弃】。
          //   不标记的话，它会在后续每一帧继续重试，等几秒后轨道空出来再冒出来 ——
          //   那条弹幕的内容已经和当前画面对不上了（"迟到弹幕"）。
          item.missed = true
          continue
        }
      }
      item.dropped = false
      // ⭐ 重置可见标志：刚从 allDanmaku 加入的弹幕可能之前被渲染器标记为不可见
      item.visible = true
      assigned.push(item)
    }
    this.visibleDanmaku = this.prioritizeSelfDanmaku(assigned)

    // ⭐ 限制最大数量：优先保留【已在屏幕上】（已分配轨道）的弹幕，剩余名额给最新的。
    //   原实现直接 slice(0, maxCount)，而列表是按时间升序排的 —— 等于永远砍掉队尾的新弹幕，
    //   密集时段新弹幕被系统性挤掉（"该出现的没出现"）。
    if (this.visibleDanmaku.length > this.config.maxCount &&
      !this.visibleDanmaku.some((item: DanmakuItem) => item.isSelf)) {
      const onScreen: DanmakuItem[] = []
      const pending: DanmakuItem[] = []
      for (let i = 0; i < this.visibleDanmaku.length; i++) {
        const it = this.visibleDanmaku[i]
        if (it.track >= 0) {
          onScreen.push(it)
        } else {
          pending.push(it)
        }
      }
      if (onScreen.length >= this.config.maxCount) {
        this.visibleDanmaku = onScreen.slice(0, this.config.maxCount)
      } else {
        // pending 同为时间升序，取尾部 = 用最新的若干条把名额补满
        const rest = this.config.maxCount - onScreen.length
        this.visibleDanmaku = onScreen.concat(pending.slice(Math.max(0, pending.length - rest)))
      }
    }

    // 更新统计信息
    this.stats.displayedCount = this.visibleDanmaku.length
    this.stats.totalCount = this.allDanmaku.length
  }

  startRendering(): void {
    if (this.renderActive) return;
    this.isPlaying = true
    if (!this.config.enable) return;

    this.renderActive = true
    this.lastFrameTimestamp = 0
    if (this.visibleDanmaku.length === 0) {
      this.runFrame(true)
    } else {
      this.reconcileFrameDriver()
    }

    logInfo('[DanmakuController] 开始渲染')
  }

  /** 自发项最后绘制并保留名额；同一可见行上的普通项让位，避免一行区域内叠字。 */
  private prioritizeSelfDanmaku(items: DanmakuItem[]): DanmakuItem[] {
    const self = items.filter((item: DanmakuItem) => item.isSelf)
    if (self.length === 0) return items
    const normal = items.filter((item: DanmakuItem) => {
      if (item.isSelf) return false
      if (self.some((own: DanmakuItem) => Math.abs(own.y - item.y) < Math.max(own.height, item.height))) {
        item.track = -1
        item.missed = true
        item.dropped = true
        item.visible = false
        return false
      }
      return true
    })
    return normal.slice(0, Math.max(0, this.config.maxCount - self.length)).concat(self)
  }

  /**
   * 有弹幕时首选 120Hz displaySync；空屏只保留 250ms 候选检查。
   * 两条驱动链在切换前先停掉旧的一条，避免同时推进弹幕。
   */
  private reconcileFrameDriver(): void {
    if (!this.renderActive) return;
    if (!this.config.enable) {
      this.renderActive = false
      this.stopFrameSync()
      this.cancelRenderTimer()
      return
    }

    if (this.visibleDanmaku.length === 0) {
      this.stopFrameSync()
      if (this.renderTimerDelay !== 250) {
        // 末条弹幕可能是从播放时间回调剔除的，交给 renderer 的脏标记清掉上一帧。
        this.renderer.render(this.visibleDanmaku, this.currentTime, 0, this.videoDuration / 1000)
      }
      this.lastFrameTimestamp = 0
      this.scheduleRenderTimer(250)
      return
    }
    if (this.frameSyncRunning) return;
    if (!this.frameSyncUnavailable) {
      this.cancelRenderTimer()
      if (this.startFrameSync()) return;
    }
    this.scheduleRenderTimer(16)
  }

  private startFrameSync(): boolean {
    if (this.frameSyncUnavailable) return false;
    try {
      if (this.frameSync === null) {
        this.frameSync = displaySync.create()
        this.frameSync.setExpectedFrameRateRange({ min: 60, max: 120, expected: 120 })
        this.frameSync.on('frame', this.onFrameTick)
      }
      this.frameSync.start()
      this.frameSyncRunning = true
      return true
    } catch (e) {
      this.frameSyncUnavailable = true
      logWarn(`[DanmakuController] displaySync 不可用，退回定时器驱动: ${JSON.stringify(e)}`)
      return false
    }
  }

  private stopFrameSync(): void {
    if (!this.frameSyncRunning) return;
    this.frameSyncRunning = false
    try {
      this.frameSync?.stop()
    } catch (e) {
      logWarn(`[DanmakuController] 停止 vsync 驱动失败: ${JSON.stringify(e)}`)
    }
  }

  private onFrameTick = (_info: displaySync.IntervalInfo): void => {
    if (this.frameSyncRunning) this.runFrame(false)
  }

  private runFrame(checkCandidates: boolean): void {
    try {
      if (!this.renderActive || !this.config.enable) return;
      if (checkCandidates) {
        this.updateVisibleDanmaku()
      } else if (this.visibleDanmaku.length > 0) {
        this.render()
      }
    } catch (e) {
      logError(`[DanmakuController] 渲染帧异常（已捕获，不影响后续帧）: ${JSON.stringify(e)}`)
    } finally {
      this.reconcileFrameDriver()
    }
  }

  private scheduleRenderTimer(delay: number): void {
    if (this.renderTimer !== 0 && this.renderTimerDelay === delay) return;
    this.cancelRenderTimer()
    const timer = setTimeout(() => {
      if (this.renderTimer !== timer) return;
      this.renderTimer = 0
      this.runFrame(delay === 250)
    }, delay)
    this.renderTimer = timer
    this.renderTimerDelay = delay
  }

  private cancelRenderTimer(): void {
    if (this.renderTimer !== 0) clearTimeout(this.renderTimer)
    this.renderTimer = 0
    this.renderTimerDelay = 0
  }

  stopRendering(): void {
    this.renderActive = false
    this.isPlaying = false
    this.cancelRenderTimer()
    this.stopFrameSync()
    this.lastFrameTimestamp = 0
    // 暂停保留最后一帧弹幕。
    logInfo('[DanmakuController] 停止渲染')
  }

  private render(): void {
    const now = Date.now()
    // 计算帧间增量时间(dt)：用真实时间差推进弹幕位置
    // 独立于 currentTime 的更新频率，保证60fps流畅滚动
    const dt = this.lastFrameTimestamp > 0 ? now - this.lastFrameTimestamp : 16
    this.lastFrameTimestamp = now

    // 限制最大dt：只用于挡"页面被挂起/极端卡顿"这类异常，不能收得太紧。
    //   ⚠️ 原先截到 50ms 反而是 bug：dt 本身就是真实经过的时间，弹幕"应该"走这么远，
    //   截断只会让它永久落后于真实进度，累积起来就是弹幕越来越偏向右侧（视觉上堆积），
    //   而且 seek/暂停恢复后也无法自愈。放宽到 200ms 足以消除正常掉帧造成的漂移。
    const cappedDt = Math.min(dt, 200)

    const startTime = now

    // 使用增量时间(dt)推进滚动位置，每帧移动固定像素量
    if (this.renderer.render(this.visibleDanmaku, this.currentTime, cappedDt, this.videoDuration / 1000) === false) {
      this.visibleDanmaku = []
      this.stats.displayedCount = 0
    }

    // 更新统计信息
    this.stats.renderTime = Date.now() - startTime

    // 触发回调
    if (this.onStatsUpdate) {
      this.onStatsUpdate(this.stats)
    }
  }

  /**
   * 添加弹幕（实时发送）
   */
  addDanmaku(item: DanmakuItem): void {
    // 本地回显以真正注入的播放进度为锚点，加载等待不能吃掉静止弹幕的停留时间。
    if (item.isSelf) item.time = this.currentTime
    // 添加到列表
    this.allDanmaku.push(item)

    // ⭐ 同步加入 0.1s 时间分桶索引
    const key = Math.floor(item.time / 100)
    let bucket = this.timeBuckets.get(key)
    if (bucket === undefined) {
      bucket = []
      this.timeBuckets.set(key, bucket)
    }
    bucket.push(item)
    // 注入发生在同一播放时刻时也必须刷新候选，否则下一帧会拿旧缓存把它剔掉。
    this.cachedCandidates = []
    this.lastUpdateTime = -1

    // 立即分配轨道（与 updateVisibleDanmaku 路径保持一致：先归一化字号 + 取真实宽度）
    this.trackManager.normalizeFontSize(item)
    const mw = this.renderer.measureWidth(item.content, item.fontSize)
    if (mw > 0) {
      item.width = mw
      item.widthFontSize = item.fontSize
    }
    const track = this.trackManager.assignTrack(item, this.currentTime)
    if (track < 0) {
      item.missed = true
      item.dropped = true
      return
    }

    // 添加到可见列表
    this.visibleDanmaku.push(item)
    this.visibleDanmaku = this.prioritizeSelfDanmaku(this.visibleDanmaku)
    item.visible = true
    item.dropped = false
    // 暂停时没有帧驱动，也要立即回显已成功发送的弹幕。
    this.renderer.render(this.visibleDanmaku, this.currentTime, 0, this.videoDuration / 1000)
    this.reconcileFrameDriver()

    logInfo(`[DanmakuController] 添加弹幕: ${item.content}`)
  }

  /**
   * 发送弹幕到服务器
   */
  async sendDanmaku(content: string, color: number = 0xFFFFFF): Promise<boolean> {
    // TODO: 调用B站API发送弹幕
    logInfo(`[DanmakuController] 发送弹幕: ${content}`)

    // 模拟添加到本地
    const init: DanmakuItemInit = {
      id: Date.now(),
      content: content,
      time: this.currentTime,
      color: color,
      fontSize: this.config.fontSize
    }
    const item = new DanmakuItem(init)

    this.addDanmaku(item)
    return true
  }

  /**
   * ⭐「弹幕设置」面板改动后的应用入口（此前没有任何调用点 —— 改完设置要重进播放页才生效）。
   *
   * 与 `updateConfig()` 的区别：
   *   - `updateConfig()` 会替换 config 引用并让渲染器清空所有宽度/字体缓存，适合"换了一个
   *     配置对象"的场景；而本项目严格禁止换对象（controller/renderer/filter 都持有构造时的引用），
   *     面板改的只是**同一个对象上的字段**，调它反而白白清掉大量缓存。
   *   - 这里需要三件事：
   *     ① 让轨道按新字号/显示区/行高**就地重算**（`updateGeometry`，保留正在滚动的弹幕，
   *        不会像 `initialize` 那样把轨道状态清空导致叠字）；
   *     ② **重排已经在屏上的弹幕**（字号、行高、行号、宽度全部按新几何刷一遍）。
   *        这一步是"设置不生效"的主因：旧实现只重算轨道几何，屏上的弹幕还带着旧字号/旧 y，
   *        要等它们滚出屏幕（最长 14s）才轮到新设置；暂停时更是永远看不到变化。
   *     ③ 立刻重绘一帧 —— 渲染循环只在播放时跑，暂停状态下不主动重画就等于什么都没发生。
   */
  applyDisplaySettings(width: number, height: number, fullscreen: boolean = false): void {
    if (width <= 0 || height <= 0) {
      return
    }
    this.canvasWidth = width
    this.canvasHeight = height
    this.trackManager.setFullscreen(fullscreen)
    this.trackManager.updateGeometry(width, this.geometryHeight(height))
    this.filter.updateConfig(this.config)
    this.renderer.setSize(width, height)
    this.renderer.updateConfig(this.config)
    this.publishTrackGeometry()
    this.reflowVisibleDanmaku()
    logInfo(`[DanmakuController] 弹幕显示设置已应用: ${width}x${this.geometryHeight(height)}, 行数${this.trackManager.trackRows}, 轨道高${this.trackManager.currentTrackHeight}`)
  }

  /**
   * 按**当前**几何重排屏上弹幕（设置面板改动后调用）。
   *
   * 处理三类状态：
   *   ① `track >= 新行数`：新区域装不下这条弹幕 —— 直接退场（否则它会留在区域外继续画，
   *      用户看到的是"区域缩到 10% 但下面几行还在动"）。标 `missed` 让它不再重试。
   *   ② `track >= 0` 且仍在区域内：按新字号重算绘制字号、宽度（measureText 优先，无上下文
   *      时退回估算）与基线 y；x 保持不动（正在滚的继续滚，不会瞬移）。
   *   ③ `track < 0`（尚未上屏）：原样保留，下一次 `updateVisibleDanmaku` 会按新几何分配轨道。
   *
   * 最后无条件重绘一帧（dt=0，不推进位置）：暂停时渲染链是停的，不重画就完全看不到设置生效。
   */
  private reflowVisibleDanmaku(): void {
    if (this.visibleDanmaku.length === 0) {
      this.renderer.render(this.visibleDanmaku, this.currentTime, 0, this.videoDuration / 1000)
      this.stats.displayedCount = 0
      return
    }

    const rows = this.trackManager.trackRows
    const kept: DanmakuItem[] = []
    for (let i = 0; i < this.visibleDanmaku.length; i++) {
      const item = this.visibleDanmaku[i]
      if (item.track < 0) {
        kept.push(item)
        continue
      }
      if (item.track >= rows) {
        if (item.isSelf) {
          // 缩到一行时，自发项迁入仍可见的行，而不是被区域裁掉。
          item.track = -1
          this.trackManager.assignTrack(item, this.currentTime)
        } else {
          item.track = -1
          item.missed = true
          item.visible = false
          item.dropped = true
          continue
        }
      }
      // 字号：统一字号模式直接取新 baseFont；保留大小差异模式按 rawFontSize 重新收敛
      this.trackManager.normalizeFontSize(item)
      const measured = this.renderer.measureWidth(item.content, item.fontSize)
      item.width = measured > 0 ? measured : this.trackManager.estimateTextWidth(item.content, item.fontSize)
      item.widthFontSize = item.fontSize
      item.height = this.trackManager.currentTrackHeight
      item.y = this.trackManager.trackBaselineY(item.track, DanmakuController.trackKindOf(item))
      item.visible = true
      kept.push(item)
    }

    this.visibleDanmaku = this.prioritizeSelfDanmaku(kept)
    this.stats.displayedCount = this.visibleDanmaku.length
    // dt=0：只重画，不推进位置
    this.renderer.render(this.visibleDanmaku, this.currentTime, 0, this.videoDuration / 1000)
    this.reconcileFrameDriver()
  }

  /** 轨道类型（决定 y 的排布方向）：滚动/顶部自上而下，底部自下而上 */
  private static trackKindOf(item: DanmakuItem): string {
    if (item.isScrolling()) {
      return 'scroll'
    }
    return (item.type === DanmakuType.TOP || item.type === DanmakuType.TOP_FIXED) ? 'top' : 'bottom'
  }

  /**
   * 更新配置
   */
  updateConfig(config: DanmakuConfig): void {
    this.config = config
    this.trackManager.initialize(this.renderer.getPerformanceStats().canvasWidth,
      this.renderer.getPerformanceStats().canvasHeight)
    this.filter.updateConfig(config)
    this.renderer.updateConfig(config)
    this.reconcileFrameDriver()

    logInfo('[DanmakuController] 配置已更新')
  }

  /**
   * 设置统计更新回调
   */
  setStatsCallback(callback: (stats: DanmakuStats) => void): void {
    this.onStatsUpdate = callback
  }

  /**
   * 获取统计信息
   */
  getStats(): DanmakuStats {
    return this.stats
  }

  /**
   * 清空所有弹幕
   */
  clear(): void {
    this.allDanmaku = []
    this.visibleDanmaku = []
    this.timeBuckets.clear()
    this.cachedCandidates = []
    this.segments.forEach((segment: DanmakuSegment) => {
      segment.loaded = false
    })
    this.trackManager.clearTracks()
    this.renderer.clear()
    this.reconcileFrameDriver()

    logInfo('[DanmakuController] 清空所有弹幕')
  }

  /**
   * 销毁控制器
   */
  destroy(): void {
    this.stopRendering()
    // vsync 驱动连同回调一起摘掉：只 stop 不 off 的话，回调仍挂在 DisplaySync 上，
    // 控制器（含整份弹幕数据）会被回调引用住，页面反复进出时白占内存。
    if (this.frameSync !== null) {
      try {
        this.frameSync.off('frame', this.onFrameTick)
      } catch (e) {
        logWarn(`[DanmakuController] 摘除 vsync 回调失败: ${JSON.stringify(e)}`)
      }
      this.frameSync = null
    }
    this.service.destroy()
    this.clear()

    logInfo('[DanmakuController] 已销毁')
  }
}
