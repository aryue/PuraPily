// Recover 8vp of title spacing for the camera safe area without growing the header.
/** The home search row is shared across channels; its visible height may be zero. */
export const HOME_SEARCH_ROW_HEIGHT: number = 44;
export const HOME_CHANNEL_ROW_HEIGHT: number = 36;
// Popular page baseline; includes the spacing below the channel labels.
export const HOME_CONTENT_EXPANDED_HEIGHT: number = 84;

/** 固定字形，只随分页进度插值字色和缩放，避免慢拖时反复绘制不同字重。 */
export function blurTabProgress(position: number, index: number): number {
  return Math.max(0, 1 - Math.abs(position - index));
}

export function blurTabScale(progress: number): number {
  return (16 + 4 * progress) / 20;
}

export function blurTabColor(progress: number, dark: boolean): number {
  const gray = Math.round(dark ? 168 + 87 * progress : 102 - 78 * progress);
  return 0xFF000000 + gray * 0x010101;
}

/** All home channels use the popular page clearance, including a collapsed search row. */
export function homeHeaderContentHeight(searchHeight: number, landscape: boolean = false, blur: boolean = false): number {
  // 模糊顶栏和横屏都只有频道行，与原版收起搜索栏时共用列表间距。
  return HOME_CONTENT_EXPANDED_HEIGHT - HOME_SEARCH_ROW_HEIGHT +
    (blur || landscape ? 0 : Math.max(0, Math.min(HOME_SEARCH_ROW_HEIGHT, searchHeight)));
}

export function homeHeaderTopInset(statusHeight: number, hideStatusBar: boolean,
  searchHeight: number, landscape: boolean = false, blur: boolean = false): number {
  return (hideStatusBar ? 0 : Math.max(0, statusHeight)) +
    homeHeaderContentHeight(searchHeight, landscape, blur);
}

/** Move the strip only far enough to uncover the selected equal-width channel cell. */
export function homeChannelRevealOffset(current: number, viewport: number, content: number,
  index: number, count: number): number {
  if (viewport <= 0 || content <= viewport || count <= 0 || index < 0 || index >= count) return current;
  const cell = content / count;
  const left = cell * index;
  const right = left + cell;
  const target = left < current ? left : Math.max(current, right - viewport);
  return Math.max(0, Math.min(content - viewport, target));
}
