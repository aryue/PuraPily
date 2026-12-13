/**
 * OfflineCacheService.ts
 * 离线缓存服务 — 参照 PiliPlus-ohos 的下载实现（DASH 高画质双流 + Range 断点续传）
 *
 * 目录结构：
 * filesDir/offline/{bvid}_{cid}/
 *   ├── entry.json   # 条目元数据
 *   ├── video.m4s    # DASH 视频轨（无 audioUrl 时即 FLV 完整流）
 *   └── audio.m4s    # DASH 音频轨（仅分离流时存在）
 */
import { isKnownQuality, qualityLabel } from '../utils/QualityCatalog';
import { common } from '@kit.AbilityKit';
import { OfflineTransfer } from './OfflineTransfer';
import { fileIo as fs } from '@kit.CoreFileKit';
import { http } from '@kit.NetworkKit';
import { getVideoPlayUrl, getPgcPlayUrl, PlayUrlResult } from '../api/BilibiliApi';
import {
  OfflineCacheItem, CacheStatus,
  CACHE_ROOT_DIR, ENTRY_FILE_NAME, VIDEO_FILE_NAME, AUDIO_FILE_NAME, cacheEntryDirName
} from '../model/OfflineCacheItem';
import { errMsg, logInfo, logWarn, logError } from '../utils/Logger';

/** B站流媒体下载所需请求头 */
function biliStreamHeaders(referer: string): Record<string, string> {
  const headers: Record<string, string> = {
    'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Safari/537.36'
  };
  if (referer) headers['Referer'] = referer;
  return headers;
}

/** 进行中的下载任务（key=bvid_cid → 任务），用于暂停时中断请求 */
interface ActiveTask {
  item: OfflineCacheItem;
  request: http.HttpRequest | null;
  staging?: string;
  interrupt?: () => void;
}

export interface OfflineCacheRequest {
  epId?: number;
  seasonId?: number;
  bvid: string;
  cid: number;
  title: string;
  ownerName?: string;
  duration?: number;
  cover: string;
  quality: number;
  qualityLabel: string;
}

export class OfflineCacheService {
  private static instance_: OfflineCacheService | null = null;

  static getInstance(): OfflineCacheService {
    if (OfflineCacheService.instance_ === null) {
      OfflineCacheService.instance_ = new OfflineCacheService();
    }
    return OfflineCacheService.instance_;
  }

  private appFilesDir_: string = '';
  // ⭐ 进行中的下载任务（key=bvid_cid → 任务），用于暂停时中断请求
  private activeTasks_: Map<string, ActiveTask> = new Map<string, ActiveTask>();
  // 只在存储/任务实际变化时通知列表。页内一个可见期心跳，无需每行重新遍历目录。
  private revision_: number = 0;
  private transfer_: OfflineTransfer | null = null;

  get revision(): number { return this.revision_; }

  private validIdentity(bvid: string, cid: number): boolean {
    return /^[a-zA-Z0-9_-]+$/.test(bvid) && Number.isSafeInteger(cid) && cid > 0;
  }

  /** 初始化（在 Ability 启动时调用一次） */
  init(context: common.Context): void {
    this.appFilesDir_ = context.filesDir;
    const ui = context as common.UIAbilityContext;
    if (ui.abilityInfo && !this.transfer_) {
      this.transfer_ = new OfflineTransfer(ui, () => this.runningItems(), () => this.pauseAll());
    }
  }

  private runningItems(): OfflineCacheItem[] {
    const items: OfflineCacheItem[] = [];
    this.activeTasks_.forEach((task: ActiveTask) => { items.push(task.item); });
    return items;
  }

  private pauseAll(): void {
    this.runningItems().forEach((item: OfflineCacheItem) => this.pause(item.bvid, item.cid));
  }

  private finishTask(key: string): void {
    if (this.activeTasks_.delete(key) && !this.activeTasks_.size) this.transfer_?.sync();
  }

  onForeground(): void {
    if (this.activeTasks_.size) this.transfer_?.sync();
  }

