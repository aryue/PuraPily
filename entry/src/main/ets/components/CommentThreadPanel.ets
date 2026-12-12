import { CommentEntryScrollTracker } from '../utils/CommentEntryScrollTracker';
import { FloatingCommentEntry } from './FloatingCommentEntry';
import { CommentData, VideoDetail, getCommentThreadWindow } from '../api/BilibiliApi';
import { ObservableComment } from '../model/ObservableComment';
import { CommentItemComponent } from './CommentItemComponent';
import { sortCommentReplies } from '../utils/CommentReplySort';
import { secondaryTextColor } from '../utils/SurfaceColors';
import { logWarn } from '../utils/Logger';

/** 播放页和动态共用的评论详情，独立滚动。 */
@Component
export struct CommentThreadPanel {
  @ObjectLink comment: ObservableComment;
  @Prop videoDetail: VideoDetail | null = null;
  @Prop oidStr: string = '';
  @Prop commentType: number = 1;
  @Prop targetRpid: number = 0;
  initialWindow: CommentData | null = null;
  onTimestampTap?: (seconds: number) => void;
  @Prop timestampDuration: number = 0;
  @Prop bottomInset: number = 0;
  @Prop @Watch('refreshReplies') refreshVersion: number = 0;
  @StorageProp('isDarkMode') isDarkMode: boolean = false;
  @State replies: ObservableComment[] = [];
  @State total: number = 0;
  @State loading: boolean = false;
  @State failed: boolean = false;
  @State private ready: boolean = false;
  @State private previousFloor: number = 0;
  @State private nextFloor: number = 0;
  private failedDirection: 'rpid' | 'prev' | 'next' = 'rpid';
  private initialIndex: number = 0;
  @State private sortByHeat: boolean = false;
  private requestVersion: number = 0;
  private alive: boolean = false;
  @State private commentEntryHidden: boolean = false;
  private commentEntryScroll: CommentEntryScrollTracker = new CommentEntryScrollTracker();
  private scroller: Scroller = new Scroller();
  onClose?: () => void;
  onViewConversation?: (reply: ObservableComment) => void;
  onReply?: (root: number, parent: number, name: string) => void;

  aboutToAppear(): void {
    this.alive = true;
    this.total = this.comment.rcount;
    this.loadReplies('rpid');
  }

  aboutToDisappear(): void {
    this.alive = false;
    this.requestVersion++;
  }

  private refreshReplies(): void {
    this.loadReplies('rpid');
  }

