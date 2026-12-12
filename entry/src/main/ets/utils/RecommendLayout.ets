import { RecommendItem } from '../model/RecommendItem';

function recommendPortrait(item: RecommendItem, waterfall: boolean): boolean {
  if (!waterfall) return false;
  if (item.videoWidth > 0 && item.videoHeight > 0) return item.videoHeight > item.videoWidth;
  return item.portraitConfirmed && item.ffCoverUrl.length > 0;
}

export function recommendCoverRatio(item: RecommendItem, waterfall: boolean): number {
  if (recommendPortrait(item, waterfall)) {
    return item.videoWidth > 0 && item.videoHeight > 0
      ? Math.max(9 / 16, item.videoWidth / item.videoHeight) : 9 / 16;
  }
  return 16 / 9;
}

export function recommendCoverUrl(item: RecommendItem, waterfall: boolean): string {
  return recommendPortrait(item, waterfall) && item.ffCoverUrl
    ? item.ffCoverUrl : item.coverUrl;
}

/** 旋转/缩放后把离屏锚点带回视口；随后仍以真实节点位置校准。 */
export function recommendWaterfallTop(items: RecommendItem[], index: number, columns: number,
  width: number, gap: number, detailHeight: number, separatorId: string): number {
  const heights: number[] = new Array<number>(Math.max(1, columns)).fill(0);
  for (let i = 0; i <= index && i < items.length; i++) {
    let column = 0;
    for (let c = 1; c < heights.length; c++) {
      if (heights[c] < heights[column]) column = c;
    }
    if (i === index) return heights[column];
    heights[column] += (items[i].id === separatorId ? 116 :
      width / recommendCoverRatio(items[i], true) + detailHeight) + gap;
  }
  return 0;
}
