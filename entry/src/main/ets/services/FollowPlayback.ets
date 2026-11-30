import { getFeed } from '../api/FeedHttp';
import { DynamicFollowShow } from '../api/DynamicFollowApi';
import { FavFolderItem, FavResourceItem, getFavFolderResources } from '../api/FavoritesApi';
import { WatchHistoryHelper } from '../model/WatchHistoryHelper';
import { WatchHistoryItem } from '../model/WatchHistoryItem';

interface SeasonStatus {
  code: number;
  result?: SeasonStatusData;
}
interface SeasonStatusData {
  progress?: SeasonProgress;
}
interface SeasonProgress {
  last_ep_id?: number;
  last_time?: number;
}

export interface FollowPlaybackTarget {
  title: string;
  coverUrl: string;
  mediaId?: number;
  seasonId?: number;
  epId?: number;
  bvid?: string;
  aid?: number;
  cid?: number;
  initialProgress?: number;
}

async function recentHistory(cookie: string): Promise<WatchHistoryItem[]> {
  const helper = WatchHistoryHelper.getInstance();
  helper.setCookie(cookie);
  return helper.queryAllHistory(200, true);
}

export async function followedShowTarget(show: DynamicFollowShow, cookie: string): Promise<FollowPlaybackTarget> {
  const target: FollowPlaybackTarget = { title: show.title, coverUrl: show.cover, mediaId: show.season_id, seasonId: show.season_id };
  try {
    const response = await getFeed(`https://api.bilibili.com/pgc/view/web/season/user/status?season_id=${show.season_id}`,
      { 'Cookie': cookie, 'Referer': 'https://www.bilibili.com/', 'User-Agent': 'Mozilla/5.0' });
    const body: SeasonStatus = JSON.parse(response.result);
    const progress = body.result?.progress;
    if (response.responseCode === 200 && body.code === 0 && progress && (progress.last_ep_id ?? 0) > 0) {
      target.epId = progress.last_ep_id;
      target.initialProgress = Math.max(0, progress.last_time ?? 0);
      return target;
    }
  } catch (_) {
    // Older responses can omit season progress. Account history also carries the episode identity.
  }
  if (cookie !== AppStorage.get<string>('biliCookie')) throw new Error('账号已切换');
  const record = (await recentHistory(cookie)).find(item => item.isPgc && item.seasonId === show.season_id && item.epId > 0);
  if (record) {
    target.epId = record.epId;
    target.initialProgress = Math.max(0, record.playProgress);
  }
  return target;
}

export async function followedCollectionTarget(folder: FavFolderItem, cookie: string): Promise<FollowPlaybackTarget> {
  const history = (await recentHistory(cookie)).filter(item => !item.isPgc);
  const members = new Map<number, FavResourceItem>();
  let first: FavResourceItem | undefined = undefined;
  for (let page = 1; ; page++) {
    if (cookie !== AppStorage.get<string>('biliCookie')) throw new Error('账号已切换');
    const list = await getFavFolderResources(folder.id, page, 20, 'mtime', '', true);
    if (!list) throw new Error('合集暂时无法加载');
    const previous = members.size;
    for (const video of list.medias ?? []) {
      if (!video.bvid || video.id <= 0) continue;
      members.set(video.id, video);
      if (!first) first = video;
    }
    if (!list.has_more || history.length === 0 || members.has(history[0].aid) ||
      (list.medias?.length ?? 0) === 0) break;
    if (members.size === previous && (list.medias ?? []).some(video => members.has(video.id))) break;
  }
  const record = history.find(item => members.has(item.aid));
  const video = record ? members.get(record.aid) : first;
  if (!video) throw new Error('合集中暂无可播放视频');
  return { title: video.title, coverUrl: video.cover, bvid: video.bvid, aid: video.id,
    cid: record?.cid || 0, initialProgress: Math.max(0, record?.playProgress || 0) };
}
