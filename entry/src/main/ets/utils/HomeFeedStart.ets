import { HOME_SEARCH_ROW_HEIGHT } from './HomeHeaderLayout';

/** Position an incoming feed within its scrollable header clearance. Preserve deeper reading positions. */
export function alignHomeFeedStart(scroller: Scroller, searchHeight: number, listInset?: number, firstTop?: number): boolean {
  let distance = scroller.currentOffset().yOffset;
  if (listInset !== undefined) {
    const first = scroller.getItemRect(0);
    if (firstTop === undefined && first.width <= 0) return false;
    distance = listInset - (firstTop === undefined ? first.y : firstTop);
  }
  if (distance < -0.5) return false;
  if (distance > HOME_SEARCH_ROW_HEIGHT + 0.5) return true;
  const delta = HOME_SEARCH_ROW_HEIGHT - searchHeight - distance;
  if (Math.abs(delta) <= 0.5) return true;
  scroller.scrollBy(0, delta);
  return false;
}
