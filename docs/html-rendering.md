# HTML 渲染

代码在 `lib/ui/widget/`，渲染[内容解析](content-parser.md)的输出。

## 入口与自定义标签

- `NgaHtmlContentWidget` / `NgaHtmlCommentWidget` 通过 `NgaHtml`（`nga_html_extensions.dart`）用 flutter_widget_from_html_core 渲染解析结果；显式使用 `MaterialThemeMode.materialUi`，样式写在 `customStylesBuilder`，颜色取 material_ui 主题，链接经 `onTapUrl` 交给 `Routes.onLinkTap()`。
- 自定义标签在 `NgaHtmlWidgetFactory.parse()` 注册：`nga_quote`、`nga_dice`、`album`、`collapse`、`nga_headline`、`nga_crypt`、`nga_audio`、`nga_video`、`nga_bilibili`、`nga_achieve`、`nga_armory`、`nga_hs_deck`、`nga_lor_deck` 用 `BuildOp.onRenderBlock`，`nga_dict` 用 `BuildOp.inline`，`nga_emoticon`、`nga_topic_button`、`nga_bilibili_button` 走 `customWidgetBuilder` + `InlineCustomWidget`；分割线直接输出 `<hr/>`。解析器新增输出标签时需在此处添加渲染，块级标签还要加入 `float_groups.dart` 的 `ngaBlockTags`（复制与摘要也用它）。
- 表情图片（帖子正文 `nga_emoticon` 与发帖表情选择器）统一经 `NgaEmoticonImage` 渲染；纯黑透明线稿分组（AC娘、新AC娘、外域三人组）在深色模式下直接加载由 `tool/generate_dark_emoticons.dart` 离线生成的 `images/emoticons_dark/` 浅底贴纸资源。
- 深色模式图片与视频暗化遮罩通过 `DarkMediaDimScope`（由 `MyApp` 注入，受设置项 `PrefsKeys.darkModeMediaDimEnabled` 与 `PrefsKeys.darkModeMediaDimOpacity` 控制，默认开启、20% 不透明度）与 `DarkMediaDimmer` / `DarkMediaDimOverlay` 统一生效，覆盖正文 `<img>`、`[img0]`、`[album]`、附件图、`[headline]`、大图预览页以及视频封面与播放画面（含 `Chewie` 全屏），遮罩位于加载占位与控制条下方，不拦截交互手势。
- 为与旧版 flutter_html 外观一致：块元素后紧跟的第一个 `<br>` 不占行，`buildAsync` 关闭。

## 图文环绕

- `nga_floats` 由 `nga_float_layout.dart` 排版：Flutter 文字不能绕排，每行整体排在浮动旁边，放不下或反而更高时移到浮动下方；浮动与旁边内容之间留 8 的间距，浮动之间不留；避让按内容的整个高度判断，不能只看起始位置，否则会压到放不进同一行、排在下面的另一个浮动。浮动旁边的引用框和折叠框由 `NgaFloatBackdrop` 把底色、边线画满整行，浮动画在最上层，只有文字避让（网页版同样如此）；引用框里有分隔线或表格时整块排到浮动下方。跨过浮动底边的内容每次布局要量多次，所以最多嵌套 4 层浮动，里面的折叠块也不用 `AnimatedSize`。

## 代码块与相册

- `[code]` 由 `nga_code_block.dart` 渲染（解析器把语言名放进 `<pre data-lang>`），自带标题栏、复制和横向滚动，不走 fwfh 的 `<pre>`；在表格里要求的宽度有上限，长代码不会挤窄旁边的列；标题栏不参与正文选择。
- `[album]` 由 `nga_album.dart` 渲染：两张及以上的图片在 `_prepareAlbum` 中从正文移到网格，其余内容留在网格上方；格子用 `resolveNgaThumbUrl()` 的缩略图（与网页版封面一致，失败退回原图），点开后经 `Routes.openAlbumPreview` 在大图页内连续翻看。

## 音频控制条

