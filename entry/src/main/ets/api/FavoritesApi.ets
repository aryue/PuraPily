// 部分实现基于 yunshang-bili (https://github.com/chunwcc/yunshang-bili) 修改
// Copyright (c) 2026 chunwcc
// SPDX-License-Identifier: MIT

// FavoritesApi.ets - 收藏夹相关 API（独立文件，避免 BilibiliApi.ets 过大导致解析问题）
import { http } from '@kit.NetworkKit';
import { logWarn, logError } from '../utils/Logger';
import { webInteractionCookie, WEB_INTERACTION_UA } from '../services/WebDeviceIdentity';
import { extractMidFromCookie, extractCsrfFromCookie } from './FeedbackService';

// ========== 收藏夹相关类型定义 ==========

/** 收藏夹上的计数信息 */
export interface FavCntInfo {
  play: number;
  danmaku: number;
}

/** 收藏夹文件夹 */
export interface FavFolderItem {
  is_default?: boolean;
  attr?: number;
  fav_state?: number;
  type?: number;
  id: number;
  title: string;
  cover?: string;
  covers?: string[];
  media_count: number;
}

/** 收藏夹内的资源（视频） */
export interface FavResourceItem {
  type?: number;
  upper?: FavResourceOwner;
  id: number;
  bvid: string;
  title: string;
  cover: string;
  duration: number;
  cnt_info?: FavCntInfo;
}

export interface FavResourceOwner {
  mid: number;
  name: string;
}

// ========== 局部类型/工具 ==========

interface ApiResponse<T> {
  code: number;
  message?: string;
  data?: T;
}

function getCookieHeader(): string {
  const cookie = AppStorage.get<string>('biliCookie') ?? '';
  return cookie;
}

// ========== 响应类型 ==========

interface FavFolderListResponse {
  count: number;
  list: FavFolderItem[];
}

interface FavResourceListResponse {
  info: FavFolderItem;
  medias: FavResourceItem[];
  has_more: boolean;
}

// ========== API 函数 ==========

/**
 * 获取用户创建的收藏夹列表
 * @param upMid 用户 mid
 * @param page 页码（从1开始）
 * @param pageSize 每页数量（默认20）
 */
export async function getCreatedFavFolders(upMid: number, page: number = 1, pageSize: number = 20): Promise<FavFolderItem[] | null> {
  const cookie = getCookieHeader();
  const url = `https://api.bilibili.com/x/v3/fav/folder/created/list?pn=${page}&ps=${pageSize}&up_mid=${upMid}`;
  const headers: Record<string, string> = {
    'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/116.0.0.0 Safari/537.36',
    'Referer': 'https://www.bilibili.com/',
    'Cookie': cookie,
    'Accept': 'application/json, text/plain, */*',
    'Accept-Language': 'zh-CN,zh;q=0.9,en;q=0.8'
  };

  const httpRequest = http.createHttp();
  try {
    const response = await httpRequest.request(url, {
      method: http.RequestMethod.GET,
      header: headers,
      usingCache: false,
      connectTimeout: 10000,
      readTimeout: 10000
    });
    if (cookie !== getCookieHeader()) return null;

    if (response.responseCode === 200) {
      const json = JSON.parse(response.result as string) as ApiResponse<FavFolderListResponse>;
      if (json.code === 0 && json.data) {
        const items = json.data.list ?? [];
        if (page === 1 && items.length > 0) items[0].is_default = true;
        return items;
      }
      logWarn(`[getCreatedFavFolders] API错误: code=${json.code}, msg=${json.message}`);
    }
    return null;
  } catch (err) {
    logError(`[getCreatedFavFolders] 异常: ${err}`);
    return null;
  } finally {
    httpRequest.destroy();
  }
}

/**
 * 获取用户订阅的收藏夹列表
 */
export async function getCollectedFavFolders(page: number = 1, pageSize: number = 20, cookie: string = getCookieHeader()): Promise<FavFolderItem[] | null> {
  const mid = extractMidFromCookie(cookie);
  const url = `https://api.bilibili.com/x/v3/fav/folder/collected/list?pn=${page}&ps=${pageSize}&up_mid=${mid}&platform=web`;
  const headers: Record<string, string> = {
    'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/116.0.0.0 Safari/537.36',
    'Referer': 'https://www.bilibili.com/',
    'Cookie': cookie,
    'Accept': 'application/json, text/plain, */*',
    'Accept-Language': 'zh-CN,zh;q=0.9,en;q=0.8'
  };

  const httpRequest = http.createHttp();
  try {
    const response = await httpRequest.request(url, {
      method: http.RequestMethod.GET,
      header: headers,
      usingCache: false,
      connectTimeout: 10000,
      readTimeout: 10000
    });

    if (response.responseCode === 200) {
      const json = JSON.parse(response.result as string) as ApiResponse<FavFolderListResponse>;
      if (json.code === 0 && json.data) {
        return json.data.list || [];
      }
      logWarn(`[getCollectedFavFolders] API错误: code=${json.code}, msg=${json.message}`);
    }
    return null;
  } catch (err) {
    logError(`[getCollectedFavFolders] 异常: ${err}`);
    return null;
  } finally {
    httpRequest.destroy();
  }
}

