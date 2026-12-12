import { http } from '@kit.NetworkKit';
import { extractCsrfFromCookie } from './FeedbackService';
import { loginCredentialsReady, loginCredentialRevision } from '../utils/CredentialStore';

export interface ChatEmoteItem {
  text: string;
  url: string;
}

export interface ChatEmotePackage {
  id: number;
  name: string;
  url: string;
  type: number;
  emotes: ChatEmoteItem[];
}

export interface EmoteEntry {
  id: number;
  name: string;
  url: string;
  locked: boolean;
}

export interface EmoteCatalog {
  entries: EmoteEntry[];
  added: number[];
}

interface PackageFlags {
  added?: boolean;
  no_access?: boolean;
}

interface PackageData {
  id: number;
  text?: string;
  url?: string;
  type?: number;
  flags?: PackageFlags;
  emote?: ChatEmoteItem[];
}

interface PanelData {
  packages?: PackageData[];
  user_panel_packages?: PackageData[];
  all_packages?: PackageData[];
}

interface PanelResponse {
  code: number;
  message?: string;
  data?: PanelData;
}

function imageUrl(url: string = ''): string {
  if (!url) return '';
  return url.startsWith('//') ? 'https:' + url : url.replace(/^http:\/\//, 'https://');
}

function parsePackage(pkg: PackageData): ChatEmotePackage {
  const items: ChatEmoteItem[] = [];
  for (const item of pkg.emote ?? []) {
    if (!item.text) continue;
    if (pkg.type === 4) items.push({ text: item.text, url: '' });
    else if (item.url) items.push({ text: item.text, url: imageUrl(item.url) });
  }
  return { id: pkg.id, name: pkg.text || '表情包', type: pkg.type || 0,
    url: imageUrl(pkg.url) || items[0]?.url || '', emotes: items };
}

// 目录约 4 MB，只在打开管理页时读取。普通评论面板只拉已添加的表情。
async function request(path: string, revision: number, packageId: number = 0): Promise<PanelData> {
  await loginCredentialsReady();
  if (revision !== loginCredentialRevision()) throw new Error('账号已切换，请重新打开表情管理');
  const cookie = AppStorage.get<string>('biliCookie') || '';
  if (!cookie.includes('SESSDATA=')) throw new Error('请先登录');
  const post = packageId > 0;
  const csrf = post ? extractCsrfFromCookie(cookie) : '';
  if (post && !csrf) throw new Error('登录已失效，请重新登录');
  const req = http.createHttp();
  let result: PanelResponse;
  try {
    const options: http.HttpRequestOptions = {
      method: post ? http.RequestMethod.POST : http.RequestMethod.GET,
      header: { 'Cookie': cookie, 'Referer': 'https://www.bilibili.com/',
        'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36',
        'Content-Type': 'application/x-www-form-urlencoded' },
      connectTimeout: 8000, readTimeout: 15000, usingCache: false
    };
    if (post) options.extraData = `business=reply&package_id=${packageId}&csrf=${encodeURIComponent(csrf)}`;
    const response = await req.request('https://api.bilibili.com/x/emote/' + path, options);
    if (response.responseCode !== 200 || typeof response.result !== 'string') throw new Error();
    result = JSON.parse(response.result as string) as PanelResponse;
  } catch (_) {
    throw new Error(post ? '操作结果未知，请重新打开表情管理核对' : '表情加载失败，请稍后重试');
  } finally {
    req.destroy();
  }
  if (revision !== loginCredentialRevision()) throw new Error('账号已切换，请重新打开表情管理');
  if (result.code === -101 || result.code === -111) throw new Error('登录已失效，请重新登录');
  if (result.code === -403) throw new Error('当前账号没有该表情包的使用权限');
  if (result.code !== 0) throw new Error(result.message || '表情操作失败，请稍后重试');
  return result.data ?? {};
}

export async function getReplyEmotes(revision: number): Promise<ChatEmotePackage[]> {
  const data = await request('user/panel/web?business=reply', revision);
  if (data.packages === undefined) throw new Error('表情列表加载失败');
  return (data.packages ?? []).map(parsePackage).filter((pkg: ChatEmotePackage) => pkg.emotes.length > 0);
}

export async function getEmoteCatalog(revision: number): Promise<EmoteCatalog> {
  const data = await request('setting/panel?business=reply', revision);
  if (!Array.isArray(data.all_packages)) throw new Error('表情目录加载失败');
  const seen = new Set<number>();
  const added = new Set<number>();
  const available: EmoteEntry[] = [];
  const locked: EmoteEntry[] = [];
  const mine = data.user_panel_packages ?? [];
  const ownedIds = new Set<number>(mine.map((pkg: PackageData) => pkg.id));
  for (const pkg of mine.concat(data.all_packages)) {
    // 收藏是虚拟分组，没有独立的包明细，不能执行增删。
    if (!(pkg.id > 0) || pkg.type === 13 || pkg.id === 99999999 || seen.has(pkg.id)) continue;
    seen.add(pkg.id);
    if (pkg.flags?.added || ownedIds.has(pkg.id)) added.add(pkg.id);
    const entry: EmoteEntry = { id: pkg.id, name: pkg.text || '表情包', url: imageUrl(pkg.url),
      locked: !!pkg.flags?.no_access };
    if (entry.locked) locked.push(entry);
    else available.push(entry);
  }
  return { entries: available.concat(locked), added: Array.from(added) };
}

export async function previewEmotes(id: number, revision: number): Promise<ChatEmoteItem[]> {
  const data = await request(`package?business=reply&ids=${id}`, revision);
  const pkg = data.packages?.find((item: PackageData) => item.id === id);
  if (!pkg) throw new Error('暂时无法预览该表情包');
  return parsePackage(pkg).emotes;
}

export async function setReplyEmoteAdded(id: number, add: boolean, revision: number): Promise<void> {
  if (!Number.isSafeInteger(id) || id <= 0 || id === 99999999) throw new Error('无效的表情包');
  await request(add ? 'package/add' : 'package/remove', revision, id);
}
