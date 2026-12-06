export interface VideoTimestampSegment {
  text: string;
  start: number;
  seconds?: number;
}

/** 保留原文；整段校验，避免从非法时间、网址、版本号中截出一个合法后缀。 */
export function videoTimestampSegments(message: string): VideoTimestampSegment[] {
  const pattern = /https?:\/\/[^\s<>()]+|(?:[0-9]+[:：])+[0-9]+/gi;
  const segments: VideoTimestampSegment[] = [];
  let end = 0;
  let match: RegExpExecArray | null;
  while ((match = pattern.exec(message)) !== null) {
    const token = match[0];
    const parts = token.split(/[:：]/);
    if (parts.length !== 2 && parts.length !== 3) continue;
    if (!/^[0-9]+$/.test(parts[0]) || !/^[0-5][0-9]$/.test(parts[parts.length - 1])) continue;
    if (parts.length === 3 && !/^[0-5][0-9]$/.test(parts[1])) continue;
    const before = match.index > 0 ? message[match.index - 1] : '';
    const after = pattern.lastIndex < message.length ? message[pattern.lastIndex] : '';
    if (/[a-zA-Z0-9_./:：@]/.test(before) || /[a-zA-Z0-9_./:：@]/.test(after)) continue;
    let seconds = 0;
    for (const part of parts) seconds = seconds * 60 + Number(part);
    if (!Number.isSafeInteger(seconds)) continue;
    if (match.index > end) segments.push({ text: message.substring(end, match.index), start: end });
    segments.push({ text: token, start: match.index, seconds });
    end = pattern.lastIndex;
  }
  if (end < message.length || !segments.length) segments.push({ text: message.substring(end), start: end });
  return segments;
}

export function videoTimestampInRange(seconds: number, duration: number): boolean {
  return Number.isFinite(seconds) && seconds >= 0 && Number.isFinite(duration) && duration > 0 && seconds < duration;
}

/** 只查询当前挂载画布；页面保留原有触摸分发，Canvas 不增加覆盖手势。 */
export class DanmakuTimestampTarget {
  private reader?: (windowX: number, windowY: number) => number;

  attach(reader: (windowX: number, windowY: number) => number): void { this.reader = reader; }
  detach(reader: (windowX: number, windowY: number) => number): void {
    if (this.reader === reader) this.reader = undefined;
  }
  find(windowX: number, windowY: number): number { return this.reader?.(windowX, windowY) ?? -1; }
}
