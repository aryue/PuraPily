import { getVideoDetail } from '../api/BilibiliApi';
import { RecommendItem } from '../model/RecommendItem';

/** 首页推荐缺少画幅/ff_cover 时，复用详情缓存中的同视频首帧，限制并发。 */
export async function prepareRecommendWaterfall(items: RecommendItem[],
  current: () => boolean): Promise<RecommendItem[]> {
  const prepared = JSON.parse(JSON.stringify(items)) as RecommendItem[];
  let next: number = 0;
  const worker = async (): Promise<void> => {
    while (next < prepared.length && current()) {
      const item = prepared[next++];
      if (item.pgcEpId > 0 || item.pgcSeasonId > 0 || !/^(BV[0-9A-Za-z]+|[0-9]+)$/.test(item.id)) continue;
      if (item.videoWidth > 0 && item.videoHeight > 0 &&
        (item.videoWidth >= item.videoHeight || item.ffCoverUrl)) continue;
      try {
        const detail = await getVideoDetail(item.id);
        if (!detail || !current()) continue;
        if (item.id.startsWith('BV') ? detail.bvid !== item.id : String(detail.aid) !== item.id) continue;
        const page = item.cid > 0 ? detail.pages?.find(p => p.cid === item.cid) : detail.pages?.[0];
        if (item.cid > 0 && !page && detail.cid !== item.cid) continue;
        const dimension = page?.dimension || detail.dimension;
        if (dimension && dimension.width > 0 && dimension.height > 0) {
          const rotated = Math.abs(dimension.rotate || 0) % 180 === 90;
          item.videoWidth = rotated ? dimension.height : dimension.width;
          item.videoHeight = rotated ? dimension.width : dimension.height;
          item.portraitConfirmed = item.videoHeight > item.videoWidth;
        }
        // getVideoDetail 已把 pages.first_frame 透传为 cover；与 Story 的 ff_cover 同源。
        if (!item.ffCoverUrl && item.videoHeight > item.videoWidth && page?.cover) {
          item.ffCoverUrl = page.cover.startsWith('//') ? `https:${page.cover}` : page.cover;
        }
      } catch (_error) {
        // 元数据失败不阻断推荐列表，仍可使用接口原封面。
      }
    }
  };
  await Promise.all([worker(), worker(), worker(), worker()]);
  return prepared;
}
