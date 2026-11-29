import { CoverFlight } from '../components/HomeCoverNode';
import { display, UIContext } from '@kit.ArkUI';
import { image } from '@kit.ImageKit';
import { HomeCardMorph, HomeCardMorphRect } from './HomeCardMorph';
import { errMsg, logWarn } from '../utils/Logger';

export function readHomeCoverRect(ui: UIContext, elementId: string,
  recordWindow: boolean = false): HomeCardMorphRect | undefined {
  try {
    const utils = ui.getComponentUtils();
    const info = utils.getRectangleById(elementId);
    if (!info) {
      logWarn('[HomeCardMorph] 取不到封面矩形，回退原转场');
      return undefined;
    }
    const w = ui.px2vp(Number(info.size.width));
    const h = ui.px2vp(Number(info.size.height));
    if (!(w > 8) || !(h > 8)) {
      logWarn(`[HomeCardMorph] 封面矩形过小 ${w.toFixed(1)}x${h.toFixed(1)}，回退原转场`);
      return undefined;
    }
    // 首页根节点矩形 = 可视区；取不到就退回屏幕尺寸
    let winW = 0;
    let winH = 0;
    try {
      const root = utils.getRectangleById('home-morph-root');
      if (root && Number(root.size.width) > 0) {
        winW = ui.px2vp(Number(root.size.width));
        winH = ui.px2vp(Number(root.size.height));
      }
    } catch (e) { }
    if (!(winW > 0) || !(winH > 0)) {
      const disp = display.getDefaultDisplaySync();
      winW = ui.px2vp(disp.width);
      winH = ui.px2vp(disp.height);
    }
    const x = ui.px2vp(Number(info.windowOffset.x));
    const y = ui.px2vp(Number(info.windowOffset.y));
    // ⚠️ 不要因为「卡片没完全显示」就放弃接管：首页滚动时半露卡片很常见，
    //    一旦 return undefined 就 arm 不上，播放页走默认导航转场 = 用户看到的
    //    「打开未完全显示的卡片变成推拉动画」。只要与可视区有交集就照常做，
    //    越界那部分由窗口自然裁掉；完全不可见（点不到，防脏数据）才回退。
    const margin = 4;
    if (x > winW - margin || y > winH - margin || x + w < margin || y + h < margin) {
      logWarn(`[HomeCardMorph] 卡片完全不可见 (${x.toFixed(1)},${y.toFixed(1)}) ` +
        `${w.toFixed(1)}x${h.toFixed(1)} win=${winW.toFixed(1)}x${winH.toFixed(1)}，回退原转场`);
      return undefined;
    }
    if (recordWindow) {
      HomeCardMorph.windowW = winW;
      HomeCardMorph.windowH = winH;
    }
    return { x, y, width: w, height: h, radius: HomeCardMorph.CARD_RADIUS };
  } catch (e) {
    logWarn(`[HomeCardMorph] 取封面矩形失败，回退原转场: ${errMsg(e)}`);
    return undefined;
  }
}

/** Capture the actual channel cover, including its own badges, before navigation starts. */
export function armChannelCover(ui: UIContext, channel: number, elementId: string, url: string,
  resolveFlight?: () => CoverFlight | undefined): boolean {
  if (!HomeCardMorph.enabled() || !HomeCardMorph.exitInstant || !url) return false;
  const rect = readHomeCoverRect(ui, elementId, true);
  if (!rect) return false;
  let pixel: image.PixelMap | undefined;
  const flight = resolveFlight?.();
  if (!resolveFlight) {
    try {
      pixel = ui.getComponentSnapshot().getSync(elementId);
    } catch (_e) { }
  }
  if (!HomeCardMorph.arm(HomeCardMorph.sharedId(elementId), url, rect, -1, 0, pixel, channel)) {
    pixel?.release().catch(() => {});
    return false;
  }
  HomeCardMorph.liveCover = flight;
  HomeCardMorph.cardElementId = elementId;
  HomeCardMorph.checkRotatedTarget = (width: number, height: number, card?: HomeCardMorphRect): boolean => {
    if (!card || AppStorage.get<number>('homeChannelIndex') !== channel) return false;
    const root = ui.getFrameNodeById('home-morph-root')?.getMeasuredSize();
    return !!root && Math.abs(ui.px2vp(root.width) - width) < 2 && Math.abs(ui.px2vp(root.height) - height) < 2 &&
      card.x < width - 4 && card.y < height - 4 && card.x + card.width > 4 && card.y + card.height > 4;
  };
  return true;
}
