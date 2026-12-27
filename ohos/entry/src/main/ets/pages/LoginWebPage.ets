import { common } from '@kit.AbilityKit';
import { webview } from '@kit.ArkWeb';
import { window } from '@kit.ArkUI';
import router from '@ohos.router';
import { CookiesEventHandler } from '../entryability/CookiesEventHandler';

const LOGIN_URL = 'https://bbs.nga.cn/nuke.php?__lib=login&__act=account&login';
const SUCCESS_PREFIX = 'loginSuccess : ';
const APP_BAR_HEIGHT = 56;

@Entry
@Component
struct LoginWebPage {
  private controller: webview.WebviewController = new webview.WebviewController();
  private mainWindow: window.Window | null = null;
  // FlutterAbility 让窗口延伸到状态栏下方，标题栏需要自行避让。
  @State private topInset: number = 0;
  private onAvoidAreaChange = (options: window.AvoidAreaOptions): void => {
    if (options.type === window.AvoidAreaType.TYPE_SYSTEM) {
      this.updateTopInset(options.area);
    }
  };

  aboutToAppear(): void {
    webview.WebCookieManager.clearAllCookiesSync();
    this.watchTopInset();
  }

  aboutToDisappear(): void {
    this.mainWindow?.off('avoidAreaChange', this.onAvoidAreaChange);
    this.mainWindow = null;
    webview.WebCookieManager.clearAllCookiesSync();
  }

  private watchTopInset(): void {
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const mainWindow = context.windowStage.getMainWindowSync();
      this.mainWindow = mainWindow;
      this.updateTopInset(mainWindow.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM));
      mainWindow.on('avoidAreaChange', this.onAvoidAreaChange);
    } catch (e) {
      console.error(`读取状态栏高度失败: ${JSON.stringify(e)}`);
    }
  }

  private updateTopInset(area: window.AvoidArea): void {
    this.topInset = this.getUIContext().px2vp(area.topRect.height);
  }

  build() {
    Column() {
      Row() {
        Button() {
          Text('‹')
            .fontSize(36)
            .fontColor(Color.White)
            .fontWeight(FontWeight.Normal)
        }
        .type(ButtonType.Normal)
        .backgroundColor(Color.Transparent)
        .width(56)
        .height(APP_BAR_HEIGHT)
        .padding(0)
        .onClick(() => router.back())

        Text('原生登录')
          .fontSize(20)
          .fontColor(Color.White)
          .fontWeight(FontWeight.Medium)
          .layoutWeight(1)
          .maxLines(1)
      }
      .width('100%')
      .height(APP_BAR_HEIGHT + this.topInset)
      .padding({ top: this.topInset })
      .backgroundColor('#795548')

      Web({ src: LOGIN_URL, controller: this.controller })
        .javaScriptAccess(true)
        .domStorageAccess(true)
        .onConsole((event: OnConsoleEvent): boolean => {
          const message: string = event.message.getMessage();
          if (message.startsWith(SUCCESS_PREFIX)) {
            const json: string = message.substring(SUCCESS_PREFIX.length);
            CookiesEventHandler.getInstance().onCookiesChanges(json);
            router.back();
            return true;
          }
          return false;
        })
        .width('100%')
        .layoutWeight(1)
    }
    .width('100%')
    .height('100%')
  }
}
