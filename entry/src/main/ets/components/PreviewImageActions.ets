import { common } from '@kit.AbilityKit';
import { PreviewImageAction, PreviewImageTransfer } from '../services/PreviewImageFile';
import { NativeComposerSurface } from './NativeComposerSurface';

/** 挂在全屏预览内。系统半模态优先处理返回/点遮罩，不让手势穿透到图片。 */
@Component
export struct PreviewImageActions {
  @Prop url: string = '';
  onClose: () => void = () => {};
  @StorageProp('isDarkMode') private dark: boolean = true;
  @State private visible: boolean = true;
  @State private busy: string = '';
  private transfer?: PreviewImageTransfer;
  private detached: boolean = false;

  aboutToDisappear(): void {
    this.detached = true;
    this.cancelTransfer();
  }

  private cancelTransfer(): void {
    this.transfer?.cancel();
    this.transfer = undefined;
  }

  private dismiss(): void {
    this.cancelTransfer();
    this.visible = false;
  }

  private async run(action: PreviewImageAction): Promise<void> {
    if (!this.visible || this.detached || this.busy || !this.url) return;
    const task = new PreviewImageTransfer();
    this.transfer = task;
    this.busy = action;
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const completed = await task.run(context, this.url, action);
      if (this.transfer !== task) return;
      if (completed && action === 'save') {
        this.getUIContext().getPromptAction().showToast({ message: '已保存到相册' });
      }
      this.dismiss();
    } catch (_e) {
      if (this.transfer !== task) return;
      this.transfer = undefined;
      this.busy = '';
      this.getUIContext().getPromptAction().showToast({
        message: action === 'save' ? '保存图片失败，请重试' : '分享图片失败，请重试'
      });
    }
  }

  @Builder
  actionRow(action: PreviewImageAction, label: string, icon: Resource) {
    Row({ space: 14 }) {
      if (this.busy === action) {
        LoadingProgress().width(22).height(22).color('#FB7299')
      } else {
        Image(icon).width(22).height(22).fillColor(this.dark ? '#F2F4F8' : '#18191C')
      }
      Text(this.busy === action ? '正在准备原图…' : label)
        .fontSize(16).maxFontScale(1.4).fontColor(this.dark ? '#F2F4F8' : '#18191C')
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
    }
    .id(action === 'save' ? 'preview-image-save' : 'preview-image-share')
    .width('100%').height(52).padding({ left: 16, right: 16 }).borderRadius(18)
    .enabled(!this.busy).opacity(this.busy && this.busy !== action ? 0.45 : 1)
    .accessibilityGroup(true).onClick(() => { this.run(action); })
  }

  @Builder
  actions() {
    NativeComposerSurface() {
      Column() {
        this.actionRow('save', '保存到相册', $r('app.media.ref_cache'))
        this.actionRow('share', '分享图片', $r('app.media.ref_share'))
        Text('取消').id('preview-image-cancel').width('100%').height(46).textAlign(TextAlign.Center)
          .fontSize(16).maxFontScale(1.4).fontWeight(FontWeight.Medium).fontColor(this.dark ? '#F2F4F8' : '#18191C')
          .backgroundColor(this.dark ? '#14FFFFFF' : '#0C000000').borderRadius(23).margin({ top: 8 })
          .onClick(() => { this.dismiss(); })
      }
      .width('100%').padding({ left: 14, right: 14, top: 6, bottom: 14 })
      .backgroundColor(Color.Transparent)
    }
  }

  build() {
    Column().width(1).height(1).hitTestBehavior(HitTestMode.None)
      .bindSheet($$this.visible, this.actions(), {
        height: SheetSize.FIT_CONTENT,
        preferType: SheetType.BOTTOM,
        dragBar: true,
        showClose: false,
        backgroundColor: Color.Transparent,
        onWillDismiss: (action: DismissSheetAction) => {
          this.cancelTransfer();
          action.dismiss();
        },
        onDisappear: () => {
          this.cancelTransfer();
          if (!this.detached) this.onClose();
        }
      })
  }
}