  onAbilityDestroy(): void {
    this.pauseAll();
    this.transfer_?.dispose();
    this.transfer_ = null;
  }

  /** 缓存根目录绝对路径 */
  getCacheRoot(): string {
    return this.appFilesDir_ + '/' + CACHE_ROOT_DIR;
  }

  private entryDir(bvid: string, cid: number): string {
    return this.getCacheRoot() + '/' + cacheEntryDirName(bvid, cid);
  }

  async downloadVideo(context: common.Context, request: OfflineCacheRequest): Promise<CacheStatus> {
    try {
      this.init(context);
    } catch (error) {
      logWarn(`[OfflineCache] init 异常: ${errMsg(error)}`);
    }
    if (!this.validIdentity(request.bvid, request.cid)) return CacheStatus.FAILED;
    if (this.isDownloading(request.bvid, request.cid)) return CacheStatus.DOWNLOADING;
    const quality = request.quality > 0 ? request.quality : 116;
    const cached = this.getCachedItem(request.bvid, request.cid);
    if (cached?.status === CacheStatus.COMPLETED && cached.quality === quality &&
      this.completedFilesMatch(cached)) return CacheStatus.COMPLETED;
    const now = Date.now();
    const resume = cached && cached.quality === quality && cached.status !== CacheStatus.COMPLETED;
    const item: OfflineCacheItem = {
      epId: request.epId,
      seasonId: request.seasonId,
      bvid: request.bvid,
      cid: request.cid,
      title: request.title || '未命名视频',
      cover: request.cover || '',
      ownerName: request.ownerName,
      duration: request.duration,
      quality: quality,
      qualityLabel: request.qualityLabel,
      status: CacheStatus.WAIT,
      totalBytes: resume ? cached.totalBytes : 0,
      downloadedBytes: resume ? cached.downloadedBytes : 0,
      videoPath: resume ? cached.videoPath : '',
      audioPath: resume ? cached.audioPath : '',
      createTime: resume ? cached.createTime : now,
      updateTime: now,
      finishedVideoBytes: resume ? cached.finishedVideoBytes : undefined,
      freshTracks: resume ? cached.freshTracks : cached !== null
    };
    const ok = await this.download(item, (downloaded: number, total: number) => {
      logInfo(`[缓存] ${item.title} ${downloaded}/${total}`);
    });
    if (ok) return CacheStatus.COMPLETED;
    return this.getCachedItem(item.bvid, item.cid)?.status === CacheStatus.PAUSED
      ? CacheStatus.PAUSED : CacheStatus.FAILED;
  }

  /** 旧版没有总大小的条目仍可播放，但每条预期轨道必须存在且非空。 */
  playable(item: OfflineCacheItem): boolean {
    return item.status === CacheStatus.COMPLETED && this.validIdentity(item.bvid, item.cid) &&
      !this.isDownloading(item.bvid, item.cid) && this.completedFilesMatch(item);
  }

  private completedFilesMatch(item: OfflineCacheItem): boolean {
    try {
      const videoBytes = fs.statSync(item.videoPath).size;
      const audioBytes = item.audioPath ? fs.statSync(item.audioPath).size : 0;
      return videoBytes > 0 && (!item.audioPath || audioBytes > 0) &&
        (!(item.totalBytes > 0) || videoBytes + audioBytes === item.totalBytes);
    } catch (_) {
      return false;
    }
  }

  /**
   * 下载一个视频条目（自动区分 DASH 双流 / FLV 单流）
   * @param item 条目（bvid/cid/title/quality 必须已填）
   * @param onProgress 进度回调 (downloadedBytes, totalBytes)
   * @returns 是否成功
   */
  async download(item: OfflineCacheItem, onProgress: (downloaded: number, total: number) => void): Promise<boolean> {
    const taskKey: string = cacheEntryDirName(item.bvid, item.cid);
    if (!this.validIdentity(item.bvid, item.cid) || this.activeTasks_.has(taskKey)) return false;
    // ⭐ 注册进行中任务（暂停时据此中断请求）；myTask 用于收尾时校验仍是本任务，避免误删/误写续传后的新任务
    const myTask: ActiveTask = { item: item, request: null };
    this.activeTasks_.set(taskKey, myTask);
    this.revision_++;
    this.transfer_?.sync();
    try {
      return await this.transferMedia(taskKey, myTask, onProgress);
    } finally {
      // 即使某个 SDK 同步调用异常，也不能遗留下载占用，或取消同键的新任务。
      if (this.activeTasks_.get(taskKey) === myTask) this.finishTask(taskKey);
    }
  }