  private async loadReplies(direction: 'rpid' | 'prev' | 'next'): Promise<void> {
    const reset = direction === 'rpid';
    const root = this.comment.rpid;
    const target = this.targetRpid === root ? 0 : this.targetRpid;
    const cursor = reset ? target : (direction === 'prev' ? this.previousFloor : this.nextFloor);
    if (!reset && (this.loading || cursor <= 0)) return;
    const request = ++this.requestVersion;
    const oid = this.oidStr || String(this.comment.oid || this.videoDetail?.aid || 0);
    this.loading = true;
    this.failed = false;
    // 通知入口已经按目标 rpid 取过窗口；首次挂载复用它，重试、刷新和翻页仍正常请求。
    const initial = request === 1 ? this.initialWindow : null;
    const result = initial ?? await getCommentThreadWindow(oid, this.comment.type || this.commentType, root, direction, cursor);
    if (!this.alive || request !== this.requestVersion) return;
    this.loading = false;
    if (root !== this.comment.rpid || oid !== (this.oidStr || String(this.comment.oid || this.videoDetail?.aid || 0))) return;
    // 部分翻页响应只发 data.replies 和 cursor。用每条子回复的 root 校验归属。
    const replies = result?.root?.replies ?? result?.replies;
    const returnedRoot = result?.root?.rpid;
    if (!result?.cursor || (returnedRoot && returnedRoot !== root) ||
      (!returnedRoot && !replies) || replies?.some(reply => reply.root !== root)) {
      logWarn(`[CommentThreadPanel] 回复窗口不匹配 direction=${direction} cursor=${cursor} root=${root} returned=${result?.root?.rpid} hasCursor=${!!result?.cursor}`);
      this.failed = true;
      this.failedDirection = direction;
      return;
    }
    const merged: ObservableComment[] = reset ? [] : this.replies.slice();
    const seen = new Set<number>(merged.map((reply: ObservableComment) => reply.rpid));
    for (const reply of replies ?? []) {
      if (!seen.has(reply.rpid)) {
        merged.push(ObservableComment.from(reply));
        seen.add(reply.rpid);
      }
    }
    this.replies = sortCommentReplies(merged, this.sortByHeat);
    if (direction !== 'next') {
      const prev = result.cursor.prev ?? 0;
      this.previousFloor = !result.cursor.is_begin && (reset || prev < cursor) ? prev : 0;
    }
    if (direction !== 'prev') {
      const next = result.cursor.next;
      this.nextFloor = !result.cursor.is_end && (reset || next > cursor) ? next : 0;
    }
    this.total = Math.max(result.root?.rcount ?? this.comment.rcount, merged.length);
    this.comment.rcount = this.total;
    if (!this.ready && target > 0) {
      const index = this.replies.findIndex(reply => reply.rpid === target);
      // 主评论、间隔、排序栏占用列表开头三项。
      if (index >= 0) this.initialIndex = 3 + index;
      else this.getUIContext().getPromptAction().showToast({ message: '这条回复已不可见' });
    }
    this.ready = true;
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
    Column() {
      Row() {
        Text('评论详情').fontSize(16).fontColor(this.isDarkMode ? '#E7E9EB' : '#18191C')
        Blank()
        Row() {
          Image($r('app.media.ref_close')).width(18).height(18).fillColor('#909399')
        }.width(36).height(40).justifyContent(FlexAlign.End)
          .onClick(() => { this.onClose?.(); })
      }.width('100%').height(40).padding({ left: 12, right: 12 })
      Divider().color(this.isDarkMode ? '#303133' : '#E3E5E7').strokeWidth(0.5)
      if (!this.ready && this.targetRpid > 0 && this.targetRpid !== this.comment.rpid) {
        Column() {
          if (this.failed) {
            Text('回复加载失败，点击重试').fontSize(14).onClick(() => this.loadReplies('rpid'))
          } else {
            LoadingProgress().width(24).height(24)
          }
        }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
      } else {
      List({ scroller: this.scroller, initialIndex: this.initialIndex }) {
        ListItem() {
          CommentItemComponent({ comment: this.comment, videoDetail: this.videoDetail, oidStr: this.oidStr,
            onTimestampTap: this.onTimestampTap, timestampDuration: this.timestampDuration,
            isLast: true, showReplyPreview: false, fullContent: true, forceReferenceLayout: true,
            onReplyTap: (_root: number, parent: number, name: string) => {
              this.onReply?.(this.comment.rpid, parent, name);
            } })
        }
        ListItem() {
          Column().width('100%').height(8)
        }
        ListItem() {
          Row() {
            Text(`相关回复共${this.total}条`).fontSize(12).fontColor(secondaryTextColor(this.isDarkMode))
            Blank()
            if (this.previousFloor > 0) {
              Text('更早的回复').fontSize(12).fontColor('#008AC5').padding(6)
                .onClick(() => this.loadReplies('prev'))
            }
            Row({ space: 4 }) {
              Image($r('app.media.ref_menu')).width(16).height(16).fillColor(secondaryTextColor(this.isDarkMode))
              Text(this.sortByHeat ? '按热度' : '按时间').fontSize(12).fontColor(secondaryTextColor(this.isDarkMode))
            }.height(40).padding({ left: 8 }).id('comment-thread-sort')
              .onClick(() => {
                this.sortByHeat = !this.sortByHeat;
                this.replies = sortCommentReplies(this.replies, this.sortByHeat);
              })
          }.width('100%').height(40).padding({ left: 12, right: 12 })
        }
        ForEach(this.replies, (reply: ObservableComment, index: number) => {
          ListItem() {
            CommentItemComponent({ comment: reply, videoDetail: this.videoDetail, oidStr: this.oidStr,
              onTimestampTap: this.onTimestampTap, timestampDuration: this.timestampDuration,
              resolveReplyParent: () => reply.replyParentMember(this.oidStr, [this.comment, ...this.replies]),
              isLast: index === this.replies.length - 1,
              showReplyPreview: false, fullContent: true, forceReferenceLayout: true,
              allowViewConversation: this.onViewConversation !== undefined,
              onViewConversation: (target: ObservableComment) => { this.onViewConversation?.(target); },
              onReplyTap: (_root: number, parent: number, name: string) => {
                this.onReply?.(this.comment.rpid, parent, name);
              } })
          }.id(reply.rpid === this.targetRpid ? 'comment-thread-target' : `comment-thread-reply-${reply.rpid}`)
            .backgroundColor(reply.rpid === this.targetRpid ? (this.isDarkMode ? '#162D3A' : '#EDF7FC') : Color.Transparent)
        }, (reply: ObservableComment) => reply.rpid.toString())
        ListItem() {
          Row() {
            if (this.loading) {
              LoadingProgress().width(18).height(18).margin({ right: 6 })
            }
            Text(this.loading ? '加载中…' : (this.failed ? '加载失败，点击重试' :
              (this.nextFloor > 0 ? '点击加载更多回复' : (this.replies.length > 0 ? '没有更多回复了' : '暂无回复'))))
              .fontSize(12).fontColor(secondaryTextColor(this.isDarkMode))
          }.width('100%').height(44).justifyContent(FlexAlign.Center)
            .onClick(() => { if (!this.loading) this.loadReplies(this.failed ? this.failedDirection : 'next'); })
        }
      }.width('100%').layoutWeight(1).constraintSize({ minHeight: 0 }).scrollBar(BarState.Off)
        .contentEndOffset(56 + this.bottomInset)
        .edgeEffect(EdgeEffect.Spring).id('comment_thread_list')
        .onTouch((event: TouchEvent) => {
          if (this.commentEntryScroll.shouldReveal(event) && this.commentEntryHidden) this.commentEntryHidden = false;
        })
        .onWillScroll((offset: number, _state: ScrollState, source: ScrollSource) => {
          const hidden = this.commentEntryScroll.update(offset, source);
          if (hidden !== undefined) this.commentEntryHidden = hidden;
          return { offsetRemain: offset };
        })
        .onReachEnd(() => { if (!this.failed) this.loadReplies('next'); })
      }
    }.width('100%').height('100%')
      FloatingCommentEntry({ scrollHidden: this.commentEntryHidden, bottomInset: this.bottomInset,
        onOpen: () => { this.onReply?.(this.comment.rpid, this.comment.rpid, this.comment.member?.uname ?? ''); } })
    }.width('100%').height('100%').backgroundColor(this.isDarkMode ? '#17181A' : '#FFFFFF')
      .borderRadius({ topLeft: 12, topRight: 12 }).clip(true)
  }
}
