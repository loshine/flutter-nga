import { FlutterPlugin, FlutterPluginBinding, MethodChannel, MethodResult, MethodCall } from '@ohos/flutter_ohos';
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo as fs, fileUri } from '@kit.CoreFileKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';

const CHANNEL = 'io.github.loshine.flutternga.gallery_saver/plugin';

/**
 * 把图片保存到系统相册。
 *
 * 直接写入相册需要受限权限 ohos.permission.WRITE_IMAGEVIDEO，普通应用无法申请，
 * 因此使用系统弹窗由用户确认，再写入系统授权的目标地址。
 */
export default class FlutterGallerySaverPlugin implements FlutterPlugin {
  private channel: MethodChannel | null = null;
  private context: common.UIAbilityContext;

  // 弹窗必须使用 UIAbility 的 context，不能用插件绑定里的 application context。
  constructor(context: common.UIAbilityContext) {
    this.context = context;
  }

  getUniqueClassName(): string {
    return 'FlutterGallerySaverPlugin';
  }

  onAttachedToEngine(binding: FlutterPluginBinding): void {
    this.channel = new MethodChannel(binding.getBinaryMessenger(), CHANNEL);
    this.channel.setMethodCallHandler({
      onMethodCall: (call: MethodCall, result: MethodResult): void => {
        switch (call.method) {
          case 'save':
            this.save(
              String(call.argument('path')),
              String(call.argument('title')),
              String(call.argument('extension')),
              result,
            );
            break;
          default:
            result.notImplemented();
            break;
        }
      }
    });
  }

  onDetachedFromEngine(binding: FlutterPluginBinding): void {
    this.channel?.setMethodCallHandler(null);
    this.channel = null;
  }

  /** 保存成功返回 true，用户取消返回 false。 */
  private async save(path: string, title: string, extension: string, result: MethodResult): Promise<void> {
    try {
      const config: photoAccessHelper.PhotoCreationConfig = {
        title: title,
        fileNameExtension: extension,
        photoType: photoAccessHelper.PhotoType.IMAGE,
      };
      const targets = await photoAccessHelper.getPhotoAccessHelper(this.context)
        .showAssetsCreationDialog([fileUri.getUriFromPath(path)], [config]);
      if (targets.length === 0) {
        result.success(false);
        return;
      }
      // 创建失败时返回的不是地址，而是 -3006 之类的错误码。
      if (!targets[0].startsWith('file://')) {
        result.error('create_failed', targets[0], null);
        return;
      }
      await this.copyFile(path, targets[0]);
      result.success(true);
    } catch (e) {
      const error = e as BusinessError;
      result.error(String(error.code), error.message, null);
    }
  }

  private async copyFile(path: string, targetUri: string): Promise<void> {
    const source = await fs.open(path, fs.OpenMode.READ_ONLY);
    try {
      const target = await fs.open(targetUri, fs.OpenMode.WRITE_ONLY);
      try {
        await fs.copyFile(source.fd, target.fd);
      } finally {
        await fs.close(target);
      }
    } finally {
      await fs.close(source);
    }
  }
}
