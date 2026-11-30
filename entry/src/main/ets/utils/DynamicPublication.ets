import { prefetchVideoPlayback, SpaceDynamicItem } from '../api/BilibiliApi';
import { AppNavigation } from '../services/AppNavigation';
import { fmtRelativeTime } from './TimeFormat';

/** 动态卡片的作者副标题。超过 72 小时使用本地日期，跨年补全年份。 */
export function dynamicPublicationText(item: SpaceDynamicItem, now: number = Math.floor(Date.now() / 1000)): string {
  let time = '';
  if (item.pubTs > 0) {
    if (now - item.pubTs <= 3 * 86400) {
      time = fmtRelativeTime(item.pubTs, now);
    } else {
      const date = new Date(item.pubTs * 1000);
      const year = date.getFullYear();
      const prefix = year === new Date(now * 1000).getFullYear() ? '' : `${year}年`;
      time = `${prefix}${date.getMonth() + 1}月${date.getDate()}日`;
    }
  }
  const action = item.type === 'DYNAMIC_TYPE_UGC_SEASON' ? (item.pubAction || '合集更新') : (item.video ? '投稿了视频' : '');
  return time && action ? time + ' · ' + action : time || action;
}

export function openDynamicAuthor(item: SpaceDynamicItem | null): void {
  if (!item) return;
  if (item.type === 'DYNAMIC_TYPE_UGC_SEASON') {
    const video = item.video;
    if (!video?.bvid) return;
    prefetchVideoPlayback(video.bvid, 0, AppStorage.get<number>('defaultVideoQn') ?? 116);
    AppNavigation.pushUrl({ url: 'pages/VideoPlayerPage',
      params: { bvid: video.bvid, title: video.title, coverUrl: video.cover, cid: 0 }
    }).catch(() => {});
    return;
  }
  if (!item.authorName || item.authorMid <= 0) return;
  AppNavigation.pushUrl({ url: 'pages/UpSpacePage',
    params: { mid: item.authorMid, upName: item.authorName, upFace: item.authorFace }
  }).catch(() => {});
}
