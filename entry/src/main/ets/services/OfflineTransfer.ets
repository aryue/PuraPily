/**
 * 活跃下载共享一条数据传输长时任务，生命周期与页面和音频播放解耦。
 * 仅使用 API 26.0.0：continuousTaskId 控制任务；notificationId 刷新实况窗。
 */
import { common, wantAgent } from '@kit.AbilityKit';
import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { notificationManager } from '@kit.NotificationKit';
import { promptAction } from '@kit.ArkUI';
import { OfflineCacheItem } from '../model/OfflineCacheItem';
import { errMsg, logWarn } from '../utils/Logger';

export class OfflineTransfer {
  private context: common.UIAbilityContext;
  private items: () => OfflineCacheItem[];
  private pauseAll: () => void;
  private taskId: number = -1;
  private notificationId: number = -1;
  private changing: boolean = false;
  private dirty: boolean = false;
  private warned: boolean = false;
  private publishing: Promise<void> | null = null;
  private lastUpdate: number = 0;

  constructor(context: common.UIAbilityContext, items: () => OfflineCacheItem[], pauseAll: () => void) {
    this.context = context;
    this.items = items;
    this.pauseAll = pauseAll;
  }

  // 串行申请/停止。申请完成时可能已经全部暂停；停止期间也可能有新任务加入。
  sync(): void {
    this.dirty = true;
    if (!this.changing) this.reconcile();
  }

  // Ability 重建后，旧申请的迟到回调不能接管新一代下载。
  dispose(): void {
    this.items = () => [];
    this.pauseAll = () => {};
    this.sync();
  }

  private async reconcile(): Promise<void> {
    this.changing = true;
    try {
      while (this.dirty) {
        this.dirty = false;
        if (this.items().length === 0) {
          this.warned = false;
          if (this.taskId >= 0) await this.stop();
        } else if (this.taskId < 0) {
          try {
            await this.start();
          } catch (error) {
            this.report(errMsg(error));
          }
        } else {
          this.update();
        }
      }
    } finally {
      this.changing = false;
    }
  }

  private async start(): Promise<void> {
    const request = new backgroundTaskManager.ContinuousTaskRequest();
    request.backgroundTaskModes = [backgroundTaskManager.BackgroundTaskMode.MODE_DATA_TRANSFER];
    request.backgroundTaskSubmodes = [backgroundTaskManager.BackgroundTaskSubmode.SUBMODE_LIVE_VIEW_NOTIFICATION];
    request.combinedTaskNotification = false;
    request.wantAgent = await wantAgent.getWantAgent({
      wants: [{ bundleName: this.context.abilityInfo.bundleName, abilityName: this.context.abilityInfo.name }],
      operationType: wantAgent.OperationType.START_ABILITY,
      requestCode: 2601,
      wantAgentFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
    });
    if (!this.items().length) return;
    const task = await backgroundTaskManager.startBackgroundRunning(this.context, request);
    if (task.continuousTaskId === undefined || task.continuousTaskId < 0) throw new Error('未获取长时任务编号');
    this.taskId = task.continuousTaskId;
    this.notificationId = task.notificationId;
    this.lastUpdate = 0;
    try { backgroundTaskManager.on('continuousTaskCancel', this.onCancel); } catch (error) {
      logWarn('[OfflineTransfer] 监听取消事件失败', errMsg(error));
    }
    this.update();
  }

  private onCancel = (event: backgroundTaskManager.ContinuousTaskCancelInfo): void => {
    if (this.taskId < 0 || event.id !== this.taskId) return;
    this.detach();
    if (event.reason === backgroundTaskManager.ContinuousTaskCancelReason.USER_CANCEL ||
      event.reason === backgroundTaskManager.ContinuousTaskCancelReason.USER_CANCEL_REMOVE_NOTIFICATION) {
      this.pauseAll();
    } else {
      this.report('系统取消长时任务，原因 ' + event.reason);
    }
  };

  private detach(): void {
    this.taskId = -1;
    this.notificationId = -1;
    try { backgroundTaskManager.off('continuousTaskCancel', this.onCancel); } catch (_) {}
  }

  private async stop(): Promise<void> {
    const id = this.taskId;
    this.detach();
    // 避免停止后迟到的 publish 又把旧通知发回来。
    if (this.publishing) await this.publishing;
    try {
      await backgroundTaskManager.stopBackgroundRunning(this.context, id);
    } catch (error) {
      logWarn('[OfflineTransfer] 停止长时任务失败', errMsg(error));
    }
  }

  // 进度由真实下载写入驱动，静止时不伪造心跳。不在锁屏曝光视频标题。
  update(): void {
    const now = Date.now();
    if (this.taskId < 0 || this.publishing || now - this.lastUpdate < 1500) return;
    const items = this.items();
    if (!items.length) return;
    let bytes = 0;
    let total = 0;
    let known = true;
    items.forEach((item: OfflineCacheItem) => {
      bytes += item.downloadedBytes || 0;
      total += item.totalBytes || 0;
      if (!item.totalBytes) known = false;
    });
    const progress = known && total > 0 ? Math.min(99, Math.floor(bytes * 100 / total)) : 0;
    const text = items.length + ' 个任务 · 已下载 ' + (bytes / 1048576).toFixed(1) + ' MB';
    this.lastUpdate = now;
    this.publishing = this.publish(this.taskId, text, progress).finally(() => { this.publishing = null; });
  }

  private async publish(id: number, text: string, progress: number): Promise<void> {
    try {
      await notificationManager.publish({
        id: this.notificationId,
        notificationSlotType: notificationManager.SlotType.LIVE_VIEW,
        content: {
          notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_SYSTEM_LIVE_VIEW,
          systemLiveView: { typeCode: 8, title: '离线缓存', text: text }
        },
        template: { name: 'downloadTemplate', data: { title: '离线缓存', fileName: text, progressValue: progress } }
      });
    } catch (error) {
      if (id === this.taskId) this.report(errMsg(error));
    }
  }

  private report(reason: string): void {
    if (this.warned || !this.items().length) return;
    this.warned = true;
    logWarn('[OfflineTransfer] 后台缓存不可用', reason);
    try { promptAction.showToast({ message: '后台缓存受限，请保持应用在前台' }); } catch (_) {}
  }
}
