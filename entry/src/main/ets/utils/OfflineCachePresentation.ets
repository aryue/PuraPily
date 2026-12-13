import { CacheStatus, OfflineCacheItem, cacheEntryDirName } from '../model/OfflineCacheItem';
import { isKnownQuality, qualityLabel } from './QualityCatalog';

export function offlineKey(item: OfflineCacheItem): string {
  return cacheEntryDirName(item.bvid, item.cid);
}

export function offlineMatches(item: OfflineCacheItem, search: string): boolean {
  const query = search.trim().toLowerCase();
  return !query || [item.title, item.ownerName || '', item.bvid].some((field: string) =>
    (field || '').toLowerCase().includes(query));
}

export function offlineSize(bytes: number): string {
  if (!(bytes > 0)) return '0 B';
  const mb = bytes / (1024 * 1024);
  if (mb >= 1024) return `${(mb / 1024).toFixed(2)} GB`;
  if (mb >= 1) return `${mb.toFixed(1)} MB`;
  return `${Math.max(1, Math.round(bytes / 1024))} KB`;
}

export function offlineTime(seconds: number): string {
  const s = Math.max(0, Math.floor(seconds));
  const minutes = Math.floor(s / 60);
  const tail = (s % 60).toString().padStart(2, '0');
  return minutes < 60 ? `${minutes}:${tail}` :
    `${Math.floor(minutes / 60)}:${(minutes % 60).toString().padStart(2, '0')}:${tail}`;
}

export function offlineQuality(item: OfflineCacheItem): string {
  // 旧元数据误把清晰度编号当作像素数，如 80P。
  const label = item.qualityLabel || '';
  if (/^\d+P$/.test(label)) {
    const qn = parseInt(label, 10);
    if (isKnownQuality(qn)) return qualityLabel(qn);
  }
  if (label) return label;
  return isKnownQuality(item.quality) ? qualityLabel(item.quality) : '';
}

export function offlineResume(seconds: number, duration: number): number {
  return Number.isFinite(seconds) && seconds > 5 && (!(duration > 0) || seconds < duration - 5)
    ? Math.round(seconds * 1000) / 1000 : 0;
}

export function offlineAction(status: CacheStatus): string {
  if (status === CacheStatus.COMPLETED) return '播放';
  if (status === CacheStatus.DOWNLOADING || status === CacheStatus.WAIT) return '暂停';
  return status === CacheStatus.FAILED ? '重试' : '继续';
}