  private async transferMedia(taskKey: string, myTask: ActiveTask,
    onProgress: (downloaded: number, total: number) => void): Promise<boolean> {
    const item = myTask.item;
    let playUrl: PlayUrlResult | null = null;
    try {
      playUrl = item.epId ? await getPgcPlayUrl(item.epId, item.cid, item.quality, item.seasonId, true) :
        await getVideoPlayUrl(item.bvid, item.cid, item.quality);
    } catch (e) {
      logError(`[OfflineCache] 获取播放地址失败: ${JSON.stringify(e)}`);
      // ⭐ 仅当仍是本任务时才改写状态（暂停后可能已被续传的新任务接管）
      if (this.activeTasks_.get(taskKey) === myTask) {
        this.revision_++;
        // 已有完整缓存换清晰度取流失败时，不要把旧视频改为失败。
        if (item.videoPath) {
          item.status = CacheStatus.FAILED;
          item.updateTime = Date.now();
          this.saveEntry(item);
        }
      }
      return false;
    }
    // 在取流期间暂停/删除，甚至同键已再次继续，旧请求不得重建目录或覆盖新任务。
    if (this.activeTasks_.get(taskKey) !== myTask) return false;
    if (!playUrl || !playUrl.url) {
      logWarn(`[OfflineCache] 播放地址为空 bvid=${item.bvid}`);
      if (this.activeTasks_.get(taskKey) === myTask) {
        this.revision_++;
        // 已有完整缓存换清晰度取流失败时，不要把旧视频改为失败。
        if (item.videoPath) {
          item.status = CacheStatus.FAILED;
          item.updateTime = Date.now();
          this.saveEntry(item);
        }
      }
      return false;
    }

    const dir = this.entryDir(item.bvid, item.cid);
    // ⭐ 目录已存在（重复缓存/残留）时 mkdirSync 会抛 13900015(File exists)，先检查再创建
    try {
      if (!fs.accessSync(dir)) {
        fs.mkdirSync(dir, true);
      }
    } catch (e) {
      logError(`[OfflineCache] 创建目录失败: ${JSON.stringify(e)}`);
      if (this.activeTasks_.get(taskKey) === myTask) {
        item.status = CacheStatus.FAILED;
        item.updateTime = Date.now();
        this.saveEntry(item);
      }
      return false;
    }

    const videoPath = dir + '/' + VIDEO_FILE_NAME;
    const audioPath = dir + '/' + AUDIO_FILE_NAME;
    item.status = CacheStatus.DOWNLOADING;
    item.videoPath = videoPath;
    item.updateTime = Date.now();
    // ⭐ 下载开始即落盘元数据：缓存列表才能立即显示"下载中"条目
    this.saveEntry(item);
    // 进度节流保存时间戳（≥500ms 写一次 entry.json，避免频繁落盘）
    let lastSaveTs: number = 0;

    let videoOk = false;
    try {
      // 音轨中途暂停时，视频轨已完整；避免从 EOF 发 Range 得到 416。
      if (item.finishedVideoBytes && fs.accessSync(videoPath) && fs.statSync(videoPath).size === item.finishedVideoBytes) {
        videoOk = true;
      } else {
        videoOk = await this.downloadOne(playUrl.url, videoPath, taskKey, myTask, (d: number, t: number) => {
          item.downloadedBytes = d;
          item.totalBytes = t;
          item.updateTime = Date.now();
          onProgress(d, t);
          const now = Date.now();
          if (now - lastSaveTs >= 500) {
            lastSaveTs = now;
            this.saveEntry(item);
          }
        }, playUrl.mediaUserAgent, playUrl.mediaReferer);
      }
    } catch (e) {
      logError(`[OfflineCache] 视频下载异常: ${JSON.stringify(e)}`);
    }

    // DASH 分离音频轨
    let audioOk = true;
    if (this.activeTasks_.get(taskKey) !== myTask) return false;
    if (playUrl.audioUrl && videoOk) {
      try {
        // 只计算一次，不能在每次音频回调里再次累加上次的总量。
        const baseTotal = fs.statSync(videoPath).size;
        item.finishedVideoBytes = baseTotal;
        this.saveEntry(item);
        audioOk = await this.downloadOne(playUrl.audioUrl, audioPath, taskKey, myTask, (d: number, t: number) => {
          item.downloadedBytes = baseTotal + d;
          item.totalBytes = baseTotal + t;
          item.updateTime = Date.now();
          onProgress(item.downloadedBytes, item.totalBytes);
          const now = Date.now();
          if (now - lastSaveTs >= 500) {
            lastSaveTs = now;
            this.saveEntry(item);
          }
        }, playUrl.mediaUserAgent, playUrl.mediaReferer);
      } catch (e) {
        logError(`[OfflineCache] 音频下载异常: ${JSON.stringify(e)}`);
        audioOk = false;
      }
    }

    if (this.activeTasks_.get(taskKey) !== myTask) return false;
    if (videoOk && audioOk) {
      item.status = CacheStatus.COMPLETED;
      item.freshTracks = false;
      item.audioPath = playUrl.audioUrl ? audioPath : '';
      if (playUrl.actualQn > 0 && isKnownQuality(playUrl.actualQn)) item.qualityLabel = qualityLabel(playUrl.actualQn);
      // ⭐ 完成时用实际文件大小刷新（Content-Length 解析可能缺失/偏差，DASH 双流需相加）
      let realBytes = 0;
      try {
        if (fs.accessSync(videoPath)) {
          realBytes += fs.statSync(videoPath).size;
        }
        if (playUrl.audioUrl && fs.accessSync(audioPath)) {
          realBytes += fs.statSync(audioPath).size;
        }
      } catch (e) {
        logWarn(`[OfflineCache] 统计实际大小失败: ${JSON.stringify(e)}`);
      }
      if (realBytes > 0) {
        item.downloadedBytes = realBytes;
        item.totalBytes = realBytes;
      }
      item.updateTime = Date.now();
      this.saveEntry(item);
      logInfo(`[OfflineCache] 缓存完成: ${item.title}`);
      return true;
    }
    // ⭐ 失败也落盘（仅当仍是本任务，避免旧协程覆盖续传后新任务的状态）
    if (this.activeTasks_.get(taskKey) === myTask) {
      item.status = CacheStatus.FAILED;
      item.updateTime = Date.now();
      this.saveEntry(item);
    }
    return false;
  }