export async function getFollowedCollections(cookie: string, stopAtSeasonId: number = 0): Promise<FavFolderItem[]> {
  const collections: FavFolderItem[] = [];
  const seen = new Set<string>();
  for (let page = 1; ; page++) {
    const items = await getCollectedFavFolders(page, 20, cookie);
    if (!items) throw new Error('加载合集失败');
    const previous = seen.size;
    for (const item of items) {
      const key = `${item.type}:${item.id}`;
      if (seen.has(key)) continue;
      seen.add(key);
      if (item.type === 21) {
        collections.push(item);
        if (item.id === stopAtSeasonId) return collections;
      }
    }
    if (items.length < 20) return collections;
    if (seen.size === previous) {
      if (stopAtSeasonId > 0) throw new Error('合集列表未加载完整，请重试');
      return collections;
    }
  }
}

export async function getCollectionFavorited(seasonId: number, cookie: string): Promise<boolean> {
  if (extractMidFromCookie(cookie) === '0') throw new Error('无法识别当前账号，请重新登录');
  const collections = await getFollowedCollections(cookie, seasonId);
  return collections.some((item: FavFolderItem) => item.id === seasonId);
}

export async function setCollectionFavorited(seasonId: number, favorite: boolean, cookie: string): Promise<void> {
  const csrf = extractCsrfFromCookie(cookie);
  if (!cookie.includes('SESSDATA=') || !csrf) throw new Error('请先登录');
  if (cookie !== getCookieHeader()) throw new Error('账号已切换，请重试');
  if (!Number.isSafeInteger(seasonId) || seasonId <= 0) throw new Error('合集信息暂不可用');
  const request = http.createHttp();
  try {
    const action = favorite ? 'fav' : 'unfav';
    const response = await request.request(`https://api.bilibili.com/x/v3/fav/season/${action}`, {
      method: http.RequestMethod.POST,
      header: { 'Cookie': cookie, 'Referer': 'https://www.bilibili.com/', 'Origin': 'https://www.bilibili.com',
        'User-Agent': 'Mozilla/5.0', 'Content-Type': 'application/x-www-form-urlencoded' },
      extraData: `platform=web&season_id=${seasonId}&csrf=${encodeURIComponent(csrf)}`,
      connectTimeout: 10000, readTimeout: 10000
    });
    if (response.responseCode !== 200) throw new Error('合集收藏请求失败，请重试');
    const body = JSON.parse(response.result as string) as ApiResponse<null>;
    if (body.code !== 0) throw new Error(body.message || '合集收藏操作失败');
    if (cookie === getCookieHeader()) {
      AppStorage.setOrCreate<number>('collectionFavoriteRevision', (AppStorage.get<number>('collectionFavoriteRevision') ?? 0) + 1);
      AppStorage.setOrCreate<number>('favoritesDataRevision', (AppStorage.get<number>('favoritesDataRevision') ?? 0) + 1);
    }
  } finally {
    request.destroy();
  }
}

/**
 * 获取收藏夹信息
 */
export async function getFavFolderInfo(mediaId: number): Promise<FavFolderItem | null> {
  const cookie = getCookieHeader();
  const url = `https://api.bilibili.com/x/v3/fav/folder/info?media_id=${mediaId}`;
  const headers: Record<string, string> = {
    'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/116.0.0.0 Safari/537.36',
    'Referer': 'https://www.bilibili.com/',
    'Cookie': cookie,
    'Accept': 'application/json, text/plain, */*'
  };

  try {
    const httpRequest = http.createHttp();
    const response = await httpRequest.request(url, {
      method: http.RequestMethod.GET,
      header: headers,
      connectTimeout: 10000,
      readTimeout: 10000
    });
    httpRequest.destroy();

    if (response.responseCode === 200) {
      const json = JSON.parse(response.result as string) as ApiResponse<FavFolderItem>;
      if (json.code === 0 && json.data) {
        return json.data as FavFolderItem;
      }
    }
    return null;
  } catch (err) {
    logError(`[getFavFolderInfo] 异常: ${err}`);
    return null;
  }
}

