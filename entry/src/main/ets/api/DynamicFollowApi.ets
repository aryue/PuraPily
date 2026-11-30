// 部分实现基于 yunshang-bili (https://github.com/chunwcc/yunshang-bili) 修改
// Copyright (c) 2026 chunwcc
// SPDX-License-Identifier: MIT

import { http } from '@kit.NetworkKit';
import { extractMidFromCookie, extractCsrfFromCookie } from './FeedbackService';
import { getFeed } from './FeedHttp';
import { logInfo, logWarn } from '../utils/Logger';

export interface DynamicFollowShow {
  season_id: number;
  title: string;
  cover: string;
  followType?: number;
  progress?: string;
  season_type_name?: string;
  horizontal_cover_16_9?: string;
  new_ep?: DynamicFollowEpisode;
}
interface DynamicFollowEpisode {
  index_show?: string;
  cover?: string;
}
interface DynamicFollowResponse {
  code: number;
  data?: DynamicFollowData;
}
interface DynamicFollowData {
  list?: DynamicFollowShow[];
}

interface SeasonUserStatus {
  follow?: number;
  login?: number;
}

interface SeasonFollowResponse {
  code: number;
  message?: string;
  result?: SeasonUserStatus;
}

export async function getSeasonFollowed(seasonId: number, cookie: string): Promise<boolean> {
  const response = await getFeed(
    `https://api.bilibili.com/pgc/view/web/season/user/status?season_id=${seasonId}`,
    { 'Cookie': cookie, 'Referer': 'https://www.bilibili.com/', 'User-Agent': 'Mozilla/5.0' });
  const body: SeasonFollowResponse = JSON.parse(response.result);
  if (response.responseCode !== 200 || body.code !== 0) throw new Error('追看状态读取失败，请重试');
  if (body.result?.login === 0) throw new Error('登录已失效，请重新登录');
  const followed = body.result?.follow;
  if (followed !== 0 && followed !== 1) throw new Error('追看状态暂不可用');
  return followed === 1;
}

export async function setSeasonFollowed(seasonId: number, followed: boolean, cookie: string): Promise<void> {
  const csrf = extractCsrfFromCookie(cookie);
  if (!cookie.includes('SESSDATA=') || !csrf) throw new Error('请先登录');
  if (!Number.isSafeInteger(seasonId) || seasonId <= 0) throw new Error('作品信息加载中');
  const request = http.createHttp();
  try {
    const action = followed ? 'add' : 'del';
    const response = await request.request(`https://api.bilibili.com/pgc/web/follow/${action}`, {
      method: http.RequestMethod.POST,
      header: { 'Cookie': cookie, 'Referer': 'https://www.bilibili.com/', 'Origin': 'https://www.bilibili.com',
        'Content-Type': 'application/x-www-form-urlencoded', 'User-Agent': 'Mozilla/5.0' },
      extraData: `season_id=${seasonId}&csrf=${encodeURIComponent(csrf)}`,
      connectTimeout: 10000, readTimeout: 10000
    });
    if (response.responseCode !== 200) throw new Error('网络请求失败，请重试');
    const body: SeasonFollowResponse = JSON.parse(response.result as string);
    if (body.code !== 0) throw new Error(body.message || '操作失败，请重试');
    if (cookie === AppStorage.get<string>('biliCookie')) {
      AppStorage.setOrCreate<number>('pgcFollowRevision', (AppStorage.get<number>('pgcFollowRevision') || 0) + 1);
    }
  } finally {
    request.destroy();
  }
}

/** 读取当前账号实际追番/追剧；无订阅或请求失败时不伪造推荐内容。 */
export async function getDynamicFollowShows(cookie: string, fetchAll: boolean = false, requireComplete: boolean = false): Promise<DynamicFollowShow[]> {
  const mid = extractMidFromCookie(cookie);
  if (!mid) {
    if (requireComplete) throw new Error('无法识别当前账号');
    return [];
  }
  const requests = [1, 2].map(async (type: number): Promise<DynamicFollowShow[]> => {
    const request = http.createHttp();
    const shows: DynamicFollowShow[] = [];
    try {
      let page = 1;
      do {
        const result = await request.request(
          `https://api.bilibili.com/x/space/bangumi/follow/list?vmid=${mid}&type=${type}&pn=${page}&ps=20`, {
            method: http.RequestMethod.GET,
            header: { 'Cookie': cookie, 'Referer': 'https://www.bilibili.com/',
              'User-Agent': 'Mozilla/5.0', 'Accept': 'application/json' },
            connectTimeout: 10000, readTimeout: 10000
          });
        if (result.responseCode !== 200) throw new Error('追更请求失败');
        const body = JSON.parse(result.result as string) as DynamicFollowResponse;
        if (body.code !== 0) {
          logWarn(`[DynamicFollow] type=${type}, code=${body.code}`);
          throw new Error('追更请求失败');
        }
        const items = (body.data?.list ?? []).filter((item: DynamicFollowShow) => item.season_id > 0 && !!item.title && !!item.cover);
        logInfo(`[DynamicFollow] type=${type}, items=${items.length}`);
        const previousCount = shows.length;
        for (const item of items) {
          if (!shows.some((show: DynamicFollowShow) => show.season_id === item.season_id)) {
            item.followType = type;
            shows.push(item);
          }
        }
        if (!fetchAll || (body.data?.list?.length ?? 0) < 20 || shows.length === previousCount) break;
        page++;
      } while (true);
      return shows;
    } catch (_) {
      logWarn(`[DynamicFollow] type=${type}, request failed`);
      if (requireComplete) throw new Error('加载追更失败');
      return shows;
    } finally {
      request.destroy();
    }
  });
  const pages = await Promise.all(requests);
  const shows: DynamicFollowShow[] = [];
  for (const page of pages) {
    for (const show of page) {
      if (!shows.some((item: DynamicFollowShow) => item.season_id === show.season_id)) shows.push(show);
    }
  }
  return shows;
}