  /**
   * 下载单个 URL 到本地文件，支持断点续传（Range）与暂停中断
   * @param taskKey bvid_cid（用于校验请求归属）
   * @returns 是否成功
   */
  private async downloadOne(url: string, destPath: string, taskKey: string, owner: ActiveTask, onProgress: (downloaded: number, total: number) => void, userAgent?: string, referer?: string): Promise<boolean> {
    // 已有文件大小（续传起点）
    let existing = 0;
    try {
      if (fs.accessSync(destPath)) {
        const st = fs.statSync(destPath);
        existing = st.size;
      }
    } catch (e) {
      existing = 0;
    }

    const httpRequest = http.createHttp();
    // ⭐ 记录请求引用到任务，pause() 时 destroy 中断
    owner.request = httpRequest;
    const owned = (): boolean => this.activeTasks_.get(taskKey) === owner && owner.request === httpRequest;
    const requested = owner.item.freshTracks ? 0 : existing;
    let received = requested;
    let range = '';
    let verifiedRange = false;
    let totalBytes = 0;
    let writeFailed = false;
    let wrote = false;
    let committed = false;
    let interrupted = false;
    let mediaBody = false;
    let idleTimer = -1;
    let lastChunk = Date.now();
    const originalBytes = owner.item.downloadedBytes;
    const originalTotal = owner.item.totalBytes;

    const headers: Record<string, string> = biliStreamHeaders(referer ?? 'https://www.bilibili.com/');
    headers['Accept-Encoding'] = 'identity';
    if (userAgent) headers['User-Agent'] = userAgent;
    if (requested > 0) {
      headers['Range'] = `bytes=${requested}-`;
    }

    const options: http.HttpRequestOptions = {
      method: http.RequestMethod.GET,
      header: headers,
      expectDataType: http.HttpDataType.ARRAY_BUFFER,
      connectTimeout: 15000,
      // NetworkKit 将 readTimeout 作用于整笔传输。长片不设总时长上限，下方仅监控无数据超时。
      readTimeout: 0
    };

    // requestInStream 在内容回调结束后才返回状态码。只有 Content-Range 完全匹配
    // 才允许原地追加；忽略 Range 的完整响应先写临时文件，成功后再替换旧前缀。
    const write = (data: ArrayBuffer): void => {
      if (!owned() || writeFailed || (range && !verifiedRange) || !data.byteLength) return;
      try {
        if (!wrote && existing > 0 && !(verifiedRange && requested > 0)) {
          owner.staging = destPath + '.partial';
          received = 0;
        }
        const flags = fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE;
        const fd = fs.openSync(owner.staging || destPath, (!wrote && owner.staging) ? flags | fs.OpenMode.TRUNC : flags);
        try {
          wrote = true;
          if (fs.writeSync(fd.fd, data, { offset: received }) !== data.byteLength) throw new Error('缓存写入不完整');
        } finally {
          fs.closeSync(fd);
        }
        received += data.byteLength;
        onProgress(received, totalBytes);
      } catch (e) {
        writeFailed = true;
        logError(`[OfflineCache] 写盘失败: ${JSON.stringify(e)}`);
      }
    };

    // 并发流可能先收到首批正文、后收到响应头。续传在确认偏移前只暂存少量数据；
    // 从零下载可直接落盘，但迟到的长度信息不能重置写入偏移。
    let gotHeaders = false;
    const held: ArrayBuffer[] = [];
    let heldSize = 0;
    const flushHeld = (): void => {
      held.forEach((data: ArrayBuffer) => write(data));
      held.length = 0;
    };
    httpRequest.on('headersReceive', (header: Object) => {
      if (!owned() || (wrote && requested > 0)) return;
      gotHeaders = true;
      const h = header as Record<string, string>;
      mediaBody = /^(video\/|audio\/|application\/octet-stream)/i.test(h['content-type'] || h['Content-Type'] || '');
      const length = Number(h['content-length'] || h['Content-Length'] || 0);
      range = h['content-range'] || h['Content-Range'] || '';
      const parts = /^bytes (\d+)-(\d+)\/(\d+)$/i.exec(range.trim());
      verifiedRange = !!parts && Number(parts[1]) === requested &&
        Number(parts[2]) + 1 === Number(parts[3]) && Number(parts[3]) > requested &&
        (!length || requested + length === Number(parts[3]));
      if (!wrote) received = verifiedRange ? requested : 0;
      totalBytes = verifiedRange && parts ? Number(parts[3]) : (length || totalBytes);
      flushHeld();
    });

    httpRequest.on('dataReceiveProgress', (progress: http.DataReceiveProgressInfo) => {
      if (owned() && !totalBytes && progress.totalSize > 0 && !requested) totalBytes = progress.totalSize;
    });
    httpRequest.on('dataReceive', (data: ArrayBuffer) => {
      if (!owned()) return;
      if (data.byteLength > 0) lastChunk = Date.now();
      if (requested > 0 && !gotHeaders && !wrote) {
        held.push(data);
        heldSize += data.byteLength;
        // 大响应始终没拿到头时按全量候选写临时文件，最终仅 HTTP 200 可替换旧文件。
        if (heldSize > 512 * 1024) flushHeld();
        return;
      }
      write(data);
    });

    try {
      const idle = new Promise<number>((resolve) => {
        owner.interrupt = () => resolve(-1);
        const check = (): void => {
          if (!owned()) return;
          const remaining = 60000 - (Date.now() - lastChunk);
          if (remaining <= 0) owner.interrupt?.();
          else idleTimer = setTimeout(check, remaining);
        };
        idleTimer = setTimeout(check, 60000);
      });
      const code = await Promise.race([httpRequest.requestInStream(url, options), idle]);
      interrupted = code === -1;
      if (owned() && code === http.ResponseCode.OK) flushHeld();
      if (!owned() || writeFailed || !wrote) return false;
      if (!(code === 206 && verifiedRange) && !(code === http.ResponseCode.OK && !range)) return false;
      const total = fs.statSync(owner.staging || destPath).size;
      if (total <= 0 || total !== received || (totalBytes > 0 && total !== totalBytes)) return false;
      if (owner.staging) {
        fs.renameSync(owner.staging, destPath);
        owner.staging = undefined;
      }
      committed = true;
      onProgress(received, total);
      return true;
    } catch (e) {
      interrupted = true;
      if (owned()) logError(`[OfflineCache] 请求异常: ${JSON.stringify(e)}`);
      return false;
    } finally {
      if (idleTimer >= 0) clearTimeout(idleTimer);
      if (owned()) {
        // 仅保留已确认的媒体前缀；明确的 HTTP 错误体、错位范围和短写都必须回滚。
        const keepPrefix = interrupted && !writeFailed && !owner.staging && wrote &&
          (verifiedRange || (requested === 0 && mediaBody && !range)) && received < totalBytes;
        if (!committed && !keepPrefix) {
          if (wrote && !owner.staging) {
            try { fs.truncateSync(destPath, existing); } catch (_) {}
          }
          owner.item.downloadedBytes = originalBytes;
          owner.item.totalBytes = originalTotal;
        }
        this.stopRequest(owner);
      }
    }
  }

