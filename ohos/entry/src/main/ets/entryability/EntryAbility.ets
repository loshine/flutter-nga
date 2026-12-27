import { AbilityConstant, Configuration, Want } from '@kit.AbilityKit';
import { FlutterAbility, FlutterEngine } from '@ohos/flutter_ohos';
import { GeneratedPluginRegistrant } from '../plugins/GeneratedPluginRegistrant';
import FlutterLoginPlugin from './FlutterLoginPlugin';
import FlutterCookiesPlugin from './FlutterCookiesPlugin';
import FlutterGallerySaverPlugin from './FlutterGallerySaverPlugin';

export default class EntryAbility extends FlutterAbility {
  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam) {
    super.onCreate(want, launchParam)
    this.disableBoldText()
  }

  onConfigurationUpdate(config: Configuration) {
    super.onConfigurationUpdate(config)
    this.disableBoldText()
  }

  configureFlutterEngine(flutterEngine: FlutterEngine) {
    super.configureFlutterEngine(flutterEngine)
    GeneratedPluginRegistrant.registerWith(flutterEngine)
    this.addPlugin(new FlutterLoginPlugin())
    this.addPlugin(new FlutterCookiesPlugin())
    this.addPlugin(new FlutterGallerySaverPlugin(this.context))
  }

  /**
   * 引擎在系统字体粗细大于 1 时直接开启 boldText，把所有文字变成 700 字重。
   * 系统只要求按比例略微加粗（如 1.1 倍），这样会丢失字重层级，因此始终关闭。
   */
  private disableBoldText() {
    this.getFlutterEngine()?.getFlutterNapi()?.setFontWeightScale(1)
  }
}
