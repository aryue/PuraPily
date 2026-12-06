import type { CommentContent } from '../api/BilibiliApi';
import { videoTimestampSegments } from './VideoTimestamp';

export interface CommentTextSegment {
  text: string;
  emoteUrl?: string;
  mention?: boolean;
  replyPrefix?: boolean;
  mid?: number;
  seconds?: number;
}

export function commentTextSegments(content: CommentContent | null, recognizeTimestamps: boolean = false): CommentTextSegment[] {
  const segments = commentRichTextSegments(content);
  if (!recognizeTimestamps) return segments;
  const result: CommentTextSegment[] = [];
  for (const segment of segments) {
    if (segment.mention || segment.emoteUrl) result.push(segment);
    else {
      for (const part of videoTimestampSegments(segment.text)) result.push({ text: part.text, seconds: part.seconds });
    }
  }
  return result;
}

function commentRichTextSegments(content: CommentContent | null): CommentTextSegment[] {
  const message = content?.message ?? '';
  const emoteKeys = content?.emote ? Object.keys(content.emote) : [];
  if (!message.includes('@') && !emoteKeys.length) return [{ text: message }];
  const mentions = new Map<string, number>();
  const mids = content?.at_name_to_mid;
  if (mids) {
    for (const name of Object.keys(mids)) mentions.set('@' + name, Number(mids[name]));
  }
  for (const member of content?.members ?? []) {
    if (member.uname && Number(member.mid) > 0) mentions.set('@' + member.uname, Number(member.mid));
  }
  // 自动生成的「回复 @昵称 :」有时只带文字，昵称还可能含空格。
  const prefix = /^回复\s*(@[^@\r\n:：]+?)\s*[:：]/.exec(message);
  if (prefix && !mentions.has(prefix[1])) mentions.set(prefix[1], 0);
  const literals = [...emoteKeys, ...Array.from(mentions.keys())]
    .filter((key: string) => key.length > 0).sort((a: string, b: string) => b.length - a.length)
    .map((key: string) => key.replace(/[.*+?^{}$()|[\]\\]/g, '\\$&') + (key.startsWith('@') ? '(?![a-zA-Z0-9_-])' : ''));
  literals.push('@[a-zA-Z0-9_\\u3400-\\u9fff-]+');
  const pattern = new RegExp(literals.join('|'), 'g');
  const segments: CommentTextSegment[] = [];
  let end = 0;
  let match: RegExpExecArray | null;
  while ((match = pattern.exec(message)) !== null) {
    const token = match[0];
    if (token.startsWith('@') && match.index > 0 && /[a-zA-Z0-9_.%+-]/.test(message[match.index - 1]) &&
      (match.index !== end || !segments[segments.length - 1]?.mention)) continue;
    if (match.index > end) segments.push({ text: message.substring(end, match.index) });
    if (token.startsWith('@')) {
      segments.push({ text: token, mention: true, mid: mentions.get(token),
        replyPrefix: !!prefix && match.index === prefix[0].indexOf('@') });
    } else {
      segments.push({ text: token, emoteUrl: content?.emote?.[token]?.url });
    }
    end = pattern.lastIndex;
  }
  if (end < message.length) segments.push({ text: message.substring(end) });
  return segments;
}