  private stopRequest(task: ActiveTask | undefined): void {
    if (!task) return;
    const request = task.request;
    task.request = null;
    task.interrupt?.();
    task.interrupt = undefined;
    try { request?.destroy(); } catch (_) {}
    if (task.staging) {
      try { fs.unlinkSync(task.staging); } catch (_) {}
      task.staging = undefined;
    }
  }

  /** 保存条目元数据到 entry.json */
  private saveEntry(item: OfflineCacheItem): void {
    this.revision_++;
    if (item.status === CacheStatus.DOWNLOADING) this.transfer_?.update();
    try {
      const filePath = this.entryDir(item.bvid, item.cid) + '/' + ENTRY_FILE_NAME;
      const content = JSON.stringify(item);
      const fd = fs.openSync(filePath, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      try { fs.writeSync(fd.fd, content); } finally { fs.closeSync(fd); }
    } catch (e) {
      logError(`[OfflineCache] 保存元数据失败: ${JSON.stringify(e)}`);
    }
  }

  /** 是否正在下载该视频 */
  isDownloading(bvid: string, cid: number): boolean {
    return this.activeTasks_.has(cacheEntryDirName(bvid, cid));
  }

  /** 暂停下载（中断当前请求，进度保留，可续传） */
  pause(bvid: string, cid: number): void {
    const taskKey: string = cacheEntryDirName(bvid, cid);
    const task = this.activeTasks_.get(taskKey);
    const item = task?.item ?? this.getCachedItem(bvid, cid);
    if (!item || (item.status !== CacheStatus.DOWNLOADING && item.status !== CacheStatus.WAIT &&
      !task)) return;
    this.finishTask(taskKey);
    this.revision_++;
    this.stopRequest(task);
    if (item.videoPath) {
      item.status = CacheStatus.PAUSED;
      item.updateTime = Date.now();
      this.saveEntry(item);
    }
  }

  /**
   * 继续下载（读取已保存条目，从断点续传）
   * @param onDone 下载结束回调（true=已完成，false=被暂停或失败）
   * @returns 是否成功启动
   */
  resume(bvid: string, cid: number, onDone?: (ok: boolean) => void): boolean {
    const taskKey: string = cacheEntryDirName(bvid, cid);
    if (this.activeTasks_.has(taskKey)) {
      return false; // 已在下载中
    }
    const target = this.getCachedItem(bvid, cid);
    if (!target || target.status === CacheStatus.COMPLETED) return false;
    // ⭐ 启动续传（不阻塞等待下载完成），结束后通过 onDone 回调通知调用方
    this.runDownload(target, onDone);
    return true;
  }

  /** 后台执行下载，结束时回调（true=完成，false=暂停/失败） */
  private async runDownload(target: OfflineCacheItem, onDone?: (ok: boolean) => void): Promise<void> {
    let ok = false;
    try {
      ok = await this.download(target, (d: number, t: number) => {
        logInfo(`[OfflineCache] 续传 ${target.title} ${d}/${t}`);
      });
    } catch (e) {
      logError(`[OfflineCache] 续传异常: ${JSON.stringify(e)}`);
    }
    if (onDone) {
      onDone(ok);
    }
  }

  /** 读取所有缓存条目（扫描目录 + entry.json） */
  listCached(): OfflineCacheItem[] {
    const result: OfflineCacheItem[] = [];
    try {
      fs.accessSync(this.getCacheRoot());
    } catch (e) {
      return result;
    }
    let names: string[] = [];
    try {
      names = fs.listFileSync(this.getCacheRoot());
    } catch (e) {
      return result;
    }
    for (let i = 0; i < names.length; i++) {
      const parsed = this.readEntry(names[i]);
      if (parsed) result.push(parsed);
    }
    // 下载进度会频繁改变 updateTime；按创建时间稳定排序，不让手指下方的行换位。
    result.sort((a: OfflineCacheItem, b: OfflineCacheItem) => b.createTime - a.createTime);
    return result;
  }

  private readEntry(name: string): OfflineCacheItem | null {
    try {
      const dir = this.getCacheRoot() + '/' + name;
      const item = JSON.parse(fs.readTextSync(dir + '/' + ENTRY_FILE_NAME)) as OfflineCacheItem;
      if (!this.validIdentity(item.bvid, item.cid) || cacheEntryDirName(item.bvid, item.cid) !== name) return null;
      // 进程重启后磁盘上可能留有“下载中”，但并没有对应的活任务。
      if (this.activeTasks_.has(name)) item.status = CacheStatus.DOWNLOADING;
      else if (item.status === CacheStatus.DOWNLOADING || item.status === CacheStatus.WAIT) item.status = CacheStatus.PAUSED;
      return item;
    } catch (_) { return null; }
  }

  getCachedItem(bvid: string, cid: number): OfflineCacheItem | null {
    if (!this.validIdentity(bvid, cid)) return null;
    return this.readEntry(cacheEntryDirName(bvid, cid));
  }

  /** 删除只作用于选中的静态目录；在销毁请求前先摘除所有权。 */
  removeCache(bvid: string, cid: number): boolean {
    if (!this.validIdentity(bvid, cid)) return false;
    const taskKey = cacheEntryDirName(bvid, cid);
    const task = this.activeTasks_.get(taskKey);
    this.finishTask(taskKey);
    this.revision_++;
    this.stopRequest(task);
    const dir = this.entryDir(bvid, cid);
    // 最后删元数据：若媒体文件仍被占用，保留可见条目供下次重试。
    for (let attempt = 0; attempt < 3; attempt++) {
      try {
        if (!fs.accessSync(dir)) return true;
        const names = fs.listFileSync(dir);
        for (const name of names) {
          if (name !== ENTRY_FILE_NAME) fs.unlinkSync(dir + '/' + name);
        }
        if (names.includes(ENTRY_FILE_NAME)) fs.unlinkSync(dir + '/' + ENTRY_FILE_NAME);
        fs.rmdirSync(dir);
        return true;
      } catch (_) {}
    }
    logError(`[OfflineCache] 删除不彻底（重试3轮后仍有残留）: ${bvid}_${cid}`);
    return false;
  }
}