- 音视频播放共享同一份原生分级缓存（`player_cache/v1/`，总磁盘上限 512 MiB，LRU 淘汰受活跃租约保护；音频单条上限 64 MiB 且启用 16 MiB / 单条 4 MiB 的 L1 整文件内存缓存；视频单条上限 100 MiB、跳过 L1 整文件内存仅走磁盘分片缓存，Darwin 端保留 4 MiB 活跃热分片桥接）：
  - 音频走单会话通道 `io.github.loshine.flutternga/player`：Android 为 `Player.kt`（Media3 `ExoPlayer` + `PlayerPlaybackService` 系统播控通知），iOS / macOS 共享 `darwin/PlayerCache.swift` + `darwin/StreamingPlayerResourceLoader.swift` + `darwin/Player.swift`（`AVPlayer` + `AVAssetResourceLoaderDelegate` + `MPNowPlayingInfoCenter`/`MPRemoteCommandCenter` 系统播控）。
  - 视频在 Android / iOS / macOS 通过 `NgaNativeVideoPlayerPlatform` 覆写 `VideoPlayerPlatform.instance` 走多实例通道 `io.github.loshine.flutternga/video_player` 与 Flutter 外接纹理 `Texture`（Android 使用 `NgaVideoPlayerPlugin.kt` + `SurfaceProducer`，iOS / macOS 共享 `darwin/NgaVideoPlayerPlugin.swift` + `FlutterTexture` + DisplayLink；不接入锁屏播控，Windows / Web 保持官方实现，Linux 降级外部打开）。
  - 应用内浮窗与系统级画中画（PiP）走 `io.github.loshine.flutternga/video_pip` 通道与 `videoPipProvider` 全局托管：前台在双风格控制栏点击「小窗播放」仅进入应用内可拖拽贴边浮窗（`_InAppFloatingVideoWindow`），切入后台时正在播放的标准视频（含浮窗与内联，静音自动播 GIF 除外）自动转入系统级 PiP；iOS / macOS 切回前台自动退出系统 PiP 并无缝还原回浮窗或原楼层，若系统未成功进入 PiP 则在宽限期后自动暂停避免后台出声。Android 通过 `NgaVideoPipController.kt`（`PictureInPictureParams` + `onUserLeaveHint` 兜底 + 3 枚不导出播控 `RemoteAction`）配合 `VideoPipRootHost` 根部纯视频覆盖层呈现，并支持 Exynos 播完重建在挂载/覆盖/脱离态下的热替换；iOS / macOS 通过 `darwin/NgaVideoPipController.swift` 复用底层 `AVPlayerLayer` 与 `AVPictureInPictureController`，支持在 App 内切页后全局托管继续播放，原楼层不可见或已卸载时点击展开/还原推出独立全屏续播页。Windows / Web 未接入自建原生 `nativePlayerId` 时自动隐藏小窗按钮。
  - 浮窗进出动画：进入时从原楼层视频的位置飞到角落，全屏时先退出全屏、等转屏结束再起飞（转屏途中起飞会同时出现两个画面）；还原和「收回」先飞回原位置，落地后才调用 `completeReturnToInline()` 交还画面，期间原楼层仍显示占位；关闭时先暂停再淡出。从系统画中画回到浮窗不重播动画；原楼层不可见或系统要求减少动画时直接切换。
  - 音视频均支持边下边播、任意 Seek、实时缓冲轨显示与附件下载缓存复用，由设置页提供统一的播放缓存占用统计与一键清理。
- 音频播放状态是全局的，卡片被列表回收或翻页后继续播放。帖子页用 `inline_audio_dock.dart` 判断播放中的卡片是否在屏幕内：移出后底部操作栏换成 `NgaAudioDockBar`，移回或播放结束后恢复；暂停状态下移出不切换，只在操作栏显示音频按钮；手动切回操作栏后，本次播放不再自动切换。macOS 没有底部操作栏，控制条只在需要时从底部展开，关闭即停止播放。
- 可见性按卡片在 `InlineAudioDockScope` 内的实际位置计算，不能用卡片是否挂载代替：列表会预先构建屏幕外的楼层。同一音频出现在多个楼层时，任意一处可见就不切换。
- 点控制条标题时，卡片还在列表中就直接滚动过去，否则按 `InlineAudioFloorScope` 标注的页码和楼层跳转。新增展示楼层正文的入口时要套上这两个 Scope，否则控制条不会自动出现，也无法跳回。
- 控制条不能比操作栏高，否则切换时正文可见区域会变化。
- Material 底栏由 `MaterialExpressiveMorphPill` 在操作栏和控制条之间变形：宽度用弹簧，内容和颜色用无回弹的淡入淡出。内容按 key 区分，key 相同只过渡宽度。

## B 站视频

