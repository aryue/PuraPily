// ChatEmote.ets — 聊天表情工具（B站表情表加载 + 文本分段解析）
import { ChatEmoteItem, ChatEmotePackage, getReplyEmotes } from '../api/EmoteApi';
import { loginCredentialRevision } from './CredentialStore';
import { logWarn } from './Logger';

export { ChatEmoteItem, ChatEmotePackage };

/** 聊天文本分段：文字段 emoteUrl 为空；表情段 emoteUrl 为表情图片地址 */
export interface ChatTextSegment {
  text: string;
  emoteUrl: string;
}

export class ChatEmote {
  /** 表情 key（含方括号）→ 图片 URL */
  private static emoteMap: Map<string, string> = new Map<string, string>();
  /** 图片 URL → key（富文本输入框发送时把图片反向还原为 [xx] 文本） */
  private static emoteUrlMap: Map<string, string> = new Map<string, string>();
  /** 按表情包分组的表情列表（供表情面板分类显示） */
  private static packages: ChatEmotePackage[] = [];
  private static owner: number = -1;
  private static generation: number = 0;
  private static loaded: boolean = false;

  private static syncOwner(): void {
    if (ChatEmote.owner !== loginCredentialRevision()) {
      ChatEmote.owner = loginCredentialRevision();
      ChatEmote.generation++;
      ChatEmote.loaded = false;
      ChatEmote.packages = [];
      ChatEmote.emoteMap.clear();
      ChatEmote.emoteUrlMap.clear();
    }
  }

  static isLoaded(): boolean {
    ChatEmote.syncOwner();
    return ChatEmote.loaded;
  }

  /** ⭐ 表情列表（供表情面板显示）：按键序返回 { text, url } */
  static getList(): ChatEmoteItem[] {
    ChatEmote.syncOwner();
    const list: ChatEmoteItem[] = [];
    ChatEmote.emoteMap.forEach((url: string, text: string) => {
      list.push({ text, url });
    });
    return list;
  }

  /** ⭐ 按表情包分类的表情列表 */
  static getPackages(): ChatEmotePackage[] {
    ChatEmote.syncOwner();
    return ChatEmote.packages;
  }

  /** ⭐ key → 图片 URL */
  static getUrlByText(text: string): string {
    ChatEmote.syncOwner();
    return ChatEmote.emoteMap.get(text) ?? '';
  }

  /** ⭐ 图片 URL → key（富文本发送时把图还原为 [xx]） */
  static getTextByUrl(url: string): string {
    ChatEmote.syncOwner();
    return ChatEmote.emoteUrlMap.get(url) ?? '';
  }

  static async ensureLoaded(): Promise<void> {
    if (!ChatEmote.isLoaded()) await ChatEmote.refresh();
  }

  static async refresh(): Promise<boolean> {
    ChatEmote.syncOwner();
    const ticket = ++ChatEmote.generation;
    const revision = ChatEmote.owner;
    try {
      const packages = await getReplyEmotes(revision);
      if (revision !== loginCredentialRevision() || ticket !== ChatEmote.generation) return false;
      ChatEmote.emoteMap.clear();
      // 同一账号已插入草稿的图片仍须能还原为 [xx]，只在换号时清空反查表。
      for (const pkg of packages) {
        for (const item of pkg.emotes) {
          if (!item.url) continue;
          ChatEmote.emoteMap.set(item.text, item.url);
          ChatEmote.emoteUrlMap.set(item.url, item.text);
        }
      }
      ChatEmote.packages = packages;
      ChatEmote.loaded = true;
      return true;
    } catch (_) {
      if (ticket === ChatEmote.generation) ChatEmote.loaded = false;
      logWarn('[ChatEmote] 表情表刷新失败');
      return false;
    }
  }

  /**
   * 带重试等待表情表加载完成（冷启动 Cookie 恢复竞态、瞬时网络失败都会自动重试）
   * @param tries 最大尝试次数（含首次，每次间隔 2s）
   * @returns 最终是否加载成功
   */
  static async waitForLoaded(tries: number = 5): Promise<boolean> {
    for (let i = 0; i < tries; i++) {
      if (ChatEmote.isLoaded()) {
        return true;
      }
      await ChatEmote.ensureLoaded();
      if (ChatEmote.isLoaded()) {
        return true;
      }
      if (i < tries - 1) {
        await new Promise<void>((resolve: () => void) => setTimeout(resolve, 2000));
      }
    }
    return ChatEmote.isLoaded();
  }

  /**
   * 解析聊天文本：按表情 key 拆分为文字段/表情段（长 key 优先匹配，同 CommentContentRenderer 方案）
   */
  static parse(text: string): ChatTextSegment[] {
    ChatEmote.syncOwner();
    if (!text) {
      return [];
    }
    if (ChatEmote.emoteMap.size === 0) {
      return [{ text: text, emoteUrl: '' }];
    }
    // 构建正则匹配所有表情 key（转义特殊字符，长 key 优先）
    const keys: string[] = [];
    ChatEmote.emoteMap.forEach((_url: string, key: string) => {
      keys.push(key);
    });
    keys.sort((a: string, b: string) => b.length - a.length);
    const escapedKeys: string[] = keys.map((k: string) => k.replace(/[.*+?^${}()|[\]\\]/g, '\\$&'));
    const pattern: string = escapedKeys.join('|');
    if (!pattern) {
      return [{ text: text, emoteUrl: '' }];
    }
    const segments: ChatTextSegment[] = [];
    const regex = new RegExp(`(${pattern})`, 'g');
    let lastIndex = 0;
    let match: RegExpExecArray | null;
    while ((match = regex.exec(text)) !== null) {
      if (match.index > lastIndex) {
        segments.push({ text: text.substring(lastIndex, match.index), emoteUrl: '' });
      }
      segments.push({ text: match[0], emoteUrl: ChatEmote.emoteMap.get(match[0]) ?? '' });
      lastIndex = regex.lastIndex;
    }
    if (lastIndex < text.length) {
      segments.push({ text: text.substring(lastIndex), emoteUrl: '' });
    }
    return segments.length > 0 ? segments : [{ text: text, emoteUrl: '' }];
  }
}
