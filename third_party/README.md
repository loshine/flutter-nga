# third_party

鸿蒙版 Flutter SDK 的 `TargetPlatform` 多出 `ohos`，下列包用不含 `default` 的 `switch` 穷举平台，直接依赖会编译失败，因此保留打过补丁的副本：

| 包 | 上游版本 | 补丁内容 |
| --- | --- | --- |
| `material_ui` | 1.14.0 | 移植 `CPF-Flutter/flutter_packages` `oh-3.47.7-dev`（基于 1.9.0）的鸿蒙改动，并补上 1.14.0 新增的平台分支 |
| `cupertino_ui` | 1.1.8 | 同上（鸿蒙版基于 1.1.5） |
| `easy_refresh` | 4.0.0 | 增加 `TargetPlatform.ohos` |
| `chewie` | 1.18.1 | 增加 `TargetPlatform.ohos`；`wakelock_plus` 下限放宽到 `^1.4.0`，兼容鸿蒙版 `device_info_plus` 依赖的 win32 5.x |

`lib/` 的改动保存在 [`patches/`](patches)。只保留运行所需文件，`pubspec.yaml` 去掉了开发依赖。

升级时从 pub.dev 下载新版本覆盖 `lib/`，在包目录执行 `patch -p1 < ../patches/<包名>.patch`，再用 `dart analyze third_party/<包名>/lib` 找出新增的平台分支。鸿蒙官方版本追上 `main` 所需的版本后，改回 git 依赖并删除对应副本。