/**
 * 获取收藏夹内的资源列表（视频/番剧等）
 * @param mediaId 收藏夹 mlid
 * @param page 页码（从1开始）
 * @param pageSize 每页数量（默认20）
 * @param order 排序方式：mtime=最近收藏, view=最多播放, pubtime=最近投稿
 * @param keyword 搜索关键词（可选）
 */
export async function getFavFolderResources(mediaId: number, page: number = 1, pageSize: number = 20, order: string = 'mtime', keyword: string = '', collection: boolean = false): Promise<FavResourceListResponse | null> {
  const cookie = getCookieHeader();
  let url = collection ? `https://api.bilibili.com/x/space/fav/season/list?season_id=${mediaId}&pn=${page}&ps=${pageSize}` :
    `https://api.bilibili.com/x/v3/fav/resource/list?media_id=${mediaId}&pn=${page}&ps=${pageSize}&order=${order}&type=0&platform=web`;
  if (keyword) {
    url += `&keyword=${encodeURIComponent(keyword)}`;
  }
  const headers: Record<string, string> = {
    'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/116.0.0.0 Safari/537.36',
    'Referer': 'https://www.bilibili.com/',
    'Cookie': cookie,
    'Accept': 'application/json, text/plain, */*',
    'Accept-Language': 'zh-CN,zh;q=0.9,en;q=0.8'
  };

  const httpRequest = http.createHttp();
  try {
    const response = await httpRequest.request(url, {
      method: http.RequestMethod.GET,
      header: headers,
      usingCache: false,
      connectTimeout: 10000,
      readTimeout: 15000
    });
    if (cookie !== getCookieHeader()) return null;

    if (response.responseCode === 200) {
      const json = JSON.parse(response.result as string) as ApiResponse<FavResourceListResponse>;
      if (json.code === 0 && json.data) {
        if (collection && json.data.has_more === undefined) {
          json.data.has_more = (json.data.medias?.length ?? 0) >= pageSize && page * pageSize < json.data.info.media_count;
        }
        return json.data as FavResourceListResponse;
      }
      logWarn(`[getFavFolderResources] API错误: code=${json.code}, msg=${json.message}`);
    }
    return null;
  } catch (err) {
    logError(`[getFavFolderResources] 异常: ${err}`);
    return null;
  } finally {
    httpRequest.destroy();
  }
}

/** 创建列表的首个收藏夹由服务端保留，重命名后仍是默认项。attr 的最低位是私密，不是默认。 */
export function isDefaultFavoriteFolder(item: FavFolderItem): boolean {
  return item.is_default === true || item.title === '默认收藏夹';
}

function checkFavoriteSession(cookie: string): void {
  if (!cookie.includes('SESSDATA=') || extractMidFromCookie(cookie) === '0' || !extractCsrfFromCookie(cookie)) {
    throw new Error('登录凭据不完整，请重新登录');
  }
  if (cookie !== getCookieHeader()) throw new Error('登录会话已变更，请重试');
}

function updateFavoritesData(): void {
  AppStorage.setOrCreate<number>('favoritesDataRevision', (AppStorage.get<number>('favoritesDataRevision') ?? 0) + 1);
}

/** 只读取当前账号创建的收藏夹。携带 aid 才能拿到每个文件夹的实际勾选状态。 */
export async function getVideoFavoriteFolders(aid: number, cookie: string): Promise<FavFolderItem[]> {
  checkFavoriteSession(cookie);
  if (!Number.isSafeInteger(aid) || aid <= 0) throw new Error('视频编号无效');
  const mid = extractMidFromCookie(cookie);
  const headerCookie = await webInteractionCookie(cookie);
  checkFavoriteSession(cookie);
  const request = http.createHttp();
  try {
    const resp = await request.request(
      `https://api.bilibili.com/x/v3/fav/folder/created/list-all?up_mid=${mid}&type=2&rid=${aid}`, {
        method: http.RequestMethod.GET,
        header: { 'Cookie': headerCookie, 'Referer': 'https://www.bilibili.com/', 'User-Agent': WEB_INTERACTION_UA },
        usingCache: false, connectTimeout: 10000, readTimeout: 10000
      });
    checkFavoriteSession(cookie);
    if (resp.responseCode !== 200) throw new Error('读取收藏夹失败，请重试');
    const result = JSON.parse(resp.result as string) as ApiResponse<FavFolderListResponse>;
    if (result.code !== 0 || !result.data) throw new Error(result.message || '读取收藏夹失败');
    const folders = result.data.list ?? [];
    const seen = new Set<number>();
    if (!Array.isArray(folders) || (result.data.count > folders.length)) throw new Error('收藏夹列表不完整，请重试');
    for (const item of folders) {
      if (!Number.isSafeInteger(item.id) || item.id <= 0 || seen.has(item.id) || !item.title ||
        (item.fav_state !== 0 && item.fav_state !== 1)) throw new Error('收藏状态不完整，请重试');
      seen.add(item.id);
    }
    return folders;
  } finally {
    request.destroy();
  }
}

