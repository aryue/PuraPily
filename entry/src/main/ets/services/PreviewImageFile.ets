import { common } from '@kit.AbilityKit';
import { uniformTypeDescriptor as utd } from '@kit.ArkData';
import { fileIo, fileUri } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { http } from '@kit.NetworkKit';
import { systemShare } from '@kit.ShareKit';

export type PreviewImageAction = 'save' | 'share';
const MAX_BYTES: number = 30 * 1024 * 1024;
const SHARE_TTL: number = 24 * 60 * 60 * 1000;
let sequence: number = 0;

export async function downloadPreviewImage(url: string, request: http.HttpRequest): Promise<ArrayBuffer> {
  if (!/^https?:\/\/[^/\s]+\//i.test(url)) throw new Error('无效的原图地址');
  const response = await request.request(url, {
    expectDataType: http.HttpDataType.ARRAY_BUFFER,
    maxLimit: MAX_BYTES,
    connectTimeout: 10000,
    readTimeout: 30000,
    header: { 'Referer': 'https://www.bilibili.com/' }
  });
  if (response.responseCode !== 200 || !(response.result instanceof ArrayBuffer) ||
    response.result.byteLength === 0 || response.result.byteLength > MAX_BYTES) {
    throw new Error('下载原图失败');
  }
  return response.result;
}

// 仅让 ImageKit 读取文件头。保留原始字节（含动图），不相信 URL 后缀、响应 Content-Type 或下载的错误页。
async function originalExtension(data: ArrayBuffer): Promise<string> {
  const source = image.createImageSource(data);
  try {
    const info = await source.getImageInfo();
    const extensions: Record<string, string> = {
      'image/jpeg': 'jpg', 'image/png': 'png', 'image/gif': 'gif', 'image/webp': 'webp',
      'image/avif': 'avif', 'image/heic': 'heic', 'image/heif': 'heif', 'image/bmp': 'bmp'
    };
    const extension = extensions[info.mimeType.toLowerCase()];
    if (!extension) throw new Error('不支持的图片格式');
    return extension;
  } finally {
    await source.release();
  }
}

// 分享面板返回时接收方未必已经读取 URI。下次操作只回收本功能过期的副本，不扫子目录。
async function prunePreviewImages(cacheDir: string): Promise<void> {
  const before = Date.now() - SHARE_TTL;
  const names = await fileIo.listFile(cacheDir);
  for (const name of names) {
    const match = /^PuraPily_image_(\d+)_\d+\.(jpg|png|gif|webp|avif|heic|heif|bmp)$/.exec(name);
    if (match && Number(match[1]) < before) await fileIo.unlink(cacheDir + '/' + name).catch(() => {});
  }
}

async function saveToAlbum(context: common.UIAbilityContext, path: string, title: string,
  extension: string): Promise<boolean> {
  const helper = photoAccessHelper.getPhotoAccessHelper(context);
  try {
    // 只申请写入本次选择的照片，不申请全相册权限。用户拒绝/取消时返回空数组。
    const destinations = await helper.showAssetsCreationDialogEx([fileUri.getUriFromPath(path)], [{
      title: title, fileNameExtension: extension, photoType: photoAccessHelper.PhotoType.IMAGE
    }]);
    if (!destinations.length) return false;
    const file = await fileIo.open(destinations[0], fileIo.OpenMode.WRITE_ONLY);
    try {
      await fileIo.copyFile(path, file.fd);
      return true;
    } finally {
      await fileIo.close(file);
    }
  } finally {
    await helper.release().catch(() => {});
  }
}

/** 一次操作只绑定长按时的原图，不在异步回调中重新读取轮播下标。 */
export class PreviewImageTransfer {
  private cancelled: boolean = false;
  private request?: http.HttpRequest;

  cancel(): void {
    this.cancelled = true;
    this.releaseRequest();
  }

  private releaseRequest(): void {
    const request = this.request;
    this.request = undefined;
    request?.destroy();
  }

  async run(context: common.UIAbilityContext, url: string, action: PreviewImageAction): Promise<boolean> {
    if (this.cancelled) return false;
    this.request = http.createHttp();
    let bytes: ArrayBuffer;
    try {
      bytes = await downloadPreviewImage(url, this.request);
    } finally {
      this.releaseRequest();
    }
    if (this.cancelled) return false;
    const extension = await originalExtension(bytes);
    if (this.cancelled) return false;

    prunePreviewImages(context.cacheDir).catch(() => {});
    const title = 'PuraPily_image_' + Date.now() + '_' + (++sequence);
    const path = context.cacheDir + '/' + title + '.' + extension;
    const file = await fileIo.open(path, fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
    let shared = false;
    try {
      try {
        if (this.cancelled) return false;
        if (await fileIo.write(file.fd, bytes) !== bytes.byteLength) throw new Error('图片写入不完整');
      } finally {
        await fileIo.close(file);
      }
      if (this.cancelled) return false;
      if (action === 'save') return await saveToAlbum(context, path, title, extension);

      const type = utd.getUniformDataTypeByFilenameExtension('.' + extension, utd.UniformDataType.IMAGE);
      const controller = new systemShare.ShareController(new systemShare.SharedData({
        utd: type || utd.UniformDataType.IMAGE, uri: fileUri.getUriFromPath(path)
      }));
      await controller.show(context, {});
      shared = true;
      return true;
    } finally {
      if (!shared) await fileIo.unlink(path).catch(() => {});
    }
  }
}
