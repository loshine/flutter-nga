# 签名与发版

## Android 签名

复制签名配置示例并填写实际值：

```bash
cp android/key.example.properties android/key.properties
```

`android/key.properties` 配置示例：

```properties
storeFile=/absolute/path/upload-keystore.jks
storePassword=your-store-password
keyAlias=upload
keyPassword=your-key-password
```

`storeFile` 支持绝对路径或相对于 `android/` 的路径。未填写或为空时，
Release 回退到 debug 签名；填写后必须提供其余三个字段，文件不存在或签名信息错误会报错，不回退。
`key.properties` 已被 Git 忽略；`key.example.properties` 仅保存示例，不要在其中填写真实密码或提交 keystore。
`key.properties` 不存在时也会回退到 debug 签名。

## 发布新版本

改动构建配置、SDK 版本、依赖或平台工程的 PR 会触发 `.github/workflows/build.yml` 验证各平台构建。
推送 `v*.*.*` tag 后，Android 正式签名构建与 macOS 桌面构建均通过才会创建 GitHub Release，上传 Android 分 ABI APK（`arm64-v8a`、`armeabi-v7a`、`x86_64`）、Universal APK、AAB 以及 macOS 桌面包（`.dmg` 与 `.zip`，使用临时签名、未做 Apple 公证）。更新说明根据合并的 PR 自动生成。

| 平台 | 构建产物 |
| --- | --- |
| macOS | `FNGA.app` 的 DMG 安装镜像与 ZIP（正式 Release 与 PR 均产出，使用临时签名，未做 Apple 公证） |
| Windows | x64 程序目录 ZIP（PR 验证），解压后运行 `flutter_nga.exe` |
| Linux | x64 程序目录 tar.gz（PR 验证），解压后运行 `flutter_nga` |

iOS 只在发版相关 PR 中做无签名编译检查。Web 只在同类 PR 中生成预览产物，浏览器存储适配完成后再纳入正式发布。

1. 签名 Secrets 配置在仓库 Settings → Environments →「Android Build」中（只需一次）：

   | Secret | 内容 |
   | --- | --- |
   | `JKS` | keystore 文件的 base64，可用 `base64 -i upload-keystore.jks \| pbcopy` 获取 |
   | `STORE_PASSWORD` | 对应 `storePassword` |
   | `KEY_ALIAS` | 对应 `keyAlias` |
   | `KEY_PASSWORD` | 对应 `keyPassword` |

   缺少任一 Secret、JKS 无法解码或密码 / 别名不匹配时构建直接失败，不会发布 debug 签名的包。
   构建日志会打印证书 SHA-1 / SHA-256 指纹，可与本地 `keytool -list -v -keystore <jks>` 的结果对照。
   Release 上传使用内置 `GITHUB_TOKEN`。
2. 修改 `pubspec.yaml` 的 `version`（如 `1.1.0+10100`，构建号为 `主*10000 + 次*100 + 修订`），合入 `main`。
3. 在 `main` 上打 tag 并推送，tag 必须与 `version` 的版本名一致，否则构建失败：

   ```bash
   git tag v1.1.0
   git push origin v1.1.0
   ```

## 更新构建用的 JDK

Gradle 按 `android/gradle/gradle-daemon-jvm.properties` 自动下载构建用的 JDK，更新该配置：

```bash
cd android
./gradlew updateDaemonJvm --jvm-version=21
```