async function postFavoriteChange<T>(path: string, data: string, cookie: string): Promise<T | undefined> {
  checkFavoriteSession(cookie);
  const headerCookie = await webInteractionCookie(cookie);
  checkFavoriteSession(cookie);
  const request = http.createHttp();
  try {
    const response = await request.request('https://api.bilibili.com/x/v3/fav/' + path, {
      method: http.RequestMethod.POST,
      header: { 'Cookie': headerCookie, 'Referer': 'https://www.bilibili.com/', 'Origin': 'https://www.bilibili.com',
        'User-Agent': WEB_INTERACTION_UA, 'Content-Type': 'application/x-www-form-urlencoded' },
      extraData: data + '&platform=web&csrf=' + encodeURIComponent(extractCsrfFromCookie(cookie)),
      connectTimeout: 10000, readTimeout: 10000
    });
    checkFavoriteSession(cookie);
    if (response.responseCode !== 200) throw new Error('收藏请求未完成，请刷新后重试');
    const body = JSON.parse(response.result as string) as ApiResponse<T>;
    if (body.code !== 0) throw new Error(body.message || '收藏操作未完成，请刷新后重试');
    updateFavoritesData();
    return body.data;
  } finally {
    request.destroy();
  }
}

export async function createFavoriteFolder(title: string, isPrivate: boolean, cookie: string): Promise<FavFolderItem> {
  const name = title.trim();
  if (!name || name.length > 20) throw new Error('请输入 1 至 20 个字符的收藏夹名称');
  const data = await postFavoriteChange<FavFolderItem>('folder/add',
    `title=${encodeURIComponent(name)}&intro=&cover=&privacy=${isPrivate ? 1 : 0}`, cookie);
  if (!data || !Number.isSafeInteger(data.id) || data.id <= 0) {
    throw new Error('收藏夹已创建，请刷新列表查看');
  }
  return { id: data.id, title: data.title || name, attr: data.attr ?? (isPrivate ? 1 : 0),
    media_count: data.media_count ?? 0, cover: data.cover, is_default: false, fav_state: 0 };
}

export async function deleteFavoriteFolder(id: number, cookie: string): Promise<boolean> {
  if (!Number.isSafeInteger(id) || id <= 0) return false;
  try {
    await postFavoriteChange<null>('folder/del', 'media_ids=' + id, cookie);
    return true;
  } catch (_) {
    return false;
  }
}

/** 在一次请求里提交差异，不默认清空其他收藏夹。 */
export async function batchDealFavResource(rid: number, type: number = 2, addMediaIds?: string, delMediaIds?: string,
  cookie: string = getCookieHeader()): Promise<boolean> {
  if (!Number.isSafeInteger(rid) || rid <= 0 || !Number.isSafeInteger(type) || type <= 0 ||
    (!addMediaIds && !delMediaIds)) return false;
  const ids = new Set<number>();
  for (const value of [addMediaIds ?? '', delMediaIds ?? '']) {
    if (!value) continue;
    for (const part of value.split(',')) {
      const id = Number(part);
      if (!Number.isSafeInteger(id) || id <= 0 || String(id) !== part || ids.has(id)) return false;
      ids.add(id);
    }
  }
  let data = 'resources=' + encodeURIComponent(`${rid}:${type}`);
  if (addMediaIds) data += '&add_media_ids=' + encodeURIComponent(addMediaIds);
  if (delMediaIds) data += '&del_media_ids=' + encodeURIComponent(delMediaIds);
  try {
    await postFavoriteChange<null>('resource/batch-deal', data, cookie);
    return true;
  } catch (_) {
    return false;
  }
}


/**
 * 格式化的时长（秒→mm:ss）
 */
export function formatDuration(seconds: number): string {
  const m = Math.floor(seconds / 60);
  const s = seconds % 60;
  return `${m}:${s.toString().padStart(2, '0')}`;
}

/**
 * 格式化数字（万单位）
 */
export function formatCount(count: number): string {
  if (count >= 10000) {
    return (count / 10000).toFixed(1) + '万';
  }
  return String(count);
}
