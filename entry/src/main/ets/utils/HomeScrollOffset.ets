/** Read the mounted channel at tap time. A grouped List can keep index 0 visible far below its start. */
export function scrollHomeFeedToTop(scroller: Scroller, disableAnimation: boolean, listInset?: number): boolean {
  const offset = scroller.currentOffset().yOffset;
  let distance = offset;
  if (listInset !== undefined) {
    const first = scroller.getItemRect(0);
    // getItemRect returns an empty rect for an offscreen group. Its absence is not a top position.
    distance = first.width > 0 ? listInset - first.y : Math.max(listInset, offset);
  }
  if (distance <= 0.5) return false;
  if (disableAnimation) {
    if (listInset === undefined) scroller.scrollTo({ xOffset: 0, yOffset: 0 });
    else scroller.scrollEdge(Edge.Top);
  } else {
    scroller.scrollEdge(Edge.Top, { velocity: Math.max(1200, Math.max(distance, offset) / 0.32) });
  }
  return true;
}

export function publishHomeScrollOffset(offset: number): void {
  const normalizedOffset = Math.max(0, offset);
  if ((AppStorage.get<number>('homeScrollOffset') ?? -1) === normalizedOffset) return;
  AppStorage.setOrCreate('homeScrollOffset', normalizedOffset);
}