- `[flash]` / `[media]` 里的 B 站投稿（BV / av 号、外链播放器地址、`b23.tv` 短链，识别规则在 `bilibili_video.dart`）输出 `<nga_bilibili>`，由 `nga_bilibili_video.dart` 渲染。番剧、直播等仍是站外链接。
- `[url]` 里的 B 站投稿仍是链接，后面加 `<nga_bilibili_button>`（网页版的「▸」），点击后弹窗并立即播放，窄屏用底部面板。网页版只认 `www.bilibili.com/video/` 和 `b23.tv`，App 与 `[flash]` 用同一套识别规则；Linux 不显示这个按钮。
- 与网页版一样，点击播放之前不向 B 站发请求，标题、封面和 UP 主名在首次播放后才出现。标题完整显示、可换行；表格测量列宽时信息行最多按 320 计算，否则长标题会撑宽单元格。
- 先用内置播放器播放：`BilibiliRepository` 请求 `x/web-interface/view` 和 `x/player/playurl`（`platform=html5`，单个 mp4、不校验 Referer，不登录最高 720P）。接口没有公开文档，不带任何登录信息；付费、番剧、充电专属和试看视频不尝试播放，任何字段不符都视为不可用。
- 播放地址约 2 小时过期且每次不同，所以传给播放器的始终是视频页地址，由 `resolvePlayerRequestFromData()` 在创建播放器时换成真实地址，画中画重建和重试也走这里；缓存键用 `BV 号 + cid + 清晰度`。Windows 的播放器不走这个入口，由组件直接传 mp4 地址。
- 取不到地址时换成官方外链播放器（`bilibili_embed_player.dart`，仅 Android / iOS / macOS）。手机版播放页忽略自动播放参数，需要再点一次；主框架只允许停留在官方播放页。WebView 移出屏幕、切后台或其他音视频开始播放时要主动暂停，销毁前先换成空白页，否则会继续出声。
- 这类视频的地址是网页，更多菜单和控制栏里不显示「下载」。

## 表格

- 表格单元格会用无限宽度测量内容：要占满整行的块级标签用 `_fullWidthBlock()` 注册（自动包一层 `FiniteWidth`），也不要在里面用 `LayoutBuilder` / `GridView`（不支持自然尺寸查询）和 `AnimatedSize`（单元格每次按两种宽度排版，动画会不断重启）。
- 表格宽度对齐网页电脑版：默认占满一行，`[table 60]` / `[td20]` 按百分比（解析器输出 `data-width` / `width`），由 `stretched_table.dart` 按内容比例分配列宽；内容放不下时忽略列宽并横向滚动。
- 嵌套表格与网页版一样完整显示，只有最外层横向滚动：`NestedTable` 把里层按内容排版的宽度报给外层，否则外层以为里层可以压到 0 宽，会把它裁在单元格里各自滚动。里层很长时只要求一行的 75%，其余换行；里层旁边的单元格至少留 160 宽，避免文字被挤成竖排。外层测量列宽时里层按内容收缩，列宽确定后再占满单元格。
- 含嵌套表格的多列表格与网页手机版一样，排在 60em 宽的画布上（`TableCanvas`）：长文字不在屏幕宽度处换行，列会比屏幕宽，里层的 `[td50]` 也才有余量生效。网页手机版的所有表格都这样；这里没有嵌套的表格和只有一列的外框仍按一行排版，读长文字不用横滑。
- 表格底色由 `_TableBackground` 铺满整张表格，不要写在 `td` 上：某一行单元格较少时，空位会露出后面的颜色；网页版的空位与单元格同色。
- `HtmlTable` 对每个单元格排版两次，耗时随表格嵌套层数翻倍，所以 `_TableParser` 最多保留 5 层嵌套，更深的表格展开成文字（每行一行，单元格以空格隔开）；网页版没有这个限制。

## 用户签名

- 用户签名由 `reply_signature.dart` 显示在楼层附件之后，受「显示用户签名」控制（默认关闭，网页版默认开启）。显示条件与网页版 `js_read.js` 的 `postDisp` 一致：`yz < 0` 的账号不显示，自己的楼层总是显示，其他人要求发帖数和正文最外层文字（不计引用、加粗等标签里的）都超过 20；匿名、贴条和被屏蔽的楼层也不显示。高度超过 300 时折叠，用按钮展开（网页版是双击）。解析时传 `isSignature: true`，`.gif` 换成点击后加载的按钮。

人物卡片、卡组和成就框见 [game-cards.md](game-cards.md)。
